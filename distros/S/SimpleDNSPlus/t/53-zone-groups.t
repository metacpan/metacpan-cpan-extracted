use 5.014;
use warnings;

use lib 't/lib';

use Local::Canned;
use Local::Replay;
use Test::More;

# The list of zone groups: the same from both APIs, and an error on the one version that
# has no groups to list.

sub error_of {
  my ($code) = @_;
  my $error = eval { $code->(); 1 } ? undef : $@;
  return $error;
}

sub groups {
  my (%name_of) = @_;
  return [map { { ID => $_, Name => $name_of{$_} } } sort { $a <=> $b } keys %name_of];
}

subtest 'through the API v. 1' => sub {
  my %recorded = (
    '5.1'       => [[],            groups(13 => 'Capture group', 14 => 'Capture renamed')],
    '5.2'       => [[],            groups(5  => 'Capture group', 6  => 'Capture renamed')],
    '5.3'       => [[],            groups(4  => 'capture group', 5  => 'capture renamed')],
    '6.0'       => [[],            groups(5  => 'Capture group', 6  => 'Capture renamed')],
    '8.0'       => [[api => 'v1'], groups(2  => 'Capture group', 3  => 'Capture renamed')],
    '9.1-v1-on' => [
      [api => 'v1', server_version => '9.1.117'],
      groups(1 => 'Capture group', 2 => 'Capture renamed')
    ],
  );
  for my $server (sort keys %recorded) {
    my ($arguments, $expected) = @{ $recorded{$server} };
    my $replay = Local::Replay->new(server => $server, group => qr/\A(?:detect|v1-zonegroups)\z/);
    my $dns    = $replay->client(@{$arguments});
    is_deeply([$dns->zone_groups], $expected, "$server: the groups, with numbers for numbers");
    is(($replay->requests)[-1]->uri->path_query,
      '/zonegrouplist?format=xml', "$server: asked for as XML");
  }

  my $empty = Local::Replay->new(server => '6.0', group => qr/\A(?:detect|v1-empty-lists)\z/);
  is_deeply([$empty->client->zone_groups], [], 'a server with no groups');
};

subtest 'through the API v. 2' => sub {
  for my $server (qw(8.0 9.1)) {
    my $replay = Local::Replay->new(server => $server, group => qr/\A(?:detect|v2-zonegroups)\z/);
    my $dns    = $replay->client;
    is_deeply([$dns->zone_groups], [], "$server: a server with no groups");
    is_deeply(
      [$dns->zone_groups],
      groups(1001 => 'Capture group', 1002 => 'Capture second'),
      "$server: the groups"
    );
    $replay->skip_to('zone groups after renaming');
    is_deeply(
      [$dns->zone_groups],
      groups(1001 => 'Capture group', 1002 => 'Capture renamed'),
      "$server: after a change"
    );
    is(($replay->requests)[-1]->uri->path_query, '/v2/zonegroups', "$server: asked for under /v2");
  }
};

subtest 'the same groups, read through each API of one server' => sub {
  my $replay = Local::Replay->new(server => '8.0', group => 'both-zonegroups');
  my @by_v2  = $replay->client(server_version => '8.0')->zone_groups;
  my @by_v1  = $replay->client(server_version => '8.0', api => 'v1')->zone_groups;
  is_deeply(\@by_v2, groups(1 => 'Capture group'), 'through v2');
  is_deeply(\@by_v1, \@by_v2,                      'and the same through v1');
};

subtest 'a server from before zone groups' => sub {
  my $replay = Local::Replay->new(server => '5.0');
  my $dns    = $replay->client;
  ok(!$dns->supports('zone_groups'), 'supports says no');
  isa_ok(
    error_of(sub { $dns->zone_groups }),
    'SimpleDNSPlus::Error::Unsupported',
    'and asking anyway'
  );
  is(scalar(grep { $_->uri->path eq '/zonegrouplist' } $replay->requests),
    0, 'does not reach the server');
};

subtest 'what is returned belongs to the caller' => sub {
  my $answer =
    '[{"ID":7,"Name":"Customers","Shared":true,"More":{"Hidden":false,"Tags":[true,"a",null]}}]';
  my ($dns)   = Local::Canned->client([[200, $answer]], server_version => '9.1');
  my ($group) = $dns->zone_groups;
  is_deeply(
    $group,
    { ID => 7, Name => 'Customers', Shared => 1, More => { Hidden => 0, Tags => [1, 'a', undef] } },
    'whatever a later server may say of a group is there, with 1 and 0 for true and false'
  );
  is(ref $group->{Shared},        q{}, 'as plain values');
  is(ref $group->{More}{Tags}[0], q{}, 'at any depth');

  my ($broken) = Local::Canned->client([[200, '{"ID":7}']], server_version => '9.1');
  is(
    error_of(sub { $broken->zone_groups })->message,
    'The answer to GET /v2/zonegroups is not a list',
    'an answer that is not a list'
  );
};

done_testing;
