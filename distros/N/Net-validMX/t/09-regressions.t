#!/usr/bin/perl -T

use lib 'lib';

use strict;
use warnings;

use Test::More;

use Net::DNS;
use Net::validMX;

# Offline resolver: answers from the zone passed to new.  A value is a list
# of records, an rcode, 'TIMEOUT' for a query without a reply, or a corrupt
# reply: { answer => [records], ancount => announced number of records,
# cut => bytes missing at the end }.
package FakeResolver;

sub new { my ($class, %zone) = @_; return bless { zone => \%zone }, $class; }

sub send {
  my ($self, $name, $type) = @_;
  $name =~ s/\.$//;
  my $data = $self->{zone}{"$name $type"};
  return undef if (defined $data and !ref $data and $data eq 'TIMEOUT');
  my $corrupt = ref $data eq 'HASH' ? $data : undef;
  $data = $corrupt->{answer} || [] if $corrupt;
  my $pkt = Net::DNS::Packet->new($name, $type);
  $pkt->header->qr(1);
  $pkt->header->rcode(ref $data ? 'NOERROR' : defined $data ? $data : 'NXDOMAIN');
  $pkt->push(answer => Net::DNS::RR->new($_)) foreach (ref $data ? @$data : ());
  if ($corrupt) {
    my $wire = $pkt->data;
    substr($wire, 6, 2) = pack('n', $corrupt->{ancount}) if defined $corrupt->{ancount};
    substr($wire, -$corrupt->{cut}) = '' if $corrupt->{cut};
    $pkt = Net::DNS::Packet->new(\$wire);
  }
  return $pkt;
}

package main;

# check_valid_mx on user@d.example with the given zone
sub check {
  my ($zone, %options) = @_;
  return Net::validMX::check_valid_mx(email => 'user@d.example', resolver => FakeResolver->new(%$zone), %options);
}

my ($rv, $reason);

# SERVFAIL is a resolution problem, not a missing record
foreach my $rcode (qw(SERVFAIL REFUSED)) {
  ($rv, $reason) = check({'d.example MX' => $rcode, 'd.example A' => $rcode});
  is($rv, 1, "$rcode on the MX lookup passes by default");
  like($reason, qr/Resolution Problem/, "$rcode on the MX lookup is a resolution problem");
}
($rv) = check({'d.example MX' => 'SERVFAIL'}, resolution_problem_return => 0);
is($rv, 0, 'SERVFAIL fails with resolution_problem_return => 0');
($rv) = check({
  'd.example MX'  => ['d.example. 60 IN MX 10 m1.example.', 'd.example. 60 IN MX 20 m2.example.'],
  'm1.example A'  => 'SERVFAIL',
  'm2.example A'  => ['m2.example. 60 IN A 93.184.215.14'],
}, resolution_problem_return => 0);
is($rv, 1, 'a good MX after one with a resolution problem passes');

# resolution_problem_return => 0 applies to the implicit MX too
($rv) = check({'d.example A' => 'TIMEOUT'}, resolution_problem_return => 0);
is($rv, 0, 'implicit MX: timeout fails with resolution_problem_return => 0');
($rv) = check({'d.example A' => ['d.example. 60 IN CNAME c.example.'], 'c.example A' => 'TIMEOUT'}, resolution_problem_return => 0);
is($rv, 0, 'implicit MX: timeout on the CNAME fails with resolution_problem_return => 0');

# hosts with only AAAA records
($rv) = check({'d.example AAAA' => ['d.example. 60 IN AAAA 2606:4700::1']});
is($rv, 1, 'implicit MX with only an AAAA record');
($rv) = check({'d.example A' => ['d.example. 60 IN CNAME c.example.'], 'c.example AAAA' => ['c.example. 60 IN AAAA 2606:4700::1']});
is($rv, 1, 'implicit MX through a CNAME with only an AAAA record');
($rv) = check({
  'd.example MX'   => ['d.example. 60 IN MX 10 m.example.'],
  'm.example A'    => ['m.example. 60 IN CNAME c.example.'],
  'c.example AAAA' => ['c.example. 60 IN AAAA 2606:4700::1'],
});
is($rv, 1, 'MX through a CNAME with only an AAAA record');

# the benchmark range is 198.18.0.0/15
is((Net::validMX::invalid_mx($_))[0], 1, "$_ is reserved") foreach (qw(198.18.0.1 198.19.255.1));
is((Net::validMX::invalid_mx('192.18.0.1'))[0], 0, '192.18.0.1 is a public address');

# reserved IPv6 ranges
is((Net::validMX::invalid_mx($_))[0], 2, "$_ is a unique local address")
  foreach (qw(fc00:0:0:0:0:0:0:1 fc00:1:0:0:0:0:0:1 fd12:3456:0:0:0:0:0:1 FD12::1));
is((Net::validMX::invalid_mx($_))[0], 1, "$_ is not a valid MX")
  foreach (qw(0:0:0:0:0:0:0:1 ::1 0:0:0:0:0:0:0:0 :: fe80::1 fe90:0:0:0:0:0:0:1 febf::1 ff02::1 2001:db8::1));
is((Net::validMX::invalid_mx($_))[0], 0, "$_ is a public address")
  foreach (qw(2606:4700:0:0:0:0:0:1 2001:4860:4860::8888 2606:4700::));

# a chained CNAME fails also with debug enabled
{
  my $output = '';
  open(my $fh, '>', \$output) or die $!;
  my $stdout = select($fh);
  ($rv, $reason) = eval { check({
    'd.example MX' => ['d.example. 60 IN MX 10 m.example.'],
    'm.example A'  => ['m.example. 60 IN CNAME c1.example.'],
    'c1.example A' => ['c1.example. 60 IN CNAME c2.example.', 'c2.example. 60 IN A 93.184.215.14'],
  }, debug => 1) };
  select($stdout);
  is($@, '', 'chained CNAME with debug does not die');
  is($rv, 0, 'chained CNAME with debug fails');
}

# an MX that is a dangling CNAME
{
  my %zone = (
    'd.example MX' => ['d.example. 60 IN MX 10 m1.example.', 'd.example. 60 IN MX 20 m2.example.'],
    'm1.example A' => ['m1.example. 60 IN CNAME gone.example.'],
  );
  ($rv) = check({%zone, 'm2.example A' => ['m2.example. 60 IN A 93.184.215.14']});
  is($rv, 1, 'a good MX after a dangling CNAME passes');
  ($rv, $reason) = check({%zone, 'm2.example A' => ['m2.example. 60 IN CNAME gone.example.']});
  is($rv, 0, 'only dangling CNAMEs fail');
  like($reason, qr/does not resolve/, 'dangling CNAME reason');
}

# an implicit MX that is a dangling CNAME
($rv, $reason) = check({'d.example A' => ['d.example. 60 IN CNAME gone.example.']});
is($rv, 0, 'implicit MX: a dangling CNAME fails');
like($reason, qr/does not resolve/, 'implicit MX: dangling CNAME reason');

# trailing newline
is(Net::validMX::check_email_validity("user\@d.example\n"), 0, 'an address with a trailing newline is not valid');
is(Net::validMX::check_email_validity('user@d.example'), 1, 'the same address without it is valid');

# sender is an alias of email
{
  my $res = FakeResolver->new('d.example A' => ['d.example. 60 IN A 93.184.215.14']);
  my @warnings;
  local $SIG{__WARN__} = sub { push @warnings, @_ };
  ($rv) = Net::validMX::check_valid_mx(sender => 'user@d.example', resolver => $res);
  is($rv, 1, 'check_valid_mx: sender is used');
  is(scalar(@warnings), 0, 'check_valid_mx: no warnings with sender');
}

# localhost in any case
($rv, $reason) = check({
  'd.example MX' => ['d.example. 60 IN MX 10 LOCALHOST.'],
  'LOCALHOST A'  => ['localhost. 60 IN A 93.184.215.14'],
});
is($rv, 0, 'LOCALHOST as MX fails');
like($reason, qr/Localhost/, 'LOCALHOST as MX reason');

# method calls
{
  my $obj = Net::validMX->new(resolver => FakeResolver->new('d.example A' => ['d.example. 60 IN A 93.184.215.14']));
  is_deeply([$obj->check_email_and_mx('user @d.example')], [1, 'Passed', 'user@d.example'], 'check_email_and_mx as a method');
  is_deeply([$obj->check_email_and_mx(email => 'user@d.example')], [1, 'Passed', 'user@d.example'], 'check_email_and_mx as a method, named');
  is(($obj->check_implicit_mx('d.example'))[0], 1, 'check_implicit_mx as a method');
  is($obj->check_email_validity('user@d.example'), 1, 'check_email_validity as a method');
  is(scalar($obj->get_domain_from_email('user@d.example')), 'd.example', 'get_domain_from_email as a method');
  is(($obj->invalid_mx('10.0.0.1'))[0], 2, 'invalid_mx as a method');
  is($obj->int_to_truefalse(0), 'False', 'int_to_truefalse as a method');
}

# TXT records without SPF
{
  package FakeSearch;
  sub search {
    my ($self, $name, $type) = @_;
    my $pkt = Net::DNS::Packet->new($name, $type);
    $pkt->push(answer => Net::DNS::RR->new("$name. 60 IN TXT \"hello\""));
    return $pkt;
  }

  package main;
  no warnings qw(once redefine);
  local *Net::DNS::Resolver::new = sub { return bless {}, 'FakeSearch' };
  my @warnings;
  local $SIG{__WARN__} = sub { push @warnings, @_ };
  is((Net::validMX::check_spf_for_domain('d.example'))[0], 'suspect', 'check_spf_for_domain: no SPF record');
  is(scalar(@warnings), 0, 'check_spf_for_domain: no warnings without SPF records');
}

# the settings of an object do not leak
{
  my %zone = ('d.example A' => ['d.example. 60 IN A 10.0.0.1']);
  my $obj = Net::validMX->new(resolver => FakeResolver->new(%zone), flag_intranets => 0, resolution_problem_return => 0, query_timeout => 9, allow_ip_address_as_mx => 0);
  is($Net::validMX::FLAG_INTRANETS, 1, 'new does not change $FLAG_INTRANETS');
  is($Net::validMX::RESOLUTION_PROBLEM_RETURN, 1, 'new does not change $RESOLUTION_PROBLEM_RETURN');
  is($Net::validMX::QUERY_TIMEOUT, 4, 'new does not change $QUERY_TIMEOUT');
  is($Net::validMX::ALLOW_IP_ADDRESS_AS_MX, 1, 'new does not change $ALLOW_IP_ADDRESS_AS_MX');
  is(($obj->check_valid_mx('user@d.example'))[0], 1, 'flag_intranets of the object is used');
  is(($obj->check_email_and_mx('user@d.example'))[0], 1, 'flag_intranets of the object is used by check_email_and_mx');
  is(($obj->invalid_mx('10.0.0.1'))[0], 0, 'flag_intranets of the object is used by invalid_mx');
  is((check(\%zone))[0], 0, 'function calls keep the default');
  is((check(\%zone, flag_intranets => 0))[0], 1, 'flag_intranets as an argument');

  my $strict = Net::validMX->new(resolver => FakeResolver->new('d.example MX' => 'TIMEOUT'), resolution_problem_return => 0);
  is(($strict->check_valid_mx('user@d.example'))[0], 0, 'resolution_problem_return of the object is used');

  my $debug = Net::validMX->new(debug => 1);
  is(Net::validMX::get_debug(), 0, 'debug of the object does not change the default');
  is($debug->get_debug, 1, 'get_debug as a method');
  $debug->set_debug(0);
  is($debug->get_debug, 0, 'set_debug as a method');
}

# incomplete addresses at large ISPs
foreach my $isp (qw(aol hotmail live gmail)) {
  my $res = FakeResolver->new("$isp.com A" => ["$isp.com. 60 IN A 93.184.215.14"]);
  foreach my $typed ("user\@$isp", "user\@$isp.") {
    is_deeply([Net::validMX::check_email_and_mx(email => $typed, resolver => $res)], [1, 'Passed', "user\@$isp.com"], "$typed is fixed");
  }
}

# corrupt replies, with fewer records than header->ancount, are resolution problems
{
  my $empty = {ancount => 1};
  my $good = ['m2.example. 60 IN A 93.184.215.14'];
  my @mx = ('d.example. 60 IN MX 10 m1.example.', 'd.example. 60 IN MX 20 m2.example.');

  my $pkt = FakeResolver->new('d.example MX' => {answer => \@mx, cut => 1})->send('d.example', 'MX');
  is($pkt->header->ancount, 2, 'corrupt reply: two records announced');
  is(scalar(my @records = $pkt->answer), 1, 'corrupt reply: one record present');

  my %zones = (
    'MX reply without records' => {'d.example MX' => $empty},
    'MX reply with a missing record' => {'d.example MX' => {answer => \@mx, cut => 1}, 'm2.example A' => $good},
    'A reply for the MX' => {'d.example MX' => [$mx[0]], 'm1.example A' => $empty},
    'AAAA reply for the MX' => {'d.example MX' => [$mx[0]], 'm1.example AAAA' => $empty},
    'A reply for the CNAME of the MX' => {
      'd.example MX' => [$mx[0]],
      'm1.example A' => ['m1.example. 60 IN CNAME c.example.'],
      'c.example A'  => $empty,
    },
    'implicit MX reply' => {'d.example A' => $empty},
    'implicit MX reply for a CNAME' => {'d.example A' => ['d.example. 60 IN CNAME c.example.'], 'c.example A' => $empty},
  );
  foreach my $name (sort keys %zones) {
    foreach my $return (1, 0) {
      ($rv, $reason) = eval { check($zones{$name}, resolution_problem_return => $return) };
      is($@, '', "corrupt $name does not die");
      is($rv, $return, "corrupt $name returns resolution_problem_return => $return");
      like($reason, qr/Resolution Problem/, "corrupt $name is a resolution problem");
    }
  }

  ($rv) = eval { check({'d.example MX' => \@mx, 'm1.example A' => $empty, 'm2.example A' => $good}, resolution_problem_return => 0) };
  is($rv, 1, 'a good MX after one with a corrupt reply passes');
}

done_testing;
