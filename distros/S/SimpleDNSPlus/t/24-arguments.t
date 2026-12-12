use 5.014;
use warnings;

use Test::More;

use SimpleDNSPlus::Arguments;

# The checks that the operations share for what a caller gives them.

my $CHECK = 'SimpleDNSPlus::Arguments';

sub error_of {
  my ($code) = @_;
  my $error = eval { $code->(); 1 } ? undef : $@;
  return $error;
}

subtest 'refuse' => sub {
  my $error = error_of(sub { $CHECK->refuse('zone', 'Not like that') });
  my $line  = __LINE__ - 1;
  isa_ok($error, 'SimpleDNSPlus::Error::Invalid');
  is($error->argument, 'zone',          'names the argument');
  is($error->message,  'Not like that', 'with the message');
  is($error->line,     $line,           'at the line of the caller');
};

subtest 'refuse_unknown' => sub {
  my %is_known = (Type => 1, Group => 1);
  is($CHECK->refuse_unknown({},                            \%is_known), undef, 'nothing given');
  is($CHECK->refuse_unknown({ Group => 1, Type => undef }, \%is_known), undef, 'known ones');
  my $error =
    error_of(sub { $CHECK->refuse_unknown({ Type => 1, tipe => 2, Gruop => 3 }, \%is_known) });
  isa_ok($error, 'SimpleDNSPlus::Error::Invalid', 'unknown ones');
  is($error->argument, 'Gruop',                     'names the first of them');
  is($error->message,  q{Unknown argument 'Gruop'}, 'and says so');
};

subtest 'zone_name' => sub {
  my %accepted = (
    'example.com'      => 'example.com',
    'example.com.'     => 'example.com',
    'Example.COM'      => 'Example.COM',
    'xn--caf-dma.test' => 'xn--caf-dma.test',
    "caf\x{E9}.test"   => "caf\x{E9}.test",
    '10.in-addr.arpa'  => '10.in-addr.arpa',
    'a_b.example'      => 'a_b.example',
  );
  is($CHECK->zone_name($_), $accepted{$_}, "'$_' is taken") for sort keys %accepted;

  my @refused = (
    [undef,           'The name of the zone is required',    'none'],
    [q{},             'The name of the zone is required',    'an empty one'],
    [['example.com'], 'The name of the zone must be a text', 'a reference'],
    [
      'not a zone', q{The name of a zone has no spaces or control characters: 'not a zone'},
      'spaces'
    ],
    [
      "example.com\n", qq{The name of a zone has no spaces or control characters: 'example.com\n'},
      'a line end'
    ],
    [
      "a\x{0}b.test",
      qq{The name of a zone has no spaces or control characters: 'a\x{0}b.test'},
      'a control character'
    ],
    ['zones/records', q{The name of a zone has no '/': 'zones/records'}, 'a slash'],
  );
  for my $case (@refused) {
    my ($name, $message, $what) = @{$case};
    my $error = error_of(sub { $CHECK->zone_name($name) });
    isa_ok($error, 'SimpleDNSPlus::Error::Invalid', $what);
    is($error->argument, 'zone',   "$what: names the argument");
    is($error->message,  $message, "$what: says what is wrong");
  }
};

subtest 'number' => sub {
  is($CHECK->number(Group => '5', 'the number of a zone group'), 5, 'digits');
  is($CHECK->number(Group => 0,   'the number of a zone group'), 0, 'zero');
  for my $value (q{}, 'five', '-1', '1.5', ' 5', "5\n", [5]) {
    my $error = error_of(sub { $CHECK->number(Group => $value, 'the number of a zone group') });
    isa_ok($error, 'SimpleDNSPlus::Error::Invalid', "'$value'");
    is($error->argument, 'Group', 'names the argument');
    is(
      $error->message,
      "'Group' must be the number of a zone group: '$value'",
      'and says what it must be'
    );
  }
};

subtest 'address' => sub {
  my @addresses = qw(
    192.0.2.1 0.0.0.0 255.255.255.255
    ::1 :: 2001:db8::10 2001:DB8:0:0:0:0:0:1 1:2:3:4:5:6:7:8 1:2:3:4:5:6:7::
    ::ffff:192.0.2.1 1:2:3:4:5:6:192.0.2.1
  );
  is($CHECK->address(PrimaryIP => $_), $_, "$_ is an address") for @addresses;

  my @others = (
    q{},                       'localhost',
    'ns1.example.com',         '192.0.2',
    '192.0.2.1.5',             '192.0.2.256',
    '1.2.3.4 ',                "192.0.2.1\n",
    '192.0.2.1/24',            '1:2',
    '1:2:3:4:5:6:7',           '1:2:3:4:5:6:7:8:9',
    '1::2::3',                 '1:2:3::4:5::6:7:8',
    ':1:2:3:4:5:6:7',          '12345::1',
    'g::1',                    '::192.0.2.256',
    '1:2:3:4:5:6:7:192.0.2.1', '1::2:3:4:5:6:7:8',
    'fe80::1%eth0',            '192.0.2.1,192.0.2.2',
    ['192.0.2.1'],
  );
  for my $value (@others) {
    my $error = error_of(sub { $CHECK->address(PrimaryIP => $value) });
    isa_ok($error, 'SimpleDNSPlus::Error::Invalid', "'$value'");
    is($error->argument, 'PrimaryIP',                                   'names the argument');
    is($error->message,  "'PrimaryIP' must be an IP address: '$value'", 'and says what it must be');
  }
};

done_testing;
