use 5.014;
use warnings;

use lib 't/lib';

use Local::Replay;
use Test::More;

use SimpleDNSPlus::ZoneFile;

# Making, reading, changing and removing zones, against what each server answered when the
# module itself did all of this to it. tools/lib/Capture/Module/Zones.pm made the
# recording, and this makes the same calls in the same order: a step added, removed or
# moved there has to be here too.

my $ZONE           = 'capture-module.test';
my $GROUP_ZONE     = 'capture-module-grp.test';
my $SECONDARY_ZONE = 'capture-module-sec.test';
my $UNKNOWN        = 'capture-module-none.test';
my $PRIMARY_IP     = '192.0.2.200';
my $OTHER_IP       = '192.0.2.201';
my $NO_SUCH_GROUP  = 99_999;

# The day the recording told the module it was, which is in the zones it made.
my $DAY = '20260101';

# How a client is made for each recording, and what the server it is of can do: 5.0 has
# no status of a zone, no suspending and no list of zone groups, where it took the number 7
# for one.
my %V1_SERVER = (
  '5.0' => { client => [],            group     => 7 },
  '5.1' => { client => [],            is_recent => 1 },
  '5.2' => { client => [],            is_recent => 1 },
  '5.3' => { client => [],            is_recent => 1 },
  '6.0' => { client => [],            is_recent => 1 },
  '8.0' => { client => [api => 'v1'], is_recent => 1 },
);

sub error_of {
  my ($code) = @_;
  my $error = eval { $code->(); 1 } ? undef : $@;
  return $error;
}

# What was asked of the server since the last time this was called.
sub asked_since {
  my ($replay, $mark) = @_;
  my @requests = $replay->requests;
  my @new      = @requests[${$mark} .. $#requests];
  ${$mark} = @requests;
  return [map { $_->method . q{ } . $_->uri->path } @new];
}

sub form_of {
  my ($request) = @_;
  return { Local::Replay::pairs($request->content) };
}

sub records_of {
  my ($text) = @_;
  my $file = SimpleDNSPlus::ZoneFile->parse(zone => $ZONE, text => $text);
  return [map { join q{ }, $_->name, $_->type, $_->data } $file->records];
}

sub is_not_found {
  my ($code, $what) = @_;
  my $error = error_of($code);
  isa_ok($error, 'SimpleDNSPlus::Error::HTTP', $what);
  is($error->status, 404, "$what: with the server's own 404");
  return;
}

#
# Through the API v. 1
#

sub v1_zone_that_is_not_there {
  my ($dns, $server, $asked) = @_;
  is_not_found(sub { $dns->zone($UNKNOWN) }, 'the settings of a zone that is not there');
  is_deeply(
    $asked->(),
    $server->{is_recent} ? ['GET /zonestatus'] : ['GET /zonelist', 'GET /getzone'],
    'asked for in the way the version has'
  );
  is_not_found(sub { $dns->update_zone($UNKNOWN, Group => 1) }, 'changing it');
  is_not_found(sub { $dns->delete_zone($UNKNOWN) },             'deleting it');
  return if !$server->{is_recent};
  is_not_found(sub { $dns->zone_state($UNKNOWN) },   'its state');
  is_not_found(sub { $dns->suspend_zone($UNKNOWN) }, 'suspending it');
  is_not_found(sub { $dns->resume_zone($UNKNOWN) },  'resuming it');
  return;
}

sub v1_new_primary_zone {
  my ($dns, $replay, $server, $asked) = @_;
  $asked->();
  is($dns->create_zone($ZONE), undef, 'a primary zone is made');
  my $look_up = $server->{is_recent} ? 'GET /zonestatus' : 'GET /getzone';
  is_deeply(
    $asked->(),
    [$look_up, 'GET /status', 'POST /updatezone'],
    'after a look for the zone, with the name of the server, as a form'
  );
  my $form = form_of(($replay->requests)[-1]);
  is_deeply([sort keys %{$form}], [qw(data zone)], 'the form has the zone and its records');
  like($form->{data}, qr/ [(] ${DAY}01 10800 3600 1209600 3600 [)]\r\n/, 'made on the day it is');

  is_deeply($dns->zone($ZONE), { Type => 'Primary', Group => 0, Suspended => 0 }, 'its settings');
  is_deeply($dns->zone_state($ZONE), { Serial => "${DAY}01" },                    'its state')
    if $server->{is_recent};

  my $text = $dns->request(GET => '/getzone', query => { zone => $ZONE })->text;
  $server->{records} = $text;
  my ($host) = $text =~ /(sdnsp\d)[.]/;
  is_deeply(
    records_of($text),
    ["$ZONE SOA $host. nobody.invalid. ${DAY}01 10800 3600 1209600 3600", "$ZONE NS $host."],
    'its records are the two that the API v. 2 gives a new zone'
  );
  is_deeply(
    [grep { $_->{Name} eq $ZONE } $dns->zones],
    [{ Name => $ZONE, Type => 'primary', Group => 0, Suspended => 0 }],
    'and it is in the list'
  );

  $asked->();
  my $error = error_of(sub { $dns->create_zone($ZONE, Group => $server->{group} // 1) });
  isa_ok($error, 'SimpleDNSPlus::Error::Invalid', 'making it again');
  is($error->argument, 'zone',                            'names the zone');
  is($error->message,  "The zone '$ZONE' already exists", 'says why');
  is_deeply($asked->(), [$look_up], 'and sends nothing after the look');
  is_deeply($dns->zone($ZONE), { Type => 'Primary', Group => 0, Suspended => 0 },
    'it is as it was');
  return;
}

sub v1_new_zones_with_settings {
  my ($dns, $replay, $server, $asked) = @_;
  my $group = $server->{group};
  $asked->();
  if ($server->{is_recent}) {
    is($dns->create_zone($GROUP_ZONE, Group => $group, Suspended => 1),
      undef, 'a suspended zone in a group');
    is_deeply(
      $asked->(),
      [
        'GET /zonestatus',
        'GET /zonegrouplist',
        'GET /status',
        'POST /updatezone',
        'POST /suspendzone'
      ],
      'is made, once the group is known to be there, and suspended next'
    );
  }
  else {
    is($dns->create_zone($GROUP_ZONE, Group => $group), undef, 'a zone in a group');
    is_deeply(
      $asked->(),
      ['GET /getzone', 'GET /status', 'POST /updatezone'],
      'with no look at the groups'
    );
  }
  is_deeply(
    $dns->zone($GROUP_ZONE),
    { Type => 'Primary', Group => $group, Suspended => $server->{is_recent} ? 1 : 0 },
    'its settings'
  );

  $asked->();
  my @secondary = (Type => 'secondary', PrimaryIP => $PRIMARY_IP, Group => $group);
  is($dns->create_zone($SECONDARY_ZONE, @secondary), undef, 'a secondary zone');
  is($asked->()->[-1], 'POST /updatezone',                  'is made by the same command');
  is_deeply(
    form_of(($replay->requests)[-1]),
    { zone => $SECONDARY_ZONE, masterip => $PRIMARY_IP, zonegroup => $group },
    'with the address in the place of records'
  );
  is_deeply(
    $dns->zone($SECONDARY_ZONE),
    { Type => 'Secondary', Group => $group, Suspended => 0, PrimaryIP => $PRIMARY_IP },
    'its settings'
  );
  return if !$server->{is_recent};

  my $state = $dns->zone_state($SECONDARY_ZONE);
  is_deeply(
    [sort keys %{$state}],
    [qw(Expired LastRefresh NextRefresh Serial)],
    'the state of a secondary zone has its transfers'
  );
  is($state->{Serial},  undef, 'and no serial number before the first one');
  is($state->{Expired}, 1,     'which makes it expired');
  like(
    $state->{LastRefresh},
    qr/\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d/,
    'the times are as the server writes them'
  );
  return;
}

sub v1_group_of_a_primary_zone {
  my ($dns, $replay, $server, $asked) = @_;
  my $group    = $server->{group};
  my @read     = $server->{is_recent} ? ('GET /zonestatus')    : ('GET /zonelist');
  my @check    = $server->{is_recent} ? ('GET /zonegrouplist') : ();
  my $file     = sub { return $dns->request(GET => '/getzone', query => { zone => $ZONE })->text };
  my $before   = $server->{records};
  my %settings = (Type => 'Primary', Group => $group, Suspended => 0);

  $asked->();
  is($dns->update_zone($ZONE, Group => $group), undef, 'a primary zone is put in a group');
  is_deeply(
    $asked->(),
    [@read, @check, 'GET /getzone', 'POST /updatezone'],
    'by sending it again with its own records'
  );
  my $form = form_of(($replay->requests)[-1]);
  is_deeply($form, { zone => $ZONE, data => $before, zonegroup => $group }, 'as they were read');
  is_deeply($dns->zone($ZONE), \%settings,                                  'it is in the group');
  is($file->(), $before, 'with the records it had');
  is_deeply($dns->zone_state($ZONE), { Serial => "${DAY}01" }, 'and the serial number it had')
    if $server->{is_recent};

  if ($server->{is_recent}) {
    $asked->();
    $dns->update_zone($ZONE, Suspended => 1);
    is_deeply($asked->(), ['GET /zonestatus', 'POST /suspendzone'], 'suspended by its settings');
    is_deeply($dns->zone($ZONE), { %settings, Suspended => 1 },     'it is suspended');
  }

  # Sent again, a suspended zone is resumed by 5.2 and left as it was by 5.1, 6.0 and 8.0.
  $asked->();
  $dns->update_zone($ZONE, Group => 0);
  is_deeply(
    $asked->(),
    [@read, 'GET /getzone', 'POST /updatezone', $server->{is_recent} ? 'POST /suspendzone' : ()],
    'taken out of the group, with no look for a group and a suspended zone suspended again'
  );
  is_deeply(
    $dns->zone($ZONE),
    { %settings, Group => 0, Suspended => $server->{is_recent} ? 1 : 0 },
    'it is in no group, and in the state it was in'
  );

  if ($server->{is_recent}) {
    $asked->();
    $dns->update_zone($ZONE, Suspended => 0);
    is_deeply($asked->(), ['GET /zonestatus', 'POST /resumezone'], 'resumed by its settings');
    is_deeply($dns->zone($ZONE), { %settings, Group => 0 },        'it is resumed');
  }

  $asked->();
  $dns->update_zone($ZONE, Group => 0);
  is_deeply($asked->(), \@read, 'a setting that is what it was changes nothing');

  my $error = error_of(sub { $dns->update_zone($ZONE, PrimaryIP => $OTHER_IP) });
  isa_ok($error, 'SimpleDNSPlus::Error::Invalid', 'an address for a primary zone');
  is($error->argument, 'PrimaryIP', 'names the setting');
  is($error->message,  q{'PrimaryIP' is for a secondary zone, and this one is primary}, 'says why');
  is_deeply($asked->(), \@read, 'and nothing is sent');
  return;
}

sub v1_settings_of_a_secondary_zone {
  my ($dns, $replay, $server, $asked) = @_;
  my $group    = $server->{group};
  my %settings = (Type => 'Secondary', Group => $group, Suspended => 0, PrimaryIP => $OTHER_IP);

  $asked->();
  $dns->update_zone($SECONDARY_ZONE, PrimaryIP => $OTHER_IP);
  is($asked->()->[-1], 'POST /updatezone', 'another address for a secondary zone');
  is_deeply(
    form_of(($replay->requests)[-1]),
    { zone => $SECONDARY_ZONE, masterip => $OTHER_IP, zonegroup => $group },
    'is sent with the group it has, which it would lose'
  );
  is_deeply($dns->zone($SECONDARY_ZONE), \%settings, 'the address changed and the group did not');
  return if !$server->{is_recent};

  $asked->();
  $dns->update_zone($SECONDARY_ZONE, Group => 0, Suspended => 1);
  is_deeply(
    $asked->(),
    ['GET /zonestatus', 'POST /updatezone', 'POST /suspendzone'],
    'two settings at once, in two requests'
  );
  is_deeply($dns->zone($SECONDARY_ZONE), { %settings, Group => 0, Suspended => 1 }, 'both changed');

  $asked->();
  $dns->update_zone($SECONDARY_ZONE, Group => $group);
  is_deeply(
    $asked->(),
    ['GET /zonestatus', 'GET /zonegrouplist', 'POST /updatezone', 'POST /suspendzone'],
    'a suspended zone that is sent again is suspended again'
  );
  is_deeply($dns->zone($SECONDARY_ZONE), { %settings, Suspended => 1 }, 'so it stays suspended');
  return;
}

sub v1_suspending {
  my ($dns, $asked) = @_;
  my %settings = (Type => 'Primary', Group => 0, Suspended => 0);
  $asked->();
  is($dns->suspend_zone($ZONE), undef, 'a zone is suspended');
  is_deeply($asked->(), ['POST /suspendzone'], 'with a form');
  is_deeply(
    [map { $_->{Name} } $dns->zones(suspended => 1)],
    [$ZONE, $GROUP_ZONE, $SECONDARY_ZONE],
    'and is among the suspended ones'
  );
  is($dns->suspend_zone($ZONE), undef, 'suspending it again is not an error');
  is_deeply($dns->zone($ZONE), { %settings, Suspended => 1 }, 'it is suspended');
  is($dns->resume_zone($ZONE), undef, 'it is resumed');
  is($dns->resume_zone($ZONE), undef, 'resuming it again is not an error');
  is_deeply($dns->zone($ZONE), \%settings, 'it is resumed');
  return;
}

sub v1_group_that_is_not_there {
  my ($dns, $server, $asked) = @_;
  $asked->();
  my $error = error_of(sub { $dns->create_zone($UNKNOWN, Group => $NO_SUCH_GROUP) });
  if (!$server->{is_recent}) {
    is($error, undef, '5.0 cannot be asked for its groups, so the zone is made in any');
    is($dns->zone($UNKNOWN)->{Group}, $NO_SUCH_GROUP, 'as the server takes it');
    return;
  }
  isa_ok($error, 'SimpleDNSPlus::Error::Invalid', 'a zone for a group that is not there');
  is($error->argument, 'Group',                                 'names the setting');
  is($error->message,  "There is no zone group $NO_SUCH_GROUP", 'says why');
  is_deeply($asked->(), ['GET /zonestatus', 'GET /zonegrouplist'], 'and is not sent');
  is_not_found(sub { $dns->zone($UNKNOWN) }, 'so no zone was made');
  return;
}

sub v1_deleting {
  my ($dns, $server, $asked) = @_;
  $asked->();
  is($dns->delete_zone($ZONE), undef, 'a zone is deleted');
  is_deeply($asked->(), ['POST /removezone'], 'with a form');
  is_not_found(sub { $dns->zone($ZONE) }, 'it is gone');
  $dns->delete_zone($_) for $GROUP_ZONE, $SECONDARY_ZONE;
  my @remaining = map { $_->{Name} } $dns->zones;
  is_deeply(\@remaining, $server->{is_recent} ? [] : [$UNKNOWN], 'and so are the others');
  return;
}

for my $name (sort keys %V1_SERVER) {
  subtest "through the API v. 1 of $name" => sub {
    my %server = %{ $V1_SERVER{$name} };
    my $replay = Local::Replay->new(server => $name, group => 'module-zones-v1');
    my $dns    = $replay->client(@{ $server{client} });
    my $mark   = 0;
    my $asked  = sub { return asked_since($replay, \$mark) };
    $dns->{today} = $DAY;

    is($dns->api, 'v1', 'the API in use');
    like($dns->server_version, qr{\A\Q$name\E[.]}, 'the version of the server');
    $asked->();
    v1_zone_that_is_not_there($dns, \%server, $asked);
    v1_new_primary_zone($dns, $replay, \%server, $asked);
    ($server{group}) = map { $_->{ID} } $dns->zone_groups if $server{is_recent};
    v1_new_zones_with_settings($dns, $replay, \%server, $asked);
    v1_group_of_a_primary_zone($dns, $replay, \%server, $asked);
    v1_settings_of_a_secondary_zone($dns, $replay, \%server, $asked);
    v1_suspending($dns, $asked) if $server{is_recent};
    v1_group_that_is_not_there($dns, \%server, $asked);
    v1_deleting($dns, \%server, $asked);
    is_deeply([$replay->unanswered], [], 'every request was one the server was recorded answering');
  };
}

#
# Through the API v. 2
#

sub body_of {
  my ($request) = @_;
  return $request->content;
}

sub v2_zone_that_is_not_there {
  my ($dns, $asked) = @_;
  is_not_found(sub { $dns->zone($UNKNOWN) }, 'the settings of a zone that is not there');
  is_deeply($asked->(), ["GET /v2/zones/$UNKNOWN"], 'asked for');
  is_not_found(sub { $dns->update_zone($UNKNOWN, Group => 1) }, 'changing it');
  is_deeply($asked->(), ["GET /v2/zones/$UNKNOWN"], 'stops at reading it');
  is_not_found(sub { $dns->delete_zone($UNKNOWN) },  'deleting it');
  is_not_found(sub { $dns->zone_state($UNKNOWN) },   'its state');
  is_not_found(sub { $dns->suspend_zone($UNKNOWN) }, 'suspending it');
  is_not_found(sub { $dns->resume_zone($UNKNOWN) },  'resuming it');
  return;
}

sub v2_new_zones {
  my ($dns, $replay, $asked) = @_;
  $asked->();
  is($dns->create_zone($ZONE), undef, 'a primary zone is made');
  is_deeply($asked->(), ["GET /v2/zones/$ZONE", "PUT /v2/zones/$ZONE"], 'after a look for it');
  is(body_of(($replay->requests)[-1]), '{"Type":"Primary"}', 'with its type for settings');
  is_deeply($dns->zone($ZONE), { Type => 'Primary', Group => 0, Suspended => 0 }, 'its settings');
  my $serial = $dns->zone_state($ZONE)->{Serial};
  like($serial, qr/\A\d{8}01\z/, 'its state is its serial number, of the day it was made');

  my $text = $dns->request(GET => ['v2', 'zones', $ZONE, 'masterfile'])->text;
  my ($host) = $text =~ /(sdnsp\d)[.]/;
  is_deeply(
    records_of($text),
    ["$ZONE SOA $host. nobody.invalid. $serial 10800 3600 1209600 3600", "$ZONE NS $host."],
    'its records are the two that the server gives a new zone'
  );
  is_deeply(
    [grep { $_->{Name} eq $ZONE } $dns->zones],
    [{ Name => $ZONE, Type => 'primary', Suspended => 0 }],
    'and it is in the list'
  );

  $asked->();
  my $error = error_of(sub { $dns->create_zone($ZONE, Group => 1) });
  isa_ok($error, 'SimpleDNSPlus::Error::Invalid', 'making it again');
  is($error->argument, 'zone',                            'names the zone');
  is($error->message,  "The zone '$ZONE' already exists", 'says why');
  is_deeply($asked->(), ["GET /v2/zones/$ZONE"], 'and sends nothing after the look');
  is_deeply($dns->zone($ZONE), { Type => 'Primary', Group => 0, Suspended => 0 },
    'it is as it was');

  my ($group) = map { $_->{ID} } $dns->zone_groups;
  $dns->create_zone($GROUP_ZONE, Group => $group, Suspended => 1);
  is(
    body_of(($replay->requests)[-1]),
    qq({"Group":$group,"Suspended":true,"Type":"Primary"}),
    'a suspended zone in a group is made in one request, in the words of JSON'
  );
  is_deeply(
    $dns->zone($GROUP_ZONE),
    { Type => 'Primary', Group => $group, Suspended => 1 },
    'its settings'
  );

  $dns->create_zone(
    $SECONDARY_ZONE,
    Type      => 'secondary',
    PrimaryIP => $PRIMARY_IP,
    Group     => $group
  );
  is(
    body_of(($replay->requests)[-1]),
    qq({"Group":$group,"PrimaryIP":"$PRIMARY_IP","Type":"Secondary"}),
    'a secondary zone, with the type as the settings write it'
  );
  is_deeply(
    $dns->zone($SECONDARY_ZONE),
    { Type => 'Secondary', Group => $group, Suspended => 0, PrimaryIP => $PRIMARY_IP },
    'its settings'
  );
  is_deeply(
    $dns->zone_state($SECONDARY_ZONE),
    {
      Serial      => undef,
      Expired     => 1,
      LastRefresh => '1970-01-01T00:00:00',
      NextRefresh => '0001-01-01T00:00:00',
    },
    'its state has its transfers, and no serial number before the first one'
  );
  return { group => $group, records => $text, serial => $serial };
}

sub v2_settings_of_a_primary_zone {
  my ($dns, $replay, $asked, $made) = @_;
  my $file     = sub { return $dns->request(GET => ['v2', 'zones', $ZONE, 'masterfile'])->text };
  my $group    = $made->{group};
  my %settings = (Type => 'Primary', Group => $group, Suspended => 0);

  $asked->();
  is($dns->update_zone($ZONE, Group => $group), undef, 'a primary zone is put in a group');
  is_deeply(
    $asked->(),
    ["GET /v2/zones/$ZONE", "PUT /v2/zones/$ZONE"],
    'by reading its settings and sending them back'
  );
  is(body_of(($replay->requests)[-1]), qq({"Group":$group,"Type":"Primary"}), 'with the change');
  is_deeply($dns->zone($ZONE), \%settings, 'it is in the group');
  is($file->(),                         $made->{records}, 'with the records it had');
  is($dns->zone_state($ZONE)->{Serial}, $made->{serial},  'and the serial number it had');

  $dns->update_zone($ZONE, Suspended => 1);
  is(
    body_of(($replay->requests)[-1]),
    qq({"Group":$group,"Suspended":true,"Type":"Primary"}),
    'suspended by its settings, the group goes back with it'
  );
  is_deeply($dns->zone($ZONE), { %settings, Suspended => 1 }, 'it is suspended, in its group');

  $dns->update_zone($ZONE, Group => 0);
  is(
    body_of(($replay->requests)[-1]),
    '{"Group":0,"Suspended":true,"Type":"Primary"}',
    'taken out of the group, it is sent back suspended'
  );
  is_deeply(
    $dns->zone($ZONE),
    { %settings, Group => 0, Suspended => 1 },
    'it is in no group, suspended'
  );

  $dns->update_zone($ZONE, Suspended => 0);
  is_deeply($dns->zone($ZONE), { %settings, Group => 0 }, 'resumed by its settings');
  is($dns->update_zone($ZONE, Group => 0), undef, 'a setting that is what it was is no error');

  $asked->();
  my $error = error_of(sub { $dns->update_zone($ZONE, PrimaryIP => $OTHER_IP) });
  isa_ok($error, 'SimpleDNSPlus::Error::Invalid', 'an address for a primary zone');
  is($error->argument, 'PrimaryIP', 'names the setting');
  is_deeply($asked->(), ["GET /v2/zones/$ZONE"], 'and nothing is sent after the settings are read');
  return;
}

sub v2_settings_of_a_secondary_zone {
  my ($dns, $replay, $group) = @_;
  my %settings = (Type => 'Secondary', Group => $group, Suspended => 0, PrimaryIP => $OTHER_IP);
  $dns->update_zone($SECONDARY_ZONE, PrimaryIP => $OTHER_IP);
  is(
    body_of(($replay->requests)[-1]),
    qq({"Group":$group,"PrimaryIP":"$OTHER_IP","Type":"Secondary"}),
    'another address for a secondary zone goes with the settings it has'
  );
  is_deeply($dns->zone($SECONDARY_ZONE), \%settings, 'the address changed and the group did not');

  $dns->update_zone($SECONDARY_ZONE, Group => 0, Suspended => 1);
  is_deeply(
    $dns->zone($SECONDARY_ZONE),
    { %settings, Group => 0, Suspended => 1 },
    'two settings at once'
  );
  $dns->update_zone($SECONDARY_ZONE, Group => $group);
  is_deeply(
    $dns->zone($SECONDARY_ZONE),
    { %settings, Suspended => 1 },
    'a suspended zone stays suspended'
  );
  return;
}

sub v2_default_ttl {
  my ($dns, $replay, $group) = @_;
  my %settings = (Type => 'Primary', Group => 0, Suspended => 0, DefaultTTL => 7200);
  $dns->update_zone($ZONE, DefaultTTL => 7200);
  is(
    body_of(($replay->requests)[-1]),
    '{"DefaultTTL":7200,"Type":"Primary"}',
    'a default TTL is set'
  );
  is_deeply($dns->zone($ZONE), \%settings, 'and is among the settings from then on');
  $dns->update_zone($ZONE, Group => $group);
  is_deeply($dns->zone($ZONE), { %settings, Group => $group }, 'another change leaves it there');
  $dns->update_zone($ZONE, Group => 0);
  return;
}

sub v2_suspending {
  my ($dns, $asked) = @_;
  $asked->();
  is($dns->suspend_zone($ZONE), undef, 'a zone is suspended');
  is_deeply($asked->(), ["POST /v2/zones/$ZONE/suspend"], 'by its own request');
  is_deeply(
    [map { $_->{Name} } $dns->zones(suspended => 1)],
    [$ZONE, $GROUP_ZONE, $SECONDARY_ZONE],
    'and is among the suspended ones'
  );
  is($dns->suspend_zone($ZONE),      undef, 'suspending it again is not an error');
  is($dns->zone($ZONE)->{Suspended}, 1,     'it is suspended');
  is($dns->resume_zone($ZONE),       undef, 'it is resumed');
  is_deeply($asked->()->[-1], "POST /v2/zones/$ZONE/resume", 'by its own request');
  is($dns->resume_zone($ZONE),       undef, 'resuming it again is not an error');
  is($dns->zone($ZONE)->{Suspended}, 0,     'it is resumed');
  return;
}

sub v2_ending {
  my ($dns, $asked) = @_;
  my $error = error_of(sub { $dns->create_zone($UNKNOWN, Group => $NO_SUCH_GROUP) });
  isa_ok($error, 'SimpleDNSPlus::Error::HTTP', 'a zone for a group that is not there');
  is($error->status, 400, 'is refused by the server');
  like($error->message, qr/: Unknown zone group ID\z/, 'which says why');
  is_not_found(sub { $dns->zone($UNKNOWN) }, 'so no zone was made');

  $asked->();
  is($dns->delete_zone($ZONE), undef, 'a zone is deleted');
  is_deeply($asked->(), ["DELETE /v2/zones/$ZONE"], 'by its own request');
  is_not_found(sub { $dns->zone($ZONE) }, 'it is gone');
  $dns->delete_zone($_) for $GROUP_ZONE, $SECONDARY_ZONE;
  is_deeply([$dns->zones], [], 'and so are the others');
  return;
}

for my $name (qw(8.0 9.1)) {
  subtest "through the API v. 2 of $name" => sub {
    my $replay = Local::Replay->new(server => $name, group => 'module-zones-v2');
    my $dns    = $replay->client(api => 'v2');
    my $mark   = 0;
    my $asked  = sub { return asked_since($replay, \$mark) };

    v2_zone_that_is_not_there($dns, $asked);
    my $made  = v2_new_zones($dns, $replay, $asked);
    my $group = $made->{group};
    v2_settings_of_a_primary_zone($dns, $replay, $asked, $made);
    v2_settings_of_a_secondary_zone($dns, $replay, $group);
    v2_default_ttl($dns, $replay, $group);
    v2_suspending($dns, $asked);
    v2_ending($dns, $asked);
    is_deeply([$replay->unanswered], [], 'every request was one the server was recorded answering');
  };
}

done_testing;
