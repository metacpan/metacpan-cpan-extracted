package InternetData::Bogon;

use strict;
use warnings;

use Mojo::JSON ();
use Socket qw(AF_INET AF_INET6 inet_ntop inet_pton);

use InternetData::Bogons;
use InternetData::Result;

our $VERSION = '2.6.2';

# Whether an address is private, loopback, link-local, documentation, multicast
# or otherwise not routable on the public internet, including the IPv6
# equivalents and the 6to4 and Teredo ranges that wrap them.
#
# No database says anything about these, so the client answers them itself and
# they never cost a request. A zone on an IPv6 address (fe80::1%eth0) is left out
# of the judgment.
sub is_bogon {
    my ($ip) = @_;
    # A NUL is looked for before the zone is cut, which would take it along.
    return 0 unless defined $ip && length $ip && index($ip, "\0") < 0;

    $ip = unmapped(_unzoned($ip));
    my $v6 = index($ip, ':') >= 0;
    my $addr = _pton($v6 ? AF_INET6 : AF_INET, $ip);
    return 0 unless defined $addr;

    for my $range (@{ $v6 ? _v6() : _v4() }) {
        return 1 if ($addr & $range->[1]) eq $range->[0];
    }
    return 0;
}

# A dotted quad with no leading zeros, which some systems' inet_pton takes.
my $OCTET = qr/(?:25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])/;
my $QUAD = qr/$OCTET(?:\.$OCTET){3}/;
my $IPV4 = qr/\A$QUAD\z/;

# Whether text reads as an IPv4 or IPv6 address, a zone on an IPv6 one aside.
sub is_ip {
    my ($ip) = @_;
    return 0 unless defined $ip && length $ip && index($ip, "\0") < 0;
    $ip = _unzoned($ip);
    return $ip =~ $IPV4 ? 1 : 0 if index($ip, ':') < 0;
    return defined _pton(AF_INET6, $ip) ? 1 : 0;
}

# The IPv4 address an IPv4-mapped IPv6 address (::ffff:a.b.c.d, in any spelling)
# carries, dotted, and any other string as given. A server listening on :: sees
# every IPv4 visitor in that form, which read whole is inside ::ffff:0:0/96, so
# judging it whole would answer every such visitor locally as a bogon. ::a.b.c.d
# is IPv4-compatible rather than mapped, and stays IPv6.
sub unmapped {
    my ($ip) = @_;
    return $ip unless defined $ip && index($ip, ':') >= 0;
    my $addr = _pton(AF_INET6, $ip);
    return $ip unless defined $addr && substr($addr, 0, 12) eq ("\0" x 10) . "\xff\xff";
    return join '.', unpack 'C4', substr($addr, 12);
}

# The address as it is judged, sent and cached: the IPv4 address an IPv4-mapped
# one carries, any other valid IPv6 address in its canonical text (RFC 5952, as
# the API writes `ip`), so every spelling of one is one cache entry and one
# request. A bogon keeps the text it came as, which its local answer carries as
# `ip`; an IPv4 address and a string that is no address are left as given.
sub wire {
    my ($ip) = @_;
    $ip = unmapped($ip);
    return $ip unless defined $ip && index($ip, ':') >= 0;
    my $addr = _pton(AF_INET6, $ip);
    return $ip if !defined $addr || is_bogon($ip);
    return inet_ntop(AF_INET6, $addr);
}

# The address without the zone an IPv6 one can carry, which names an interface
# and is no part of the address. Cut as text: a parser that reads zones may look
# the interface up. Any other string is returned as given, an IPv4 address with a
# `%` included, which is no address.
sub _unzoned {
    my ($ip) = @_;
    my $at = index $ip, '%';
    return $ip if $at < 0 || $at == length($ip) - 1 || index(substr($ip, 0, $at), ':') < 0;
    return substr $ip, 0, $at;
}

# The answer a bogon gets, in the full shape the API serves on a paid plan: every
# flag present and false, every detail object present and empty (Web IP's list
# empty), and location, asn, company, abuse, whois and rwhois with every member
# empty, hostname empty, and reverse_ip and its deprecated twin hosted_domains 0 with no domains.
sub bogon_result {
    my ($ip) = @_;
    my %answer = (
        ip => $ip, is_bogon => 1, hostname => '',
        reverse_ip => { total => 0, domains => [] }, hosted_domains => { total => 0, domains => [] },
    );
    $answer{$_} = 0 for @InternetData::Result::FLAGS;
    $answer{$_} = $_ eq 'web' ? [] : {} for @InternetData::Result::DETAILS;
    my %numbers = map { $_ => 1 } qw(latitude longitude accuracy_radius asn);
    for my $object (qw(location asn company abuse whois rwhois)) {
        my $members = $InternetData::Result::MEMBERS{$object};
        $answer{$object} = { map { $_ => $numbers{$_} ? 0 : '' } @$members };
    }
    $answer{abuse}{validated} = Mojo::JSON::false;
    return InternetData::Result->_new(\%answer, {});
}

# Parsed on first use rather than at load: a program that never looks an address
# up should not pay for the table.
my ($v4, $v6);

sub _v4 {
    $v4 ||= [map { _range(AF_INET, $_, 4) } @InternetData::Bogons::V4];
    return $v4;
}

sub _v6 {
    $v6 ||= [map { _range(AF_INET6, $_, 16) } @InternetData::Bogons::V6];
    return $v6;
}

# A range is [masked network bytes, mask bytes], both packed strings, so
# membership is one bitwise string AND and one string comparison. Perl has no
# 128 bit integer, and it does not need one: `&` on two byte strings is a
# per-byte AND, so a /36 IPv6 mask is just a 16 byte string.
#
# That behavior is why no file in this distribution says `use v5.28` or later:
# those enable the `bitwise` feature, under which `&` becomes numeric-only, both
# operands numify to 0, and EVERY address would match EVERY range. The isBogon
# corpus is what catches it.
sub _range {
    my ($family, $cidr, $width) = @_;
    my ($net, $bits) = split m{/}, $cidr, 2;
    my $mask = _mask($bits, $width);
    return [inet_pton($family, $net) & $mask, $mask];
}

sub _mask {
    my ($bits, $width) = @_;
    my $mask = "\xff" x int($bits / 8);
    my $partial = $bits % 8;
    $mask .= chr((0xff << (8 - $partial)) & 0xff) if $partial;
    return $mask . "\x00" x ($width - length $mask);
}

# inet_pton is strict: it rejects a prefix, a shortened dotted quad and junk. It
# stops at a NUL though, reading what comes before one as the whole, so text
# holding one is refused first. It dies rather than returning undef on some
# platforms, hence the eval.
sub _pton {
    my ($family, $ip) = @_;
    return undef if index($ip, "\0") >= 0;
    # Dotted digits are held to $QUAD first, whatever the system's inet_pton takes.
    return undef if $family == AF_INET ? $ip !~ $IPV4 : index($ip, '.') >= 0 && $ip !~ /:$QUAD\z/;
    my $packed = eval { inet_pton($family, $ip) };
    return undef unless defined $packed;
    return $packed;
}

1;

__END__

=head1 NAME

InternetData::Bogon - the local bogon check behind C<< $client->is_bogon >>

=head1 DESCRIPTION

Implementation detail. Use L<InternetData/is_bogon>, which is exported on
request and is also a method on the client.

=cut
