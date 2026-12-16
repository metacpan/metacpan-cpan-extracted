use 5.014;
use warnings;
use utf8;

use lib 't/lib';

use Encode ();
use Local::Canned;
use Local::Replay;
use Test::More;

use SimpleDNSPlus::ZoneFile;

# What the operations on zone files do with what they are given, and with answers that no
# server was recorded giving. t/56-zone-files.t has everything the servers did answer.

my $ZONE = 'example.com';
my $SOA  = "ns1.$ZONE. hostmaster.$ZONE. 2026010101 7200 900 1209600 3600";
my $TEXT = "\$TTL 3600\n\@ IN SOA $SOA\n\@ IN NS ns1\nns1 IN A 192.0.2.1\n";

# A warning from the code under test is a defect: it is kept and fails the last test.
my @warnings;
local $SIG{__WARN__} = sub { push @warnings, $_[0] };

my $NOT_FOUND = [404, 'Not Found'];
my $DONE      = [200, 'OK'];

sub error_of {
  my ($code) = @_;
  my $error = eval { $code->(); 1 } ? undef : $@;
  return $error;
}

sub asked {
  my ($requests) = @_;
  return [map { $_->method . q{ } . $_->uri->path_query } @{$requests}];
}

# A zone file of the zone with its SOA and the records given, each as a list of fields.
sub zone_file {
  my (@records) = @_;
  my $file = SimpleDNSPlus::ZoneFile->new(zone => $ZONE, default_ttl => 3600);
  $file->add_record(name => $ZONE, type => 'SOA', data => $SOA);
  $file->add_record(@{$_}) for @records;
  return $file;
}

sub status {
  my (%attributes) = @_;
  my %zone = (name => $ZONE, type => 'primary', group => 0, serial => 2026010101, %attributes);
  my @said = grep { defined $zone{$_} } sort keys %zone;
  return [200, '<zonestatus ' . join(q{ }, map { qq($_="$zone{$_}") } @said) . ' />'];
}

subtest 'what is asked for is checked before anything is sent' => sub {
  my ($dns, $requests) = Local::Canned->client([[200, '{}']], server_version => '8.0');
  my %call = (
    zone_file     => sub { $dns->zone_file($_[0]) },
    set_zone_file => sub { $dns->set_zone_file($_[0], $TEXT) },
  );
  for my $operation (sort keys %call) {
    for my $name ('not a zone name!', undef) {
      my $error = error_of(sub { $call{$operation}->($name) });
      isa_ok($error, 'SimpleDNSPlus::Error::Invalid', "$operation, with a name that is not one");
      is($error->argument, 'zone', 'names the argument');
    }
  }

  my $error = error_of(sub { $dns->zone_file($ZONE, serial => 1) });
  isa_ok($error, 'SimpleDNSPlus::Error::Invalid', 'an option that zone_file does not have');
  is($error->argument, 'serial', 'is named');
  for my $version ('latest', '1.5', [1]) {
    $error = error_of(sub { $dns->zone_file($ZONE, version => $version) });
    isa_ok($error, 'SimpleDNSPlus::Error::Invalid', 'a version that is not a serial number');
    is($error->argument, 'version', 'names the option');
  }
  is_deeply($requests, [], 'nothing was sent');
};

subtest 'a zone file that is not sent' => sub {
  my ($dns, $requests) = Local::Canned->client([[200, '{}']], server_version => '8.0');
  my $empty   = SimpleDNSPlus::ZoneFile->new(zone => $ZONE);
  my %refused = (
    'none'                => [undef,            'file', 'The zone file is required'],
    'a list'              => [[$TEXT],          'file', qr/\AA zone file is given as text or as/],
    'another object'      => [bless({}, 'Any'), 'file', qr/\AA zone file is given as text or as/],
    'the empty text'      => [q{},              'file', 'A zone file with no records is not sent'],
    'only spaces'         => ["  \r\n\r\n",     'file', 'A zone file with no records is not sent'],
    'only a comment'      => ["; nothing\n",    'file', 'A zone file with no records is not sent'],
    'an object with none' => [$empty,           'file', 'A zone file with no records is not sent'],
    'records without SOA' => ["www IN A 192.0.2.1\n", 'records', 'A zone file needs an SOA record'],
    'one of another zone' => [
      SimpleDNSPlus::ZoneFile->new(zone => 'example.org'), 'file', qr/is for 'example[.]org', not/
    ],
  );
  for my $what (sort keys %refused) {
    my ($file, $argument, $message) = @{ $refused{$what} };
    my $error = error_of(sub { $dns->set_zone_file($ZONE, $file) });
    isa_ok($error, 'SimpleDNSPlus::Error::Invalid', $what);
    is($error->argument, $argument, 'names what is wrong');
    ref $message
      ? like($error->message, $message, 'and says why')
      : is($error->message, $message, 'and says why');
  }

  my $error =
    error_of(sub { $dns->set_zone_file($ZONE, "\$TTL 3600\n\@ IN SOA $SOA\n\$INCLUDE more\n") });
  isa_ok($error, 'SimpleDNSPlus::Error::Parse', 'a text that cannot be read');
  is($error->line_number, 3, 'says on which line');
  is_deeply($requests, [], 'nothing was sent');

  my $other_case = SimpleDNSPlus::ZoneFile->new(zone => 'Example.COM');
  $other_case->add_record(name => 'Example.COM', type => 'SOA', data => $SOA);
  is($dns->set_zone_file($ZONE, $other_case), undef, 'the case of the zone name does not count');
  is(scalar @{$requests},                     2,     'that one was sent');
};

subtest 'a record of a type the server does not keep' => sub {
  my %first =
    (DS => '5.2', NSEC3 => '5.2', TLSA => '5.3', CAA => '6.0', HTTPS => '9.1', DNSKEY => '9.1');
  my %data = (
    DS     => '12345 8 2 ' . ('0123456789abcdef' x 4),
    NSEC3  => '1 0 10 AABBCCDD 2T7B4G4VSA5SMI47K61MV5BV1A22BOJR A',
    TLSA   => '3 1 1 ' . ('0123456789abcdef' x 4),
    CAA    => '0 issue "ca.example.net"',
    HTTPS  => '1 . alpn="h2"',
    DNSKEY => '256 3 8 AwEAAaGVzdGtleQ==',
  );
  my @versions = qw(5.0 5.1 5.2 5.3 6.0 8.0 9.1);
  for my $type (sort keys %first) {
    my $file = zone_file([name => "probe.$ZONE", type => $type, data => $data{$type}]);
    for my $version (@versions) {
      my ($dns, $requests) = Local::Canned->client([$NOT_FOUND, $DONE], server_version => $version);
      my $error = error_of(sub { $dns->set_zone_file($ZONE, $file) });
      if ($version >= $first{$type}) {
        is($error, undef, "$type is sent to $version");
        next;
      }
      isa_ok($error, 'SimpleDNSPlus::Error::Unsupported', "$type for $version");
      is(
        $error->message,
        "'$type records' of 'set_zone_file' needs Simple DNS Plus $first{$type}",
        'says what it needs'
      );
      is($error->operation,      'set_zone_file', 'names the operation');
      is($error->server_version, $version,        'and the version of the server');
      is_deeply($requests, [], 'nothing was sent');
    }
  }

  # 5.1 has what 5.2 has, but drops a record of any of the types that came with 5.2.
  my %since_52 = (
    DHCID      => 'AAIBY2/AuCccgoJbsaxcQc9TUapptP69lOjxfNuVAA2kjEA=',
    DLV        => '12345 8 2 ' . ('0123456789abcdef' x 4),
    DS         => '12345 8 2 ' . ('0123456789abcdef' x 4),
    NSEC       => "next.$ZONE. A RRSIG NSEC",
    NSEC3      => '1 0 10 AABBCCDD 2T7B4G4VSA5SMI47K61MV5BV1A22BOJR A',
    NSEC3PARAM => '1 0 10 AABBCCDD',
  );
  for my $type (sort keys %since_52) {
    my $file = zone_file([name => "probe.$ZONE", type => $type, data => $since_52{$type}]);
    my ($dns, $requests) = Local::Canned->client([$NOT_FOUND, $DONE], server_version => '5.1');
    my $error = error_of(sub { $dns->set_zone_file($ZONE, $file) });
    isa_ok($error, 'SimpleDNSPlus::Error::Unsupported', "$type for 5.1");
    is(
      $error->message,
      "'$type records' of 'set_zone_file' needs Simple DNS Plus 5.2",
      'says what it needs'
    );
    is_deeply($requests, [], 'nothing was sent');
  }

  my ($dns, $requests) = Local::Canned->client([$NOT_FOUND, $DONE], server_version => '9.1');
  my $unknown =
    zone_file([name => "probe.$ZONE", type => 'URI', data => '10 1 "https://example.net/"']);
  my $error = error_of(sub { $dns->set_zone_file($ZONE, $unknown) });
  isa_ok($error, 'SimpleDNSPlus::Error::Unsupported', 'a type no version keeps');
  my $needs = qr/needs a version .* none up to 9[.]1/;
  like($error->message, qr/\A'URI records' of 'set_zone_file' $needs/, 'says so');
  is_deeply($requests, [], 'nothing was sent');

  my ($old, $sent) = Local::Canned->client([[200, q{}], $DONE], server_version => '5.0');
  my $generic = zone_file([name => "probe.$ZONE", type => 'type65534', data => '\# 4 0A000001']);
  is($old->set_zone_file($ZONE, $generic),
    undef, 'the generic form of a type is sent to any version');
  is_deeply(
    asked($sent),
    ['GET /zonelist?listtype=secondary', 'POST /updatezone'],
    'the oldest one too'
  );
};

subtest 'characters outside ASCII' => sub {
  my ($dns, $requests) = Local::Canned->client([$NOT_FOUND, $DONE], server_version => '5.3');

  my $error = error_of(
    sub {
      $dns->set_zone_file($ZONE,
        zone_file([name => "caf\x{E9}.$ZONE", type => 'A', data => '192.0.2.1']));
    }
  );
  isa_ok($error, 'SimpleDNSPlus::Error::Invalid', 'a name with them');
  is($error->argument, 'name', 'names the name');
  is(
    $error->message,
    "The record name 'caf\x{E9}.$ZONE' has characters outside ASCII: "
      . q{an international name is sent in its 'xn--' form},
    'and how such a name is sent'
  );

  $error = error_of(sub { $dns->set_zone_file($ZONE, "$TEXT" . qq{text IN TXT "ma\x{F1}ana"\n}) });
  isa_ok($error, 'SimpleDNSPlus::Error::Invalid', 'data with them');
  is($error->argument, 'data', 'names the data');
  is(
    $error->message,
    "The data of the TXT record 'text.$ZONE' has characters outside ASCII, which no version of "
      . q{Simple DNS Plus keeps: in a text, their bytes can be written as \\DDD},
    'and how they can be written'
  );

  my $bytes = Encode::encode('UTF-8', qq{text IN TXT "ma\x{F1}ana"\n});
  isa_ok(
    error_of(sub { $dns->set_zone_file($ZONE, $TEXT . $bytes) }),
    'SimpleDNSPlus::Error::Invalid',
    'data with them as bytes'
  );

  my $commented =
    zone_file([name => "www.$ZONE", type => 'A', data => '192.0.2.1', comment => "se\x{F1}al"]);
  $error = error_of(sub { $dns->set_zone_file($ZONE, $commented) });
  isa_ok($error, 'SimpleDNSPlus::Error::Unsupported', 'a comment with them, before 6.0');
  is(
    $error->message,
    q{'a comment with characters outside ASCII' of 'set_zone_file' needs Simple DNS Plus 6.0},
    'says what it needs'
  );
  is_deeply($requests, [], 'nothing was sent');

  my $escaped =
    zone_file([name => "text.$ZONE", type => 'TXT', data => '"ma\195\177ana"', comment => 'plain']);
  is($dns->set_zone_file($ZONE, $escaped),
    undef, 'bytes written as numbers are ASCII like any other');

  my ($newer, $sent) = Local::Canned->client([$NOT_FOUND, $DONE], server_version => '6.0');
  is($newer->set_zone_file($ZONE, $commented), undef, 'from 6.0 on the comment is sent');
  like($sent->[-1]->content, qr/%3Bse%C3%B1al%0D%0A\z/, 'as UTF-8, in the form');

  my ($newest, $put) =
    Local::Canned->client([$NOT_FOUND, [200, '2026010101']], server_version => '9.1');
  is($newest->set_zone_file($ZONE, $commented), undef, 'and through the API v. 2');
  like($put->[-1]->content, qr/;se\xC3\xB1al\r\n\z/, 'as UTF-8, in the text');
  is($put->[-1]->content_type, 'text/plain', 'which is plain text');
};

subtest 'what the API v. 1 is asked before a zone file is sent' => sub {
  my ($oldest, $requests) =
    Local::Canned->client([[200, "other.test\r\nExample.COM\r\n"]], server_version => '5.0');
  my $error = error_of(sub { $oldest->set_zone_file($ZONE, $TEXT) });
  isa_ok($error, 'SimpleDNSPlus::Error::Invalid', 'a zone among the secondary ones of 5.0');
  is($error->argument, 'zone', 'names the zone');
  is_deeply(
    asked($requests),
    ['GET /zonelist?listtype=secondary'],
    'and nothing is sent after the list'
  );

  ($oldest, $requests) =
    Local::Canned->client([[200, "other.test\r\nsub.$ZONE\r\n"], $DONE], server_version => '5.0');
  is($oldest->set_zone_file($ZONE, $TEXT), undef, 'a zone that is not among them is sent');
  is_deeply(
    asked($requests),
    ['GET /zonelist?listtype=secondary', 'POST /updatezone'],
    'in one request'
  );
  my %form = Local::Replay::pairs($requests->[-1]->content);
  is_deeply([sort keys %form], [qw(data zone)], 'with the zone and its records, and no group');
  is(
    $form{data},
    SimpleDNSPlus::ZoneFile->parse(zone => $ZONE, text => $TEXT)->as_string,
    'written again'
  );

  my %sent_after = (
    'a zone that is not there' => [$NOT_FOUND,                   ['POST /updatezone']],
    'a primary zone'           => [status(suspended => 'false'), ['POST /updatezone']],
    'one whose status does not say suspended' => [status(), ['POST /updatezone']],
    'a suspended zone' => [status(suspended => 'true'), ['POST /updatezone', 'POST /suspendzone']],
    'one whose status does not say its type' => [status(type => undef), ['POST /updatezone']],
    'a secondary zone'           => [status(type => 'secondary', suspended => 'false'), []],
    'a suspended secondary zone' => [status(type => 'secondary', suspended => 'true'),  []],
  );

  for my $what (sort keys %sent_after) {
    my ($answer, $expected) = @{ $sent_after{$what} };
    my ($dns,    $sent)     = Local::Canned->client([$answer, $DONE], server_version => '5.2');
    my $failure = error_of(sub { $dns->set_zone_file($ZONE, $TEXT) });
    is_deeply(
      asked($sent),
      ["GET /zonestatus?zone=$ZONE", @{$expected}],
      "$what: what is sent after its status"
    );
    is(ref $failure, @{$expected} ? q{} : 'SimpleDNSPlus::Error::Invalid', 'with the outcome');
    next if @{$expected} < 2;
    is($sent->[-1]->content, "zone=$ZONE", 'the zone is the one suspended again');
  }

  my ($down, $sent) = Local::Canned->client([[500, 'Oops']], server_version => '6.0');
  isa_ok(error_of(sub { $down->set_zone_file($ZONE, $TEXT) }),
    'SimpleDNSPlus::Error::HTTP', 'a server that fails when the zone is looked for');
  is(scalar @{$sent}, 1, 'is not sent a zone file');
};

subtest 'what the API v. 2 is asked before a zone file is sent' => sub {
  my %sent_after = (
    'a zone that is not there' => [$NOT_FOUND, 1, q{}],
    'one with no type'         => [[200, '{}'],                 1, q{}],
    'a primary zone'           => [[200, '{"Type":"Primary"}'], 1, q{}],
    'a secondary zone'         =>
      [[200, '{"Type":"Secondary","PrimaryIP":"192.0.2.9"}'], 0, 'SimpleDNSPlus::Error::Invalid'],
    'one whose settings are a list' =>
      [[200, '[{"Type":"Primary"}]'], 0, 'SimpleDNSPlus::Error::Parse'],
    'one whose settings are a number' => [[200, '0'], 0, 'SimpleDNSPlus::Error::Parse'],
  );
  for my $what (sort keys %sent_after) {
    my ($answer, $is_sent, $failure) = @{ $sent_after{$what} };
    my ($dns, $sent) =
      Local::Canned->client([$answer, [200, '2026010101']], server_version => '8.0');
    my $outcome = error_of(sub { return $dns->set_zone_file($ZONE, $TEXT) });
    my @put     = $is_sent ? ("PUT /v2/zones/$ZONE/masterfile") : ();
    is_deeply(asked($sent), ["GET /v2/zones/$ZONE", @put],
      "$what: what is sent after its settings");
    is(ref $outcome, $failure, 'with the outcome');
  }

  my ($dns) = Local::Canned->client([$NOT_FOUND, [200, '2026010101']], server_version => '9.1');
  is_deeply([$dns->set_zone_file($ZONE, $TEXT)],
    [], 'the serial number the server answers with is not returned');

  my ($down, $sent) = Local::Canned->client([[500, 'Oops']], server_version => '9.1');
  isa_ok(error_of(sub { $down->set_zone_file($ZONE, $TEXT) }),
    'SimpleDNSPlus::Error::HTTP', 'a server that fails when the zone is looked for');
  is(scalar @{$sent}, 1, 'is not sent a zone file');
};

subtest 'reading a zone file' => sub {
  my $given = "\$TTL 3600\r\n\@\tIN\tSOA\t$SOA\r\nwww\tIN\tA\t192.0.2.1 ;se\x{F1}al\r\n";
  my $bytes = Encode::encode('UTF-8', $given);
  my @text  = (200, $bytes, 'Content-Type' => 'text/plain; charset=utf-8');

  my ($dns, $requests) = Local::Canned->client([[@text]], server_version => '9.1');
  my $file = $dns->zone_file("$ZONE.");
  is_deeply(
    asked($requests),
    ["GET /v2/zones/$ZONE/masterfile"],
    'through the API v. 2, with no version'
  );
  is($file->zone,                  $ZONE,  'the zone file is for the zone, named without its dot');
  is("$file",                      $given, 'as text it is what the server gave, in characters');
  is(($file->records)[1]->comment, "se\x{F1}al", 'and so are its comments');
  $dns->zone_file($ZONE, version => '2026010101');
  is(
    asked($requests)->[-1],
    "GET /v2/zones/$ZONE/masterfile?version=2026010101",
    'a version is asked for by its serial number'
  );

  ($dns, $requests) = Local::Canned->client([[@text]], server_version => '8.0', api => 'v1');
  $dns->zone_file($ZONE);
  $dns->zone_file($ZONE, version => 2026010101);
  is_deeply(
    asked($requests),
    ["GET /getzone?zone=$ZONE", "GET /getzoneversion?zone=$ZONE&serial=2026010101"],
    'through the API v. 1, each with its command'
  );

  ($dns, $requests) =
    Local::Canned->client([[200, "\$INCLUDE other.zone\r\n"]], server_version => '6.0');
  isa_ok(
    error_of(sub { $dns->zone_file($ZONE) }),
    'SimpleDNSPlus::Error::Parse',
    'an answer that is not a zone file'
  );
};

is_deeply(\@warnings, [], 'nothing warned');

done_testing;
