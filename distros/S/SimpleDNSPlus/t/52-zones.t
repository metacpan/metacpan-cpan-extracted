use 5.014;
use warnings;

use lib 't/lib';

use Local::Canned;
use Local::Replay;
use Test::More;

# The list of zones, which has to read the same whichever server and API it comes from.

# The number each server gave the zone group that the recording made.
my %GROUP =
  ('5.0' => 1, '5.1' => 13, '5.2' => 5, '5.3' => 4, '6.0' => 5, '8.0' => 2, '9.1-v1-on' => 1);

# How a client is made for each recording read through the API v. 1. The two servers that
# also have v. 2 are told to use the other one; the recording of 9.1 with v. 1 switched on
# does not have the request that finds the version out, so it is stated.
my %V1_CLIENT = (
  '5.0'       => [],
  '5.1'       => [],
  '5.2'       => [],
  '5.3'       => [],
  '6.0'       => [],
  '8.0'       => [api => 'v1'],
  '9.1-v1-on' => [api => 'v1', server_version => '9.1.117'],
);

sub error_of {
  my ($code) = @_;
  my $error = eval { $code->(); 1 } ? undef : $@;
  return $error;
}

sub names {
  my (@zones) = @_;
  return [map { $_->{Name} } @zones];
}

sub sent {
  my ($requests) = @_;
  return [map { $_->method . q{ } . $_->uri->path_query } @{$requests}];
}

# The zones each v1 recording has when its lists were made.
sub v1_zones {
  my ($server, %suspended) = @_;
  my @zones = (
    { Name => 'capture.test',       Type => 'primary',   Group => 0 },
    { Name => 'capture-bad.test',   Type => 'primary',   Group => 0 },
    { Name => 'capture-grp.test',   Type => 'primary',   Group => $GROUP{$server} },
    { Name => 'capture-sec.test',   Type => 'secondary', Group => 0, PrimaryIP => '192.0.2.200' },
    { Name => 'capture-types.test', Type => 'primary',   Group => 0 },
    { Name => 'xn--caf-dma.test',   Type => 'primary',   Group => 0 },
  );

  # Only 5.0 took the text that is not a zone file for a zone.
  @zones = grep { $_->{Name} ne 'capture-bad.test' } @zones if $server ne '5.0';
  $_->{Suspended} = $suspended{ $_->{Name} } ? 1 : 0 for @zones;
  return @zones;
}

sub v2_zones {
  my (%suspended) = @_;
  my @zones = (
    { Name => 'capture.test',       Type => 'primary' },
    { Name => 'capture-bad.test',   Type => 'primary' },
    { Name => 'capture-grp.test',   Type => 'primary' },
    { Name => 'capture-json.test',  Type => 'primary' },
    { Name => 'capture-sec.test',   Type => 'secondary' },
    { Name => 'capture-types.test', Type => 'primary' },
    { Name => 'xn--caf-dma.test',   Type => 'secondary', IDN => "caf\x{E9}.test" },
  );
  $_->{Suspended} = $suspended{ $_->{Name} } ? 1 : 0 for @zones;
  return @zones;
}

for my $server (sort keys %V1_CLIENT) {
  subtest "through the API v. 1 of $server" => sub {
    my $replay = Local::Replay->new(server => $server, group => qr/\A(?:detect|v1-zone-lists)\z/);
    my $dns    = $replay->client(@{ $V1_CLIENT{$server} });
    my @all    = v1_zones($server);
    is($dns->api, 'v1', 'the API in use');
    is_deeply([$dns->zones], \@all, 'every zone, with what the list says of each');

    my @others = grep { $_->{Name} ne 'capture-grp.test' } @all;
    is_deeply(names($dns->zones(type => 'secondary')), ['capture-sec.test'], 'type');
    is_deeply(
      names($dns->zones(type => 'Primary')),
      names(grep { !$_->{PrimaryIP} } @all),
      'type, in any case'
    );
    is_deeply(names($dns->zones(group     => $GROUP{$server})), ['capture-grp.test'], 'group');
    is_deeply(names($dns->zones(group     => 0)),               names(@others),       'no group');
    is_deeply(names($dns->zones(group     => 99_999)), [],          'a group that does not exist');
    is_deeply(names($dns->zones(suspended => 0)),      names(@all), 'not suspended');
    is_deeply(names($dns->zones(suspended => 1)),      [],          'suspended: none is');
    is_deeply(
      names($dns->zones(type => 'primary', group => 0, suspended => 0)),
      names(grep { !$_->{PrimaryIP} } @others),
      'all three at once'
    );
    is_deeply(names($dns->zones(type => 'secondary', group => $GROUP{$server})),
      [], 'that nothing matches');

    my @lists = grep { $_->uri->path ne '/v2/statistics' } $replay->requests;
    is(scalar(grep { $_->uri->path_query ne '/zonelist?listtype=xml' } @lists),
      0, 'each asked for the whole list as XML');
  };
}

for my $server (grep { $_ ne '5.0' } sort keys %V1_CLIENT) {
  subtest "a suspended zone, through the API v. 1 of $server" => sub {
    my $replay = Local::Replay->new(server => $server, group => qr/\A(?:detect|v1-suspend)\z/);
    my $dns    = $replay->client(@{ $V1_CLIENT{$server} });
    $replay->skip_to('zone list, listtype=xml, one zone suspended');
    is_deeply([$dns->zones], [v1_zones($server, 'capture.test' => 1)], 'is marked in the list');
    is_deeply(names($dns->zones(suspended => 1)),
      ['capture.test'], 'is the one that suspended => 1 leaves');
    is_deeply(names($dns->zones(suspended => 'yes')), ['capture.test'], 'or any other true value');
    is(scalar(grep { $_->{Name} eq 'capture.test' } $dns->zones(suspended => 0)),
      0, 'and suspended => 0 leaves out');
  };
}

for my $server (qw(8.0 9.1)) {
  subtest "through the API v. 2 of $server" => sub {
    my $replay = Local::Replay->new(server => $server, group => qr/\A(?:detect|v2-zone-lists)\z/);
    my $dns    = $replay->client;
    my @all    = v2_zones();
    is($dns->api, 'v2', 'the API in use');
    is_deeply([$dns->zones], \@all, 'every zone, with what the list says of each');

    my @secondary = qw(capture-sec.test xn--caf-dma.test);
    is_deeply(names($dns->zones(type => 'secondary')), \@secondary, 'type');
    is_deeply(
      names($dns->zones(type => 'Primary')),
      names(grep { $_->{Type} eq 'primary' } @all),
      'type, in any case'
    );
    is_deeply(names($dns->zones(group => 1001)), ['capture-grp.test'],                  'group');
    is_deeply(names($dns->zones(group => 0)), names(grep { $_->{Name} !~ /grp/ } @all), 'no group');
    is_deeply(names($dns->zones(group     => 99_999)), [],          'a group that does not exist');
    is_deeply(names($dns->zones(suspended => 0)),      names(@all), 'not suspended');
    is_deeply(names($dns->zones(suspended => 1)),      [],          'suspended: none is');
    is_deeply(names($dns->zones(account   => 'nobody')), [],        'an account with no zones');
    is_deeply([$replay->unanswered], [], 'each was a request the server was recorded answering');
  };

  subtest "a suspended zone, through the API v. 2 of $server" => sub {
    my $replay = Local::Replay->new(server => $server, group => qr/\A(?:detect|v2-suspend)\z/);
    my $dns    = $replay->client;
    $replay->skip_to('zone list, one zone suspended');
    is_deeply([$dns->zones], [v2_zones('capture.test' => 1)], 'is marked in the list');
    is_deeply(
      [$dns->zones(suspended => 1)],
      [{ Name => 'capture.test', Type => 'primary', Suspended => 1 }],
      'is the one that suspended => 1 leaves'
    );
  };
}

subtest 'what the API v. 2 is asked' => sub {
  my ($dns, $requests) = Local::Canned->client([[200, '[]']], server_version => '8.0');
  $dns->zones;
  $dns->zones(type => 'Secondary', group => 3, suspended => 0, account => 'two words');
  $dns->zones(suspended => 'yes', group => undef, type => undef);
  is_deeply(
    sent($requests),
    [
      'GET /v2/zones',
      'GET /v2/zones?account=two%20words&group=3&suspended=false&type=secondary',
      'GET /v2/zones?suspended=true'
    ],
    'each filter as the API writes it, and none for what was not given'
  );
};

subtest 'arguments that cannot be right are refused before anything is sent' => sub {
  my ($dns, $requests) = Local::Canned->client([[200, '[]']], server_version => '8.0');
  my @refused = (
    [[typ   => 'primary'],   'typ',   q{Unknown argument 'typ'}],
    [[type  => 'tertiary'],  'type',  q{'type' must be 'primary' or 'secondary': 'tertiary'}],
    [[type  => q{}],         'type',  q{'type' must be 'primary' or 'secondary': ''}],
    [[group => 'Customers'], 'group', q{'group' must be the number of a zone group: 'Customers'}],
    [[group => -1],          'group', q{'group' must be the number of a zone group: '-1'}],
    [[group => 1.5],         'group', q{'group' must be the number of a zone group: '1.5'}],
  );
  for my $case (@refused) {
    my ($arguments, $argument, $message) = @{$case};
    my $error = error_of(sub { $dns->zones(@{$arguments}) });
    isa_ok($error, 'SimpleDNSPlus::Error::Invalid', "@{$arguments}");
    is($error->argument, $argument, 'names the argument');
    is($error->message,  $message,  'and says what is wrong');
  }
  is(scalar @{$requests}, 0, 'nothing was sent');
};

subtest 'a filter that only the API v. 2 has' => sub {
  my $replay = Local::Replay->new(server => '6.0');
  my $dns    = $replay->client;
  my $error  = error_of(sub { $dns->zones(account => 'nobody') });
  isa_ok($error, 'SimpleDNSPlus::Error::Unsupported');
  is($error->operation,      'zones',     'names the operation');
  is($error->server_version, '6.0.120.0', 'and the version of the server');
  is(
    $error->message,
    q{'account' of 'zones' needs the HTTP API v. 2 of Simple DNS Plus 8.0},
    'and says what it needs'
  );
  is(scalar(grep { $_->uri->path eq '/zonelist' } $replay->requests),
    0, 'the list was not asked for');
};

subtest 'answers that are not what the API gives' => sub {
  my %not_a_list =
    ('an object' => '{"Name":"example.com"}', 'nothing' => q{}, 'a number' => '2026120904');
  for my $what (sort keys %not_a_list) {
    my ($dns) = Local::Canned->client([[200, $not_a_list{$what}]], server_version => '8.0');
    my $error = error_of(sub { $dns->zones });
    isa_ok($error, 'SimpleDNSPlus::Error::Parse', "v2, $what");
    is($error->message, 'The answer to GET /v2/zones is not a list', 'says what is wrong with it');
  }
  my ($broken) = Local::Canned->client([[200, '[{"Name":']], server_version => '8.0');
  like(
    error_of(sub { $broken->zones })->message,
    qr/\AThe answer is not valid JSON/,
    'v2, broken JSON'
  );

  my ($names) =
    Local::Canned->client([[200, "example.com\r\nexample.net\r\n"]], server_version => '6.0');
  my $error = error_of(sub { $names->zones });
  isa_ok($error, 'SimpleDNSPlus::Error::Parse', 'v1, names where XML was asked for');
  like($error->message, qr/\AInvalid XML at line 1/, 'says so');

  my ($gone) =
    Local::Canned->client([[404, '*Error 404 Document Not Found*']], server_version => '6.0');
  isa_ok(
    error_of(sub { $gone->zones }),
    'SimpleDNSPlus::Error::HTTP',
    'v1, a server without the command'
  );
};

done_testing;
