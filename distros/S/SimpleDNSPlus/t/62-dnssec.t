use 5.014;
use warnings;

use lib 't/lib';

use JSON::PP ();
use Local::Replay;
use Test::More;

# The DNSSEC keys of a zone and its signing, against what a server answered when the
# module itself asked. tools/lib/Capture/Module/DNSSEC.pm made the recording, and this
# makes the same calls in the same order: a step added, removed or moved there has to be
# here too.

my $ZONE    = 'capture-module-dnssec.test';
my $UNKNOWN = 'capture-module-nodnssec.test';
my $KSK     = 'capture-module-ksk';
my $ZSK     = 'capture-module-zsk';
my $BOTH    = 'capture-module-both';
my $NO_KEY  = 'capture-module-nokey';
my $DAYS    = 30;
my $SHA_384 = 4;
my $KEYS    = "/v2/zones/$ZONE/dnsseckeys";

my $RECORDING = '59-module-dnssec-v2.json';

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

sub sent {
  my ($replay) = @_;
  return JSON::PP->new->utf8->decode(($replay->requests)[-1]->content);
}

sub is_passed_on {
  my ($code, $status, $body, $what) = @_;
  my $error = error_of($code);
  isa_ok($error, 'SimpleDNSPlus::Error::HTTP', $what);
  is($error->status, $status, "$what: with the server's own $status");
  is($error->body,   $body,   "$what: and what it said");
  return;
}

sub a_zone_with_no_keys {
  my ($dns, $asked) = @_;
  $dns->create_zone($ZONE);
  $asked->();
  is_deeply([$dns->dnssec_keys($ZONE)], [],            'a new zone has no keys');
  is_deeply($asked->(),                 ["GET $KEYS"], 'which are asked for');
  is_passed_on(
    sub { $dns->sign_zone($ZONE, expire => $DAYS) },
    400, 'Zone has no on-line DNSSEC keys',
    'signing it'
  );
  is_deeply(
    $asked->(),
    ["POST /v2/zones/$ZONE/dnssecsign?expire=$DAYS"],
    'is asked for all the same'
  );
  return;
}

sub new_keys {
  my ($dns, $replay, $asked) = @_;
  my $ksk = $dns->create_dnssec_key($ZONE, $KSK, Type => 'KSK', Notes => 'capture');
  is_deeply(
    $asked->(),
    ["GET $KEYS/$KSK", "PUT $KEYS/$KSK"],
    'a key is made after a look for its ID'
  );
  is_deeply(
    sent($replay),
    { Type => 'KSK', Algorithm => 'RSASHA256', KeySize => 2048, Notes => 'capture' },
    'with everything that says what it is'
  );
  is_deeply(
    [@{$ksk}{qw(ID Type Algorithm KeySize Notes)}],
    [$KSK, 'KSK', 'RSASHA256', 2048, 'capture'],
    'and is given back as the server made it'
  );
  like($ksk->{KeyTag},  qr/\A\d+\z/,                    'with its tag');
  like($ksk->{Created}, qr/\A\d{4}-\d\d-\d\dT[\d:]+\z/, 'and the time it was made');

  my $zsk = $dns->create_dnssec_key($ZONE, $ZSK);
  is_deeply(
    sent($replay),
    { Type => 'ZSK', Algorithm => 'RSASHA256', KeySize => 2048 },
    'a key that is only named signs the zone, with 2048 bits'
  );
  is_deeply([sort keys %{$zsk}], [qw(Algorithm Created ID KeySize KeyTag Type)],
    'and has no notes');

  $asked->();
  my $taken = uc $ZSK;
  my $error = error_of(sub { $dns->create_dnssec_key($ZONE, $taken, KeySize => 1024) });
  isa_ok($error, 'SimpleDNSPlus::Error::Invalid', 'a key whose ID is taken, whatever its case');
  is($error->argument, 'id',                                          'names the ID');
  is($error->message,  "The zone '$ZONE' has a key '$taken' already", 'and says why');
  is_deeply($asked->(), ["GET $KEYS/$taken"],
    'and is not sent, which would change the key that is there');

  my @keys = $dns->dnssec_keys($ZONE);
  is_deeply(\@keys, [$ksk, $zsk],                'the keys of the zone are the two that were made');
  is_deeply($dns->dnssec_key($ZONE, $ZSK), $zsk, 'and one of them is read by its ID');
  $asked->();
  is_passed_on(sub { $dns->dnssec_key($ZONE, $NO_KEY) }, 404, q{}, 'a key that is not there');
  return $zsk;
}

sub changed_keys {
  my ($dns, $replay, $asked, $zsk) = @_;
  $asked->();
  my $idle = $dns->update_dnssec_key($ZONE, $ZSK, Notes => 'not yet', NoSign => 1);
  is_deeply($asked->(), ["GET $KEYS/$ZSK", "PUT $KEYS/$ZSK"], 'a key is changed after it is read');
  my $whole = sent($replay);
  is_deeply(
    [@{$whole}{qw(Type Algorithm KeySize Notes)}],
    ['ZSK', 'RSASHA256', 2048, 'not yet'],
    'and is sent back as it is, with the changes'
  );
  ok(JSON::PP::is_bool($whole->{NoSign}) && $whole->{NoSign}, 'a 1 is sent as true');
  is_deeply($idle, { %{$zsk}, Notes => 'not yet', NoSign => 1 }, 'the key is given back, changed');

  my $noted = $dns->update_dnssec_key($ZONE, $ZSK, Notes => 'soon');
  ok(JSON::PP::is_bool(sent($replay)->{NoSign}) && sent($replay)->{NoSign},
    'what is not changed is sent as the server has it');
  is_deeply($noted, { %{$zsk}, Notes => 'soon', NoSign => 1 }, 'and stays as it was');

  my $signing = $dns->update_dnssec_key($ZONE, $ZSK, Notes => q{}, NoSign => 0);
  is(
    ($replay->requests)[-1]->content,
    '{"Algorithm":"RSASHA256","KeySize":2048,"NoSign":false,"Notes":"","Type":"ZSK"}',
    'no notes and a 0 are sent as an empty text and false'
  );
  is_deeply($signing, $zsk, 'and the key has neither any more');

  $asked->();
  is_passed_on(sub { $dns->update_dnssec_key($ZONE, $NO_KEY, Notes => 'none') },
    404, q{}, 'a change to a key that is not there');
  is_deeply($asked->(), ["GET $KEYS/$NO_KEY"], 'which is not sent, for it would make the key');
  return;
}

sub signatures {
  my ($dns, $asked) = @_;
  is($dns->sign_zone($ZONE, expire => $DAYS), undef, 'the zone is signed');
  is_deeply(
    $asked->(),
    ["POST /v2/zones/$ZONE/dnssecsign?expire=$DAYS"],
    'for the days that are given'
  );

  my @records = $dns->dnssec_ds($ZONE);
  is_deeply($asked->(), ["GET /v2/zones/$ZONE/dnssecds"], 'the DS records are asked for');
  is(scalar @records, 1, 'and there is one, for the key that signs keys');
  is_deeply(
    [sort keys %{ $records[0] }],
    [qw(Algorithm AlgorithmNumeric Digest DigestType DigestTypeNumeric KeyTag MasterFileData)],
    'with all that a parent zone needs'
  );
  is($records[0]{DigestType}, 'SHA-256', 'made with SHA-256 when nothing else is asked for');

  my ($longer) = $dns->dnssec_ds($ZONE, digest => $SHA_384);
  is_deeply(
    $asked->(),
    ["GET /v2/zones/$ZONE/dnssecds?digest=$SHA_384"],
    'another digest is asked for'
  );
  is_deeply(
    [@{$longer}{qw(DigestType DigestTypeNumeric KeyTag)}],
    ['SHA-384', $SHA_384, $records[0]{KeyTag}],
    'and is the one the record is made with, for the same key'
  );
  return;
}

sub deleted_keys {
  my ($dns, $asked) = @_;
  is($dns->delete_dnssec_key($ZONE, $ZSK), undef, 'a key is deleted');
  is_deeply($asked->(), ["DELETE $KEYS/$ZSK"], 'with one request');
  is_passed_on(sub { $dns->delete_dnssec_key($ZONE, $NO_KEY) },
    404, q{}, 'deleting a key that is not there');
  is_deeply([map { $_->{ID} } $dns->dnssec_keys($ZONE)], [$KSK], 'the other key is left');
  $dns->delete_dnssec_key($ZONE, $KSK);
  return;
}

# The zone is still signed with the two keys that were deleted.
sub one_key_for_everything {
  my ($dns, $replay) = @_;
  my $both = $dns->create_dnssec_key($ZONE, $BOTH, Type => 'simple');
  is(sent($replay)->{Type}, 'Simple', 'the third type of key is sent as the server writes it');
  is($both->{Type},         'Simple', 'and is the type of the key that is made');
  is($dns->sign_zone($ZONE, expire => $DAYS), undef, 'the zone is signed with that key alone');
  my @records = $dns->dnssec_ds($ZONE);
  is_deeply(
    [map { $_->{KeyTag} } @records],
    [$both->{KeyTag}],
    'and its DS record is the only one: those of the keys that are gone went with the old signatures'
  );
  return;
}

sub a_zone_that_is_not_there {
  my ($dns, $asked) = @_;
  my %asking = (
    'the keys'       => sub { $dns->dnssec_keys($UNKNOWN) },
    'a new key'      => sub { $dns->create_dnssec_key($UNKNOWN, $KSK) },
    'signing'        => sub { $dns->sign_zone($UNKNOWN, expire => $DAYS) },
    'the DS records' => sub { $dns->dnssec_ds($UNKNOWN) },
  );

  # In the order of the recording.
  for my $what ('the keys', 'a new key', 'signing', 'the DS records') {
    $asked->();
    is_passed_on($asking{$what}, 404, 'Zone not found', "$what of a zone that is not there");
  }
  $dns->delete_zone($ZONE);
  return;
}

sub run {
  my ($name) = @_;
  my $replay = Local::Replay->new(server => $name, group => 'module-dnssec-v2');
  my $dns    = $replay->client(api => 'v2');
  my $mark   = 0;
  my $asked  = sub { return asked_since($replay, \$mark) };

  a_zone_with_no_keys($dns, $asked);
  my $zsk = new_keys($dns, $replay, $asked);
  changed_keys($dns, $replay, $asked, $zsk);
  signatures($dns, $asked);
  deleted_keys($dns, $asked);
  one_key_for_everything($dns, $replay);
  a_zone_that_is_not_there($dns, $asked);
  is_deeply([$replay->unanswered], [], 'every request was one the server was recorded answering');
  return;
}

# 8.0 has the API v. 2 as well, and a recording of it.
for my $name (grep { -e "t/fixtures/capture/$_/$RECORDING" } Local::Replay->servers) {
  subtest "through the API v2 of $name" => sub { run($name) };
}

done_testing;
