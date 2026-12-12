use 5.014;
use warnings;

use Test::More;

use SimpleDNSPlus::Record;

# A warning from the code under test is a defect: it is kept and fails the last test.
my @warnings;
local $SIG{__WARN__} = sub { push @warnings, $_[0] };

sub refused {
  my ($argument, $like, $label, @fields) = @_;
  my $error = eval { SimpleDNSPlus::Record->new(@fields); 1 } ? undef : $@;
  isa_ok($error, 'SimpleDNSPlus::Error::Invalid', "$label: the error") or return;
  is($error->argument, $argument, "$label: the argument named");
  like($error->message, $like, "$label: the message");
  return;
}

my %good = (name => 'www.example.com', type => 'A', data => '192.0.2.10');

subtest 'a record with every value' => sub {
  my $record = SimpleDNSPlus::Record->new(%good, ttl => 300, comment => 'web server');
  isa_ok($record, 'SimpleDNSPlus::Record');
  is($record->name,    'www.example.com', 'name');
  is($record->type,    'A',               'type');
  is($record->ttl,     300,               'ttl');
  is($record->data,    '192.0.2.10',      'data');
  is($record->comment, 'web server',      'comment');
};

subtest 'what may be left out' => sub {
  my $record = SimpleDNSPlus::Record->new(%good);
  is($record->ttl,     undef, 'no ttl');
  is($record->comment, undef, 'no comment');
  is_deeply([sort keys %{$record}], [qw(comment data name ttl type)], 'and nothing else is kept');
};

subtest 'the name' => sub {
  my %named = map { $_ => SimpleDNSPlus::Record->new(%good, name => $_)->name }
    ('www.example.com.', q{.}, 'a\\.', 'a\\\\.', 'a\\\\\\.', '*.example.com', '_sip._tcp.x.test.');
  is($named{'www.example.com.'}, 'www.example.com', 'a dot at the end is removed');
  is($named{q{.}},               q{.},              'the root keeps its dot');
  is($named{'a\\.'},             'a\\.',            'an escaped dot at the end is kept');
  is($named{'a\\\\.'},           'a\\\\',           'a dot after an escaped backslash is removed');
  is($named{'a\\\\\\.'},      'a\\\\\\.',      'an escaped dot after an escaped backslash is kept');
  is($named{'*.example.com'}, '*.example.com', 'a wildcard name');
  is($named{'_sip._tcp.x.test.'}, '_sip._tcp.x.test', 'a name with underscores');

  refused('name', qr/needs a name/, 'no name',                  type => 'A', data => '192.0.2.10');
  refused('name', qr/needs a name/, 'an empty name',            %good, name => q{});
  refused('name', qr/spaces/,       'a name with a space',      %good, name => 'www example.com');
  refused('name', qr/line breaks/,  'a name with a line break', %good, name => "www\n");
};

subtest 'the type' => sub {
  is(SimpleDNSPlus::Record->new(%good, type => 'aaaa')->type,      'AAAA', 'put in upper case');
  is(SimpleDNSPlus::Record->new(%good, type => 'type65534')->type, 'TYPE65534', 'a type by number');
  is(SimpleDNSPlus::Record->new(%good, type => 'nsap-ptr')->type, 'NSAP-PTR', 'a type with a dash');

  refused('type', qr/needs a type/,    'no type', name => 'www.example.com', data => '192.0.2.10');
  refused('type', qr/needs a type/,    'an empty type',                   %good, type => q{});
  refused('type', qr/'A B' cannot be/, 'two words',                       %good, type => 'A B');
  refused('type', qr/'1A' cannot be/,  'a type that starts with a digit', %good, type => '1A');
  refused('type', qr/'A_B' cannot be/, 'a type with an underscore',       %good, type => 'A_B');
  refused('type', qr/cannot be/,       'a type with a line break',        %good, type => "A\n");
};

subtest 'the ttl' => sub {
  is(SimpleDNSPlus::Record->new(%good, ttl => 0)->ttl,             0,             'zero');
  is(SimpleDNSPlus::Record->new(%good, ttl => '0300')->ttl,        '300',         'made a number');
  is(SimpleDNSPlus::Record->new(%good, ttl => 2_147_483_647)->ttl, 2_147_483_647, 'the largest');

  refused('ttl', qr/not '2147483648'/, 'one more than the largest', %good, ttl => 2_147_483_648);
  refused('ttl', qr/not '-1'/,         'a negative number',         %good, ttl => -1);
  refused('ttl', qr/not '1.5'/,        'a fraction',                %good, ttl => 1.5);
  refused('ttl', qr/not '1h'/,         'a number with a unit',      %good, ttl => '1h');
  refused('ttl', qr/whole number/,     'an empty text',             %good, ttl => q{});
  refused('ttl', qr/whole number/,     'a number and a line break', %good, ttl => "300\n");
};

subtest 'the data' => sub {
  is(
    SimpleDNSPlus::Record->new(%good, data => "  10 mail.example.com.\t")->data,
    '10 mail.example.com.',
    'the space around it is removed'
  );
  is(
    SimpleDNSPlus::Record->new(%good, data => '"two  spaces" "and \\"quotes\\""')->data,
    '"two  spaces" "and \\"quotes\\""',
    'the inside is left alone'
  );
  is(SimpleDNSPlus::Record->new(%good, data => 0)->data, '0', 'a zero is data');

  refused('data', qr/needs data/, 'no data',        name => 'www.example.com', type => 'A');
  refused('data', qr/needs data/, 'empty data',     %good, data => q{});
  refused('data', qr/needs data/, 'data of spaces', %good, data => "  \t");
  refused(
    'data',
    qr/line breaks/,
    'data with a line feed',
    %good, data => "192.0.2.10\nx A 192.0.2.66"
  );
  refused('data', qr/line breaks/, 'data with a return', %good, data => "192.0.2.10\rx");
};

subtest 'the comment' => sub {
  is(SimpleDNSPlus::Record->new(%good, comment => '  mail server ')->comment,
    'mail server', 'the space around it is removed');
  is(SimpleDNSPlus::Record->new(%good, comment => q{})->comment,    undef, 'an empty one is none');
  is(SimpleDNSPlus::Record->new(%good, comment => "  \t")->comment, undef, 'spaces are none');
  is(SimpleDNSPlus::Record->new(%good, comment => 0)->comment,      '0',   'a zero is a comment');

  refused('comment', qr/line breaks/, 'a comment with a line feed', %good, comment => "one\ntwo");
  refused('comment', qr/line breaks/, 'a comment with a return',    %good, comment => "one\rtwo");
};

subtest 'a value that a record does not have' => sub {
  refused('zone', qr/has no 'zone'/, 'an unknown value',       %good, zone => 'example.com');
  refused('Name', qr/has no 'Name'/, 'a name in another case', %good, Name => 'x.example.com');
};

is_deeply(\@warnings, [], 'nothing warned');

done_testing;
