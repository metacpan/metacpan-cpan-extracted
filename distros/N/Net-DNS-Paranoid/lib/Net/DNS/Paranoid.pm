package Net::DNS::Paranoid;
use strict;
use warnings;
use 5.008008;
our $VERSION = '0.12';

use Class::Accessor::Lite (
    rw => [qw(timeout blocked_hosts whitelisted_hosts resolver)]
);
use Net::DNS;
use Socket qw(AF_INET6 inet_pton inet_ntop);

sub new {
    my $class = shift;
    my %args = @_ ==1 ? %{$_[0]} : @_;
    $args{resolver} ||= Net::DNS::Resolver->new;
    $args{whitelisted_hosts} ||= [];
    $args{blocked_hosts} ||= [];
    bless {
        timeout => 15,
        %args
    }, $class;
}

sub resolve {
    my ($self, $name, $start_time, $timeout) = @_;
    $start_time = time() if not defined $start_time;
    $timeout = $self->timeout if not defined $timeout;

    my ($addrs, $errmsg) = $self->_resolve($name, $start_time, $timeout);
    return ($addrs, $errmsg);
}

sub _resolve {
    my ($self, $host, $start_time, $timeout, $depth) = @_;
    my $res = $self->resolver;
    $depth ||= 0;

    # "example.com." and "example.com" are the same name.
    $host = lc $host;
    $host =~ s/\.+\z//;

    return (undef, "CNAME recursion depth limit exceeded.") if $depth > 10;
    return (undef, "DNS lookup resulted in bad host.") if $self->_bad_host($host);

    # return the IP address if it looks like one and wasn't marked bad
    return ([$host]) if $host =~ /^\d+\.\d+\.\d+\.\d+$/;
    if ($host =~ /:/) {
        my $addr = _canonical_ipv6($host);
        return $addr ? ([$addr]) : (undef, "DNS lookup resulted in bad host.");
    }

    # Ask for both A and AAAA records, and check every address in both
    # answers: some callers (e.g. LWPx::ParanoidHandler) only look at the
    # error and let the HTTP client resolve the name again, which may pick
    # either address family.
    my @responses;
    for my $type ('A', 'AAAA') {
        my $sock = $res->bgsend($host, $type)
            or return (undef, "No sock from bgsend");

        # wait for the socket to become readable, unless this is from our test
        # mock resolver.
        unless ($sock && $sock eq "MOCK") {
            my $remain = $self->_time_remain($start_time, $timeout);
            return (undef, "DNS lookup timeout") if $remain <= 0;
            my $rin = '';
            vec($rin, fileno($sock), 1) = 1;
            my $nf = select($rin, undef, undef, $remain);
            return (undef, "DNS lookup timeout") unless $nf && $nf > 0;
        }

        my $packet = $res->bgread($sock)
            or return (undef, "DNS bgread failure");
        $sock = undef;
        push @responses, $packet;
    }

    my (@addr4, @addr6);
    my $cname;
    foreach my $rr (map { $_->answer } @responses) {
        if ($rr->type eq "A") {
            return (undef, "Suspicious DNS results from A record") if $self->_bad_host($rr->address);
            # untaints the address:
            push @addr4, join(".", ($rr->address =~ /^(\d+)\.(\d+)\.(\d+)\.(\d+)$/));
        } elsif ($rr->type eq "AAAA") {
            my $addr = _canonical_ipv6($rr->address);
            return (undef, "Suspicious DNS results from AAAA record")
                if !$addr || $self->_bad_host($addr);
            push @addr6, $addr;
        } elsif ($rr->type eq "CNAME") {
            # will be checked for validity in the recursion path
            $cname = $rr->cname;
        }
    }

    # Prefer IPv4 addresses, so callers that only handle IPv4 addresses
    # (e.g. Socket::inet_aton) keep working for dual-stack hosts.
    return (\@addr4) if @addr4;
    return (\@addr6) if @addr6;
    return ([]) unless $cname;
    return $self->_resolve($cname, $start_time, $timeout, $depth + 1);
}

# returns seconds remaining given a request
sub _time_remain {
    my $self       = shift;
    my $start_time = shift;
    my $timeout    = shift;
    $timeout = $self->{timeout} unless defined $timeout;

    return $start_time + $timeout - time();
}

sub _host_list_match {
    my $self = shift;
    my $list_name = shift;
    my $host = shift;

    foreach my $rule (@{ $self->{$list_name} || [] }) {
        if (ref $rule eq "CODE") {
            return 1 if $rule->($host);
        } elsif (ref $rule) {
            # assume regexp
            return 1 if $host =~ /$rule/;
        } else {
            return 1 if $host eq $rule;
        }
    }
}


sub _bad_host {
    my $self = shift;
    my $host = lc(shift);
    $host =~ s/\.+\z//;    # "example.com." is the same as "example.com"

    return 0 if $self->_host_list_match("whitelisted_hosts", $host);
    return 1 if $self->_host_list_match("blocked_hosts", $host);
    return 1 if
        $host =~ /^localhost$/i ||    # localhost is bad.  even though it'd be stopped in
                                      #    a later call to _bad_host with the IP address
        $host =~ /\s/i;               # any whitespace is questionable

    if( $host =~ /:/ ) {
        # It's an IPv6 address
        return $self->_bad_ipv6_address( $host );
    }

    # Let's assume it's an IP address now, and get it into 32 bits.
    # If at any time something doesn't look like a number, then it's
    # probably a hostname and we've already either whitelisted or
    # blacklisted those, so we'll just say it's okay and it'll come
    # back here later when the resolver finds an IP address.
    my @parts = split(/\./, $host);
    return 0 if @parts > 4;

    # un-octal/un-hex the parts, or return if there's a non-numeric part
    my $overflow_flag = 0;
    foreach (@parts) {
        return 0 unless /^\d+$/ || /^0x[a-f\d]+$/;
        local $SIG{__WARN__} = sub { $overflow_flag = 1; };
        $_ = oct($_) if /^0/;
    }

    # a purely numeric address shouldn't overflow.
    return 1 if $overflow_flag;

    my $addr;  # network order packed IP address

    if (@parts == 1) {
        # a - 32 bits
        return 1 if
            $parts[0] > 0xffffffff;
        $addr = pack("N", $parts[0]);
    } elsif (@parts == 2) {
        # a.b - 8.24 bits
        return 1 if
            $parts[0] > 0xff ||
            $parts[1] > 0xffffff;
        $addr = pack("N", $parts[0] << 24 | $parts[1]);
    } elsif (@parts == 3) {
        # a.b.c - 8.8.16 bits
        return 1 if
            $parts[0] > 0xff ||
            $parts[1] > 0xff ||
            $parts[2] > 0xffff;
        $addr = pack("N", $parts[0] << 24 | $parts[1] << 16 | $parts[2]);
    } elsif (@parts == 4) {
        # a.b.c.d - 8.8.8.8 bits
        return 1 if
            $parts[0] > 0xff ||
            $parts[1] > 0xff ||
            $parts[2] > 0xff ||
            $parts[3] > 0xff;
        $addr = pack("N", $parts[0] << 24 | $parts[1] << 16 | $parts[2] << 8 | $parts[3]);
    } else {
        return 1;
    }

    my $haddr = unpack("N", $addr); # host order IP address
    return 1 if
        ($haddr & 0xFF000000) == 0x00000000 || # 0.0.0.0/8
        ($haddr & 0xFF000000) == 0x0A000000 || # 10.0.0.0/8
        ($haddr & 0xFFC00000) == 0x64400000 || # 100.64.0.0/10 shared address space (CGNAT)
        ($haddr & 0xFF000000) == 0x7F000000 || # 127.0.0.0/8
        ($haddr & 0xFFF00000) == 0xAC100000 || # 172.16.0.0/12
        ($haddr & 0xFFFF0000) == 0xA9FE0000 || # 169.254.0.0/16
        ($haddr & 0xFFFF0000) == 0xC0A80000 || # 192.168.0.0/16
        ($haddr & 0xFFFFFF00) == 0xC0000000 || # 192.0.0.0/24  IETF protocol assignments
        ($haddr & 0xFFFFFF00) == 0xC0000200 || # 192.0.2.0/24  "TEST-NET" docs/example code
        ($haddr & 0xFFFFFF00) == 0xC0586300 || # 192.88.99.0/24 6to4 relay anycast addresses
        ($haddr & 0xFFFE0000) == 0xC6120000 || # 198.18.0.0/15 benchmarking
        ($haddr & 0xFFFFFF00) == 0xC6336400 || # 198.51.100.0/24 "TEST-NET-2"
        ($haddr & 0xFFFFFF00) == 0xCB007100 || # 203.0.113.0/24 "TEST-NET-3"
        ($haddr & 0xF0000000) == 0xE0000000 || # 224.0.0.0/4 multicast addresses
        ($haddr & 0xF0000000) == 0xF0000000;   # 240.0.0.0/4 reserved, incl. 255.255.255.255
 
    # as final IP address check, pass in the canonical a.b.c.d decimal form
    # to the blacklisted host check to see if matches as bad there.
    my $can_ip = join(".", map { ord } split //, $addr);
    return 1 if $self->_host_list_match("blocked_hosts", $can_ip);

    # looks like an okay IP address
    return 0;
}

# Returns the canonical (RFC 5952) text form of an IPv6 address, or undef if
# it isn't a valid IPv6 address. Zone IDs ("fe80::1%eth0") and brackets are
# rejected. The result is untainted.
sub _canonical_ipv6 {
    my $host = shift;
    return undef unless defined $host && $host =~ /\A[0-9a-fA-F:.]+\z/;
    my $packed = inet_pton(AF_INET6, $host);
    return undef unless defined $packed && length($packed) == 16;
    my ($canonical) = lc(inet_ntop(AF_INET6, $packed)) =~ /\A([0-9a-f:.]+)\z/;
    return $canonical;
}

sub _bad_ipv6_address {
    my $self = shift;
    my $host = lc(shift);

    my $canonical = _canonical_ipv6($host);
    return 1 unless defined $canonical; # malformed IPv6 address

    return 0 if $self->_host_list_match("whitelisted_hosts", $canonical);
    return 1 if $self->_host_list_match("blocked_hosts", $canonical);

    my @w = unpack("n8", inet_pton(AF_INET6, $canonical));

    # Only global unicast addresses (2000::/3) are allowed. This rejects,
    # among others, :: and ::1, IPv4-mapped (::ffff:0:0/96) and
    # IPv4-compatible addresses, NAT64 (64:ff9b::/96, 64:ff9b:1::/48),
    # discard-only (100::/64), unique local (fc00::/7), link-local
    # (fe80::/10), site-local (fec0::/10) and multicast (ff00::/8).
    return 1 unless ($w[0] & 0xE000) == 0x2000;

    return 1 if
        ($w[0] == 0x2001 && $w[1] < 0x0200)           || # 2001::/23 IETF protocol assignments (Teredo, benchmarking, ORCHID, ...)
        ($w[0] == 0x2001 && $w[1] == 0x0DB8)          || # 2001:db8::/32 documentation
         $w[0] == 0x2002                              || # 2002::/16 6to4 (embeds an IPv4 address)
        ($w[0] == 0x3FFF && ($w[1] & 0xF000) == 0x0000); # 3fff::/20 documentation

    # as final IP address check, pass in the uncompressed form to the
    # blacklisted host check to see if matches as bad there.
    my $full = join(":", map { sprintf("%04x", $_) } @w);
    return 1 if $self->_host_list_match("blocked_hosts", $full);

    # looks like an okay IP address
    return 0;
}

1;
__END__

=for stopwords dns coderef unicast multicast loopback IPv4-mapped IPv6-only

=head1 NAME

Net::DNS::Paranoid - paranoid dns resolver

=head1 SYNOPSIS

    my $dns = Net::DNS::Paranoid->new();
    $dns->blocked_hosts([
        'mixi.jp',
        qr{\.dev\.example\.com$},
    ]);
    $dns->whitelisted_hosts([
        'twitter.com',
    ]);
    my ($addrs, $errmsg) = $dns->resolve('mixi.jp');
    if ($addrs) {
        print @$addrs, $/;
    } else {
        die $errmsg;
    }

=head1 DESCRIPTION

This is a wrapper module for Net::DNS.

This module detects IP address / host names for internal servers.

=head1 METHODS

=over 4

=item C<< my $dns = Net::DNS::Paranoid->new(%args) >>

Create new instance with following parameters:

=over 4

=item timeout

DNS lookup timeout in secs.

Default: 15 sec.

=item blocked_hosts: ArrayRef[Str|RegExp|Code]

List of blocked hosts in string, regexp or coderef.

=item whitelisted_hosts: ArrayRef[Str|RegExp|Code]

List of white listed hosts in string, regexp or coderef.

=item resolver: Net::DNS::Resolver

DNS resolver object, have same interface as Net::DNS::Resolver.

=back

=item C<< my ($addrs, $err) = $dns->resolve($name[, $start_time[, $timeout]]) >>

Resolve a host name using DNS. If it's bad host, then returns $addrs as undef, and $err is the reason in string.

On success, C<$addrs> is an ArrayRef of IP addresses. A records are looked up
first; if there are none, AAAA records are looked up and IPv6 addresses (in
the canonical RFC 5952 form) are returned instead. So for a dual-stack host
you get IPv4 addresses only, and code that passes C<< $addrs->[0] >> to
C<Socket::inet_aton> keeps working. Code that wants to connect to IPv6-only
hosts must handle IPv6 addresses (e.g. with C<Socket::inet_pton>).

Only global unicast IPv6 addresses (C<2000::/3>) are accepted, minus
C<2001::/23>, C<2001:db8::/32>, C<2002::/16> (6to4) and C<3fff::/20>. This
rejects loopback, IPv4-mapped and NAT64 addresses, unique local, link-local
and multicast addresses, among others. If any A or AAAA record in the answer
points to a rejected address, the whole lookup fails. Both A and AAAA records
are always checked, even when only IPv4 addresses are returned.

Always connect to one of the returned addresses. Resolving the host name
again (e.g. by passing it to your HTTP client) allows DNS rebinding attacks.

$start_time is a time to start your operation. Timeout value was counted from it.
Default value is time().

$timeout is a timeout value. Default value is C<$dns->timeout>.

=back

=head1 USE WITH Furl

You can use L<Net::DNS::Paranoid> with Furl!

    use Furl::HTTP;
    use Net::DNS::Paranoid;

    my $resolver = Net::DNS::Paranoid->new();
    my $furl = Furl->new(
        inet_aton => sub {
            my ($host, $errmsg) = $resolver->resolve($_[0], time(), $_[1]);
            die $errmsg unless $host;
            Socket::inet_aton($host->[0]);
        }
    );

=head1 USE WITH LWP

I shipped L<LWPx::ParanoidHandler> to wrap this module.
Please use it.

=head1 THANKS TO

Most of code was taken from L<LWPx::ParanoidAgent>.

=head1 AUTHOR

Tokuhiro Matsuno < tokuhirom @A gmail DOT. com>

=head1 LICENSE

Copyright (C) Tokuhiro Matsuno

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

=cut
