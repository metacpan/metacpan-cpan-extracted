use 5.014;
use warnings;
use utf8;

use lib 't/lib';

use Local::Canned;
use Test::More;
use URI::Escape qw(uri_unescape);

# What the module does with what it is given for the addresses of a host, and with answers
# that no server was recorded giving. t/68-hosts.t has everything a server did answer.

# A warning from the code under test is a defect: it is kept and fails the last test.
my @warnings;
local $SIG{__WARN__} = sub { push @warnings, $_[0] };

my $ZONE = 'example.com';
my $HOST = "home.$ZONE";
my $DONE = "OK - Updated A-record $HOST=192.0.2.10 (zone=$ZONE)\r\n";

my @APIS = (['the API v. 1', server_version => '6.0'], ['the API v. 2', server_version => '9.1']);

sub error_of {
  my ($code) = @_;
  my $error = eval { $code->(); 1 } ? undef : $@;
  return $error;
}

sub asked {
  my ($requests) = @_;
  return [
    map {
      uri_unescape(join q{ }, $_->method, $_->uri->path_query, grep { length } $_->content)
    } @{$requests}
  ];
}

sub is_refused {
  my ($code, $argument, $message, $what) = @_;
  my $error = error_of($code);
  isa_ok($error, 'SimpleDNSPlus::Error::Invalid', $what);
  is($error->argument, $argument, "$what: names the argument");
  is($error->message,  $message,  "$what: says why");
  return;
}

sub name_is_checked {
  my ($dns) = @_;
  my %refused = (
    'no name'                => [undef,   'The name of the host is required'],
    'an empty name'          => [q{},     'The name of the host is required'],
    'a name that is no text' => [[$HOST], 'The name of the host must be a text'],
    'a name with a space'    =>
      ['my home.test', q{The name of a host has no spaces or control characters: 'my home.test'}],
    'a name with a line break' =>
      ["home.test\nx", qq{The name of a host has no spaces or control characters: 'home.test\nx'}],
    'a name with a slash' => ['home/1.test', q{The name of a host has no '/': 'home/1.test'}],
  );
  for my $what (sort keys %refused) {
    my ($name, $message) = @{ $refused{$what} };
    is_refused(sub { $dns->update_host($name, '192.0.2.10') },
      'name', $message, "an address for $what");
    is_refused(sub { $dns->remove_host($name) }, 'name', $message, "removing those of $what");
  }
  is_refused(
    sub { $dns->update_host('señal.example.com', '192.0.2.10') },
    'name',
    q{The record name 'señal.example.com' has characters outside ASCII: }
      . q{an international name is sent in its 'xn--' form},
    'an address for a name outside ASCII'
  );
  return;
}

sub addresses_are_checked {
  my ($dns) = @_;
  my $none = 'A host is given one address at least: remove_host takes away the addresses it has';
  is_refused(sub { $dns->update_host($HOST) }, 'ip', $none, 'a host with no address');
  is_refused(sub { $dns->update_host($HOST, undef) }, 'ip', $none, 'a host with an undefined one');
  is_refused(sub { $dns->update_host($HOST, []) },    'ip', $none, 'a host with an empty list');
  is_refused(
    sub { $dns->update_host($HOST, ['192.0.2.10', undef]) },
    'ip',
    q{'ip' must be an IP address, or a list of them},
    'a list with nothing in a place'
  );

  # Any of these would remove the addresses of the host through the API v. 1, and one of
  # them has stopped a server through the API v. 2.
  for my $bad (
    q{},           q{ },                    'nothing',        '192.0.2',
    '192.0.2.256', '192.0.2.10,192.0.2.11', '2001:db8::1::2', 'home.example.com'
    )
  {
    is_refused(
      sub { $dns->update_host($HOST, $bad) },
      'ip',
      "'ip' must be an IP address: '$bad'",
      "'$bad' as an address"
    );
    is_refused(
      sub { $dns->update_host($HOST, ['192.0.2.10', $bad]) },
      'ip',
      "'ip' must be an IP address: '$bad'",
      "'$bad' as one of two addresses"
    );
  }
  my $error = error_of(sub { $dns->update_host($HOST, { ip => '192.0.2.10' }) });
  isa_ok($error, 'SimpleDNSPlus::Error::Invalid', 'a hash of addresses');
  is($error->argument, 'ip', 'is no address');
  return;
}

# The same address written in two ways is the same address.
sub address_is_given_once {
  my ($dns) = @_;
  my @twice = (
    ['192.0.2.10',         '192.0.2.10'],
    ['192.0.2.10',         '192.000.002.010'],
    ['2001:db8::7',        '2001:DB8:0:0:0:0:0:7'],
    ['2001:db8:0:0:1::7',  '2001:db8::1:0:0:7'],
    ['::',                 '0:0:0:0:0:0:0:0'],
    ['1::',                '1:0:0:0:0:0:0:0'],
    ['::1',                '0::0:1'],
    ['::ffff:192.0.2.1',   '::FFFF:C000:201'],
    ['64:ff9b::192.0.2.1', '64:ff9b:0:0:0:0:192.0.2.1'],
  );
  for my $pair (@twice) {
    my ($one, $again) = @{$pair};
    is_refused(
      sub { $dns->update_host($HOST, [$one, '192.0.2.99', $again]) },
      'ip',
      "The address '$again' is given twice",
      "'$one' and '$again'"
    );
  }
  return;
}

sub options_are_checked {
  my ($dns) = @_;
  my @ip = '192.0.2.10';
  is_refused(
    sub { $dns->update_host($HOST, @ip, TTL => 300) },
    'TTL',
    q{Unknown argument 'TTL'},
    'an option in the letters of a record'
  );
  is_refused(
    sub { $dns->update_host($HOST, @ip, ttl => 300, zone => $ZONE) },
    'zone',
    q{Unknown argument 'zone'},
    'the zone, which the server finds'
  );
  is_refused(
    sub { $dns->update_host($HOST, @ip, ttl => [300]) },
    'ttl',
    q{'ttl' must be a text or a number},
    'a TTL that is a reference'
  );
  is_refused(
    sub { $dns->update_host($HOST, @ip, comment => \'kept') },
    'comment',
    q{'comment' must be a text or a number},
    'a comment that is a reference'
  );
  for my $ttl ('soon', -1, 1.5, q{}, 2_147_483_648) {
    is_refused(
      sub { $dns->update_host($HOST, @ip, ttl => $ttl) },
      'ttl',
      "A TTL is a whole number of seconds from 0 to 2147483647, not '$ttl'",
      "'$ttl' as a TTL"
    );
  }
  is_refused(
    sub { $dns->update_host($HOST, @ip, comment => "two\nlines") },
    'comment',
    'The comment of a record cannot have line breaks',
    'a comment of two lines'
  );
  return;
}

for my $where (@APIS) {
  my ($api, @server) = @{$where};
  subtest "what is given is checked before anything is sent through $api" => sub {
    my ($dns, $requests) = Local::Canned->client(['nobody is there'], @server);
    name_is_checked($dns);
    addresses_are_checked($dns);
    address_is_given_once($dns);
    options_are_checked($dns);
    is_deeply($requests, [], 'nothing was sent');
  };
}

subtest 'what goes through the API v. 1' => sub {
  my ($dns, $requests) = Local::Canned->client([[200, $DONE]], server_version => '6.0');
  $dns->update_host("$HOST.", '192.0.2.10', ttl => 0, comment => "  \t ");
  is_deeply(
    asked($requests),
    [
      "POST /updatehost host=$HOST&data=192.0.2.10",
      "POST /updaterecord zone=$ZONE&name=$HOST.&type=A&data=192.0.2.10&ttl=0",
      "POST /removerecord zone=$ZONE&name=$HOST.&type=AAAA",
    ],
    'a TTL of 0 is a TTL, and a comment of spaces is none'
  );

  @{$requests} = ();
  $dns->update_host($HOST, ['2001:db8::1', '192.0.2.10', '2001:db8::2', '192.0.2.11'],
    comment => 7);
  is_deeply(
    asked($requests),
    [
      "POST /updatehost host=$HOST&data=2001:db8::1&comment=7",
      "POST /updaterecord zone=$ZONE&name=$HOST.&type=A&data=192.0.2.10&comment=7",
      "POST /addrecord zone=$ZONE&name=$HOST.&type=AAAA&data=2001:db8::2&comment=7",
      "POST /addrecord zone=$ZONE&name=$HOST.&type=A&data=192.0.2.11&comment=7",
    ],
    'the first address of each kind replaces, the others are added, and nothing is removed'
  );

  @{$requests} = ();
  $dns->remove_host("$HOST.");
  is_deeply(
    asked($requests),
    ["POST /updatehost host=$HOST"],
    'removing is the command with no address'
  );
};

subtest 'the zone is the one the server names' => sub {
  my $answer =
    "OK - Updated AAAA-record www.Inner.Example.COM=2001:db8::1 (zone=Inner.Example.COM)\r\n";
  my ($dns, $requests) = Local::Canned->client([[200, $answer]], server_version => '5.0');
  $dns->update_host('www.inner.example.com', '2001:db8::1');
  is(
    asked($requests)->[1],
    'POST /removerecord zone=Inner.Example.COM&name=www.inner.example.com.&type=A',
    'as it names it'
  );

  for my $unnamed (
    'OK',                            q{},
    'OK - Updated A-record (zone=)', 'OK (zone=two words)',
    '<html>zone=example.com</html>'
    )
  {
    my ($lost, $sent) = Local::Canned->client([[200, $unnamed]], server_version => '6.0');
    my $error = error_of(sub { $lost->update_host($HOST, '192.0.2.10') });
    isa_ok($error, 'SimpleDNSPlus::Error::Parse', "the answer '$unnamed'");
    is(
      $error->message,
      'The answer to POST /updatehost does not name the zone of the host',
      'does not say where the host is'
    );
    is(scalar @{$sent}, 1, 'and nothing more is sent');

    my $removal = error_of(sub { $lost->remove_host($HOST) });
    isa_ok($removal, 'SimpleDNSPlus::Error::Parse', 'the same answer to a removal');
  }
};

subtest 'through the API v. 1, what one command fails at leaves the ones before it done' => sub {
  my @answers = ([200, $DONE], [200, 'OK'], [406, '*Error: record already exists*']);
  my ($dns, $requests) = Local::Canned->client(\@answers, server_version => '6.0');
  my $error = error_of(
    sub { $dns->update_host($HOST, ['192.0.2.10', '192.0.2.11', '192.0.2.12'], ttl => 60) });
  isa_ok($error, 'SimpleDNSPlus::Error::HTTP', 'a command that the server refuses');
  is($error->status, 406, 'with its status');
  is_deeply(
    [map { $_->uri->path } @{$requests}],
    ['/updatehost', '/updaterecord', '/addrecord'],
    'ends the update there'
  );
};

subtest 'what goes through the API v. 2' => sub {
  my ($dns, $requests) = Local::Canned->client([[204, q{}]], server_version => '9.1');
  $dns->update_host("$HOST.", '192.0.2.10', ttl => 0, comment => "  \t ");
  $dns->update_host($HOST, ['2001:db8::1', '192.0.2.10', '2001:db8::2'], comment => 7);
  $dns->remove_host("$HOST.");
  is_deeply(
    asked($requests),
    [
      "POST /v2/updatehost?name=$HOST&ip=192.0.2.10&ttl=0",
      "POST /v2/updatehost?name=$HOST&ip=2001:db8::1,192.0.2.10,2001:db8::2&comment=7",
      "POST /v2/updatehost?name=$HOST",
    ],
    'one request each, with everything in the address'
  );
  is_deeply(
    [map { $_->content } @{$requests}],
    [q{}, q{}, q{}],
    'and nothing in a form, which the server does not read'
  );
};

subtest 'a comment that the server would not keep' => sub {
  my ($oldest, $sent) = Local::Canned->client(['nobody is there'], server_version => '5.0');
  my $error = error_of(sub { $oldest->update_host($HOST, '192.0.2.10', comment => 'dynamic') });
  isa_ok($error, 'SimpleDNSPlus::Error::Unsupported', 'a comment on a 5.0');
  is($error->message, q{'comment' of 'update_host' needs Simple DNS Plus 5.2},
    'says what it needs');
  is($error->server_version, '5.0', 'and what the server is');

  my ($older, $older_sent) = Local::Canned->client(['nobody is there'], server_version => '5.3');
  $error = error_of(sub { $older->update_host($HOST, '192.0.2.10', comment => 'señal') });
  isa_ok($error, 'SimpleDNSPlus::Error::Unsupported', 'a comment outside ASCII on a 5.3');
  is(
    $error->message,
    q{'a comment with characters outside ASCII' of 'update_host' needs Simple DNS Plus 6.0},
    'says what it needs'
  );
  is_deeply([@{$sent}, @{$older_sent}], [], 'nothing was sent');

  my ($newer, $newer_sent) = Local::Canned->client([[200, $DONE]], server_version => '6.0');
  is($newer->update_host($HOST, '192.0.2.10', comment => 'señal'), undef, 'it is sent to a 6.0');
  is(scalar @{$newer_sent},                                        2,     'which keeps it');
  my ($first, $first_sent) = Local::Canned->client([[200, $DONE]], server_version => '5.2');
  is($first->update_host($HOST, '192.0.2.10', comment => 'dynamic'),
    undef, 'and a plain one to a 5.2');
  is(
    asked($first_sent)->[0],
    "POST /updatehost host=$HOST&data=192.0.2.10&comment=dynamic",
    'with the address'
  );
};

is_deeply(\@warnings, [], 'no warnings');

done_testing;
