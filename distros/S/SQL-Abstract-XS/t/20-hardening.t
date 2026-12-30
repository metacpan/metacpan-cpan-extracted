use strict;
use warnings;

# No input may crash the generator, run Perl code while it generates, or make it warn
use Test::More;
use Scalar::Util qw(dualvar weaken);
use SQL::Abstract::XS;
use Tie::Array;
use Tie::Hash;
use Tie::Scalar;

my @warnings;
local $SIG{__WARN__} = sub { push @warnings, @_ };

sub error_like {
  my ($cb, $regex, $name) = @_;
  local $Test::Builder::Level = $Test::Builder::Level + 1;
  eval { $cb->() };
  like $@, $regex, $name;
}

# Counts every call, so we know if code ran
{

  package SQLAXSTestCounter;
  our $CALLS = 0;
  sub TIESCALAR { my ($class, $value) = @_; bless \$value, $class }
  sub FETCH     { $CALLS++;                 ${$_[0]} }
  sub STORE     { ${$_[0]} = $_[1] }

  package SQLAXSTestOverloaded;
  use overload
    '""'     => sub { $SQLAXSTestCounter::CALLS++; 'overloaded' },
    'bool'   => sub { $SQLAXSTestCounter::CALLS++; 1 },
    '0+'     => sub { $SQLAXSTestCounter::CALLS++; 1 },
    '@{}'    => sub { $SQLAXSTestCounter::CALLS++; [] },
    '%{}'    => sub { $SQLAXSTestCounter::CALLS++; {} },
    '${}'    => sub { $SQLAXSTestCounter::CALLS++; \'x' },
    fallback => 1;

  # Makes the Perl stack grow while the arguments are fetched
  package SQLAXSTestStack;
  sub TIESCALAR { my ($class, $value) = @_; bless \$value, $class }

  sub FETCH {
    my $self  = shift;
    my $count = sub { scalar @_ }
      ->((1) x 200_000);
    $$self;
  }
}

my $sql      = SQL::Abstract::XS->new(array_datatypes => 1, name_sep => '.', quote_char => '"');
my $too_deep = qr/^Data structure is nested too deeply at/;
my $tied     = qr/^Tied and magical arrays and hashes are not supported at/;
my $magical  = qr/^Tied and magical values are not supported at/;

subtest 'Nesting limit' => sub {
  my $where = {a => 1};
  $where = {-and => [$where, {b => 1}]} for 1 .. 20;
  ok eval { $sql->where($where); 1 }, 'twenty levels are fine';

  $where = {a    => 1};
  $where = {-and => [$where, {b => 1}]} for 1 .. 200;
  error_like sub { $sql->where($where) }, $too_deep, 'hashes and arrays';
  $where = [a => 1];
  $where = [$where] for 1 .. 200;
  error_like sub { $sql->where($where) }, $too_deep, 'arrays';
  $where = {a    => 1};
  $where = {-not => $where} for 1 .. 200;
  error_like sub { $sql->where($where) }, $too_deep, 'operators';
  $where = {-nest => \'a = b'};
  $where = {-nest => $where} for 1 .. 200;
  error_like sub { $sql->select('t', '*', $where) }, $too_deep, 'nest';
  my $values = [1];
  $values = [$values] for 1 .. 200;
  error_like sub { $sql->where({a => $values}) }, $too_deep, 'values';
  error_like sub { $sql->where({a => {-in => $values}}) },             $too_deep, 'values of an operator';
  error_like sub { $sql->where({a => {'=' => {-lower => $values}}}) }, $too_deep, 'function arguments';
  error_like sub { $sql->select('t', '*', undef, {having => $where}) }, $too_deep, 'having';
  my $order = ['a'];
  $order = [$order] for 1 .. 200;
  error_like sub { $sql->select('t', '*', undef, $order) }, qr/^Arrays in order_by are nested too deeply at/, 'order';
  my $deep = 1;
  $deep = [$deep] for 1 .. 1000;
  is_deeply [$sql->insert('t', {a => $deep})], ['INSERT INTO "t" ("a") VALUES (?)', $deep], 'bind values can be deep';
  is_deeply [$sql->update('t', {a => {-coalesce => $values}})], ['UPDATE "t" SET "a" = ?', {-coalesce => $values}],
    'hashes too';
};

subtest 'Circular structures' => sub {
  my $hash = {};
  $hash->{-and} = [$hash];
  error_like sub { $sql->where($hash) }, $too_deep, 'hash';
  my $array = [];
  push @$array, $array;
  error_like sub { $sql->where($array) }, $too_deep, 'array';
  my $values = [1];
  push @$values, $values;
  error_like sub { $sql->where({a => $values}) },          $too_deep, 'values';
  error_like sub { $sql->where({a => {-in => $values}}) }, $too_deep, 'values of an operator';
  my $op = {};
  $op->{-or} = $op;
  error_like sub { $sql->where({a => $op}) }, $too_deep, 'operators';
  is_deeply [$sql->update('t', {a => $values})], ['UPDATE "t" SET "a" = ?', $values], 'fine as a bind value';
  delete $hash->{-and};
  @$array = @$values = ();
  delete $op->{-or};
};

subtest 'Tied and magical containers' => sub {
  tie my %hash, 'Tie::StdHash';
  %hash = (a => 1);
  tie my @array, 'Tie::StdArray';
  @array = (a => 1);
  error_like sub { $sql->where(\%hash) },                                   $tied, 'conditions in a hash';
  error_like sub { $sql->where(\@array) },                                  $tied, 'conditions in an array';
  error_like sub { $sql->where({-and => [\%hash]}) },                       $tied, 'nested hash';
  error_like sub { $sql->where({-or => \@array}) },                         $tied, 'nested array';
  error_like sub { $sql->where({a => \@array}) },                           $tied, 'values';
  error_like sub { $sql->where({a => \%hash}) },                            $tied, 'operators';
  error_like sub { $sql->where({a => {-in => \@array}}) },                  $tied, 'values of an operator';
  error_like sub { $sql->where(\\@array) },                                 $tied, 'literal SQL with values';
  error_like sub { $sql->select(\@array) },                                 $tied, 'tables';
  error_like sub { $sql->select(['t', \@array]) },                          $tied, 'join';
  error_like sub { $sql->select('t', \@array) },                            $tied, 'fields';
  error_like sub { $sql->select('t', [\@array]) },                          $tied, 'field';
  error_like sub { $sql->select('t', '*', undef, \@array) },                $tied, 'order';
  error_like sub { $sql->select('t', '*', undef, \%hash) },                 $tied, 'options';
  error_like sub { $sql->select('t', '*', undef, {group_by => \@array}) },  $tied, 'group_by';
  error_like sub { $sql->insert('t', \%hash) },                             $tied, 'insert a hash';
  error_like sub { $sql->insert('t', \@array) },                            $tied, 'insert an array';
  error_like sub { $sql->insert('t', [{a => 1}, \%hash]) },                 $tied, 'insert rows';
  error_like sub { $sql->insert('t', {a => 1}, \%hash) },                   $tied, 'insert options';
  error_like sub { $sql->insert('t', {a => 1}, {on_conflict => \@array}) }, $tied, 'on_conflict';
  error_like sub { $sql->insert('t', {a => 1}, {returning => \@array}) },   $tied, 'returning';
  error_like sub { $sql->update('t', \%hash) },                             $tied, 'update';
  error_like sub { $sql->update('t', {a => 1}, \%hash) },                   $tied, 'update conditions';
  error_like sub { $sql->delete('t', \%hash) },                             $tied, 'delete';
  error_like sub { $sql->values(\%hash) },                                  $tied, 'values method';
  error_like sub { SQL::Abstract::XS->new(\%hash) },                        $tied, 'options of new';
  error_like sub { $sql->where(\%ENV) },                                    $tied, '%ENV';
  error_like sub { 'x' =~ /(?<a>x)/; $sql->where(\%+) },                    $tied, '%+';
  error_like sub { $sql->insert('t', {a => \@array}) },                     $tied, 'even as a value';

  local @ARGV = (a => 1);
  is_deeply [$sql->where(\@ARGV)], [' WHERE ( "a" = ? )', 1], 'plain global array';
};

subtest 'Tied and magical values' => sub {
  my %value;
  tie $value{-value}, 'SQLAXSTestCounter', 5;
  error_like sub { $sql->where({a => {'=' => \%value}}) }, qr/^Tied and magical values are not supported/,
    'tied -value';
  my @array;
  tie $array[0], 'SQLAXSTestCounter', 1;
  my %hash;
  tie $hash{a},    'SQLAXSTestCounter', 1;
  tie my $literal, 'SQLAXSTestCounter', 'a = b';
  local $SQLAXSTestCounter::CALLS = 0;
  error_like sub { $sql->where(\%hash) },                    $magical, 'value';
  error_like sub { $sql->where({a => \@array}) },            $magical, 'value in an array';
  error_like sub { $sql->where({a => {-in => \@array}}) },   $magical, 'value of an operator';
  error_like sub { $sql->where(\$literal) },                 $magical, 'literal SQL';
  error_like sub { $sql->where({a => \$literal}) },          $magical, 'literal SQL for a column';
  error_like sub { $sql->select(\@array) },                  $magical, 'table';
  error_like sub { $sql->select('t', \@array) },             $magical, 'field';
  error_like sub { $sql->select('t', '*', undef, \@array) }, $magical, 'order';
  error_like sub { $sql->insert('t', \%hash) },              $magical, 'insert';
  error_like sub { $sql->insert('t', \@array) },             $magical, 'insert an array';
  error_like sub { $sql->update('t', \%hash) },              $magical, 'update';
  error_like sub { $sql->values(\%hash) },                   $magical, 'values method';
  error_like sub { 'a = b' =~ /(.+)/; $sql->where(\$1) },    $magical, 'capture variable as literal SQL';
  is $SQLAXSTestCounter::CALLS, 0, 'nothing was fetched';
};

subtest 'Arguments are fetched once, before anything else happens' => sub {
  tie my $table,  'SQLAXSTestCounter', 'users';
  tie my $fields, 'SQLAXSTestCounter', ['id'];
  tie my $where,  'SQLAXSTestCounter', {id    => 1};
  tie my $order,  'SQLAXSTestCounter', {limit => 5};
  local $SQLAXSTestCounter::CALLS = 0;
  is_deeply [$sql->select($table, $fields, $where, $order)],
    ['SELECT "id" FROM "users" WHERE "id" = ?  LIMIT ?', 1, 5], 'right statement';
  is $SQLAXSTestCounter::CALLS, 4, 'four arguments';

  tie my $data,    'SQLAXSTestCounter', {a         => 1};
  tie my $options, 'SQLAXSTestCounter', {returning => 'id'};
  is_deeply [$sql->insert($table, $data, $options)], ['INSERT INTO "users" ("a") VALUES (?)  RETURNING "id"', 1],
    'insert';
  is_deeply [$sql->update($table, $data, $where, $options)],
    ['UPDATE "users" SET "a" = ? WHERE "id" = ? RETURNING "id"', 1, 1], 'update';
  is_deeply [$sql->delete($table, $where, $options)], ['DELETE FROM "users" WHERE "id" = ? RETURNING "id"', 1],
    'delete';
  is_deeply [$sql->where($where, $order)], [' WHERE ( "id" = ? ) LIMIT ?', 1, 5], 'where';
  is_deeply [$sql->values($data)],         [1],                                   'values';
  is $SQLAXSTestCounter::CALLS, 17, 'once for each argument';

  tie my $quote, 'SQLAXSTestCounter', '`';
  tie my $name,  'SQLAXSTestCounter', 'quote_char';
  is scalar SQL::Abstract::XS->new($name, $quote)->select('t'),          'SELECT * FROM `t`', 'options of new';
  is scalar SQL::Abstract::XS->new({quote_char => $quote})->select('t'), 'SELECT * FROM `t`', 'copied into a hash';

  'users' =~ /(\w+)/;
  is scalar $sql->select($1), 'SELECT * FROM "users"', 'capture variable';
  is_deeply [$sql->where({a => $1})], [' WHERE ( "a" = ? )', 'users'], 'capture variable in a hash';
};

subtest 'The Perl stack can move while arguments are fetched' => sub {
  tie my $table, 'SQLAXSTestStack', 'users';
  tie my $where, 'SQLAXSTestStack', {a => [1 .. 50]};
  tie my $data,  'SQLAXSTestStack', {a => 1, b => 2};
  my @select = $sql->select($table, '*', $where);
  is $select[0], 'SELECT * FROM "users" WHERE ( ' . join(' OR ', ('"a" = ?') x 50) . ' )', 'right statement';
  is_deeply [@select[1 .. 50]],            [1 .. 50],                                              'right values';
  is_deeply [$sql->insert($table, $data)], ['INSERT INTO "users" ("a", "b") VALUES (?, ?)', 1, 2], 'insert';
  is_deeply [$sql->update($table, $data, $where)]->[1], 1,                                         'update';
  is_deeply [$sql->delete($table, $where)]->[50],       50,                                        'delete';
  is_deeply [$sql->where($where)]->[50],                50,                                        'where';
  is_deeply [$sql->values($data)],                      [1, 2],                                    'values';
  tie my $quote, 'SQLAXSTestStack', '`';
  is scalar SQL::Abstract::XS->new(name_sep => '.', quote_char => $quote)->select('t'), 'SELECT * FROM `t`', 'new';
  is_deeply [map { scalar $sql->select($table) } 1 .. 3], [('SELECT * FROM "users"') x 3], 'in a list';
};

subtest 'Hash iterators are left the way "keys" leaves them' => sub {
  my $count = sub {
    my ($hash, $n) = (shift, 0);
    while (my ($key) = each %$hash) { $n++ }
    return $n;
  };
  my ($where, $ops, $order, $set, $row) = ({a => 1, b => 2}, {'>' => 1, '<' => 5}, {-desc => 'a'}, {a => 1}, {a => 1});
  $sql->select('t', '*', {%$where, c => $ops}, $order);
  $sql->where($where);
  $sql->update('t', $set, $where, {returning => 'a'});
  $sql->insert('t', [$row, $row], {on_conflict => [a => $set]});
  my @values = $sql->values($where);
  is_deeply [map { $count->($_) } $where, $ops, $order, $set, $row], [2, 2, 1, 1, 1], 'all iterators are at the start';

  my ($bad, $options, $new) = ({a => 1, -b => 2}, {returning => 'a', bogus => 1}, {case => 'lower', bogus => 1});
  error_like sub { $sql->insert('t', [$row, $bad]) }, qr/^Column names that start with "-" are not supported/,
    'right error';
  error_like sub { $sql->insert('t', $row, $options) }, qr/^Unknown option "bogus"/, 'right error';
  error_like sub { $sql->select('t', '*', undef, {limit => 1, bogus => 1, -asc => 'a'}) }, qr/^Hashes in order_by/,
    'right error';
  error_like sub { SQL::Abstract::XS->new($new) }, qr/^Unknown or unsupported option "bogus"/, 'right error';
  is_deeply [map { $count->($_) } $bad, $options, $new], [2, 2, 2], 'also after errors';
};

subtest 'Broken UTF-8 runs no warning handler' => sub {
  require Encode;
  Encode::_utf8_on(my $broken = "\xc3");
  my %where = ($broken => 1, "\xe9" => 2, "\xc3\xa9" => 3);
  my $calls = 0;
  local $SIG{__WARN__} = sub { $calls++ };
  my @where = eval { $sql->where(\%where) };
  is $@,            '', 'no error';
  is scalar @where, 4,  'statement and values';
  is $calls,        0,  'no warnings';

  # These three are only in one order if all keys are compared the same way
  my %order = ($broken => 1, "\x{e9}\x{100}" => 2, "\xea" => 3);
  is_deeply [($sql->where(\%order))[1 .. 3]], [2, 3, 1], 'one order for all keys';
  is $calls, 0, 'no warnings';
};

subtest 'Magic that XS modules attach' => sub {
  plan skip_all => 'Variable::Magic required' unless eval { require Variable::Magic; 1 };
  my $cast  = sub { Variable::Magic::cast($_[0], Variable::Magic::wizard(@_[1 .. $#_])) };
  my $calls = 0;
  my $code  = sub { $calls++; 100_000 };

  # The length an array claims to have is not trusted
  my @literal = ('x = ?', 1);
  $cast->(\@literal, len => $code);
  is_deeply [$sql->where(\\@literal)], [' WHERE ( x = ? )', 1], 'array with length magic';
  my @in = (1, 2);
  $cast->(\@in, len => $code);
  is_deeply [$sql->where({a => {-in => \@in}})], [' WHERE ( "a" IN ( ?, ? ) )', 1, 2], 'list with length magic';

  # Data that is only attached is fine, magic that wants to be called is not
  my %data = (a => 1);
  $cast->(\%data, data => sub {'attached'});
  is_deeply [$sql->where(\%data)], [' WHERE ( "a" = ? )', 1], 'hash with attached data';
  my %get = (a => 1);
  $cast->(\%get, get => $code, fetch => $code, copy => $code);
  error_like sub { $sql->where(\%get) }, qr/^Tied and magical arrays and hashes are not supported/,
    'hash with get magic';
  my @set = (a => 1);
  $cast->(\@set, set => $code);
  error_like sub { $sql->where(\@set) }, qr/^Tied and magical arrays and hashes are not supported/,
    'array with set magic';
  is $calls, 0, 'no code ran';
};

subtest 'Data that uses the same structure many times' => sub {
  my $where = {a => 1};
  $where = [-and => [$where, $where]] for 1 .. 40;
  error_like sub { $sql->where($where) }, qr/^More than 65535 bind values are not supported/, 'a trillion conditions';

  # No values and no SQL, so only the work is limited
  my $nothing = [];
  $nothing = [$nothing, $nothing] for 1 .. 30;
  error_like sub { $sql->where($nothing) }, qr/^Data structure is too large at/, 'a billion times nothing';

  # A name that is checked and not written is work too
  my $long = 'x' x 1_000_000;
  is scalar $sql->where({$long => {-in => []}}), ' WHERE ( 0=1 )', 'a long name for nothing';
  error_like sub {
    $sql->where({$long => [map { {-in => []} } 1 .. 100]});
  }, qr/^Data structure is too large at/, 'a long name for nothing, a hundred times';

  my @most = $sql->where({a => {-in => [1 .. 65_535]}});
  is scalar @most, 65_536, 'as many values as PostgreSQL takes';
  error_like sub { $sql->where({a => {-in => [1 .. 65_536]}}) }, qr/^More than 65535 bind values are not supported/,
    'one more';
  error_like sub {
    $sql->insert('t', [map { {a => $_, b => $_} } 1 .. 32_768]);
  }, qr/^More than 65535 bind values are not supported/, 'too many rows';
  my %values = map { ("k$_" => $_) } 1 .. 65_536;
  error_like sub { $sql->values(\%values) }, qr/^More than 65535 bind values are not supported/, 'too many values';
};

subtest 'Objects are bind values and never asked for anything' => sub {
  my $object = bless [], 'SQLAXSTestOverloaded';
  local $SQLAXSTestCounter::CALLS = 0;
  my @where = $sql->where({a => $object, b => [$object], c => {-in => [$object]}, d => {'>' => $object}});
  is $where[0], ' WHERE ( ( "a" = ? AND "b" = ? AND "c" IN ( ? ) AND "d" > ? ) )', 'right statement';
  ok !grep({ ref $_ ne 'SQLAXSTestOverloaded' } @where[1 .. 4]), 'right values';
  is scalar(@{[$sql->insert('t', {a => $object})]}),                 2, 'insert';
  is scalar(@{[$sql->insert('t', [$object, $object])]}),             3, 'insert an array';
  is scalar(@{[$sql->update('t', {a => $object}, {b => $object})]}), 3, 'update';
  is scalar(@{[$sql->select('t', '*', undef, {limit => $object})]}), 2, 'limit';
  is scalar(@{[$sql->where(\['a = ?', $object])]}),                  2, 'literal SQL';
  is scalar(@{[$sql->values({a => $object})]}),                      1, 'values';

  my $string = qr/must be a string/;
  error_like sub { $sql->select($object) },                    qr/^Table must be a string or a reference/,  'table';
  error_like sub { $sql->select([$object]) },                  qr/^Table must be a string or a reference/,  'tables';
  error_like sub { $sql->select('t', $object) },               qr/^Fields must be a string or an array/,    'fields';
  error_like sub { $sql->select('t', [$object]) },             qr/^Field must be a string or a reference/,  'field';
  error_like sub { $sql->select('t', '*', $object) },          qr/^Conditions must be a hash, an array or/, 'where';
  error_like sub { $sql->select('t', '*', undef, $object) },   qr/^Values in order_by must be/,             'order';
  error_like sub { $sql->select('t', '*', undef, [$object]) }, qr/^Values in order_by must be/,             'order';
  error_like sub { $sql->select('t', '*', undef, {for => $object}) }, qr/^for must be "update" or/, 'for';
  error_like sub { $sql->where({a => {-ident => $object}}) },         $string,                      'identifier';
  error_like sub { $sql->where(\[$object]) },                         $string,                      'literal SQL';
  is scalar(@{[$sql->where({-bool => $object})]}), 2, 'bool';
  error_like sub { $sql->insert('t', $object) },                          qr/^Values to insert must be/,   'insert';
  error_like sub { $sql->insert('t', {a => 1}, $object) },                qr/^Options must be a hash/,     'options';
  error_like sub { $sql->insert('t', {a => 1}, {returning => $object}) }, qr/^Value in returning must be/, 'returning';
  error_like sub { $sql->update('t', $object) },                    qr/^Values to set must be a hash/,     'update';
  error_like sub { $sql->values($object) },                         qr/^Values must be a hash/,            'values';
  error_like sub { SQL::Abstract::XS->new($object) },               qr/^Options must be a hash or a list/, 'new';
  error_like sub { SQL::Abstract::XS->new(quote_char => $object) }, $string,                               'option';
  is $SQLAXSTestCounter::CALLS, 0, 'no overloaded operator was called';
};

subtest 'Dialects' => sub {
  my $sqlite = SQL::Abstract::XS->new(name_sep => '.', quote_char => '"', dialect => 'SQLite');
  my $offset = sub { $sqlite->select('t', '*', undef, {offset => $_[0]}) };
  local $SQLAXSTestCounter::CALLS = 0;
  tie my %options, 'Tie::StdHash';
  my %value = (limit => undef);
  tie $value{offset}, 'SQLAXSTestCounter', 5;
  error_like sub { $sqlite->select('t', '*', undef, \%options) }, $tied,    'tied options';
  error_like sub { $sqlite->select('t', '*', undef, \%value) },   $magical, 'tied offset';
  %value = (offset => 5);
  tie $value{limit}, 'SQLAXSTestCounter', undef;
  error_like sub { $sqlite->select('t', '*', undef, \%value) }, $magical,                        'tied limit';
  error_like sub { $offset->([]) },                             qr/^offset must be a number at/, 'array';
  error_like sub {
    $offset->(sub {1});
  }, qr/^Code, glob and other exotic references are not supported at/, 'code';
  my $object = bless [], 'SQLAXSTestOverloaded';
  is ref(($offset->($object))[1]), 'SQLAXSTestOverloaded', 'object';
  is $SQLAXSTestCounter::CALLS,    0,                      'no code ran';

  my $most = sub { $sqlite->where({a => {-in => [1 .. $_[0]]}}, {offset => 1}) };
  my @most = $most->(65_534);
  is scalar @most, 65_536, 'offset is the last possible value';
  like $most[0], qr/ LIMIT -1 OFFSET \?\z/, 'right end';
  error_like sub { $most->(65_535) }, qr/^More than 65535 bind values are not supported/, 'one more';

  # Bytes first and characters later, so this is generated twice
  is_deeply [$sqlite->select("t\x{e4}", '*', {"\x{442}" => 1}, {offset => 2})],
    [qq{SELECT * FROM "t\x{e4}" WHERE "\x{442}" = ?  LIMIT -1 OFFSET ?}, 1, 2], 'only one limit';
};

subtest 'Values that are not strings' => sub {
  my $exotic = qr/^Code, glob and other exotic references are not supported at/;
  error_like sub {
    $sql->where(sub {1});
  }, $exotic, 'code';
  error_like sub {
    $sql->where({a => sub {1}});
  }, $exotic, 'code as a value';
  error_like sub { $sql->where({a => \*STDOUT}) },       $exotic, 'glob';
  error_like sub { $sql->where({a => [\&error_like]}) }, $exotic, 'code in an array';
  error_like sub { $sql->select(\*STDOUT) },             $exotic, 'glob as a table';
  error_like sub { $sql->where({a => \\'x'}) }, qr/^References to references are not supported, except/, 'ref to ref';
  error_like sub { $sql->where({a => \{}}) },   qr/^References to references are not supported, except/, 'ref to hash';
  error_like sub { $sql->where(\undef) },       qr/^Literal SQL must be a string, not undef at/,         'ref to undef';

  is_deeply [$sql->where({a => *STDOUT})],        [' WHERE ( "a" = ? )', *STDOUT],                   'globs are values';
  is_deeply [$sql->where({a => dualvar 5, 'x'})], [' WHERE ( "a" = ? )', 'x'],                       'dualvar';
  is_deeply [$sql->where({a => 1.5, b => -0.0})], [' WHERE ( ( "a" = ? AND "b" = ? ) )', 1.5, -0.0], 'numbers';
  is_deeply [$sql->where({1.5 => 1})],            [' WHERE ( "1"."5" = ? )', 1],                     'number as a name';
  is_deeply [$sql->select(5)],                    ['SELECT * FROM "5"'],        'number as a table';
  is_deeply [$sql->where({a => qr/x/})]->[1],     qr/x/,                        'regular expression';
  is_deeply [$sql->where({a => v1.2})],           [' WHERE ( "a" = ? )', v1.2], 'version string';

  my @sparse;
  $#sparse = 2;
  is_deeply [$sql->where({a => \@sparse})], [' WHERE ( ( "a" IS NULL OR "a" IS NULL OR "a" IS NULL ) )'], 'no values';
  error_like sub { $sql->where(\@sparse) }, qr/^Supplying an empty left hand side argument is not supported/,
    'no names';
  error_like sub { $sql->select(\@sparse) }, qr/^Table must be a string or a reference to literal SQL at/, 'no tables';
};

subtest 'Weak references' => sub {
  my $values = [1, 2];
  my $where  = {a => $values};
  weaken $where->{a};
  is_deeply [$sql->where($where)], [' WHERE ( ( "a" = ? OR "a" = ? ) )', 1, 2], 'weak reference';
  my $copy = $values;
  weaken $copy;
  is_deeply [$sql->where({a => $values})], [' WHERE ( ( "a" = ? OR "a" = ? ) )', 1, 2], 'target of a weak reference';
  my $hash = {a => 1};
  weaken(my $weak = $hash);
  is_deeply [$sql->where($hash)], [' WHERE ( "a" = ? )', 1], 'hash';
};

subtest 'Nothing is shared with the caller' => sub {
  my $where = {a => 1, b => [2, 3], c => \['= ?', 4]};
  my @first = $sql->where($where);
  $first[$_] = 'changed' for 1 .. 4;
  is_deeply $where, {a => 1, b => [2, 3], c => \['= ?', 4]}, 'changed results do not change the arguments';
  my @second = $sql->where($where);
  $where->{a} = 5;
  is_deeply \@second, [' WHERE ( ( "a" = ? AND ( "b" = ? OR "b" = ? ) AND "c" = ? ) )', 1, 2, 3, 4],
    'changed arguments do not change the results';

  my $fields = [\['? AS a', 1], 'b'];
  $sql->select('t', $fields) for 1 .. 2;
  is_deeply $fields, [\['? AS a', 1], 'b'], 'arguments are never modified';

  Internals::SvREADONLY(my $name = 'users', 1);
  is scalar $sql->select($name), 'SELECT * FROM "users"', 'read-only arguments';
  my $statement = $sql->select('t');
  $statement .= ' more';
  is scalar $sql->select('t'), 'SELECT * FROM "t"', 'results are new strings';
};

subtest 'Size' => sub {
  my $long = 'x' x 100_000;
  is length($sql->where({$long => 1})), 100_017,                   'long name';
  is scalar $sql->select($long),        qq{SELECT * FROM "$long"}, 'long table';
  my @in = $sql->where({a => {-in => [1 .. 50_000]}});
  is length $in[0], 150_020, 'long list';
  is_deeply [@in[1, 50_000]], [1, 50_000], 'right values';
  my @keys = $sql->where({map { ("k$_" => $_) } 1 .. 1000});
  is scalar @keys, 1001, 'many keys';
  is_deeply [@keys[1, 2, 1000]], [1, 10, 999], 'sorted like Perl sorts them';
  my @rows = $sql->insert('t', [map { {a => $_, b => $_} } 1 .. 2000]);
  is scalar @rows, 4001, 'many rows';
  my @literal = $sql->where(\[join(' AND ', ('a = ?') x 5000), 1 .. 5000]);
  is scalar @literal,                                        5001, 'many values in literal SQL';
  is scalar(@{[$sql->select('t', [map {"c$_"} 1 .. 500])]}), 1,    'many fields';

  # Parentheses around literal SQL, each pair is looked at once
  my $nested = ('(' x 200_000) . '(1) + (2)' . (')' x 200_000);
  is scalar $sql->where({a => {-in => \$nested}}), ' WHERE ( "a" IN ( (1) + (2) ) )', 'many parentheses';
  $nested = ('( ' x 200_000) . '(1)' . (')' x 199_999) . ' + 2)';
  is length $sql->where({a => {-in => \$nested}}), 600_027, 'many parentheses that have to stay';
};

subtest 'Literal SQL passes through as it is' => sub {
  is scalar $sql->where(\"a = '\0'"),      " WHERE ( a = '\0' )",      'NUL';
  is scalar $sql->where(\"a = 1; DROP x"), ' WHERE ( a = 1; DROP x )', 'no guard for literal SQL';
  is scalar $sql->where(\"\n"),            " WHERE ( \n )",            'whitespace';
};

subtest 'Errors leave nothing behind' => sub {
  my $where = {a => 1, b => {-in => [1, 2]}, c => {-bogus2 => 1}};
  for (1 .. 3) {
    error_like sub { $sql->where($where) }, qr/^Operator "-bogus2" must not end with a digit at/, 'same error again';
  }
  delete $where->{c};
  is_deeply [$sql->where($where)], [' WHERE ( ( "a" = ? AND "b" IN ( ?, ? ) ) )', 1, 1, 2], 'hash can be used again';
  my $options = {limit => 1, bogus => 1};
  error_like sub { $sql->select('t', '*', undef, $options) }, qr/^Unknown option "bogus" at/, 'unknown option';
  is_deeply [sort keys %$options], ['bogus', 'limit'], 'iterator was reset';
};

is_deeply \@warnings, [], 'no warnings';

done_testing;
