use 5.014;
use warnings;

use lib 't/lib';

use JSON::PP ();
use Local::Canned;
use Test::More;

# What the module does with what it is given about the stored versions of a zone, and with
# answers that no server was recorded giving. t/66-zone-versions.t has everything a server
# did answer.

# A warning from the code under test is a defect: it is kept and fails the last test.
my @warnings;
local $SIG{__WARN__} = sub { push @warnings, $_[0] };

my $ZONE    = 'example.com';
my $SERIAL  = 2_026_010_101;
my $RECORDS = "/v2/zones/$ZONE/records";
my $FILE    = join q{}, map { "$_\r\n" } '$TTL 600',
  "\@\tIN\tSOA\tns1.$ZONE. hostmaster.$ZONE. ( $SERIAL 7200 900 1209600 3600 )",
  "www\tA\t192.0.2.1";

sub error_of {
  my ($code) = @_;
  my $error = eval { $code->(); 1 } ? undef : $@;
  return $error;
}

sub asked {
  my ($requests) = @_;
  return [map { $_->method . q{ } . $_->uri->path_query } @{$requests}];
}

sub is_refused {
  my ($code, $argument, $message, $what) = @_;
  my $error = error_of($code);
  isa_ok($error, 'SimpleDNSPlus::Error::Invalid', $what);
  is($error->argument, $argument, "$what: names the argument");
  is($error->message,  $message,  "$what: says why");
  return;
}

for my $where (['the API v. 1', server_version => '6.0'], ['the API v. 2', server_version => '9.1'])
{
  my ($api, @server) = @{$where};
  subtest "what is asked for is checked before anything is sent through $api" => sub {
    my ($dns, $requests) = Local::Canned->client(['nobody is there'], @server);
    is_refused(
      sub { $dns->zone_versions },
      'zone',
      'The name of the zone is required',
      'versions of no zone'
    );
    is_refused(
      sub { $dns->zone_versions('two words.test') },
      'zone',
      q{The name of a zone has no spaces or control characters: 'two words.test'},
      'versions of a zone that cannot be'
    );
    for my $version ('first', q{}, -1, 1.5, '2026010101 ', [$SERIAL]) {
      my $error = error_of(sub { $dns->records($ZONE, version => $version) });
      isa_ok($error, 'SimpleDNSPlus::Error::Invalid', "the records of the version '$version'");
      is($error->argument, 'version', 'refused as a version');
      like(
        $error->message,
        qr/\A'version' must be the serial number of a stored version: /,
        'which is a serial number'
      );
    }
    is_refused(
      sub { $dns->records($ZONE, serial => $SERIAL) },
      'serial',
      q{Unknown argument 'serial'},
      'the records of a zone with something else'
    );
    is_deeply($requests, [], 'nothing was sent');
  };
}

subtest 'a server that stores no versions' => sub {
  my ($dns, $requests) = Local::Canned->client(['nobody is there'], server_version => '5.3');
  ok(!$dns->supports('zone_versions'), 'does not support zone_versions');
  my $error = error_of(sub { $dns->zone_versions($ZONE) });
  isa_ok($error, 'SimpleDNSPlus::Error::Unsupported', 'asking for the versions anyway');
  is($error->operation, 'zone_versions', 'names the operation');

  $error = error_of(sub { $dns->records($ZONE, version => $SERIAL) });
  isa_ok($error, 'SimpleDNSPlus::Error::Unsupported', 'the records of a version');
  is($error->message, q{'version' of 'records' needs Simple DNS Plus 6.0}, 'says what it needs');
  is_deeply($requests, [], 'nothing was sent');

  ($dns, $requests) = Local::Canned->client([[200, $FILE]], server_version => '5.3');
  is(scalar(() = $dns->records($ZONE)), 2, 'the records it has are read all the same');
  is(scalar(() = $dns->records($ZONE, version => undef)), 2,
    'also with a version that is not said');
  is_deeply(asked($requests), [("GET /getzone?zone=$ZONE") x 2], 'as the zone file it has');
};

subtest 'versions through the API v. 1' => sub {
  my $list =
      qq{<?xml version="1.0"?><zoneversions zone="$ZONE">}
    . q{<version serial="2026010101" timeutc="2026-01-01T10:00:00" current="false" description="Zone added" />}
    . q{<version serial="2026010102" timeutc="2026-01-02T11:30:00" current="true" description="It&apos;s &lt;new&gt;" />}
    . q{</zoneversions>};
  my ($dns, $requests) = Local::Canned->client([[200, $list]], server_version => '6.0');
  my @versions = $dns->zone_versions("$ZONE.");
  is_deeply(asked($requests), ["GET /zoneversions?zone=$ZONE"], 'are asked for');
  is_deeply(
    \@versions,
    [
      {
        Serial      => 2_026_010_101,
        TimeUTC     => '2026-01-01T10:00:00',
        Current     => 0,
        Description => 'Zone added'
      },
      {
        Serial      => 2_026_010_102,
        TimeUTC     => '2026-01-02T11:30:00',
        Current     => 1,
        Description => q{It's <new>}
      },
    ],
    'and are described in the words of the API v. 2, in the order of the server'
  );
  is(JSON::PP->new->encode([$versions[0]{Serial}]), '[2026010101]',
    'the serial number is a number');

  ($dns) =
    Local::Canned->client([[200, qq{<zoneversions zone="$ZONE" />}]], server_version => '6.0');
  is_deeply([$dns->zone_versions($ZONE)], [], 'a zone with none gives an empty list');

  ($dns, $requests) = Local::Canned->client([[200, $FILE]], server_version => '6.0');
  my @records = $dns->records($ZONE, version => '02026010101');
  is_deeply(
    asked($requests),
    ["GET /getzoneversion?zone=$ZONE&serial=$SERIAL"],
    'the records of a version are its zone file'
  );
  is_deeply(
    [map { "$_->{Name} $_->{Type} $_->{TTL}" } @records],
    ["$ZONE SOA 600", "www.$ZONE A 600"],
    'read as the records of the zone are'
  );
};

subtest 'versions through the API v. 2' => sub {
  my $list =
    q{[{"Serial":2026010101,"TimeUTC":"2026-01-01T10:00:00","Current":false,"Description":"Zone added"},}
    . q{{"Serial":2026010102,"TimeUTC":"2026-01-02T11:30:00","Current":true,"Description":"Zone updated","Later":"added"}]};
  my ($dns, $requests) = Local::Canned->client([[200, $list]], server_version => '9.1');
  my @versions = $dns->zone_versions("$ZONE.");
  is_deeply(asked($requests), ["GET /v2/zones/$ZONE/versions"], 'are asked for');
  is_deeply(
    \@versions,
    [
      {
        Serial      => 2_026_010_101,
        TimeUTC     => '2026-01-01T10:00:00',
        Current     => 0,
        Description => 'Zone added'
      },
      {
        Serial      => 2_026_010_102,
        TimeUTC     => '2026-01-02T11:30:00',
        Current     => 1,
        Description => 'Zone updated',
        Later       => 'added'
      },
    ],
    'and are what the server lists, with 1 and 0 for true and false'
  );

  ($dns) = Local::Canned->client([[200, '[]']], server_version => '9.1');
  is_deeply([$dns->zone_versions($ZONE)], [], 'a zone with none gives an empty list');

  ($dns) = Local::Canned->client([[200, '{"Serial":1}']], server_version => '9.1');
  my $error = error_of(sub { $dns->zone_versions($ZONE) });
  isa_ok($error, 'SimpleDNSPlus::Error::Parse', 'an answer that is not a list');
  is(
    $error->message,
    "The answer to GET /v2/zones/$ZONE/versions is not a list",
    'is not taken for versions'
  );

  ($dns, $requests) = Local::Canned->client([[200, '[]']], server_version => '9.1');
  $dns->records($ZONE, version => '02026010101');
  $dns->records($ZONE, version => 0);
  $dns->records($ZONE, version => undef);
  is_deeply(
    asked($requests),
    ["GET $RECORDS?version=$SERIAL", "GET $RECORDS?version=0", "GET $RECORDS"],
    'the records of a version are asked for by its serial number, as a number, and the ones the zone has without'
  );
};

is_deeply(\@warnings, [], 'no warnings from the code under test');

done_testing;
