use 5.014;
use warnings;

use lib 't/lib';

use JSON::PP ();
use Local::Canned;
use Local::Replay;
use Test::More;

# What the changes to zone groups do with what they are given, and with answers that no
# server was recorded giving. t/58-zone-group-changes.t has everything the servers did
# answer.

# A warning from the code under test is a defect: it is kept and fails the last test.
my @warnings;
local $SIG{__WARN__} = sub { push @warnings, $_[0] };

my $V1_GROUPS = [200, '<zonegroups><zonegroup id="4" name="Customers" /></zonegroups>'];
my $V2_GROUPS = [200, '[{"ID":4,"Name":"Customers"},{"ID":9,"Name":"Staff"}]'];
my $NO_GROUPS = [200, '[]'];
my $DONE      = [204, q{}];

sub error_of {
  my ($code) = @_;
  my $error = eval { $code->(); 1 } ? undef : $@;
  return $error;
}

sub asked {
  my ($requests) = @_;
  return [map { $_->method . q{ } . $_->uri->path_query } @{$requests}];
}

sub sent_groups {
  my ($request) = @_;
  return JSON::PP->new->utf8->decode($request->content);
}

sub is_refused {
  my ($code, $argument, $message, $what) = @_;
  my $error = error_of($code);
  isa_ok($error, 'SimpleDNSPlus::Error::Invalid', $what);
  is($error->argument, $argument, "$what: names the argument");
  is($error->message,  $message,  "$what: says why");
  return;
}

subtest 'what is asked for is checked before anything is sent' => sub {
  my ($dns, $requests) = Local::Canned->client([$NO_GROUPS], server_version => '9.1');
  my %with_id = (
    rename_zone_group => sub { $dns->rename_zone_group($_[0], 'Customers') },
    remove_zone_group => sub { $dns->remove_zone_group($_[0]) },
  );
  my %with_name = (
    add_zone_group    => sub { $dns->add_zone_group($_[0]) },
    rename_zone_group => sub { $dns->rename_zone_group(4, $_[0]) },
  );

  for my $operation (sort keys %with_id) {
    my $call = $with_id{$operation};
    is_refused(
      sub { $call->(undef) },
      'id',
      'The number of the zone group is required',
      "$operation with no number"
    );
    for my $id ('abc', -1, '1.5', q{}, '4 ') {
      is_refused(
        sub { $call->($id) },
        'id',
        "'id' must be the number of a zone group: '$id'",
        "$operation with '$id' for a number"
      );
    }
    isa_ok(
      error_of(sub { $call->([4]) }),
      'SimpleDNSPlus::Error::Invalid',
      "$operation with a reference for a number"
    );
    for my $none (0, '00') {
      is_refused(
        sub { $call->($none) },
        'id',
        '0 is not a zone group: it stands for the zones that are in none',
        "$operation with $none, which some versions take for every zone in no group"
      );
    }
  }

  for my $operation (sort keys %with_name) {
    my $call = $with_name{$operation};
    for my $name (undef, q{}, q{  }, "\t", ['Customers']) {
      is_refused(
        sub { $call->($name) },
        'name',
        'The name of the zone group is required',
        "$operation with nothing for a name"
      );
    }
    is_refused(
      sub { $call->("Two\nlines") },
      'name',
      "The name of a zone group has no control characters: 'Two\nlines'",
      "$operation with a name in two lines"
    );
  }
  is_deeply($requests, [], 'nothing was sent');
};

subtest 'a server from before zone groups' => sub {
  my $replay = Local::Replay->new(server => '5.0');
  my $dns    = $replay->client;
  my %change = (
    add_zone_group    => sub { $dns->add_zone_group('Customers') },
    rename_zone_group => sub { $dns->rename_zone_group(4, 'Customers') },
    remove_zone_group => sub { $dns->remove_zone_group(4) },
  );
  for my $operation (sort keys %change) {
    ok(!$dns->supports($operation), "supports says no to $operation");
    my $error = error_of($change{$operation});
    isa_ok($error, 'SimpleDNSPlus::Error::Unsupported', 'and asking anyway');
    is($error->operation, $operation, 'names the operation');
  }
  is_deeply([grep { $_->uri->path =~ /group/ } $replay->requests],
    [], 'nothing about zone groups reaches the server');
};

subtest 'v1: the number of a new group' => sub {
  my ($dns, $requests) =
    Local::Canned->client([$V1_GROUPS, [200, " 17\r\n"]], server_version => '6.0');
  is($dns->add_zone_group(' Partners '), 17, 'is the one the server answers with');
  is_deeply(
    asked($requests),
    ['GET /zonegrouplist?format=xml', 'POST /addzonegroup'],
    'to a request that has the name in its body, where every version keeps its letters'
  );
  is($requests->[1]->content, 'name=%20Partners%20', 'with the spaces around it');

  for my $answer ('OK - zone group added', q{}, '17 groups', '-1') {
    my ($odd) = Local::Canned->client([$V1_GROUPS, [200, $answer]], server_version => '6.0');
    my $error = error_of(sub { $odd->add_zone_group('Partners') });
    isa_ok($error, 'SimpleDNSPlus::Error::Parse', "an answer of '$answer'");
    is(
      $error->message,
      'The server did not say the number of the new zone group',
      'is not taken for a number'
    );
  }
};

subtest 'v1: a group is named by its number' => sub {
  my $renamed = [200, 'OK - zone group renamed'];
  my ($dns, $requests) = Local::Canned->client([$V1_GROUPS, $renamed], server_version => '6.0');
  is($dns->rename_zone_group('04', 'Partners'), undef, 'a number written with a 0 before it');
  is($requests->[1]->content, 'id=4&name=Partners',    'is sent as the number it is');
};

subtest 'v1: what the server refuses is passed on' => sub {
  my $refusal = [406, 'group name already exists'];
  my ($dns, $requests) = Local::Canned->client([$V1_GROUPS, $refusal], server_version => '6.0');
  my $error = error_of(sub { $dns->add_zone_group('Partners') });
  isa_ok($error, 'SimpleDNSPlus::Error::HTTP', 'a refusal of the server');
  is($error->status, 406, 'with its status');

  my ($down) = Local::Canned->client([[500, 'Out of order']], server_version => '6.0');
  for my $change (
    sub { $down->add_zone_group('Partners') },
    sub { $down->rename_zone_group(4, 'Partners') },
    sub { $down->remove_zone_group(4) }
    )
  {
    isa_ok(error_of($change), 'SimpleDNSPlus::Error::HTTP', 'a list of groups that fails');
  }
};

subtest 'v1: a group is removed once no zone is seen in it' => sub {
  my $zones = [
    200,
    '<zones><zone name="a.example" type="primary" group="4" />'
      . '<zone name="b.example" type="secondary" group="4" />'
      . '<zone name="c.example" type="primary" group="0" /></zones>'
  ];
  my ($dns, $requests) = Local::Canned->client([$V1_GROUPS, $zones], server_version => '6.0');
  is_refused(
    sub { $dns->remove_zone_group(4) },
    'id',
    'The zone group 4 has zones in it (2): delete them or move them out of it first',
    'a group with two of the zones of the server'
  );
  is_deeply(
    asked($requests),
    ['GET /zonegrouplist?format=xml', 'GET /zonelist?listtype=xml'],
    'is not removed, since this API would remove the zones with it'
  );
};

subtest 'v2: the number of a new group' => sub {
  my ($dns, $requests) = Local::Canned->client([$NO_GROUPS, $DONE], server_version => '9.1');
  is($dns->add_zone_group('Customers'), 1, 'the first group of a server is 1');
  is_deeply(sent_groups($requests->[1]), [{ ID => 1, Name => 'Customers' }], 'and is sent as that');

  my $unordered =
    [200, '[{"ID":12,"Name":"Twelve"},{"ID":3,"Name":"Three"},{"ID":7,"Name":"Seven"}]'];
  ($dns, $requests) = Local::Canned->client([$unordered, $DONE], server_version => '9.1');
  is($dns->add_zone_group('Partners'), 13, 'a later one is one more than the highest there is');
  is_deeply(
    [map { $_->{ID} } @{ sent_groups($requests->[1]) }],
    [12, 3, 7, 13],
    'and goes after the others, which stay in their order'
  );
  like($requests->[1]->content, qr/"ID":13,/, 'its number is sent as a number');
};

subtest 'v2: what a group has is sent back as it came' => sub {
  my $groups = '[{"ID":4,"Name":"Customers","Shared":true,"More":{"Hidden":false,"Tags":[null]}},'
    . '{"ID":9,"Name":"Staff","Shared":false}]';
  my %change = (
    'a group is added'   => sub { $_[0]->add_zone_group('Partners') },
    'a group is renamed' => sub { $_[0]->rename_zone_group(9, 'Everyone') },
    'a group is removed' => sub { $_[0]->remove_zone_group(9) },
  );
  for my $when (sort keys %change) {
    my ($dns, $requests) =
      Local::Canned->client([[200, $groups], $NO_GROUPS, $DONE], server_version => '9.1');
    $change{$when}->($dns);
    my ($kept) = @{ sent_groups($requests->[-1]) };
    is($requests->[-1]->method, 'PUT', "when $when, the groups are sent");
    ok(JSON::PP::is_bool($kept->{Shared}) && $kept->{Shared}, 'with what is true still true');
    ok(JSON::PP::is_bool($kept->{More}{Hidden}) && !$kept->{More}{Hidden},
      'and what is false, false');
    is_deeply($kept->{More}{Tags}, [undef], 'at any depth');
  }

  my ($dns, $requests) = Local::Canned->client([[200, $groups], $DONE], server_version => '9.1');
  $dns->rename_zone_group(9, 'Everyone');
  my (undef, $renamed) = @{ sent_groups($requests->[1]) };
  is($renamed->{Name}, 'Everyone', 'a group that is renamed has its new name');
  ok(JSON::PP::is_bool($renamed->{Shared}), 'and the rest of what it had');
};

subtest 'v2: changes that are not sent' => sub {
  my ($dns, $requests) = Local::Canned->client([$V2_GROUPS], server_version => '9.1');
  is_refused(
    sub { $dns->add_zone_group('STAFF') },
    'name',
    q{There is a zone group called 'Staff' already: 9},
    'a name that is taken'
  );
  is_refused(
    sub { $dns->rename_zone_group(4, 'staff') },
    'name',
    q{There is a zone group called 'Staff' already: 9},
    'the name of another group'
  );
  is_refused(
    sub { $dns->rename_zone_group(5, 'Partners') },
    'id',
    'There is no zone group 5',
    'a group to rename that is not there'
  );
  is_refused(
    sub { $dns->remove_zone_group(5) },
    'id',
    'There is no zone group 5',
    'a group to remove that is not there'
  );
  is($dns->rename_zone_group(4, 'Customers'), undef, 'the name a group has is not an error');
  is_deeply(
    asked($requests),
    [('GET /v2/zonegroups') x 5],
    'the groups were read each time, and no more'
  );

  my $zones = [200, '[{"Name":"a.example","Type":"primary"}]'];
  ($dns, $requests) = Local::Canned->client([$V2_GROUPS, $zones], server_version => '9.1');
  is_refused(
    sub { $dns->remove_zone_group(9) },
    'id',
    'The zone group 9 has zones in it (1): delete them or move them out of it first',
    'a group with a zone'
  );
  is_deeply(asked($requests), ['GET /v2/zonegroups', 'GET /v2/zones?group=9'], 'is not removed');
};

subtest 'v2: what the server refuses is passed on' => sub {
  my $refusal =
    [400, 'Failed to parse zone groups: An item with the same key has already been added.'];
  my ($dns) = Local::Canned->client([$V2_GROUPS, $refusal], server_version => '9.1');
  my $error = error_of(sub { $dns->add_zone_group('Partners') });
  isa_ok($error, 'SimpleDNSPlus::Error::HTTP', 'a refusal of the server');
  is($error->status, 400, 'with its status');

  my ($broken) = Local::Canned->client([[200, '{"ID":4}']], server_version => '9.1');
  for my $change (
    sub { $broken->add_zone_group('Partners') },
    sub { $broken->rename_zone_group(4, 'Partners') },
    sub { $broken->remove_zone_group(4) }
    )
  {
    is(
      error_of($change)->message,
      'The answer to GET /v2/zonegroups is not a list',
      'groups that are not a list are not sent back'
    );
  }
};

is_deeply(\@warnings, [], 'nothing warned');

done_testing;
