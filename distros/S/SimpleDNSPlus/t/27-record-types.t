use 5.014;
use warnings;

use Test::More;

use SimpleDNSPlus::RecordTypes;

# The table of which version of Simple DNS Plus first kept records of each type.

my $TYPES = 'SimpleDNSPlus::RecordTypes';

my %FIRST = (
  '5.0' => [
    qw(A A6 AAAA AFSDB ATMA CNAME DNAME HINFO LOC MB MG MINFO MR MX NAPTR NS NSAP PTR RP RT SOA
      SPF SRV TXT X25)
  ],

  # 5.1 has the commands of 5.2, and drops these.
  '5.2' => [qw(DHCID DLV DS NSEC NSEC3 NSEC3PARAM)],
  '5.3' => [qw(TLSA)],
  '6.0' => [qw(CAA)],
  '9.1' => [qw(CERT DNSKEY HTTPS RRSIG SVCB)],
);

for my $version (sort keys %FIRST) {
  is($TYPES->first_version($_), $version, "$_ records are kept from $version on")
    for @{ $FIRST{$version} };
}
is_deeply([$TYPES->names], [sort map { @{$_} } values %FIRST], 'the types of the table, sorted');

is($TYPES->first_version('tlsa'), '5.3', 'a type is known in any case');
is($TYPES->first_version($_),     undef, "no version was seen to keep $_ records")
  for qw(ALIAS SSHFP URI WKS BOGUS TYPE TYPEX TYPE12X XTYPE12);
is($TYPES->first_version($_), '5.0', "$_, a type in its generic form, is kept by every version")
  for qw(TYPE65534 type1 TYPE0);

done_testing;
