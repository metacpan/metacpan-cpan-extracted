package InternetData::AsnResult;

use strict;
use warnings;

use Carp ();

our $VERSION = '2.4.3';

# Copied as served. Those the spec does not require are paid, and absent from an
# answer whose plan leaves them out.
our @MEMBERS = qw(
    name country registry allocated domain type num_ips num_prefixes4 num_prefixes6 rpki_valid
    rpki_invalid rpki_not_found whois prefixes rank num_upstreams upstreams num_peers peers
    num_downstreams downstreams reverse_asn hosted_domains
);
our @MARKERS = qw(tier1 cap_reached);

my %KNOWN = map { $_ => 1 } 'asn', @MEMBERS, @MARKERS;

# Copied on key PRESENCE, never on truthiness, as InternetData::Result is.
sub from_wire {
    my ($class, $body) = @_;
    my %answer = (asn => $body->{asn});
    for my $marker (@MARKERS) {
        next unless exists $body->{$marker};
        $answer{$marker} = defined $body->{$marker} ? ($body->{$marker} ? 1 : 0) : undef;
    }
    for my $member (@MEMBERS) {
        $answer{$member} = $body->{$member} if exists $body->{$member};
    }
    return bless { %answer, _raw => $body }, $class;
}

sub has {
    my ($self, $field) = @_;
    Carp::croak("InternetData::AsnResult::has: unknown field '$field'") unless $KNOWN{$field};
    return exists $self->{$field} ? 1 : 0;
}

sub fields {
    my ($self) = @_;
    return grep { exists $self->{$_} } @MEMBERS, @MARKERS;
}

sub raw {
    return $_[0]->{_raw};
}

for my $field ('asn', @MEMBERS, @MARKERS) {
    no strict 'refs';
    *{__PACKAGE__ . "::$field"} = sub { $_[0]->{$field} };
}

1;

__END__

=head1 NAME

InternetData::AsnResult - what an AS lookup answers

=head1 SYNOPSIS

    my $as = $client->lookup_asn(9009);

    $as->asn;                # 9009
    $as->name;               # 'M247 Europe SRL'
    $as->type;               # 'hosting', or undef when your plan omits it
    $as->has('prefixes');    # 1 if your plan carries it at all

=head1 DESCRIPTION

Absent is not false here either: a member your plan does not include has no key
at all, so read it with C<has> or C<//>, as L<InternetData::Result/ABSENT IS NOT
FALSE> explains.

=head1 METHODS

=head2 asn, name, country, registry, allocated, domain

On every answer: the AS number, its operator, the country and registry that allocated it, when, and the operator's domain.

=head2 type, num_ips, num_prefixes4, num_prefixes6, rpki_valid, rpki_invalid, rpki_not_found

On a paid plan that includes them: the kind of network it runs, the IPv4 addresses and the prefixes it
announces, and how many of its announcements RPKI calls valid, invalid or
unrecorded. C<undef> when your plan omits them.

=head2 whois, prefixes

On a paid plan that includes them: the AS's WHOIS record as a hash reference of
strings, and the prefixes it announces as an array reference, each a hash
reference with C<prefix>, C<peer_count>, C<rpki_status>, C<first_seen>,
C<country>, C<size> and C<other_origins>. C<undef> when your plan omits them.

=head2 rank, tier1

On a paid plan that includes them: its rank in ASN Extended by customer cone, 1
the largest and 0 for an AS seen in no AS path, and 1 when it is one of the
transit-free networks at the top of the hierarchy, 0 when it is not. C<undef>
when your plan omits them.

=head2 num_upstreams, upstreams, num_peers, peers, num_downstreams, downstreams

On a paid plan that includes them: how many AS numbers it gets transit from,
exchanges routes with and provides transit to, and each list of them as an array
reference of integers, ascending, up to 20000. C<undef> when your plan omits
them.

=head2 reverse_asn

On a paid plan that includes it: a hash reference with C<total>, how many
registered domains it hosts, and C<domains>, an array reference of the 10 most
popular. C<undef> when your plan omits it.

=head2 hosted_domains

Deprecated: use L</reverse_asn>, which answers the same object. Kept, served
beside it, until the next major release.

=head2 cap_reached

As on L<InternetData::Result>: C<0> on every answer, and the client never returns
a C<1>, it dies with a C<quota_exceeded> L<InternetData::Error> whose C<result> is
this answer.

=head2 has($field), fields, raw

As on L<InternetData::Result>.

=cut
