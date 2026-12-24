package InternetData::DomainResult;

use strict;
use warnings;

use Carp ();

our $VERSION = '2.4.3';

our @FLAGS = qw(is_registered is_disposable has_a has_aaaa has_mx has_ns has_cname);
# Copied as served, and paid: absent from an answer whose plan leaves them out.
our @MEMBERS = qw(
    dns hosting reverse_ip cohosted_domains reverse_ns reverse_mx company ip_ranges disposable web redirects backlinks
);
our @MARKERS = qw(cap_reached);

my %KNOWN = map { $_ => 1 } 'domain', @FLAGS, @MEMBERS, @MARKERS;

# Copied on key PRESENCE, never on truthiness, as InternetData::Result is.
sub from_wire {
    my ($class, $body) = @_;
    my %answer = (domain => $body->{domain});
    for my $flag (@FLAGS, @MARKERS) {
        next unless exists $body->{$flag};
        $answer{$flag} = defined $body->{$flag} ? ($body->{$flag} ? 1 : 0) : undef;
    }
    for my $member (@MEMBERS) {
        $answer{$member} = $body->{$member} if exists $body->{$member};
    }
    return bless { %answer, _raw => $body }, $class;
}

sub has {
    my ($self, $field) = @_;
    Carp::croak("InternetData::DomainResult::has: unknown field '$field'") unless $KNOWN{$field};
    return exists $self->{$field} ? 1 : 0;
}

sub fields {
    my ($self) = @_;
    return grep { exists $self->{$_} } @FLAGS, @MEMBERS, @MARKERS;
}

sub raw {
    return $_[0]->{_raw};
}

for my $field ('domain', @FLAGS, @MEMBERS, @MARKERS) {
    no strict 'refs';
    *{__PACKAGE__ . "::$field"} = sub { $_[0]->{$field} };
}

1;

__END__

=head1 NAME

InternetData::DomainResult - what a domain lookup answers

=head1 SYNOPSIS

    my $domain = $client->lookup_domain('example.com');

    $domain->is_registered;       # 1
    $domain->has_mx;              # 1, 0
    $domain->is_disposable;       # 0, or undef when your plan omits it
    $domain->has('dns');          # 1 if your plan carries the records at all

=head1 DESCRIPTION

Absent is not false here either: a member your plan does not include has no key
at all, so read it with C<has> or C<//>, as L<InternetData::Result/ABSENT IS NOT
FALSE> explains.

=head1 METHODS

=head2 domain, is_registered, has_a, has_aaaa, has_mx, has_ns, has_cname

On every answer: the domain, whether it is registered, and whether it has each type of DNS record, C<1> or C<0>.

=head2 is_disposable, disposable

On a paid plan that includes them: whether the domain is in Disposable Domain, a throwaway email provider's,
and the detail behind it, C<{}> when it is not. C<undef> when your plan omits
them.

=head2 dns, ip_ranges

On a paid plan that includes them: the records themselves (C<a>, C<aaaa>, C<mx>,
C<ns> and C<cname>, each an array reference), and the IP ranges its
organization holds. C<undef> when your plan omits them.

C<ip_ranges> is a hash reference of C<domain> (the organization's domain, its
main one where it has several), C<redirects_to>, C<total> (how many ranges it
holds, across every domain in C<domains>), C<ipv4> and C<ranges> (the first
1000, IPv4 before IPv6, the largest first, each a hash reference of C<range>,
C<name> and C<country>). It may also carry C<domains>, each of the
organization's domains its ranges are listed under, a hash reference per
domain of C<domain>, C<total> and C<ipv4>, and a range may carry the
C<domain> it is listed under. Where the answer leaves either out, its key is
missing.

=head2 hosting, reverse_ip

On a paid plan that includes them: each address in C<dns.a> and then C<dns.aaaa>
with the network announcing it (C<< $domain->hosting->[0]{asn}{name} >>), and the other registered domains
on its first IPv4 address (C<ip>, C<total> and up to 10 C<domains>, the most
popular first). C<undef> when your plan omits them.

=head2 reverse_ns, reverse_mx

On a paid plan that includes them: the other registered domains using this one as their nameserver
(C<reverse_ns>) or as their mail server (C<reverse_mx>): C<total> and up to 10
C<domains>, the most popular first. C<undef> when your plan omits them.

=head2 company

On a paid plan that includes it: the company that holds the domain, a hash reference of C<name>, C<domain>,
C<type> and C<country>, each an empty string where none is known. C<undef> when
your plan omits it.

=head2 cohosted_domains

Deprecated: use L</"hosting, reverse_ip">, which answers the same object. Kept, served
beside it, until the next major release.

=head2 web, redirects, backlinks

On a paid plan that includes them: what our crawl last read of its home page (C<url>, C<title>,
C<description>, C<last_seen> and the external hosts it C<links> to), and the
registered domains whose home page redirects or links to it (C<total> and up to
10 C<domains>, the most popular first). C<undef> when your plan omits them.

=head2 cap_reached

As on L<InternetData::Result>: C<0> on every answer, and the client never returns
a C<1>, it dies with a C<quota_exceeded> L<InternetData::Error> whose C<result> is
this answer.

=head2 has($field), fields, raw

As on L<InternetData::Result>.

=cut
