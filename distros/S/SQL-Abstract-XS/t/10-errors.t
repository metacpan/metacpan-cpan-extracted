use strict;
use warnings;

use Test::More;
use SQL::Abstract::XS;

sub error_like {
  my ($cb, $regex, $name) = @_;
  local $Test::Builder::Level = $Test::Builder::Level + 1;
  eval { $cb->() };
  like $@, $regex, $name;
}

my $class = 'SQL::Abstract::XS';
my $sql   = $class->new(name_sep => '.', quote_char => '"');

subtest 'Options' => sub {
  error_like sub { $class->new('quote_char') }, qr/^Options must be a hash or a list of names and values at/, 'odd';
  error_like sub { $class->new([]) },           qr/^Options must be a hash or a list of names and values at/, 'array';
  error_like sub { $class->new(undef, 1) },     qr/^Option name must be a string, not undef at/,              'undef';
  error_like sub { $class->new({}, 1) },        qr/^Option name must be a string, not a reference at/,        'ref';
  error_like sub { $class->new(convert => 'upper') },  qr/^Unknown or unsupported option "convert" at/,       'convert';
  error_like sub { $class->new({special_ops => []}) }, qr/^Unknown or unsupported option "special_ops" at/,   'hash';
  error_like sub { $class->new(injection_guard => qr/x/) }, qr/^Unknown or unsupported option "injection_guard" at/,
    'injection_guard';
  error_like sub { $class->new(Quote_Char     => '"') }, qr/^Unknown or unsupported option "Quote_Char" at/, 'case';
  error_like sub { $class->new("quote_char\0" => '"') }, qr/^Unknown or unsupported option/,                 'NUL';
  error_like sub { $class->new('x' x 1000     => '"') }, qr/^Unknown or unsupported option "x{60}" at/,
    'long names are shortened';
};

subtest 'Option values' => sub {
  my $long = qr/must be between 1 and 8 characters long at/;
  error_like sub { $class->new(quote_char  => 'x' x 9) },        qr/^Option "quote_char" $long/,  'long quote_char';
  error_like sub { $class->new(escape_char => 'x' x 9) },        qr/^Option "escape_char" $long/, 'long escape_char';
  error_like sub { $class->new(name_sep    => 'x' x 9) },        qr/^Option "name_sep" $long/,    'long name_sep';
  error_like sub { $class->new(quote_char  => ['x' x 9, ']']) }, qr/^Option "quote_char" $long/,  'long left quote';
  error_like sub { $class->new(quote_char  => ['[', '']) },      qr/^Option "quote_char" $long/,  'empty right quote';
  error_like sub { $class->new(cmp => 'x' x 65) }, qr/^Option "cmp" must be between 1 and 64 characters long at/,
    'long cmp';
  error_like sub { $class->new(sqltrue => 'x' x 65) },
    qr/^Option "sqltrue" must be between 1 and 64 characters long at/, 'long sqltrue';
  error_like sub { $class->new(sqlfalse => 'x' x 65) },
    qr/^Option "sqlfalse" must be between 1 and 64 characters long at/, 'long sqlfalse';

  my $chars = qr/contains unsupported characters at/;
  error_like sub { $class->new(quote_char => "\n") },       qr/^Option "quote_char" $chars/, 'control character';
  error_like sub { $class->new(quote_char => "\0") },       qr/^Option "quote_char" $chars/, 'NUL';
  error_like sub { $class->new(quote_char => "\x{263a}") }, qr/^Option "quote_char" $chars/, 'character string';
  error_like sub { $class->new(name_sep   => "\x{e4}") },   qr/^Option "name_sep" $chars/,   'byte string';
  error_like sub { $class->new(sqltrue    => "1\t") },      qr/^Option "sqltrue" $chars/,    'tab';

  error_like sub { $class->new(quote_char => [1, 2, 3]) },
    qr/^Option "quote_char" must be a string or an array with two strings at/, 'three quotes';
  error_like sub { $class->new(quote_char => ['"']) },
    qr/^Option "quote_char" must be a string or an array with two strings at/, 'one quote';
  error_like sub { $class->new(quote_char => {}) }, qr/^quote_char must be a string, not a reference at/,     'hash';
  error_like sub { $class->new(quote_char => [undef, '"']) }, qr/^quote_char must be a string, not undef at/, 'undef';
  error_like sub { $class->new(name_sep   => \'.') },    qr/^name_sep must be a string, not a reference at/,  'ref';
  error_like sub { $class->new(case       => 'title') }, qr/^Option "case" must be "lower" or "upper" at/,    'case';
  error_like sub { $class->new(case       => 'LOWER') }, qr/^Option "case" must be "lower" or "upper" at/,    'LOWER';
  error_like sub { $class->new(logic      => 'xor') },   qr/^Option "logic" must be "and" or "or" at/,        'logic';
  error_like sub { $class->new(bindtype   => 'rows') }, qr/^Option "bindtype" must be "normal" or "columns" at/,
    'bindtype';
  my $dialect = qr/^Option "dialect" must be "Pg" or "SQLite" at/;
  error_like sub { $class->new(dialect => $_->[0]) }, $dialect, "dialect: $_->[1]"
    for ['sqlite', 'lower case'], ['mysql', 'other database'], ['SQLite ', 'space'], ['SQL', 'start of a name'],
    ["SQLite\0", 'NUL'], ["\x{263a}", 'character string'], ["\x{e4}", 'byte string'], ['x' x 100_000, 'long'];
  error_like sub { $class->new(dialect => []) },   qr/^dialect must be a string, not a reference at/, 'dialect: array';
  error_like sub { $class->new({dialect => {}}) }, qr/^dialect must be a string, not a reference at/, 'dialect: hash';
  error_like sub { $class->new(dialect => bless [], 'Foo') }, qr/^dialect must be a string, not a reference at/,
    'dialect: object';
  error_like sub { $class->new(array_datatypes => 0) }, qr/^Option "array_datatypes" cannot be turned off, arrays/,
    'array_datatypes';
  error_like sub { $class->new({array_datatypes => ''}) }, qr/^Option "array_datatypes" cannot be turned off/, 'empty';
  error_like sub { $class->new(cmp => 'in') },       qr/^Option "cmp" does not support this operator at/, 'in';
  error_like sub { $class->new(cmp => '-between') }, qr/^Option "cmp" does not support this operator at/, 'between';
  error_like sub { $class->new(cmp => '-and') },     qr/^Option "cmp" does not support this operator at/, 'and';
  error_like sub { $class->new(cmp => '; drop') },   qr/^Possible SQL injection attempt '; drop'/,        'guard';
};

subtest 'Options that are not set' => sub {
  my @false = (quote_char => undef, escape_char => undef, name_sep => '', case => 0, array_datatypes => undef);
  push @false, cmp => undef, logic => undef, bindtype => '', sqltrue => undef, sqlfalse => '';
  is_deeply [$class->new(@false)->select('a.b', '*', {c => [1, 2], d => {-in => []}})],
    ['SELECT * FROM a.b WHERE ( ( c = ? OR c = ? ) AND 0=1 )', 1, 2], 'false values are defaults';
  is_deeply [$class->new({@false})->select('a.b')], ['SELECT * FROM a.b'], 'in a hash too';
  is scalar $class->new(quote_char => '"', quote_char => '`')->select('t'), 'SELECT * FROM `t`', 'the last one wins';
  is scalar $class->new(dialect => $_->[0])->select('t', '*', undef, {offset => 1}), 'SELECT * FROM t  OFFSET ?',
    "default dialect: $_->[1]"
    for [undef, 'undef'], ['', 'empty string'], [0, 'zero'], ['Pg', 'Pg'];
  is scalar $class->new(quote_char => '"', quote_char => undef)->select('t'), 'SELECT * FROM t', 'even if not set';
};

subtest 'Classes and objects' => sub {
  error_like sub { SQL::Abstract::XS::new() },      qr/^Usage: SQL::Abstract::XS::new\(klass, \.\.\.\) at/, 'nothing';
  error_like sub { SQL::Abstract::XS::new('') },    qr/^Class name must not be empty at/,                   'empty';
  error_like sub { SQL::Abstract::XS::new(undef) }, qr/^Class name must be a string, not undef at/,         'undef';
  error_like sub { SQL::Abstract::XS::new([]) },    qr/^Class name must be a string, not a reference at/,   'array';

  my $other = $sql->new(quote_char => '`');
  isa_ok $other, 'SQL::Abstract::XS';
  is scalar $other->select('t'), 'SELECT * FROM `t`', 'new object with its own options';
  is scalar $sql->select('t'),   'SELECT * FROM "t"', 'old object is unchanged';

  @SQLAXSTestSubclass::ISA = ('SQL::Abstract::XS');
  my $sub = SQLAXSTestSubclass->new(quote_char => '"');
  isa_ok $sub, 'SQLAXSTestSubclass';
  is scalar $sub->select('t'), 'SELECT * FROM "t"', 'subclass works';
  isa_ok $sub->new, 'SQLAXSTestSubclass';

  my $not = qr/^Not a SQL::Abstract::XS object at/;
  error_like sub { SQL::Abstract::XS->select('t') },                              $not, 'class method';
  error_like sub { SQL::Abstract::XS::select(undef, 't') },                       $not, 'undef';
  error_like sub { SQL::Abstract::XS::select({}, 't') },                          $not, 'hash';
  error_like sub { SQL::Abstract::XS::select(bless({}, $class), 't') },           $not, 'blessed hash';
  error_like sub { SQL::Abstract::XS::select(bless(\(my $x = 1), $class), 't') }, $not, 'blessed scalar';
  error_like sub { SQL::Abstract::XS::insert(bless([], $class), 't', {a => 1}) }, $not, 'insert';
  error_like sub { SQL::Abstract::XS::update(bless([], $class), 't', {a => 1}) }, $not, 'update';
  error_like sub { SQL::Abstract::XS::delete(bless([], $class), 't') },           $not, 'delete';
  error_like sub { SQL::Abstract::XS::where(bless([], $class), {a => 1}) },       $not, 'where';
  error_like sub { SQL::Abstract::XS::values(bless([], $class), {a => 1}) },      $not, 'values';

  # The options are not in the object where Perl code could reach them
  my $copy = bless \(my $y = $$sql), $class;
  error_like sub { $copy->select('t') }, $not, 'copied object';
  is $$sql, undef, 'nothing to see';
};

subtest 'Usage' => sub {
  error_like sub { $sql->select },                qr/^Usage: SQL::Abstract::XS::select\(self, table, /,       'select';
  error_like sub { $sql->select(1, 2, 3, 4, 5) }, qr/^Usage: SQL::Abstract::XS::select\(/,                    'select';
  error_like sub { $sql->insert('t') },           qr/^Usage: SQL::Abstract::XS::insert\(self, table, data, /, 'insert';
  error_like sub { $sql->insert(1, 2, 3, 4) },    qr/^Usage: SQL::Abstract::XS::insert\(/,                    'insert';
  error_like sub { $sql->update('t') },           qr/^Usage: SQL::Abstract::XS::update\(self, table, set, /,  'update';
  error_like sub { $sql->update(1, 2, 3, 4, 5) }, qr/^Usage: SQL::Abstract::XS::update\(/,                    'update';
  error_like sub { $sql->delete },                qr/^Usage: SQL::Abstract::XS::delete\(self, table, /,       'delete';
  error_like sub { $sql->delete(1, 2, 3, 4) },    qr/^Usage: SQL::Abstract::XS::delete\(/,                    'delete';
  error_like sub { $sql->where(1, 2, 3) },        qr/^Usage: SQL::Abstract::XS::where\(/,                     'where';
  error_like sub { $sql->values(1, 2) },          qr/^Usage: SQL::Abstract::XS::values\(/,                    'values';
};

subtest 'Context' => sub {
  my @list = $sql->select('t', '*', {a => 1, b => 2});
  is_deeply \@list, ['SELECT * FROM "t" WHERE ( "a" = ? AND "b" = ? )', 1, 2], 'list';
  my $scalar = $sql->select('t', '*', {a => 1, b => 2});
  is $scalar, 'SELECT * FROM "t" WHERE ( "a" = ? AND "b" = ? )', 'scalar';
  ok eval { $sql->select('t', '*', {a => 1}); 1 }, 'void';
  is scalar $sql->insert('t', {a => 1}),           'INSERT INTO "t" ("a") VALUES (?)',     'insert';
  is scalar $sql->update('t', {a => 1}, {b => 2}), 'UPDATE "t" SET "a" = ? WHERE "b" = ?', 'update';
  is scalar $sql->delete('t', {a => 1}),           'DELETE FROM "t" WHERE "a" = ?',        'delete';
  is scalar $sql->where({a => 1}),                 ' WHERE ( "a" = ? )',                   'where';
  is scalar $sql->values({a => 1, b => 2}),        2,                                      'values';
  my $count = () = $sql->values({a => 1, b => 2});
  is $count, 2, 'values in a list';
};

subtest 'Errors are reported where the call is' => sub {
  eval { $sql->select([]) };
  my $line = __LINE__ - 1;
  like $@, qr/^At least one table is required at \Q${\__FILE__}\E line $line\.$/, 'right place';
  ok !ref $@, 'a string';
};

done_testing;
