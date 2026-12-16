package SimpleDNSPlus::RecordTypes;

use 5.014;
use strict;
use warnings;

our $VERSION = '4.01';

my $FIRST_VERSION = '5.0';

# The version of Simple DNS Plus that first kept a record of each type, found by sending
# one to a server of every version and reading the zone back. docs/api-by-version.md has
# the table and what was sent. A type that is not here was dropped by every version tried.
my %FIRST_VERSION_WITH = (
  (
    map { $_ => $FIRST_VERSION }
      qw(
      A A6 AAAA AFSDB ATMA CNAME DNAME HINFO LOC MB MG MINFO MR MX NAPTR NS NSAP PTR RP RT SOA
      SPF SRV TXT X25
      )
  ),
  (map { $_ => '5.2' } qw(DHCID DLV DS NSEC NSEC3 NSEC3PARAM)),
  TLSA => '5.3',
  CAA  => '6.0',

  (map { $_ => '9.1' } qw(HTTPS SVCB)),

  # 6.0 and 8.0 drop these and 9.1 keeps them.
  (map { $_ => '9.1' } qw(CERT DNSKEY RRSIG)),
);

# The generic form of RFC 3597, as in "TYPE65534 \# 4 0A000001", is how a record of a type
# that the server does not know is written, and every version keeps it.
my $GENERIC_TYPE = qr/\ATYPE\d+\z/i;

sub first_version {
  my ($class, $type) = @_;
  return $FIRST_VERSION if $type =~ $GENERIC_TYPE;
  return $FIRST_VERSION_WITH{ uc $type };
}

sub names {
  my @names = sort keys %FIRST_VERSION_WITH;
  return @names;
}

1;

__END__

=encoding UTF-8

=head1 NAME

SimpleDNSPlus::RecordTypes - Which version of Simple DNS Plus keeps which type of record

=head1 SYNOPSIS

  use SimpleDNSPlus::RecordTypes;

  my $first = SimpleDNSPlus::RecordTypes->first_version('TLSA');    # '5.3'
  my @types = SimpleDNSPlus::RecordTypes->names;

=head1 DESCRIPTION

A server of Simple DNS Plus that is sent a record of a type it does not have answers that
all went well and drops the record. This is the table L<SimpleDNSPlus> goes by to refuse
such a record before it is sent: the version that first kept a record of each type, when
one was sent to a test server of every version from 5.0 to 9.1 and the zone was read back.

  5.0   A A6 AAAA AFSDB ATMA CNAME DNAME HINFO LOC MB MG MINFO MR MX NAPTR NS NSAP PTR RP
        RT SOA SPF SRV TXT X25
  5.2   DHCID DLV DS NSEC NSEC3 NSEC3PARAM
  5.3   TLSA
  6.0   CAA
  9.1   CERT DNSKEY HTTPS RRSIG SVCB

5.1 is not in the table: it keeps the types of 5.0 and drops the others of the table,
although it has the requests that came with 5.2.

No version kept the records that were sent of the other types that were tried: ALIAS, APL,
CDNSKEY, CDS, CSYNC, EUI48, EUI64, GPOS, IPSECKEY, ISDN, KEY, KX, OPENPGPKEY, PX, SIG,
SMIMEA, SSHFP, URI and WKS. A record of any type is kept by every version in the generic
form of RFC 3597: C<TYPE65534 \# 4 0A000001>.

=head1 METHODS

These are class methods.

=head2 first_version

  my $version = SimpleDNSPlus::RecordTypes->first_version($type);

The first version that keeps records of a type, as in C<'5.2'>, or C<undef> for a type no
version up to 9.1 was seen to keep. The type is in any case. A type in the generic form,
C<TYPE> and a number, is one every version keeps.

=head2 names

The types of the table, in alphabetical order.

=head1 SEE ALSO

F<docs/api-by-version.md> in the repository, for how the table was found.

L<SimpleDNSPlus>, where the author, copyright and license of this distribution are stated.

=cut
