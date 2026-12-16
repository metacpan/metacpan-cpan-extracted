use 5.014;
use warnings;

use lib 't/lib';

use JSON::PP ();
use Local::Replay;
use Local::ZoneFiles;
use Test::More;

use SimpleDNSPlus::ZoneFile;

# Reading and replacing a zone as a zone file, against what each server answered when the
# module itself did all of this to it. tools/lib/Capture/Module/ZoneFiles.pm made the
# recording, and this makes the same calls in the same order: a step added, removed or
# moved there has to be here too.

my $ZONE           = 'capture-module-file.test';
my $SECONDARY_ZONE = 'capture-module-filesec.test';
my $UNKNOWN        = 'capture-module-nofile.test';
my $PRIMARY_IP     = '192.0.2.200';
my $FILES          = 'Local::ZoneFiles';
my $FIRST_SERIAL   = $FILES->first_serial;

# What the server of each recording can do. 5.0 has no status of a zone and suspends
# none. Before 6.0 a server stores no versions of a zone, keeps only ASCII in a comment,
# and gives back the zone file it was sent as it was sent.
my %SERVER = (
  '5.0' => {},
  '5.1' => { is_recent => 1 },
  '5.2' => { is_recent => 1 },
  '5.3' => { is_recent => 1 },
  '6.0' => { is_recent => 1, is_modern => 1 },
  '8.0' => { is_recent => 1, is_modern => 1 },
  '9.1' => { is_recent => 1, is_modern => 1 },
);

# How each API is asked for the same things.
my %WAY = (
  v1 => {
    file    => 52,
    read    => sub { return 'GET /getzone' },
    version => sub { return 'GET /getzoneversion' },
    send    => sub { return 'POST /updatezone' },
    look_up => sub { return $_[1]{is_recent} ? 'GET /zonestatus' : 'GET /zonelist' },
    suspend => sub { return 'POST /suspendzone' },
    sent    => sub { return { Local::Replay::pairs($_[0]->content) }->{data} },
    group   => sub { return { Local::Replay::pairs($_[0]{body}) }->{zonegroup} },
  },
  v2 => {
    file    => 53,
    read    => sub { return "GET /v2/zones/$_[0]/masterfile" },
    version => sub { return "GET /v2/zones/$_[0]/masterfile" },
    send    => sub { return "PUT /v2/zones/$_[0]/masterfile" },
    look_up => sub { return "GET /v2/zones/$_[0]" },
    sent    => sub { return Encode::decode('UTF-8', $_[0]->content) },
    group   => sub { return JSON::PP->new->decode($_[0]{body})->{Group} },
  },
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

sub is_not_found {
  my ($code, $what) = @_;
  my $error = error_of($code);
  isa_ok($error, 'SimpleDNSPlus::Error::HTTP', $what);
  is($error->status, 404, "$what: with the server's own 404");
  return;
}

# The records of a zone file in an order that does not depend on the server's.
sub records_of {
  my ($file) = @_;
  my @records = map {
    join q{ }, $_->name, $_->ttl // $file->default_ttl, $_->type, $_->data, $_->comment // q{-}
  } $file->records;
  return [sort @records];
}

sub serial_of {
  my ($file) = @_;
  return (split q{ }, $file->soa->data)[2];
}

# The number of the zone group that the recording was made with, which the module was
# given then and has to be given again.
sub group_of {
  my ($replay, $way) = @_;
  my ($moved) = grep { $_->{label} eq 'put the zone in a group' && $_->{request}{method} ne 'GET' }
    $replay->exchanges;
  return $way->{group}->($moved->{request});
}

sub zone_that_is_not_there {
  my ($dns, $way, $asked) = @_;
  is_not_found(sub { $dns->zone_file($UNKNOWN) }, 'the zone file of a zone that is not there');
  is_deeply($asked->(), [$way->{read}->($UNKNOWN)], 'asked for in the way of the API');
  return;
}

sub zone_made_of_a_zone_file {
  my ($dns, $replay, $way, $server, $asked) = @_;
  my $text    = $FILES->written_by_hand($ZONE);
  my $written = SimpleDNSPlus::ZoneFile->parse(zone => $ZONE, text => $text);

  is($dns->set_zone_file($ZONE, $text), undef, 'a zone file for a zone that is not there');
  is_deeply(
    $asked->(),
    ['GET /v2/statistics', $way->{look_up}->($ZONE, $server), $way->{send}->($ZONE)],
    'is sent after a look at the server and one for the zone'
  );
  my $sent = $way->{sent}->(($replay->requests)[-1]);
  is($sent, $written->as_string, 'in the layout of this module and not as it was written');
  unlike($sent, qr/written by hand|ORIGIN|1h/, 'so with nothing a server may not understand');

  my $file = $dns->zone_file($ZONE);
  isa_ok($file, 'SimpleDNSPlus::ZoneFile', 'the zone file of the zone it made');
  is_deeply($asked->(),        [$way->{read}->($ZONE)], 'is read with one request');
  is_deeply(records_of($file), records_of($written),    'and has the records that were written');
  is($file->zone, $ZONE, 'for the zone');
  if ($server->{is_modern}) {
    like("$file", qr/; Serial number/, 'as text it is in the layout of the server');
  }
  else {
    is("$file", $sent, 'as text it is what was sent, which this version gives back');
  }

  my $zone = $dns->zone($ZONE);
  is_deeply(
    [@{$zone}{qw(Type Group Suspended)}],
    ['Primary', 0, 0],
    'the zone is a primary one in no group'
  );
  return $written;
}

sub zone_file_that_was_built {
  my ($dns, $replay, $way, $server, $asked) = @_;
  my $built = $FILES->built($ZONE, 1, $server->{is_modern});
  $asked->();
  is($dns->set_zone_file($ZONE, $built), undef, 'a zone file that was built replaces the zone');
  is_deeply(
    $asked->(),
    [$way->{look_up}->($ZONE, $server), $way->{send}->($ZONE)],
    'after a look for the zone'
  );
  is($way->{sent}->(($replay->requests)[-1]), $built->as_string, 'as the text it writes');

  my $file = $dns->zone_file($ZONE);
  is_deeply(records_of($file), records_of($built), 'the zone has its records and no others');
  my ($commented) = grep { defined $_->comment } $file->records;
  is(
    $commented->comment,
    $server->{is_modern} ? "se\x{F1}al de prueba" : 'test record',
    'with the comment, in the characters this version keeps'
  );
  return;
}

sub stored_versions {
  my ($dns, $replay, $way, $server, $written) = @_;
  my $mark  = $replay->requests;
  my $asked = sub { return asked_since($replay, \$mark) };
  if (!$server->{is_modern}) {
    for my $serial ($FIRST_SERIAL, 1) {
      my $error = error_of(sub { $dns->zone_file($ZONE, version => $serial) });
      isa_ok($error, 'SimpleDNSPlus::Error::Unsupported', "version $serial of the zone file");
      is($error->operation, 'zone_file', 'names the operation');
      is(
        $error->message,
        q{'version' of 'zone_file' needs Simple DNS Plus 6.0},
        'and what it needs'
      );
    }
    is_deeply($asked->(), [], 'and nothing is asked of a server that stores no versions');
    return;
  }

  my $earlier = $dns->zone_file($ZONE, version => $FIRST_SERIAL);
  is_deeply($asked->(), [$way->{version}->($ZONE)], 'a stored version is read with one request');
  like(
    ($replay->requests)[-1]->uri->query,
    qr/(?:serial|version)=$FIRST_SERIAL\z/,
    'by its serial number'
  );
  is_deeply(records_of($earlier), records_of($written), 'and has the records the zone had then');
  is_not_found(sub { $dns->zone_file($ZONE, version => 1) }, 'a version that is not there');
  return;
}

sub settings_are_kept {
  my ($dns, $way, $server, $asked, $group) = @_;
  $dns->update_zone($ZONE, Group => $group);
  $dns->set_zone_file($ZONE, $FILES->built($ZONE, 2));
  my $zone = $dns->zone($ZONE);
  is($zone->{Group}, $group, 'a zone that is sent a zone file stays in its group');
  return if !$server->{is_recent};

  $dns->suspend_zone($ZONE);
  $asked->();
  $dns->set_zone_file($ZONE, $FILES->built($ZONE, 3));
  my @again = $way->{suspend} ? ($way->{suspend}->()) : ();
  is_deeply(
    $asked->(),
    [$way->{look_up}->($ZONE, $server), $way->{send}->($ZONE), @again],
    @again
    ? 'a suspended zone is suspended again, since some versions resume it'
    : 'a suspended zone is sent its zone file like any other'
  );
  $zone = $dns->zone($ZONE);
  is_deeply([@{$zone}{qw(Group Suspended)}], [$group, 1], 'and stays suspended, in its group');
  is(serial_of($dns->zone_file($ZONE)), $FIRST_SERIAL + 3, 'its zone file is read all the same');
  $dns->resume_zone($ZONE);
  return;
}

sub serial_number_that_is_not_higher {
  my ($dns, $server) = @_;
  my $highest = $FIRST_SERIAL + ($server->{is_recent} ? 3 : 2);
  $dns->set_zone_file($ZONE, $FILES->built($ZONE, 0));
  my $serial = serial_of($dns->zone_file($ZONE));
  if ($server->{is_modern}) {
    cmp_ok($serial, '>', $highest, 'a serial number that is not higher is replaced by one that is');
  }
  else {
    is($serial, $FIRST_SERIAL, 'a serial number that is not higher is kept by this version');
  }
  return;
}

sub secondary_zone {
  my ($dns, $way, $server, $asked, $group) = @_;
  my @settings = (Type => 'Secondary', PrimaryIP => $PRIMARY_IP, Group => $group);
  $dns->create_zone($SECONDARY_ZONE, @settings);

  my $file = $dns->zone_file($SECONDARY_ZONE);
  isa_ok($file, 'SimpleDNSPlus::ZoneFile', 'the zone file of a zone that was never transferred');
  is_deeply([$file->records], [], 'has no records');
  is("$file", q{}, 'is the empty text');
  ok($file, 'and is true all the same');

  $asked->();
  my $text  = $FILES->written_by_hand($SECONDARY_ZONE);
  my $error = error_of(sub { $dns->set_zone_file($SECONDARY_ZONE, $text) });
  isa_ok($error, 'SimpleDNSPlus::Error::Invalid', 'a zone file for a secondary zone');
  is($error->argument, 'zone', 'names the zone');
  is($error->message,
    "The zone '$SECONDARY_ZONE' is a secondary zone: its records come from its primary",
    'and says why');
  is_deeply(
    $asked->(),
    [$way->{look_up}->($SECONDARY_ZONE, $server)],
    'nothing is sent after the look for the zone'
  );
  is($dns->zone($SECONDARY_ZONE)->{Type}, 'Secondary', 'which is what it was');
  return;
}

sub run {
  my ($name, $api)   = @_;
  my ($way, $server) = ($WAY{$api}, $SERVER{$name});
  my $replay = Local::Replay->new(server => $name, group => "module-zone-files-$api");
  my $dns    = $replay->client(api => $api);
  my $mark   = 0;
  my $asked  = sub { return asked_since($replay, \$mark) };
  my $group  = group_of($replay, $way);

  zone_that_is_not_there($dns, $way, $asked);
  my $written = zone_made_of_a_zone_file($dns, $replay, $way, $server, $asked);
  zone_file_that_was_built($dns, $replay, $way, $server, $asked);
  stored_versions($dns, $replay, $way, $server, $written);
  settings_are_kept($dns, $way, $server, $asked, $group);
  serial_number_that_is_not_higher($dns, $server);
  secondary_zone($dns, $way, $server, $asked, $group);
  is($dns->delete_zone($_), undef, "$_ is deleted") for $ZONE, $SECONDARY_ZONE;
  is_deeply([$replay->unanswered], [], 'every request was one the server was recorded answering');
  return;
}

# 8.0 has both APIs, and a recording of each.
for my $api (qw(v1 v2)) {
  my $recording = "$WAY{$api}{file}-module-zone-files-$api.json";
  for my $name (grep { -e "t/fixtures/capture/$_/$recording" } sort keys %SERVER) {
    subtest "through the API $api of $name" => sub { run($name, $api) };
  }
}

done_testing;
