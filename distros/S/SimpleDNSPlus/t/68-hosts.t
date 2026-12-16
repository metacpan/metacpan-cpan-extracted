use 5.014;
use warnings;

use lib 't/lib';

use Local::Replay;
use Test::More;
use URI::Escape qw(uri_unescape);

# Setting and removing the addresses of a host, against what each server answered when the
# module itself did all of this to it. tools/lib/Capture/Module/Hosts.pm made the
# recording, and this makes the same calls in the same order: a step added, removed or
# moved there has to be here too.

my $ZONE       = 'capture-module-host.test';
my $INNER      = "inner.$ZONE";
my $SECONDARY  = 'capture-module-hostsec.test';
my $UNKNOWN    = 'capture-module-nohost.test';
my $HOST       = "home.$ZONE";
my $PRIMARY_IP = '192.0.2.200';
my $DAY        = '20260101';

my $FILE = zone_file($ZONE, "home\tIN\tAAAA\t2001:db8::1", "home\tIN\tTXT\t\"stays\"",
  "alias\tIN\tCNAME\thome.$ZONE.");
my $INNER_FILE = zone_file($INNER);

# What the server of each recording does. 5.0 keeps no comment that comes with an address
# and suspends no zone. From 6.0 on, the zone file that a server writes has the TTL of the
# records of one name and type on the first of them alone.
my %SERVER = (
  '5.0' => {},
  '5.1' => { is_recent => 1 },
  '5.2' => { is_recent => 1 },
  '5.3' => { is_recent => 1 },
  '6.0' => { is_recent => 1, is_modern => 1 },
  '8.0' => { is_recent => 1, is_modern => 1 },
  '9.1' => { is_recent => 1, is_modern => 1 },
);

# How each API is asked for the same things, and what it answers where they differ: the
# TTL of a record that was given none, and the words for what it refuses.
my %WAY = (
  v1 => {
    file     => 64,
    ttl      => 3600,
    refused  => 406,
    no_zone  => 'hostname not in any primary zone here',
    cname    => 'CNAME-record already exists for name',
    update   => sub { return 'POST /updatehost ' . form(host => @_) },
    reads_as => 'zone file',
  },
  v2 => {
    file     => 65,
    ttl      => 10_800,
    refused  => 400,
    no_zone  => 'Host name not in any primary zone',
    cname    => 'IP 192.0.2.40 in conflict',
    update   => sub { return 'POST /v2/updatehost?' . form(name => @_) },
    reads_as => 'records',
  },
);

sub zone_file {
  my ($zone, @more) = @_;
  return join q{}, map { "$_\r\n" } '$TTL 3600',
    "\@\tIN\tSOA\tns1.$zone. hostmaster.$zone. ( 2026010101 7200 900 1209600 3600 )",
    "\@\tIN\tNS\tns1.$zone.", "ns1\tIN\tA\t192.0.2.1", @more;
}

sub form {
  my (@pairs) = @_;
  my @written;
  while (my ($name, $value) = splice @pairs, 0, 2) { push @written, "$name=$value" }
  return join q{&}, @written;
}

sub error_of {
  my ($code) = @_;
  my $error = eval { $code->(); 1 } ? undef : $@;
  return $error;
}

# What was asked of the server since the last time this was called, each request with what
# it carried, in the address or in a form.
sub asked_since {
  my ($replay, $mark) = @_;
  my @requests = $replay->requests;
  my @new      = @requests[${$mark} .. $#requests];
  ${$mark} = @requests;
  return [
    map {
      uri_unescape(join q{ }, $_->method, $_->uri->path_query, grep { length } $_->content)
    } @new
  ];
}

sub is_passed_on {
  my ($code, $way, $words, $what) = @_;
  my $error = error_of($code);
  isa_ok($error, 'SimpleDNSPlus::Error::HTTP', $what);
  is($error->status, $way->{refused}, "$what: with the status of the server");
  like($error->message, qr/\Q$words\E/, "$what: and its words");
  return;
}

# The records of a name that are addresses, as "type TTL data", and the others.
sub addresses_of {
  my ($name, @records) = @_;
  my @addresses = sort map { "$_->{Type} $_->{TTL} $_->{Data}" }
    grep { $_->{Name} eq $name && $_->{Type} =~ /\AA{1,4}\z/ } @records;
  return \@addresses;
}

sub others_of {
  my ($name, @records) = @_;
  my @others = sort map { "$_->{Type} $_->{Data}" }
    grep { $_->{Name} eq $name && $_->{Type} !~ /\A(?:A|AAAA|SOA|NS)\z/ } @records;
  return \@others;
}

sub one_address {
  my ($dns, $way, $asked) = @_;
  is($dns->update_host($HOST, '192.0.2.10'), undef, 'one address for a host returns nothing');
  my @expected = $way->{update}->($HOST, ip_name($way) => '192.0.2.10');
  push @expected, 'POST /removerecord ' . form(zone => $ZONE, name => "$HOST.", type => 'AAAA')
    if $way->{reads_as} eq 'zone file';
  is_deeply($asked->(), \@expected, 'asked for in the way of the API');

  my @records = $dns->records($ZONE);
  is_deeply(
    addresses_of($HOST, @records),
    ["A $way->{ttl} 192.0.2.10"],
    'the host has that address and no longer the IPv6 one it had'
  );
  is_deeply(others_of($HOST, @records), ['TXT "stays"'], 'and still its other record');
  $asked->();
  return;
}

sub ip_name {
  my ($way) = @_;
  return $way->{reads_as} eq 'zone file' ? 'data' : 'ip';
}

sub several_addresses {
  my ($dns, $way, $server, $asked) = @_;
  my @several = ('192.0.2.11', '2001:db8::11', '192.0.2.12');
  my @comment = $server->{is_recent} ? (comment => 'set by a test') : ();
  is($dns->update_host($HOST, \@several, ttl => 120, @comment),
    undef, 'several addresses, with a TTL');
  is_deeply($asked->(), requests_for_several($way, @comment), 'asked for in the way of the API');

  my @records = grep { $_->{Name} eq $HOST && $_->{Type} ne 'TXT' } $dns->records($ZONE);
  is_deeply(
    [sort map { "$_->{Type} $_->{Data}" } @records],
    ['A 192.0.2.11', 'A 192.0.2.12', 'AAAA 2001:db8::11'],
    'the host has them all, of both kinds'
  );
  is_deeply(
    [sort { $a <=> $b } map { $_->{TTL} } @records],
    ttls_of_three($way, $server),
    'with the TTL, as far as the server tells it'
  );
  is_deeply([map { $_->{Comment} } @records], [('set by a test') x 3], 'and each with the comment')
    if $server->{is_recent};
  $asked->();
  return;
}

# Through the API v. 1 the first address goes with the command for hosts, which has no
# TTL, so its record is made again with one. The first of the other kind replaces what
# the host had of it, and the rest are added.
sub requests_for_several {
  my ($way, @comment) = @_;
  if ($way->{reads_as} eq 'records') {
    return [
      $way->{update}->($HOST, ip => '192.0.2.11,2001:db8::11,192.0.2.12', ttl => 120, @comment)
    ];
  }
  my $record = sub {
    my ($type, $data) = @_;
    return form(
      zone => $ZONE,
      name => "$HOST.",
      type => $type,
      data => $data,
      ttl  => 120,
      @comment
    );
  };
  return [
    $way->{update}->($HOST, data => '192.0.2.11', @comment),
    'POST /updaterecord ' . $record->(A    => '192.0.2.11'),
    'POST /updaterecord ' . $record->(AAAA => '2001:db8::11'),
    'POST /addrecord ' . $record->(A => '192.0.2.12'),
  ];
}

# A zone file of 6.0 and later has the TTL of two A records of a name on the first alone,
# and the other reads as the TTL of the file. See "Records of one name and type with
# different TTLs" in docs/api-by-version.md.
sub ttls_of_three {
  my ($way, $server) = @_;
  return [120, 120, 3600] if $way->{reads_as} eq 'zone file' && $server->{is_modern};
  return [120, 120, 120];
}

sub addresses_of_one_kind {
  my ($dns, $way, $asked) = @_;
  my @ipv6 = ('2001:db8::12', '2001:db8::13');
  is($dns->update_host($HOST, \@ipv6), undef, 'IPv6 addresses alone');
  my @expected =
      $way->{reads_as} eq 'records'
    ? $way->{update}->($HOST, ip => join q{,}, @ipv6)
    : (
    $way->{update}->($HOST, data => $ipv6[0]),
    'POST /addrecord ' . form(zone => $ZONE, name => "$HOST.", type => 'AAAA', data => $ipv6[1]),
    'POST /removerecord ' . form(zone => $ZONE, name => "$HOST.", type => 'A'),
    );
  is_deeply($asked->(), \@expected, 'asked for in the way of the API');
  is_deeply(
    addresses_of($HOST, $dns->records($ZONE)),
    [map { "AAAA $way->{ttl} $_" } @ipv6],
    'the host has those, and none of the IPv4 ones it had'
  );
  $asked->();

  is($dns->update_host("$HOST.", '192.0.2.13', ttl => 300),
    undef, 'one address again, for a name with a dot at its end');
  my @records = $dns->records($ZONE);
  is_deeply(addresses_of($HOST, @records), ['A 300 192.0.2.13'], 'is the only one it has now');
  is_deeply(others_of($HOST, @records),    ['TXT "stays"'], 'next to the record that is not one');
  $asked->();
  return;
}

sub other_names {
  my ($dns, $way, $asked) = @_;
  is($dns->update_host($ZONE,        '192.0.2.20'), undef, 'an address for the zone itself');
  is($dns->update_host("www.$INNER", '192.0.2.30'), undef, 'and for a host of a zone inside it');
  my @requests = @{ $asked->() };
  is(scalar @requests, $way->{reads_as} eq 'zone file' ? 4 : 2, 'each in its own requests');
  is(
    $requests[-1],
    'POST /removerecord ' . form(zone => $INNER, name => "www.$INNER.", type => 'AAAA'),
    'the records are changed in the zone that the server said the host is in'
  ) if $way->{reads_as} eq 'zone file';

  my @outer = $dns->records($ZONE);
  is_deeply(addresses_of($ZONE, @outer), ["A $way->{ttl} 192.0.2.20"], 'the zone has its address');
  is_deeply(addresses_of("www.$INNER", @outer), [], 'the other host is not in it');
  is_deeply(
    addresses_of("www.$INNER", $dns->records($INNER)),
    ["A $way->{ttl} 192.0.2.30"],
    'it is in the zone inside, the longest that its name ends with'
  );
  $asked->();

  is_passed_on(sub { $dns->update_host("alias.$ZONE", '192.0.2.40') },
    $way, $way->{cname}, 'an address for a name that is a CNAME');
  is(scalar @{ $asked->() }, 1, 'nothing is sent after what the server refused');
  is_passed_on(sub { $dns->update_host("home.$UNKNOWN", '192.0.2.50') },
    $way, $way->{no_zone}, 'an address for a host of no zone');
  $asked->();
  return;
}

sub removal {
  my ($dns, $way, $asked) = @_;
  is($dns->remove_host($HOST), undef, 'removing the addresses of a host returns nothing');
  is_deeply($asked->(), [$way->{update}->($HOST)], 'asked for in the way of the API');
  my @records = $dns->records($ZONE);
  is_deeply(addresses_of($HOST, @records), [],              'the host has none');
  is_deeply(others_of($HOST, @records),    ['TXT "stays"'], 'and still its other record');
  is($dns->remove_host($HOST), undef, 'removing them again is no error');
  is_passed_on(sub { $dns->remove_host("home.$UNKNOWN") },
    $way, $way->{no_zone}, 'removing those of a host of no zone');
  return;
}

# A secondary zone is not one whose hosts can be given an address. A suspended zone is
# where the two APIs differ.
sub other_zones {
  my ($dns, $way, $server) = @_;
  $dns->create_zone($SECONDARY, Type => 'secondary', PrimaryIP => $PRIMARY_IP);
  is_passed_on(sub { $dns->update_host("home.$SECONDARY", '192.0.2.60') },
    $way, $way->{no_zone}, 'an address for a host of a secondary zone');
  return if !$server->{is_recent};

  $dns->suspend_zone($ZONE);
  my $update = sub { $dns->update_host($HOST, '192.0.2.70') };
  if ($way->{reads_as} eq 'zone file') {
    is($update->(), undef, 'a host of a suspended zone is given its address');
    is_deeply(addresses_of($HOST, $dns->records($ZONE)), ['A 3600 192.0.2.70'], 'and has it');
    return;
  }
  is_passed_on($update, $way, $way->{no_zone}, 'an address for a host of a suspended zone');
  is_deeply(addresses_of($HOST, $dns->records($ZONE)), [], 'which gets none');
  return;
}

sub comment_on_the_first_version {
  my ($dns, $replay) = @_;
  my $sent  = () = $replay->requests;
  my $error = error_of(sub { $dns->update_host($HOST, '192.0.2.10', comment => 'kept nowhere') });
  isa_ok($error, 'SimpleDNSPlus::Error::Unsupported', 'a comment on a 5.0');
  is($error->operation, 'update_host', 'names the operation');
  is($error->message, q{'comment' of 'update_host' needs Simple DNS Plus 5.1}, 'and what it needs');
  is(scalar(() = $replay->requests), $sent,                                    'nothing was sent');
  return;
}

sub run {
  my ($name, $api)   = @_;
  my ($way, $server) = ($WAY{$api}, $SERVER{$name});
  my $replay = Local::Replay->new(server => $name, group => "module-hosts-$api");
  my $dns    = $replay->client(api => $api);
  $dns->{today} = $DAY;
  my $mark  = 0;
  my $asked = sub { return asked_since($replay, \$mark) };

  $dns->set_zone_file($ZONE,  $FILE);
  $dns->set_zone_file($INNER, $INNER_FILE);
  $asked->();
  comment_on_the_first_version($dns, $replay) if !$server->{is_recent};

  one_address($dns, $way, $asked);
  several_addresses($dns, $way, $server, $asked);
  addresses_of_one_kind($dns, $way, $asked);
  other_names($dns, $way, $asked);
  removal($dns, $way, $asked);
  other_zones($dns, $way, $server);
  $dns->delete_zone($_) for $INNER, $ZONE, $SECONDARY;
  is_deeply([$replay->unanswered], [], 'every request was one the server was recorded answering');
  return;
}

# 8.0 has both APIs, and a recording of each.
for my $api (qw(v1 v2)) {
  my $recording = "$WAY{$api}{file}-module-hosts-$api.json";
  for my $name (grep { -e "t/fixtures/capture/$_/$recording" } Local::Replay->servers) {
    subtest "through the API $api of $name" => sub { run($name, $api) };
  }
}

done_testing;
