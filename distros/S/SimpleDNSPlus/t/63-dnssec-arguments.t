use 5.014;
use warnings;

use lib 't/lib';

use JSON::PP ();
use Local::Canned;
use Test::More;

# What the DNSSEC operations do with what they are given, and with answers that no server
# was recorded giving. t/62-dnssec.t has everything a server did answer.

# A warning from the code under test is a defect: it is kept and fails the last test.
my @warnings;
local $SIG{__WARN__} = sub { push @warnings, $_[0] };

my $ZONE = 'example.com';
my $KEYS = "/v2/zones/$ZONE/dnsseckeys";
my $KEY  = [
  200,
  '{"ID":"first","Type":"KSK","Created":"2026-01-01T00:00:00","Algorithm":"RSASHA512",'
    . '"KeySize":4096,"KeyTag":77,"NoSign":true,"Notes":null,"Later":"added"}'
];
my $NOT_FOUND = [404, q{}];
my $DONE      = [204, q{}];

# Each operation, with the least it can be called with after the name of a zone.
my %LEAST = (
  create_dnssec_key => ['first'],
  delete_dnssec_key => ['first'],
  dnssec_ds         => [],
  dnssec_key        => ['first'],
  dnssec_keys       => [],
  sign_zone         => [expire         => 1],
  update_dnssec_key => ['first', Notes => 'n'],
);
my @WITH_KEY = grep { @{ $LEAST{$_} } && $LEAST{$_}[0] eq 'first' } sort keys %LEAST;

# Something that is not a text and reads as one: what is right as a text is still refused
# as this, so that nothing but a text or a number ever goes into a request.
{

  package Local::Worded;
  use overload q{""} => sub { return ${ $_[0] } }, fallback => 1;
}

sub worded {
  my ($text) = @_;
  return bless \$text, 'Local::Worded';
}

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

sub zones_and_keys {
  my ($dns) = @_;
  for my $operation (sort keys %LEAST) {
    is_refused(
      sub { $dns->$operation(undef, @{ $LEAST{$operation} }) },
      'zone',
      'The name of the zone is required',
      "$operation with no zone"
    );
    is_refused(
      sub { $dns->$operation('two words.test', @{ $LEAST{$operation} }) },
      'zone',
      q{The name of a zone has no spaces or control characters: 'two words.test'},
      "$operation with a zone that cannot be"
    );
  }
  for my $operation (@WITH_KEY) {
    my @rest = @{ $LEAST{$operation} }[1 .. $#{ $LEAST{$operation} }];
    is_refused(
      sub { $dns->$operation($ZONE, undef, @rest) },
      'id',
      'The ID of the key is required',
      "$operation with no key"
    );
    is_refused(
      sub { $dns->$operation($ZONE, '../x', @rest) },
      'id',
      q{The ID of a key is made of letters, digits, '-', '_' and '.', }
        . q{and not of dots alone: '../x'},
      "$operation with an ID that would lead elsewhere"
    );
  }
  for my $id (q{}, q{.}, q{..}, q{...}, 'a/b', 'a\\b', 'a b', "a\n", 'a?b', 'a%20b', 'a~b',
    "\x{e9}t\x{e9}", ['first'])
  {
    my $error = error_of(sub { $dns->dnssec_key($ZONE, $id) });
    my $what  = 'an ID such as ' . JSON::PP->new->allow_nonref->ascii->encode("$id");
    isa_ok($error, 'SimpleDNSPlus::Error::Invalid', $what);
    is($error->argument, 'id', "$what: is refused as an ID, and not later as something else");
  }
  my %given_as_an_object = (
    id        => sub { $dns->dnssec_key($ZONE, worded('first')) },
    Type      => sub { $dns->create_dnssec_key($ZONE, 'first', Type      => worded('KSK')) },
    Algorithm => sub { $dns->create_dnssec_key($ZONE, 'first', Algorithm => worded('RSASHA256')) },
    KeySize   => sub { $dns->create_dnssec_key($ZONE, 'first', KeySize   => worded('2048')) },
    Notes     => sub { $dns->create_dnssec_key($ZONE, 'first', Notes     => worded('n')) },
    expire    => sub { $dns->sign_zone($ZONE, expire => worded('30')) },
    digest    => sub { $dns->dnssec_ds($ZONE, digest => worded('2')) },
  );
  for my $argument (sort keys %given_as_an_object) {
    my $error = error_of($given_as_an_object{$argument});
    isa_ok(
      $error,
      'SimpleDNSPlus::Error::Invalid',
      "an object for '$argument', though it reads well"
    );
    is($error->argument, $argument, 'is refused for what it is');
  }
  return;
}

sub new_keys {
  my ($dns) = @_;
  my %why_not = (
    Type      => q{The type of a key is KSK, ZSK or Simple: '%s'},
    Algorithm => q{The algorithm of a key is given by its name, such as RSASHA256: '%s'},
    KeySize   => q{'KeySize' must be a number of bits: '%s'},
  );
  my %wrong = (
    Type      => ['CSK', q{}, 'KSK '],
    Algorithm => [8,     q{}, 'RSA/SHA-256', "RSASHA256\n"],
    KeySize   => ['big', q{}, '2048 bits',   -1, 1.5],
  );
  for my $setting (sort keys %wrong) {
    for my $value (@{ $wrong{$setting} }) {
      is_refused(
        sub { $dns->create_dnssec_key($ZONE, 'first', $setting => $value) },
        $setting,
        sprintf($why_not{$setting}, $value),
        "a key with '$value' for its $setting"
      );
    }
    isa_ok(
      error_of(sub { $dns->create_dnssec_key($ZONE, 'first', $setting => ['KSK']) }),
      'SimpleDNSPlus::Error::Invalid',
      "a key with a reference for its $setting"
    );
  }
  is_refused(
    sub { $dns->create_dnssec_key($ZONE, 'first', Type => 'KSK', Size => 2048) },
    'Size',
    q{Unknown argument 'Size'},
    'a key with something a key does not have'
  );
  return;
}

sub notes_and_signing {
  my ($dns) = @_;
  my %saying = (
    'a new key' => sub { $dns->create_dnssec_key($ZONE, 'first', @_) },
    'a change'  => sub { $dns->update_dnssec_key($ZONE, 'first', @_) },
  );
  for my $what (sort keys %saying) {
    is_refused(
      sub { $saying{$what}->(Notes => ['one', 'two']) },
      'Notes',
      'The notes of a key are a text',
      "$what with notes that are not a text"
    );
    is_refused(
      sub { $saying{$what}->(NoSign => { no => 1 }) },
      'NoSign',
      q{'NoSign' is true or false},
      "$what with a reference for NoSign"
    );
  }

  for my $fixed (qw(Algorithm KeySize Type)) {
    is_refused(
      sub { $dns->update_dnssec_key($ZONE, 'first', Notes => 'n', $fixed => 'KSK') },
      $fixed,
      "The $fixed of a key cannot be changed: only its Notes and NoSign can",
      "a change of the $fixed"
    );
  }
  is_refused(
    sub { $dns->update_dnssec_key($ZONE, 'first', Notes => 'n', KeyTag => 7) },
    'KeyTag',
    q{Unknown argument 'KeyTag'},
    'a change of something else'
  );
  for my $nothing ([], [Notes => undef], [Notes => undef, NoSign => undef]) {
    is_refused(
      sub { $dns->update_dnssec_key($ZONE, 'first', @{$nothing}) },
      'changes',
      'Nothing to change was given: it can be Notes or NoSign',
      'a change of ' . (@{$nothing} / 2) . ' things with no value'
    );
  }
  return;
}

sub signing_and_records {
  my ($dns) = @_;
  is_refused(
    sub { $dns->sign_zone($ZONE) },
    'expire',
    q{'expire' is required: the days that the signatures are good for},
    'signing for no time'
  );
  is_refused(
    sub { $dns->sign_zone($ZONE, expire => 0) },
    'expire',
    q{'expire' must be one day at least},
    'signing for no days'
  );
  for my $days ('soon', '30 days', -1, 1.5, q{}) {
    is_refused(
      sub { $dns->sign_zone($ZONE, expire => $days) },
      'expire',
      "'expire' must be a number of days: '$days'",
      "signing for '$days'"
    );
  }
  is_refused(
    sub { $dns->sign_zone($ZONE, expire => 30, days => 30) },
    'days',
    q{Unknown argument 'days'},
    'signing with something else'
  );

  for my $digest (0, 3, 5, 'SHA-256', q{}, '2 ') {
    is_refused(
      sub { $dns->dnssec_ds($ZONE, digest => $digest) },
      'digest',
      "'digest' must be 1 (SHA-1), 2 (SHA-256) or 4 (SHA-384): '$digest'",
      "DS records with the digest '$digest'"
    );
  }
  isa_ok(
    error_of(sub { $dns->dnssec_ds($ZONE, digest => [2]) }),
    'SimpleDNSPlus::Error::Invalid',
    'DS records with a reference for the digest'
  );
  is_refused(
    sub { $dns->dnssec_ds($ZONE, digest => 2, type => 2) },
    'type',
    q{Unknown argument 'type'},
    'DS records with something else'
  );
  return;
}

subtest 'what is asked for is checked before anything is sent' => sub {
  my ($dns, $requests) = Local::Canned->client([$KEY], server_version => '9.1');
  zones_and_keys($dns);
  new_keys($dns);
  notes_and_signing($dns);
  signing_and_records($dns);
  is_deeply($requests, [], 'nothing was sent');
};

subtest 'what only the API v. 2 has' => sub {
  my %client = (
    'a server before it'               => [server_version => '6.0'],
    'the API v. 1 of a server with it' => [server_version => '8.0', api => 'v1'],
  );
  for my $where (sort keys %client) {
    my ($dns, $requests) = Local::Canned->client(['nobody is there'], @{ $client{$where} });
    for my $operation (sort keys %LEAST) {
      ok(!$dns->supports($operation), "$operation is not supported on $where");
      my $error = error_of(sub { $dns->$operation($ZONE, @{ $LEAST{$operation} }) });
      isa_ok($error, 'SimpleDNSPlus::Error::Unsupported', "$operation on $where");
      is($error->operation, $operation, 'names the operation');
      is(
        $error->message,
        "'$operation' is only in the API v. 2 of Simple DNS Plus",
        'and says where it is'
      );
    }
    is_deeply($requests, [], 'nothing was sent');
  }
  my ($dns) = Local::Canned->client([$KEY], server_version => '8.0');
  is_deeply([grep { !$dns->supports($_) } sort keys %LEAST], [], 'all of it is there from 8.0');
};

subtest 'a new key' => sub {
  my ($dns, $requests) = Local::Canned->client([$NOT_FOUND, $KEY], server_version => '9.1');
  my $key = $dns->create_dnssec_key(
    "$ZONE.", 'Key_1.a-b',
    Type      => 'ksk',
    Algorithm => 'RSASHA512',
    KeySize   => '4096',
    Notes     => 2026,
    NoSign    => JSON::PP::false,
  );
  is_deeply(
    asked($requests),
    ["GET $KEYS/Key_1.a-b", "PUT $KEYS/Key_1.a-b"],
    'is made with the ID as it was given, in a zone named without its last dot'
  );
  is(
    $requests->[1]->content,
    '{"Algorithm":"RSASHA512","KeySize":4096,"NoSign":false,"Notes":"2026","Type":"KSK"}',
    'with its type in capitals, its size as a number, its notes as a text and false as JSON has it'
  );
  is_deeply(
    $key,
    {
      ID        => 'first',
      Type      => 'KSK',
      Created   => '2026-01-01T00:00:00',
      Algorithm => 'RSASHA512',
      KeySize   => 4096,
      KeyTag    => 77,
      NoSign    => 1,
      Notes     => undef,
      Later     => 'added',
    },
    'and comes back as the server answered, with 1 for true'
  );

  ($dns, $requests) = Local::Canned->client([$NOT_FOUND, $KEY], server_version => '9.1');
  $dns->create_dnssec_key(
    $ZONE, 'first',
    NoSign  => 'yes',
    Notes   => q{},
    Type    => undef,
    KeySize => undef
  );
  is(
    $requests->[1]->content,
    '{"Algorithm":"RSASHA256","KeySize":2048,"NoSign":true,"Notes":"","Type":"ZSK"}',
    'what is not given is what the module chooses, and never left to the server'
  );

  my %written = (KSK => 'KSK', zsk => 'ZSK', SIMPLE => 'Simple', simple => 'Simple');
  for my $type (sort keys %written) {
    ($dns, $requests) = Local::Canned->client([$NOT_FOUND, $KEY], server_version => '9.1');
    $dns->create_dnssec_key($ZONE, '-_.a', Type => $type);
    is(
      $requests->[1]->content,
      qq({"Algorithm":"RSASHA256","KeySize":2048,"Type":"$written{$type}"}),
      "the type '$type' is sent as the server writes it"
    );
  }
  is($requests->[1]->uri->path, "$KEYS/-_.a", 'and an ID can begin with what is not a letter');

  ($dns, $requests) = Local::Canned->client([$KEY], server_version => '9.1');
  is_refused(
    sub { $dns->create_dnssec_key($ZONE, 'first') },
    'id',
    "The zone '$ZONE' has a key 'first' already",
    'a key whose ID is taken'
  );
  is_deeply(asked($requests), ["GET $KEYS/first"], 'is not sent');

  ($dns, $requests) = Local::Canned->client([[500, 'Oops']], server_version => '9.1');
  my $error = error_of(sub { $dns->create_dnssec_key($ZONE, 'first') });
  isa_ok($error, 'SimpleDNSPlus::Error::HTTP', 'a look for the ID that fails');
  is_deeply(asked($requests), ["GET $KEYS/first"], 'stops there');

  ($dns, $requests) =
    Local::Canned->client([$NOT_FOUND, [400, 'Could not create key']], server_version => '9.1');
  $error = error_of(sub { $dns->create_dnssec_key($ZONE, 'first', Algorithm => 'ED25519') });
  isa_ok($error, 'SimpleDNSPlus::Error::HTTP', 'a key the server does not make');
  is($error->body, 'Could not create key', 'with what the server said');

  ($dns) = Local::Canned->client([$NOT_FOUND, [200, '[]']], server_version => '9.1');
  $error = error_of(sub { $dns->create_dnssec_key($ZONE, 'first') });
  isa_ok($error, 'SimpleDNSPlus::Error::Parse', 'an answer that is not a key');
  is($error->message, "The answer to PUT $KEYS/first is not an object", 'says so');
};

subtest 'a change to a key' => sub {
  my ($dns, $requests) = Local::Canned->client([$KEY], server_version => '9.1');
  my $key = $dns->update_dnssec_key($ZONE, 'first', Notes => 'rolled');
  is_deeply(
    asked($requests),
    ["GET $KEYS/first", "PUT $KEYS/first"],
    'is sent after the key is read'
  );
  is(
    $requests->[1]->content,
    '{"Algorithm":"RSASHA512","KeySize":4096,"NoSign":true,"Notes":"rolled","Type":"KSK"}',
    'with what the key is, and none of what a server makes of it or has no value'
  );
  is($key->{NoSign}, 1, 'and gives the key the server answers with, with 1 for true');

  ($dns, $requests) = Local::Canned->client([$KEY], server_version => '9.1');
  $dns->update_dnssec_key($ZONE, 'first', NoSign => 0);
  is(
    $requests->[1]->content,
    '{"Algorithm":"RSASHA512","KeySize":4096,"NoSign":false,"Type":"KSK"}',
    'notes that the key does not have are not sent'
  );

  ($dns, $requests) = Local::Canned->client([$KEY], server_version => '9.1');
  $dns->update_dnssec_key($ZONE, 'first', NoSign => JSON::PP::true, Notes => 0);
  is(
    $requests->[1]->content,
    '{"Algorithm":"RSASHA512","KeySize":4096,"NoSign":true,"Notes":"0","Type":"KSK"}',
    'what JSON calls true is taken, and so are notes that are a 0'
  );

  ($dns, $requests) = Local::Canned->client([$NOT_FOUND], server_version => '9.1');
  my $error = error_of(sub { $dns->update_dnssec_key($ZONE, 'first', Notes => 'n') });
  isa_ok($error, 'SimpleDNSPlus::Error::HTTP', 'a key that is not there');
  is_deeply(asked($requests), ["GET $KEYS/first"], 'is not made by the change');

  ($dns, $requests) = Local::Canned->client([$KEY, [500, 'Oops']], server_version => '9.1');
  $error = error_of(sub { $dns->update_dnssec_key($ZONE, 'first', Notes => 'n') });
  is($error->status, 500, 'a change that fails says so');

  ($dns) = Local::Canned->client([[200, '["first"]']], server_version => '9.1');
  $error = error_of(sub { $dns->update_dnssec_key($ZONE, 'first', Notes => 'n') });
  is($error->message, "The answer to GET $KEYS/first is not an object", 'a key that is not one');
};

subtest 'what is read' => sub {
  my $list = [200, '[' . $KEY->[1] . ']'];
  my ($dns, $requests) = Local::Canned->client([$list], server_version => '9.1');
  my @keys = $dns->dnssec_keys($ZONE);
  is(scalar @keys,         1,   'the keys are a list');
  is($keys[0]{NoSign},     1,   'with 1 for true');
  is(ref $keys[0]{NoSign}, q{}, 'which is a plain 1');
  is_deeply(asked($requests), ["GET $KEYS"], 'from one request');

  ($dns, $requests) = Local::Canned->client([$KEY], server_version => '9.1');
  my $read = $dns->dnssec_key($ZONE, 'FIRST');
  is_deeply([$read->{NoSign}, ref $read->{NoSign}], [1, q{}], 'a key has a plain 1 for true too');
  is_deeply(asked($requests), ["GET $KEYS/FIRST"],            'and is asked for as it was named');

  my %broken = (
    'a list'    => sub { $_[0]->dnssec_keys($ZONE) },
    'an object' => sub { $_[0]->dnssec_key($ZONE, 'first') },
  );
  for my $expected (sort keys %broken) {
    my ($failing) = Local::Canned->client([[200, '"first"']], server_version => '9.1');
    my $error = error_of(sub { $broken{$expected}->($failing) });
    isa_ok($error, 'SimpleDNSPlus::Error::Parse', "an answer that is not $expected");
  }

  ($dns, $requests) =
    Local::Canned->client([[200, '[{"KeyTag":1,"Live":true}]']], server_version => '9.1');
  for my $digest (1, 2, 4) {
    is_deeply(
      [$dns->dnssec_ds($ZONE, digest => $digest)],
      [{ KeyTag => 1, Live => 1 }],
      "DS records with the digest $digest"
    );
    is(
      $requests->[-1]->uri->path_query,
      "/v2/zones/$ZONE/dnssecds?digest=$digest",
      'asked for with it'
    );
  }
  my ($failing) = Local::Canned->client([[200, '{}']], server_version => '9.1');
  isa_ok(error_of(sub { $failing->dnssec_ds($ZONE) }),
    'SimpleDNSPlus::Error::Parse', 'DS records that are not a list');
};

subtest 'what is done' => sub {
  my ($dns, $requests) = Local::Canned->client([$DONE], server_version => '9.1');
  is($dns->sign_zone($ZONE, expire => '090'), undef, 'signing gives nothing');
  is_deeply(
    asked($requests),
    ["POST /v2/zones/$ZONE/dnssecsign?expire=90"],
    'and sends the days as a number'
  );
  is($requests->[0]->content, q{}, 'with no body');

  is($dns->delete_dnssec_key($ZONE, 'first'), undef, 'deleting a key gives nothing');
  is(
    $requests->[1]->method . q{ } . $requests->[1]->uri->path,
    "DELETE $KEYS/first",
    'and is one request'
  );

  my ($failing) = Local::Canned->client(['nobody is there'], server_version => '9.1');
  for my $operation (sort keys %LEAST) {
    isa_ok(
      error_of(sub { $failing->$operation($ZONE, @{ $LEAST{$operation} }) }),
      'SimpleDNSPlus::Error::Transport',
      "$operation on a server that does not answer"
    );
  }
};

is_deeply(\@warnings, [], 'nothing warned');

done_testing;
