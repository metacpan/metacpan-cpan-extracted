use 5.014;
use warnings;

use lib 't/lib';

use Local::Canned;
use Local::Replay;
use POSIX ();
use Test::More;

# What the operations on zones do with what they are given, and with answers that no server
# was recorded giving. t/54-zone-settings.t has everything the servers did answer.

my $ZONE = 'example.com';

sub error_of {
  my ($code) = @_;
  my $error = eval { $code->(); 1 } ? undef : $@;
  return $error;
}

sub sent {
  my ($requests) = @_;
  return [map { join q{ }, $_->method, $_->uri->path_query, $_->content } @{$requests}];
}

# A zone as the API v. 1 describes one, in its list or in its status.
sub described {
  my ($tag, %attributes) = @_;
  my %zone = (name => $ZONE, type => 'primary', group => 0, %attributes);
  return "<$tag " . join(q{ }, map { qq($_="$zone{$_}") } sort keys %zone) . ' />';
}

sub status {
  my (%attributes) = @_;
  return [
    200,
    described(
      'zonestatus',
      serial    => 2026010101,
      loaded    => 'true',
      suspended => 'false',
      %attributes
    )
  ];
}

my $NOT_FOUND = [404, 'Not Found'];
my $DONE      = [200, 'OK'];

subtest 'the name of a zone is checked before anything is sent' => sub {
  my ($dns, $requests) = Local::Canned->client([[200, '{}']], server_version => '8.0');
  my %call = (
    zone         => sub { $dns->zone($_[0]) },
    zone_state   => sub { $dns->zone_state($_[0]) },
    create_zone  => sub { $dns->create_zone($_[0]) },
    update_zone  => sub { $dns->update_zone($_[0], Group => 1) },
    delete_zone  => sub { $dns->delete_zone($_[0]) },
    suspend_zone => sub { $dns->suspend_zone($_[0]) },
    resume_zone  => sub { $dns->resume_zone($_[0]) },
  );
  for my $operation (sort keys %call) {
    my $error = error_of(sub { $call{$operation}->('not a zone name!') });
    isa_ok(
      $error,
      'SimpleDNSPlus::Error::Invalid',
      "$operation, with a name the server would make something of"
    );
    is($error->argument, 'zone', 'names the argument');
    isa_ok(
      error_of(sub { $call{$operation}->(undef) }),
      'SimpleDNSPlus::Error::Invalid',
      "$operation, with none"
    );
  }
  is(scalar @{$requests}, 0, 'nothing was sent');

  $dns->zone('Example.COM.');
  is_deeply(sent($requests), ['GET /v2/zones/Example.COM '], 'a dot at its end is left out');
};

subtest 'settings that cannot be right are refused before anything is sent' => sub {
  my ($dns, $requests) = Local::Canned->client([[200, '{}']], server_version => '8.0');
  my @refused = (
    [[Tipe  => 'Primary'],   'Tipe',  q{Unknown argument 'Tipe'}],
    [[type  => 'primary'],   'type',  q{Unknown argument 'type'}],
    [[Type  => 'Tertiary'],  'Type',  q{'Type' must be 'Primary' or 'Secondary': 'Tertiary'}],
    [[Type  => q{}],         'Type',  q{'Type' must be 'Primary' or 'Secondary': ''}],
    [[Group => 'Customers'], 'Group', q{'Group' must be the number of a zone group: 'Customers'}],
    [[Group => -1],          'Group', q{'Group' must be the number of a zone group: '-1'}],
    [[DefaultTTL => '1h'],   'DefaultTTL', q{'DefaultTTL' must be a number of seconds: '1h'}],
    [
      [Type => 'Secondary'],
      'PrimaryIP', q{A secondary zone needs 'PrimaryIP', the address of its primary}
    ],
    [
      [Type => 'Secondary', PrimaryIP => 'ns1.example.net'],
      'PrimaryIP',
      q{'PrimaryIP' must be an IP address: 'ns1.example.net'}
    ],
    [
      [PrimaryIP => '192.0.2.53'],
      'PrimaryIP', q{'PrimaryIP' is for a secondary zone, and this one is primary}
    ],
    [
      [Type => 'primary', PrimaryIP => '192.0.2.53'],
      'PrimaryIP',
      q{'PrimaryIP' is for a secondary zone, and this one is primary}
    ],
  );
  for my $case (@refused) {
    my ($settings, $argument, $message) = @{$case};
    my $error = error_of(sub { $dns->create_zone($ZONE, @{$settings}) });
    isa_ok($error, 'SimpleDNSPlus::Error::Invalid', "create_zone with @{$settings}");
    is($error->argument, $argument, 'names the setting');
    is($error->message,  $message,  'and says what is wrong');
  }
  my $type = error_of(sub { $dns->create_zone($ZONE, Type => ['Primary']) });
  like(
    $type->message,
    qr/\A'Type' must be 'Primary' or 'Secondary': 'ARRAY/,
    'a type that is not a text'
  );

  for my $case (grep { $_->[2] !~ /zone needs|this one is/ } @refused) {
    my ($settings, $argument, $message) = @{$case};
    next if exists { @{$settings} }->{Type};
    my $error = error_of(sub { $dns->update_zone($ZONE, @{$settings}) });
    is($error->message, $message, "update_zone with @{$settings}");
  }

  my $nothing = error_of(sub { $dns->update_zone($ZONE) });
  isa_ok($nothing, 'SimpleDNSPlus::Error::Invalid', 'update_zone with nothing to change');
  is($nothing->argument, 'settings',                              'names what is missing');
  is($nothing->message,  'Which settings of the zone to change?', 'and asks for it');
  is(error_of(sub { $dns->update_zone($ZONE, Group => undef) })->argument,
    'settings', 'a setting without a value is one that was not given');

  for my $type (qw(Primary Secondary secondary)) {
    my $error = error_of(sub { $dns->update_zone($ZONE, Type => $type, Group => 1) });
    isa_ok($error, 'SimpleDNSPlus::Error::Invalid', "update_zone with the type $type");
    is($error->argument, 'Type', 'names the setting');
    is(
      $error->message,
      q{The 'Type' of a zone is not changed: delete the zone and create it again},
      'and says what to do'
    );
  }
  is(scalar @{$requests}, 0, 'nothing was sent');
};

subtest 'what the API v. 2 is sent' => sub {
  my ($dns, $requests) =
    Local::Canned->client([[404, 'Zone not found'], [204, q{}]], server_version => '8.0');
  $dns->create_zone(
    $ZONE,
    Type       => 'PRIMARY',
    Group      => '5',
    Suspended  => 0,
    DefaultTTL => '3600',
    PrimaryIP  => undef
  );
  is_deeply(
    sent($requests),
    [
      "GET /v2/zones/$ZONE ",
      qq(PUT /v2/zones/$ZONE {"DefaultTTL":3600,"Group":5,"Suspended":false,"Type":"Primary"})
    ],
    'the settings of a new zone: numbers as numbers, true and false as JSON has them'
  );

  my $settings =
    '{"Type":"Secondary","PrimaryIP":"2001:db8::53","Suspended":true,"Shared":false,"Owner":{"ID":7}}';
  ($dns, $requests) =
    Local::Canned->client([[200, $settings], [204, q{}]], server_version => '9.1');
  $dns->update_zone($ZONE, Group => 3, Suspended => 'no' eq 'yes');
  is(
    sent($requests)->[1],
    "PUT /v2/zones/$ZONE "
      . '{"Group":3,"Owner":{"ID":7},"PrimaryIP":"2001:db8::53","Shared":false,"Suspended":false,"Type":"Secondary"}',
    'the settings a zone has go back as they came, with the changes, whatever a later server adds to them'
  );
  my ($reader) = Local::Canned->client([[200, $settings]], server_version => '9.1');
  is_deeply(
    $reader->zone($ZONE),
    {
      Type      => 'Secondary',
      PrimaryIP => '2001:db8::53',
      Suspended => 1,
      Shared    => 0,
      Owner     => { ID => 7 },
      Group     => 0
    },
    'and are read with 1 and 0 for true and false'
  );
};

subtest 'answers of the API v. 2 that are not what it gives' => sub {
  my %call = (
    zone        => sub { $_[0]->zone($ZONE) },
    zone_state  => sub { $_[0]->zone_state($ZONE) },
    update_zone => sub { $_[0]->update_zone($ZONE, Group => 1) },
  );
  for my $operation (sort keys %call) {
    my ($dns, $requests) = Local::Canned->client([[200, '["Primary"]']], server_version => '8.0');
    my $error = error_of(sub { $call{$operation}->($dns) });
    isa_ok($error, 'SimpleDNSPlus::Error::Parse', "$operation, answered with a list");
    like($error->message, qr{\AThe answer to GET /v2/zones/\Q$ZONE\E\S* is not an object\z},
      'says so');
    is(scalar @{$requests}, 1, 'and stops there');
  }

  my ($down, $requests) = Local::Canned->client([[500, 'Internal error']], server_version => '8.0');
  my $error = error_of(sub { $down->create_zone($ZONE) });
  isa_ok($error, 'SimpleDNSPlus::Error::HTTP', 'a server that fails when a new zone is looked for');
  is(scalar @{$requests}, 1, 'is not asked to make it');
};

subtest 'what the API v. 1 cannot do' => sub {
  my @refused = (
    [
      '6.0', sub { $_[0]->create_zone($ZONE, DefaultTTL => 3600) },
      'create_zone', 'DefaultTTL', 'the HTTP API v. 2 of Simple DNS Plus 8.0'
    ],
    [
      '6.0', sub { $_[0]->update_zone($ZONE, DefaultTTL => 3600) },
      'update_zone', 'DefaultTTL', 'the HTTP API v. 2 of Simple DNS Plus 8.0'
    ],
    [
      '5.0', sub { $_[0]->create_zone($ZONE, Suspended => 1) },
      'create_zone', 'Suspended', 'Simple DNS Plus 5.2'
    ],
    [
      '5.0', sub { $_[0]->update_zone($ZONE, Suspended => 1) },
      'update_zone', 'Suspended', 'Simple DNS Plus 5.2'
    ],
  );
  for my $case (@refused) {
    my ($version, $call, $operation, $setting, $needed) = @{$case};
    my ($dns, $requests) = Local::Canned->client([$NOT_FOUND], server_version => $version);
    my $error = error_of(sub { $call->($dns) });
    isa_ok($error, 'SimpleDNSPlus::Error::Unsupported', "$setting of $operation on $version");
    is($error->operation,      $operation, 'names the operation');
    is($error->server_version, $version,   'and the version of the server');
    is($error->message,     "'$setting' of '$operation' needs $needed", 'and says what it needs');
    is(scalar @{$requests}, 0,                                          'before anything is sent');
  }
};

subtest 'a zone that is not to be suspended, on a server that cannot suspend' => sub {
  my $list = '<zones>' . described('zone') . '</zones>';
  my ($dns, $requests) = Local::Canned->client(
    [$NOT_FOUND, [200, "Simple DNS Plus (ns1) - Status\r\n"], $DONE, [200, $list]],
    server_version => '5.0');
  $dns->{today} = '20261224';
  is($dns->create_zone($ZONE, Suspended => 0), undef, 'is made');
  is($dns->update_zone($ZONE, Suspended => 0), undef, 'and is left as it is');
  is_deeply(
    [map { $_->method . q{ } . $_->uri->path } @{$requests}],
    ['GET /getzone', 'GET /status', 'POST /updatezone', 'GET /zonelist'],
    'with no request to resume it'
  );
};

subtest 'the zone that the API v. 1 is sent for a new one' => sub {
  my @answers =
    ($NOT_FOUND, [200, "Simple DNS Plus (ns1.example.net) - Status\r\n\r\nGeneral"], $DONE);
  my ($dns, $requests) = Local::Canned->client(\@answers, server_version => '6.0');
  my @days = (POSIX::strftime('%Y%m%d', localtime));
  $dns->create_zone($ZONE, Group => 0);
  push @days, POSIX::strftime('%Y%m%d', localtime);
  my %form = Local::Replay::pairs($requests->[-1]->content);
  my ($serial) = $form{data} =~ /[(] (\d{8})01 /;
  ok(scalar(grep { $_ eq $serial } @days), 'has the day on this computer in its serial number');
  is(
    $form{data},
    "\$TTL 10800\r\n\@ IN SOA ns1.example.net. nobody.invalid. ( ${serial}01 10800 3600 1209600 3600 )\r\n"
      . "\@ IN NS ns1.example.net.\r\n",
    'and the name the server has in its status, in the two records of a new zone'
  );
  is($form{zonegroup}, 0, 'with the group it was given');

  my %nameless = (
    'a status without the name of the server' => 'Status',
    'a page that only mentions a status'      => "Proxy error\r\nSimple DNS Plus (ns1) - Status",
  );
  for my $what (sort keys %nameless) {
    my @unnamed = ($NOT_FOUND, [200, $nameless{$what}], $DONE);
    my ($nameless, $sent) = Local::Canned->client(\@unnamed, server_version => '6.0');
    my $error = error_of(sub { $nameless->create_zone($ZONE) });
    isa_ok($error, 'SimpleDNSPlus::Error::Parse', $what);
    is($error->message, 'The status of the server does not say its name', 'says so');
    is(scalar @{$sent}, 2,                                                'and no zone is sent');
  }

  my ($down, $asked) = Local::Canned->client([[500, 'Oops']], server_version => '6.0');
  isa_ok(error_of(sub { $down->create_zone($ZONE) }),
    'SimpleDNSPlus::Error::HTTP', 'a server that fails when the zone is looked for');
  is(scalar @{$asked}, 1, 'is not asked for more');
};

subtest 'what the API v. 1 says of one zone' => sub {
  my %answer = (
    'a suspended zone in a group' => [
      status(group => 12, suspended => 'true'), { Type => 'Primary', Group => 12, Suspended => 1 }
    ],
    'a secondary zone' => [
      status(type => 'secondary', primaryIP => '192.0.2.53'),
      { Type => 'Secondary', Group => 0, Suspended => 0, PrimaryIP => '192.0.2.53' }
    ],
  );
  for my $what (sort keys %answer) {
    my ($status, $expected) = @{ $answer{$what} };
    my ($dns,    $requests) = Local::Canned->client([$status], server_version => '6.0');
    is_deeply($dns->zone('Example.com.'), $expected,                  $what);
    is_deeply(sent($requests), ['GET /zonestatus?zone=Example.com '], 'asked for by its name');
  }

  my %state = (
    'a serial number'               => [[serial => 7],                    { Serial => 7 }],
    'no serial number at all'       => [[serial => q{-}],                 { Serial => undef }],
    'the zero of a zone not loaded' => [[serial => 0, loaded => 'false'], { Serial => undef }],
    'the zero of a zone that is'    => [[serial => 0],                    { Serial => 0 }],
    'a transferred secondary zone'  => [
      [
        expired     => 'false',
        lastRefresh => '2026-12-10T06:00:00',
        nextRefresh => '2026-12-10T07:00:00'
      ],
      {
        Serial      => 2026010101,
        Expired     => 0,
        LastRefresh => '2026-12-10T06:00:00',
        NextRefresh => '2026-12-10T07:00:00'
      }
    ],
  );
  for my $what (sort keys %state) {
    my ($attributes, $expected) = @{ $state{$what} };
    my ($dns) = Local::Canned->client([status(@{$attributes})], server_version => '6.0');
    is_deeply($dns->zone_state($ZONE), $expected, "the state: $what");
  }
  my $bare = [200, '<zonestatus name="example.com" />'];
  my ($dns) = Local::Canned->client([$bare], server_version => '6.0');
  is_deeply($dns->zone_state($ZONE), { Serial => undef }, 'the state: a status that says nothing');
  my $short = [200, '<zonestatus name="example.com" serial="5" />'];
  ($dns) = Local::Canned->client([$short], server_version => '6.0');
  is_deeply(
    $dns->zone_state($ZONE),
    { Serial => 5 },
    'the state: a serial number and nothing about loading'
  );
};

subtest 'a setting that the zone has already, through the API v. 1' => sub {
  my ($dns, $requests) =
    Local::Canned->client([status(suspended => 'true', group => 4)], server_version => '6.0');
  is($dns->update_zone($ZONE, Suspended => 1, Group => 4), undef, 'is no error');
  is_deeply(
    sent($requests),
    ["GET /zonestatus?zone=$ZONE "],
    'and nothing is sent once the zone is read'
  );

  ($dns, $requests) = Local::Canned->client([status()], server_version => '6.0');
  $dns->update_zone($ZONE, Suspended => 0, Group => 0);
  is(scalar @{$requests}, 1, 'for a zone that is not suspended, either');
};

subtest 'one zone on 5.0, which has no request for it' => sub {
  my $list =
      '<zones>'
    . described('zone', name => 'example.net')
    . described('zone', name => 'Example.COM', group => 3)
    . described('zone', name => 'example.org', type  => 'secondary', primaryIP => '192.0.2.53')
    . '</zones>';
  my ($dns, $requests) = Local::Canned->client([[200, $list]], server_version => '5.0');
  is_deeply(
    $dns->zone('example.com'),
    { Type => 'Primary', Group => 3, Suspended => 0 },
    'is found in the list, in any case'
  );
  is_deeply(
    $dns->zone('example.org'),
    { Type => 'Secondary', Group => 0, Suspended => 0, PrimaryIP => '192.0.2.53' },
    'with what the list says of it'
  );
  is_deeply(sent($requests), [('GET /zonelist?listtype=xml ') x 2], 'which is read each time');

  my ($odd, $asked) =
    Local::Canned->client([[200, '<zones />'], [200, '$TTL 3600']], server_version => '5.0');
  my $error = error_of(sub { $odd->zone('example.com') });
  isa_ok($error, 'SimpleDNSPlus::Error::Parse', 'a zone that the server has and does not list');
  is($error->message, q{The server has a zone 'example.com' and leaves it out of its list of zones},
    'says so');
  is_deeply(
    sent($asked),
    ['GET /zonelist?listtype=xml ', 'GET /getzone?zone=example.com '],
    'after asking for it'
  );
};

subtest 'a group for a primary zone whose records the API v. 1 does not give' => sub {
  my ($dns, $requests) = Local::Canned->client(
    [
      status(),
      [200, '<zonegroups><zonegroup id="4" name="Customers" /></zonegroups>'],
      [200, "\r\n"]
    ],
    server_version => '6.0'
  );
  my $error = error_of(sub { $dns->update_zone($ZONE, Group => 4) });
  isa_ok($error, 'SimpleDNSPlus::Error::Parse');
  is($error->message, "The server gave no records for the zone '$ZONE'", 'says so');
  is(scalar(grep { $_->method eq 'POST' } @{$requests}),
    0, 'and the zone is not sent again without them');
};

done_testing;
