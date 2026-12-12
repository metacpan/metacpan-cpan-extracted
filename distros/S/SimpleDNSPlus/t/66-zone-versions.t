use 5.014;
use warnings;

use lib 't/lib';

use Local::Replay;
use Test::More;

# The versions of a zone that a server stores, against what each server answered when the
# module itself asked. tools/lib/Capture/Module/ZoneVersions.pm made the recording, and
# this makes the same calls in the same order: a step added, removed or moved there has to
# be here too.

my $ZONE         = 'capture-module-versions.test';
my $UNKNOWN      = 'capture-module-noversions.test';
my $FIRST_SERIAL = 2_026_010_101;
my $LAST_SERIAL  = 2_030_010_101;
my $NO_SERIAL    = 1;
my $SOA          = "ns1.$ZONE. hostmaster.$ZONE.";
my $FILE         = join q{}, map { "$_\r\n" } '$TTL 3600',
  "\@\tIN\tSOA\t$SOA ( $FIRST_SERIAL 7200 900 1209600 3600 )",
  "\@\tIN\tNS\tns1.$ZONE.", "ns1\tIN\tA\t192.0.2.1";
my $TIME = qr/\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\z/;

my %WAY = (
  v1 => {
    file     => 62,
    versions => "GET /zoneversions?zone=$ZONE",
    version  => sub { return "GET /getzoneversion?zone=$ZONE&serial=$_[0]" },
    added    => 'Zone added through HTTP API (v. 1)',
    updated  => q{Zone updated by HTTP API v. 1 'updaterecord' command},
  },
  v2 => {
    file     => 63,
    versions => "GET /v2/zones/$ZONE/versions",
    version  => sub { return "GET /v2/zones/$ZONE/records?version=$_[0]" },
    added    => 'Zone added through HTTP API (v. 2)',
    updated  => 'Zone updated through HTTP API (v. 2)',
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
  return [map { $_->method . q{ } . $_->uri->path_query } @new];
}

sub is_not_found {
  my ($code, $what) = @_;
  my $error = error_of($code);
  isa_ok($error, 'SimpleDNSPlus::Error::HTTP', $what);
  is($error->status, 404, "$what: with the server's own 404");
  return;
}

sub names_of {
  my (@records) = @_;
  return [map { "$_->{Name} $_->{Type}" } @records];
}

sub a_new_zone {
  my ($dns, $asked, $way) = @_;
  $dns->set_zone_file($ZONE, $FILE);
  $asked->();
  my @versions = $dns->zone_versions($ZONE);
  is_deeply($asked->(), [$way->{versions}], 'the versions of a zone are one request');
  is(scalar @versions, 1, 'a zone that was just made has one');
  like(delete $versions[0]{TimeUTC}, $TIME, 'which says when it was stored');
  is_deeply(
    $versions[0],
    { Serial => $FIRST_SERIAL, Current => 1, Description => $way->{added} },
    'with its serial number, that it is the current one, and what made it'
  );
  return;
}

sub a_zone_that_was_changed {
  my ($dns, $asked, $way) = @_;
  $dns->add_record($ZONE, Name => "www.$ZONE", Type => 'A', Data => '192.0.2.10');
  $dns->replace_records(
    $ZONE,
    Name => $ZONE,
    Type => 'SOA',
    Data => "$SOA $LAST_SERIAL 7200 900 1209600 3600"
  );
  my @versions = $dns->zone_versions($ZONE);
  is_deeply(
    [map { $_->{Serial} } @versions[0, 2]],
    [$FIRST_SERIAL, $LAST_SERIAL],
    'each change has left a version, from the first to the last'
  );
  like($versions[1]{Serial},
    qr/\A\d{10}\z/, 'with the serial number that the server gave the one in between');
  is_deeply([map { $_->{Current} } @versions], [0, 0, 1], 'and only the last is the current one');
  is($versions[2]{Description}, $way->{updated}, 'which says what made it');
  is_deeply([grep { $_->{TimeUTC} !~ $TIME } @versions], [], 'each says when it was stored');
  return;
}

sub the_records_of_a_version {
  my ($dns, $asked, $way) = @_;
  $asked->();
  my @first = $dns->records($ZONE, version => $FIRST_SERIAL);
  is_deeply(
    $asked->(),
    [$way->{version}->($FIRST_SERIAL)],
    'the records of a version are one request'
  );
  is_deeply(
    names_of(@first),
    ["$ZONE SOA", "$ZONE NS", "ns1.$ZONE A"],
    'the first version has the records the zone was made with'
  );
  like($first[0]{Data}, qr/ $FIRST_SERIAL /, 'and its serial number');

  my @latest = $dns->records($ZONE, version => "$LAST_SERIAL");
  is_deeply(
    names_of(@latest),
    ["$ZONE SOA", "$ZONE NS", "ns1.$ZONE A", "www.$ZONE A"],
    'the last one has the record that was added since'
  );
  is_deeply(\@latest, [$dns->records($ZONE)], 'and is what the zone has now');
  return;
}

sub what_is_not_there {
  my ($dns) = @_;
  is_not_found(
    sub { $dns->records($ZONE, version => $NO_SERIAL) },
    'the records of a version that is not there'
  );
  is_not_found(sub { $dns->zone_versions($UNKNOWN) }, 'the versions of a zone that is not there');
  is_not_found(sub { $dns->records($UNKNOWN, version => $FIRST_SERIAL) },
    'the records of a version of such a zone');
  return;
}

sub run {
  my ($name, $api) = @_;
  my $replay = Local::Replay->new(server => $name, group => "module-zone-versions-$api");
  my $dns    = $replay->client(api => $api);
  my $mark   = 0;
  my $asked  = sub { return asked_since($replay, \$mark) };
  my $way    = $WAY{$api};

  a_new_zone($dns, $asked, $way);
  a_zone_that_was_changed($dns, $asked, $way);
  the_records_of_a_version($dns, $asked, $way);
  what_is_not_there($dns);

  $dns->suspend_zone($ZONE);
  is(scalar(() = $dns->zone_versions($ZONE)), 3, 'a suspended zone has its versions as any other');
  $dns->delete_zone($ZONE);
  is_deeply([$replay->unanswered], [], 'every request was one the server was recorded answering');
  return;
}

# 8.0 has both APIs, and a recording of each.
for my $api (qw(v1 v2)) {
  my $recording = "$WAY{$api}{file}-module-zone-versions-$api.json";
  for my $name (grep { -e "t/fixtures/capture/$_/$recording" } Local::Replay->servers) {
    subtest "through the API $api of $name" => sub { run($name, $api) };
  }
}

done_testing;
