package Mail::TLSRPT::Record;
# ABSTRACT: TLSRPT DNS record object
our $VERSION = '2.20261210'; # VERSION
use 5.20.0;
use Moo;
use Mail::TLSRPT::Pragmas;
    # Checked here as well as in parse_txt, as reports are sent to them: the
    # domain and addresses go into email headers, the URLs into a POST
    has domain => (is => 'ro', isa => Str->where(sub{_is_domain($_)}), required => 1);
    has mailto_addresses => (is => 'ro', isa => ArrayRef[Str->where(sub{_is_address($_)})], required => 0, lazy => 1, builder => sub{return []});
    has https_urls => (is => 'ro', isa => ArrayRef[Str->where(sub{_is_https_url($_)})], required => 0, lazy => 1, builder => sub{return []});
    has ignored => (is => 'ro', isa => ArrayRef[Str], required => 0, lazy => 1, builder => sub{return []});

use constant MAX_RECORD_LENGTH => 4096;
use constant MAX_MAILTO_ADDRESSES => 3;
use constant MAX_HTTPS_URLS => 2;
use constant MAX_URL_LENGTH => 2048;

my $LABEL = qr{[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?};
# Two or more LDH labels, each 1 to 63 characters with no leading or
# trailing hyphen, the last beginning with a letter as every TLD does: an
# A-label domain name with no trailing dot, and no form of IPv4 address
# (127.0.0.1, 127.1, 0x7f.0x1)
our $DOMAIN = qr{$LABEL(?:\.$LABEL)*\.(?=[A-Za-z])$LABEL};
# RFC 5322 section 3.2.3 atext and dot-atom-text
my $ATEXT = qr{[A-Za-z0-9!#\$%&'*+/=?^_`{|}~-]};
our $DOT_ATOM_TEXT = qr{$ATEXT+(?:\.$ATEXT+)*};

sub _is_domain($domain) {
    return length $domain <= 253 && $domain =~ /\A$DOMAIN\z/;
}

# RFC 5321 section 4.5.3.1 limits a local part to 64 octets and a path to
# 256, so an address to 254
sub _is_address($address) {
    my ( $local, $domain ) = $address =~ /\A($DOT_ATOM_TEXT)\@([^@]+)\z/ or return 0;
    return length $local <= 64 && length $address <= 254 && _is_domain($domain);
}

sub _is_https_url($url) {
    # /aa, or a Kelvin sign would match k
    my ($host) = $url =~ m{\Ahttps://([^/?#:]+)(?::[0-9]{1,5})?(?:[/?#][\x21-\x7e]*)?\z}iaa or return 0;
    return length $url <= MAX_URL_LENGTH && _is_domain($host);
}

# Without the lookbehind, a run of spaces would be tried from each of its
# characters, and a run can be as long as the record
sub _trimmed(@strings) {
    return map { s/\A[ \t]+//r =~ s/(?<![ \t])[ \t]+\z//r } @strings;
}


sub parse_txt($class,$domain,$records) {
    croak 'domain: "' . _printable($domain) . '" is not an A-label domain name' unless _is_domain($domain);
    $domain = lc $domain;
    my @tlsrpt = grep { /\Av=TLSRPTv1[ \t]*;/ } map { join( '', $_->@* ) } $records->@*;
    return ( undef, { type => 'no-record', description => "_smtp._tls.$domain has no TXT record beginning v=TLSRPTv1;" } )
      unless @tlsrpt;
    return ( undef, { type => 'multiple-records', description => "_smtp._tls.$domain has " . scalar @tlsrpt . ' TXT records beginning v=TLSRPTv1;: ' . join( ', ', map { "'" . _printable($_) . "'" } @tlsrpt ) } )
      if @tlsrpt > 1;

    return ( undef, { type => 'too-long', description => "_smtp._tls.$domain has a TXT record of " . length( $tlsrpt[0] ) . ' characters, over ' . MAX_RECORD_LENGTH } )
      if length $tlsrpt[0] > MAX_RECORD_LENGTH;

    # field-delim from the record's ABNF in RFC 8460 section 3 is ; with
    # optional spaces around it
    my ($rua) = map { substr( $_, 4 ) } grep { /\Arua=/ } _trimmed( split( /;/, $tlsrpt[0] =~ s{\Av=TLSRPTv1[ \t]*;}{}r ) );
    return ( undef, { type => 'no-rua', description => "_smtp._tls.$domain has no rua in '" . _printable($tlsrpt[0]) . "'" } )
      unless defined $rua;

    my ( @mailto_addresses, @https_urls, @ignored );
    # A comma in a URI must be written %2C, so a comma always separates them
    foreach my $uri ( grep { length } _trimmed( split( /,/, $rua ) ) ) {
        if ( $uri =~ /\Amailto:([^?]*)/iaa ) {
            # RFC 6068 section 2: addresses are percent-encoded and separated
            # by commas. Any header fields after the ? are left out.
            my $to = $1;
            my @addresses = split( /,/, $to =~ s/%([0-9A-Fa-f]{2})/chr hex $1/ger, -1 );
            if ( @addresses && ! grep { ! _is_address($_) } @addresses ) {
                foreach my $address ( @addresses ) {
                    if ( @mailto_addresses < MAX_MAILTO_ADDRESSES ) {
                        push @mailto_addresses, $address;
                    }
                    else {
                        push @ignored, "'" . _printable($address) . "' is after the first " . MAX_MAILTO_ADDRESSES . ' mailto: addresses';
                    }
                }
            }
            else {
                push @ignored, "'" . _printable($uri) . "' is not a mailto: URI with email addresses";
            }
        }
        elsif ( $uri =~ /\Ahttps:/iaa ) {
            if ( ! _is_https_url($uri) ) {
                push @ignored, "'" . _printable($uri) . "' is not an https: URL with a domain name";
            }
            elsif ( @https_urls >= MAX_HTTPS_URLS ) {
                push @ignored, "'" . _printable($uri) . "' is after the first " . MAX_HTTPS_URLS . ' https: URLs';
            }
            else {
                push @https_urls, $uri;
            }
        }
        else {
            push @ignored, "'" . _printable($uri) . "' is not a mailto: or https: URI";
        }
    }
    return ( undef, { type => 'no-destinations', description => join( '; ', "_smtp._tls.$domain has no rua a report can be sent to", @ignored ) } )
      unless @mailto_addresses || @https_urls;

    my $self = $class->new(
        domain => $domain,
        mailto_addresses => \@mailto_addresses,
        https_urls => \@https_urls,
        ignored => \@ignored,
    );
    return ( $self, undef );
}

sub _printable($text) {
    return $text =~ s/([^\x20-\x7e])/sprintf( '\x%02X', ord $1 )/ger;
}


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Mail::TLSRPT::Record - TLSRPT DNS record object

=head1 VERSION

version 2.20261210

=head1 SYNOPSIS

    my ($record, $error) = Mail::TLSRPT::Record->parse_txt(
        'example.net',
        [ map { [ $_->txtdata ] } @rrs ],
    );
    die $error->{description} if $error;
    my @urls = $record->https_urls->@*;

=head1 DESCRIPTION

Class to read the TLSRPT DNS record of a domain, to send it reports

=head1 ATTRIBUTES

=head2 I<domain>

The domain the report is about, in lowercase

=head2 I<mailto_addresses>

The email addresses to send the report to, from the rua's mailto: URIs, in
the record's order, decoded

=head2 I<https_urls>

The URLs to POST the report to, from the rua, in the record's order, as
published

=head2 I<ignored>

One sentence for each rua entry that can't be used, saying why, to log

=head1 CONSTRUCTOR

=head2 I<parse_txt($domain,$records)>

Read the TXT records at _smtp._tls.$domain, which you have looked up to send
a report about $domain, into the destinations to send it to.

$domain is the domain the report is about: the recipient domain whose
_smtp._tls record was looked up, RFC 8460's Receiver-Domain. It's the domain
a report email names in its TLS-Report-Domain header, its Subject's Report
Domain and its file name's policy-domain. It isn't a policy's policy-domain,
which for a DANE policy is the MX host. It must be an A-label domain name, in
either case, with no trailing dot, or this dies. The record holds it in
lowercase.

$records has one entry for each TXT record, each a list of that record's
strings, such as C<[ map { [ $_-E<gt>txtdata ] } @rrs ]> from Net::DNS.
RFC 8460 section 3 joins a record's strings without spaces, while Net::DNS's
txtdata in scalar context joins them with a space, so pass the strings rather
than the joined record. Looking the records up is the caller's, as is what
NXDOMAIN or SERVFAIL mean; for an answer with no TXT records, pass [].

Returns a pair rather than an object: ($record, undef) when there's
somewhere to send a report, or (undef, $error) when there isn't. $error is a
hashref with a type and a description, an ASCII sentence naming the record or
entries at fault, with any byte that isn't printable written as \xNN. Most
domains publish no record, so having nowhere to send a report is a normal
answer rather than bad input, and the caller gets it with its reason rather
than an exception, unlike new_from_json. The types are:

=over

=item no-record

No TXT record begins "v=TLSRPTv1;".

=item multiple-records

More than one does, and RFC 8460 section 3 says a sender MUST then assume the
domain doesn't implement TLSRPT.

=item too-long

The record is longer than MAX_RECORD_LENGTH, 4096 characters. Real records
are a hundred or two.

=item no-rua

The record has no rua field.

=item no-destinations

None of the rua's entries is a mailto: URI with email addresses or an https:
URL. The description says why each was ignored.

=back

A record with some entries that can be used is returned with the others
listed in ignored. So are any mailto: addresses after the first
MAX_MAILTO_ADDRESSES, 3, and https: URLs after the first MAX_HTTPS_URLS, 2:
anyone can publish a record, and RFC 8460 doesn't ask the destinations
whether they want reports, so this bounds how many of anyone's choosing a
report goes to. Fields other than rua aren't checked, as RFC 8460 section 3
says unknown fields SHALL be ignored.

An address may begin with a hyphen, as RFC 5322 allows, so put it after a
"--" when passing it to sendmail. An https: URL's host is a domain name,
never an IP address, but may still resolve to an internal address, so POST
to it with a user agent that refuses those.

=head1 AUTHOR

Jemma Bradshaw <jemma@nothingbutstatic.dev>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Jemma Bradshaw.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
