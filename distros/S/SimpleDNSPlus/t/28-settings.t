use 5.014;
use warnings;

use JSON::PP ();
use Test::More;

use SimpleDNSPlus::Settings;

# A change to a setting is written in the JSON type of what the server has in its place,
# and refused when it cannot be.

my $SETTINGS = 'SimpleDNSPlus::Settings';
my $JSON     = JSON::PP->new->canonical->allow_nonref;

# What a server has, as its JSON is decoded.
my $HAS = $JSON->decode(
      '{"On":true,"Off":false,"Count":250,"Ratio":1.5,"Name":"ns1","Digits":"53","None":null,'
    . '"Ranges":["10.0.0.0/8"],"Empty":[],"Match":{"Mode":"Any","Strict":false},'
    . '"EndPoints":[{"ip":"*","port":53,"secure":false}]}');

sub typed {
  my ($name, $given) = @_;
  return $JSON->encode($SETTINGS->typed_like($HAS->{$name}, $given, $name));
}

sub error_of {
  my ($code) = @_;
  my $error = eval { $code->(); 1 } ? undef : $@;
  return $error;
}

sub is_refused {
  my ($name, $given, $message, $what) = @_;
  my $error = error_of(sub { $SETTINGS->typed_like($HAS->{$name}, $given, $name) });
  isa_ok($error, 'SimpleDNSPlus::Error::Invalid', $what);
  is($error->argument, $name,    "$what: names the setting");
  is($error->message,  $message, "$what: says why");
  return;
}

subtest 'true and false' => sub {
  is(typed(On  => 0),               'false', '0 for what is true becomes false');
  is(typed(Off => 1),               'true',  '1 for what is false becomes true');
  is(typed(On  => q{}),             'false', 'what Perl takes for false is false');
  is(typed(Off => 'yes'),           'true',  'and what it takes for true is true');
  is(typed(On  => JSON::PP::false), 'false', 'what JSON calls false stays so');
  is(typed(Off => JSON::PP::true),  'true',  'and what it calls true');
  is_refused(On => [1], q{'On' is true or false on the server, and not a list},    'a list');
  is_refused(On => {},  q{'On' is true or false on the server, and not an object}, 'an object');
};

subtest 'numbers' => sub {
  is(typed(Count => '251'),  '251',  'a number written as a text becomes a number');
  is(typed(Count => 251),    '251',  'a number stays one');
  is(typed(Count => '-3'),   '-3',   'with its sign');
  is(typed(Ratio => '2.25'), '2.25', 'or its decimals');
  is(typed(Count => '1e3'),  '1000', 'or its exponent');
  for my $not_a_number ('many', q{}, '12 ', "12\n", '0x10', '1.', '.5', '1,5') {
    is_refused(
      Count => $not_a_number,
      "'Count' is a number on the server, and not '$not_a_number'",
      "'$not_a_number' for a number"
    );
  }
  is_refused(Count => [251], q{'Count' is a number on the server, and not a list}, 'a list');
  is_refused(
    Count => JSON::PP::true,
    q{'Count' is a number on the server, and not true or false},
    'what JSON calls true'
  );
};

subtest 'texts' => sub {
  is(typed(Name   => 'ns2'), '"ns2"', 'a text stays one');
  is(typed(Name   => 7),     '"7"',   'a number for a text becomes a text');
  is(typed(Digits => 54),    '"54"',  'also where the text of the server is all digits');
  is(typed(Name   => q{}),   '""',    'the empty text is a text');
  is_refused(Name => ['ns2'], q{'Name' is a text on the server, and not a list}, 'a list');
};

subtest 'lists' => sub {
  is(typed(Ranges => ['192.0.2.0/24', 10]),
    '["192.0.2.0/24","10"]', 'each item is written like the first of the server');
  is(typed(Ranges => []), '[]', 'a list can be emptied');
  is(typed(Empty  => [1, 'a', { b => 1 }]),
    '[1,"a",{"b":1}]', 'with no item to go by, items go as they are');
  is(
    typed(EndPoints => [{ ip => '::1', port => '5353', secure => 1 }, { port => 53 }]),
    '[{"ip":"::1","port":5353,"secure":true},{"port":53}]',
    'the objects of a list are written like the first one of the server'
  );
  is_refused(
    Ranges => '10.0.0.0/8',
    q{'Ranges' is a list on the server, and not '10.0.0.0/8'}, 'one item alone'
  );
  is_refused(
    Ranges => { a => 1 },
    q{'Ranges' is a list on the server, and not an object}, 'an object'
  );
  is_refused(
    EndPoints => [{ port => 53 }, { port => 'dns' }],
    q{'EndPoints[1].port' is a number on the server, and not 'dns'},
    'something wrong inside a list'
  );
  is_refused(
    Ranges => ['10.0.0.0/8', undef],
    q{'Ranges[1]' needs a value}, 'an item that is not defined'
  );
};

subtest 'objects' => sub {
  is(typed(Match => { Strict => 1 }), '{"Strict":true}', 'only what is given is written');
  is(
    typed(Match => { Mode => 'List', IPs => ['192.0.2.1'], Strict => 0 }),
    '{"IPs":["192.0.2.1"],"Mode":"List","Strict":false}',
    'a key the server does not have goes as it is given'
  );
  is(typed(Match => {}), '{}', 'an object with nothing in it changes nothing');
  is_refused(Match => 'Any',   q{'Match' is an object on the server, and not 'Any'},  'a text');
  is_refused(Match => ['Any'], q{'Match' is an object on the server, and not a list}, 'a list');
  is_refused(
    Match => { Strict => [] },
    q{'Match.Strict' is true or false on the server, and not a list},
    'something wrong inside an object'
  );
};

subtest 'where the server has nothing' => sub {
  is(typed(None    => 'anything'), '"anything"', 'a value for a null goes as it is given');
  is(typed(Missing => [1, '2']),   '[1,"2"]',    'and so does one for what is not there');
  is_refused(Name    => undef, q{'Name' needs a value},    'no value for a setting');
  is_refused(Missing => undef, q{'Missing' needs a value}, 'no value for one that is not there');
};

subtest 'what is given is left as it was' => sub {
  my $given = { Mode => 'List', Strict => 1 };
  $SETTINGS->typed_like($HAS->{Match}, $given, 'Match');
  is_deeply($given, { Mode => 'List', Strict => 1 }, 'the changes');
  is($JSON->encode($HAS->{Count}), '250', 'and a number of the server is still a number');
};

subtest 'changes merged into what the server has' => sub {
  my $changes = { Match => { Strict => JSON::PP::true }, Ranges => [], Count => 1, New => 'x' };
  my $merged  = $SETTINGS->merged($HAS, $changes);
  is_deeply(
    $merged->{Match},
    { Mode => 'Any', Strict => JSON::PP::true },
    'an object is changed key by key'
  );
  is_deeply($merged->{Ranges}, [], 'a list is replaced');
  is($merged->{Count}, 1,     'and so is a plain value');
  is($merged->{New},   'x',   'what was not there is added');
  is($merged->{Name},  'ns1', 'the rest is as it was');
  ok(JSON::PP::is_bool($merged->{On}), 'true and false included');
  is(scalar(keys %{$merged}), keys(%{$HAS}) + 1, 'and nothing is lost');
  ok(!$HAS->{Match}{Strict} && @{ $HAS->{Ranges} } == 1, 'what the server had is not changed');

  is_deeply(
    $SETTINGS->merged({ a => { b => { c => 1, d => 2 } } }, { a => { b => { c => 3 } } }),
    { a => { b => { c => 3, d => 2 } } },
    'at any depth'
  );
  is_deeply(
    $SETTINGS->merged({ a => 1 }, { a => { b => 1 } }),
    { a => { b => 1 } },
    'an object replaces what was not one'
  );
  is_deeply(
    $SETTINGS->merged({ a => { b => 1 } }, { a => 2 }),
    { a => 2 },
    'and is replaced by what is not'
  );
};

done_testing;
