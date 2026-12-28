package InternetData::Result;

use strict;
use warnings;

use Carp ();

our $VERSION = '2.6.0';

our @FLAGS = qw(
    is_vpn is_tor is_relay is_resproxy is_dcproxy is_mobproxy is_ispproxy is_pubproxy is_hosting is_cdn
    is_bot is_anycast is_carrier is_satellite is_ssh is_smtp is_web is_dns_resolver is_bittorrent is_place
);
# Each flag's detail: an object, or for Web IP a list of the web servers found.
our @DETAILS = qw(
    vpn tor relay resproxy dcproxy mobproxy ispproxy pubproxy hosting cdn bot carrier satellite ssh smtp
    web dns_resolver bittorrent place
);
# Where the address is and who holds it, copied as served: objects, and the
# reverse-DNS hostname's string.
our @OBJECTS = qw(location asn company hostname abuse whois rwhois reverse_ip hosted_domains);
# The members of each shared object. Those the spec does not require are paid,
# and absent from an answer whose plan leaves them out.
our %MEMBERS = (
    location => [qw(
        continent continent_name country country_name timezone currency_code currency_name
        currency_symbol flag_emoji flag_unicode region region_code city postal_code latitude
        longitude accuracy_radius geoname_id dma_code last_changed
    )],
    asn => [qw(asn name domain type prefix country rpki_status)],
    company => [qw(name domain type country)],
    abuse => [qw(email name phone address country network validated unvalidated_since)],
    whois => [qw(id name org country status source domain abuse_email asn)],
    rwhois => [qw(id name country source domain abuse_email)],
);
# False on every answer the API serves, and never on a bogon's. A key past its
# organization's quota, or a paid key's overage cap, is refused with a 429 rather
# than answered; the member stays for the clients that read it. A true one raises
# quota_exceeded from the client.
our @MARKERS = qw(cap_reached);
# What the user agent sent with the lookup names, and whether the address bears
# it out: on an answer on a paid plan that includes it to a lookup that sent one,
# and on no other, so never on a bogon's.
our @VERDICTS = qw(user_agent);

my %KNOWN = map { $_ => 1 } 'ip', 'is_bogon', @FLAGS, @DETAILS, @OBJECTS, @VERDICTS, @MARKERS;

# The one place a wire body becomes a result. Every field is copied on key
# PRESENCE and never on truthiness: a plan that includes `is_hosting` and
# answers false must keep it, and a plan that does not include it must not gain
# it. In Perl those two are one careless `if` apart, since undef, 0, '' and a
# missing key are all false.
sub from_wire {
    my ($class, $body) = @_;
    my %answer = (ip => $body->{ip});
    for my $flag ('is_bogon', @FLAGS, @MARKERS) {
        $answer{$flag} = $body->{$flag} ? 1 : 0 if exists $body->{$flag};
    }
    for my $detail (@DETAILS, @OBJECTS, @VERDICTS) {
        $answer{$detail} = $body->{$detail} if exists $body->{$detail};
    }
    return $class->_new(\%answer, $body);
}

# Whether your plan carries this field at all, which is a different question
# from what the field says. `has` is the only honest answer to "is this address
# hosting?" when the field may not have been served: absent is not false.
sub has {
    my ($self, $field) = @_;
    Carp::croak("InternetData::Result::has: unknown field '$field'") unless $KNOWN{$field};
    return exists $self->{$field} ? 1 : 0;
}

# The fields this answer actually carried, in wire order. Useful for seeing what
# a key is entitled to without reading the plan table.
sub fields {
    my ($self) = @_;
    return grep { exists $self->{$_} } 'is_bogon', @FLAGS, @DETAILS, @OBJECTS, @VERDICTS, @MARKERS;
}

# The response exactly as it came off the wire, with its original names and its
# JSON booleans intact. Empty for a bogon, which was never served.
sub raw {
    return $_[0]->{_raw};
}

sub _new {
    my ($class, $answer, $raw) = @_;
    $answer->{_raw} = $raw;
    return bless $answer, $class;
}

# One reader per field rather than AUTOLOAD, so a typo is a compile-adjacent
# "Can't locate object method" rather than a silent undef.
for my $field ('ip', 'is_bogon', @FLAGS, @DETAILS, @OBJECTS, @VERDICTS, @MARKERS) {
    no strict 'refs';
    *{__PACKAGE__ . "::$field"} = sub { $_[0]->{$field} };
}

1;

__END__

=head1 NAME

InternetData::Result - what an address lookup answers

=head1 SYNOPSIS

    my $result = $client->lookup('146.70.116.130');

    $result->ip;                    # '146.70.116.130'
    $result->is_anycast;            # 0
    $result->location->{country};   # the ISO 3166 country code
    $result->asn->{name};           # who runs the announcing network
    ($result->company // {})->{name};   # who holds the address, on a paid plan that includes it

    $result->is_hosting;            # 1, 0, or undef when your plan omits it
    $result->is_hosting // 0;       # read an absent field as false
    $result->has('is_hosting');     # 1 if your plan carries it at all

=head1 ABSENT IS NOT FALSE

An B<absent> field is one your plan does not include. It never means "we checked
and found nothing", so C<undef> and C<0> are genuinely different answers.

This is the one place Perl makes it easy to get wrong, because C<undef>, C<0>,
C<''> and a missing hash key are all false:

    if ($result->is_hosting) { ... }        # WRONG: absent and false look alike

    if (($result->is_hosting // 0)) { ... } # right: absent reads as false
    if ($result->has('is_hosting')) { ... } # right: asks whether it was served

C<//> (defined-or) is the reader for "treat absent as false", and C<has> is the
reader for "was this served at all". A result is also a plain hash reference, so
C<exists $result-E<gt>{is_hosting}> is C<has> spelled out and
C<defined $result-E<gt>{is_hosting}> is the same test one level down.

A paid member inside a shared object is absent the same way, so ask with
C<exists>: C<exists $result-E<gt>location-E<gt>{city}>.

A detail object that is present but B<empty> (C<{}>, and C<[]> for C<web>) means
the flag above it is false. A populated one always carries every one of its keys.

=head1 METHODS

=head2 ip, is_bogon

Always present. C<is_bogon> is set for reserved space, which the client answers
itself without a request.

=head2 is_tor, is_relay, is_anycast

On every answer: C<1> or C<0>.

=head2 is_vpn, is_resproxy, is_dcproxy, is_mobproxy, is_pubproxy, is_hosting, is_cdn

The paid flags: C<1>, C<0>, or C<undef> when your plan omits the field.

=head2 is_ispproxy

On a paid plan that includes it: C<1>, C<0>, or C<undef> on an answer of the basics, which does
not carry it. An ISP proxy is a proxy server in a datacenter, on address space an
internet service provider registers or announces, so you can treat it apart from
a datacenter proxy (C<is_dcproxy>).

=head2 is_bot, is_carrier, is_satellite, is_ssh, is_smtp, is_web, is_dns_resolver, is_bittorrent, is_place

On a paid plan that includes them: C<1>, C<0>, or C<undef> on an answer of the basics, which does
not carry them.

=head2 vpn, tor, relay, resproxy, dcproxy, mobproxy, ispproxy, pubproxy, hosting, cdn, bot, carrier, satellite, ssh, smtp, web, dns_resolver, bittorrent, place

The detail behind each flag, as plain hash references (C<web> an array reference
of the web servers found), or C<undef> when your plan omits them. The basics
answer C<tor> and C<relay>; a paid plan answers them all. C<bot> names whose
bot uses the address (C<provider>, C<provider_name>), its bots as their user
agents name them (C<agents>), what they do (C<categories>) and whether the
operator vouches for the address (C<verified>, C<identity>, C<verified_by>).
C<resproxy> and C<mobproxy> say in C<match> how the address matched: C<address>,
this address itself, or C<block>, another address in its IPv6 /64, and a value
the API adds later as served. C<dcproxy> never carries it.
C<ispproxy> names the proxy network where one is known (C<provider>,
C<provider_name>), the likely one below C<high> confidence, the first and last
day it was listed (C<first_seen>, C<last_seen>) and how sure we are
(C<confidence>: C<high>, C<medium> or C<low>, and a value the API adds later as
served); it carries no hit counts, and is empty when C<is_ispproxy> is false.
C<is_place> says the address's range serves a place, such as an airport, a hotel or
a campus, on a paid plan that includes it, and C<place> names it (C<category>,
C<name>, C<brand>, C<city>, C<region>, C<country>, C<iata> and C<confidence>,
and its C<latitude> and C<longitude> on a paid plan that includes them).
C<coord_precision> says what that point is: C<place>, the place itself;
C<address>, its street address; C<postal_code> or C<city>, the center of either;
empty for a place that moves. The coordinates of a place with no point, such as
one that moves, are C<undef>, never C<0>. C<place> is empty when C<is_place> is
false.

=head2 location, asn, hostname

On every answer. C<location> and C<asn> are plain hash references whose paid
members are absent on the basics: C<location> carries the country there and the
city, coordinates and the rest on a paid plan, and C<asn> its C<type> likewise.
C<hostname> is the reverse-DNS name, an empty string where there is none.

=head2 company, abuse

The company that uses the address and where to report abuse from it, on a paid
plan that includes them, as plain hash references, or C<undef> on an answer of the basics, which
does not carry them: C<has('company')> says which.
A served one always carries C<name> and C<domain>, or C<email>, and the rest of
each is a paid member as inside C<location>. A bogon's carries every member
empty.

    my $email = ($result->abuse // {})->{email} // '';

=head2 whois, rwhois, reverse_ip

On a paid plan that includes them: the WHOIS and RWHOIS records for the range, and how many domains point at
the address with the 10 most popular (C<< {total => 4, domains => [...]} >>), or
C<undef> when your plan omits them.

=head2 hosted_domains

Deprecated: use L</"whois, rwhois, reverse_ip">, which answers the same object. Kept, served
beside it, until the next major release.

=head2 user_agent

What the user agent sent with the lookup names, and whether the address bears it
out, as a plain hash reference, or C<undef> on an answer that does not carry it:
one to a lookup that sent no C<user_agent>, one on a plan that does not include it
(a free key's among them), and a bogon's, which is answered locally. It carries C<agent> (the agent the user agent
names, such as C<Googlebot> or C<Chrome>, C<Unknown> where it names none),
C<kind> (C<browser>, C<inapp>, C<automation>, C<bot>, C<ai-bot>, C<http-client>
or C<unknown>) and C<verdict>: C<verified> when the agent's operator vouches for
the address as it, C<spoofed> when the operator of a bot that publishes its
addresses does not vouch for this one, C<unverifiable> for a bot nothing can
confirm, and C<not_bot> for a browser, an app or a script.

    my $r = $client->lookup($ip, user_agent => $request->headers->user_agent);
    my $verdict = ($r->user_agent // {})->{verdict} // '';
    deny() if $verdict eq 'spoofed';

=head2 cap_reached

On every answer, C<0>: a key past its organization's quota, or a paid key's
overage cap, is refused with a C<429> rather than answered, and the member stays
for the clients that read it. C<undef> on an answer that does not carry it, a
bogon's included. The client never returns a C<1>: the call dies with a
C<quota_exceeded> L<InternetData::Error> whose C<result> is this answer.

=head2 has($field)

Whether your plan carries C<$field>. Croaks on a name that is not a field.

=head2 fields

The field names this answer carried, in wire order.

=head2 raw

The decoded response body, untouched. Treat it, and the result itself, as read
only: the cache hands the same object to every later caller of an address.

=cut
