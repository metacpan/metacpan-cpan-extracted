use strict;
use warnings;

# Byte and character strings in names, literal SQL and values. No "use utf8": every string says what it is.
use Test::More;
use SQL::Abstract::XS;

my $sql = SQL::Abstract::XS->new(array_datatypes => 1, name_sep => '.', quote_char => '"');

# Same characters, with and without the UTF-8 flag
my $bytes = "n\x{e4}me";
my $chars = "n\x{e4}me";
utf8::upgrade $chars;
my $wide = "\x{442}\x{435}\x{441}\x{442}";

subtest 'Strings stay what they are' => sub {
  my $statement = $sql->select('t', ['a'], {b => 1});
  ok !utf8::is_utf8($statement), 'bytes if everything is ASCII';
  $statement = $sql->select($bytes, [$bytes], {$bytes => 1}, $bytes);
  is $statement, qq{SELECT "$bytes" FROM "$bytes" WHERE "$bytes" = ?  ORDER BY "$bytes"}, 'right statement';
  ok !utf8::is_utf8($statement), 'bytes if everything is bytes';
  $statement = $sql->select('t', '*', \"a = '\x{ff}\x{fe}'");
  is $statement, "SELECT * FROM \"t\" WHERE a = '\x{ff}\x{fe}'", 'binary literal SQL';
  ok !utf8::is_utf8($statement), 'still bytes';
  $statement = $sql->where({$bytes => 1, $wide => {-in => []}});
  is $statement, qq{ WHERE ( ( "$bytes" = ? AND 0=1 ) )}, 'right statement';
  ok !utf8::is_utf8($statement), 'bytes if the name with characters is only checked';
  $statement = $sql->select($wide, [$wide], {$wide => 1}, $wide);
  is $statement, qq{SELECT "$wide" FROM "$wide" WHERE "$wide" = ?  ORDER BY "$wide"}, 'right statement';
  ok utf8::is_utf8($statement), 'characters';
  $statement = $sql->select($chars);
  is $statement, qq{SELECT * FROM "$bytes"}, 'same characters';
  ok utf8::is_utf8($statement), 'characters if the name has characters';
};

subtest 'Bytes and characters in one statement' => sub {
  my @parts = ($bytes, $chars, $wide, 'ascii');
  for my $table (@parts) {
    for my $field (@parts) {
      for my $column (@parts) {
        my %where     = ($column => 1, plain => 2, "$column 2" => 3);
        my $statement = $sql->select($table, [$field], \%where);
        my $where     = join ' AND ', map {qq{"$_" = ?}} sort keys %where;
        is $statement, qq{SELECT "$field" FROM "$table" WHERE ( $where )}, 'right statement';
      }
    }
  }
};

subtest 'Characters after bytes' => sub {

  # The statement has to be started again here, and nothing may be left over from the first attempt
  my @where = $sql->where([$bytes => 1, 'b' => [2, 3], -not => {$wide => 4}, -or => [$bytes => 5, $wide => 6]]);
  is $where[0],
    qq{ WHERE ( ( "$bytes" = ? OR ( "b" = ? OR "b" = ? ) OR (NOT "$wide" = ?) OR ( "$bytes" = ? OR "$wide" = ? ) ) )},
    'right statement';
  is_deeply [@where[1 .. $#where]], [1, 2, 3, 4, 5, 6], 'every value once';
  ok utf8::is_utf8($where[0]), 'characters';

  my @insert = $sql->insert('t', {$bytes => 1, $wide => 2, "x$bytes" => [3]}, {returning => [$wide, $bytes]});
  is $insert[0], qq{INSERT INTO "t" ("$bytes", "x$bytes", "$wide") VALUES (?, ?, ?)  RETURNING "$wide", "$bytes"},
    'right statement';
  is_deeply [@insert[1 .. $#insert]], [1, [3], 2], 'every value once';

  my @update = $sql->update('t', {a => \["'$bytes' || ?", 1]}, {b => \"= '$wide'", c => {-in => [2, 3]}});
  is $update[0], qq{UPDATE "t" SET "a" = '$bytes' || ? WHERE ( "b" = '$wide' AND "c" IN ( ?, ? ) )}, 'right statement';
  is_deeply [@update[1 .. $#update]], [1, 2, 3], 'every value once';

  my @bulk = $sql->insert('t', [{$bytes => 1}, {$wide => 2}]);
  is $bulk[0], qq{INSERT INTO "t" ("$bytes", "$wide") VALUES (?, DEFAULT), (DEFAULT, ?)}, 'right statement';
  is_deeply [@bulk[1 .. $#bulk]], [1, 2], 'every value once';

  is scalar $sql->delete($bytes, {$wide => {-ident => $bytes}}), qq{DELETE FROM "$bytes" WHERE "$wide" = "$bytes"},
    'right statement';
  is scalar $sql->select([$bytes, [-left => $wide, $bytes => $wide]]),
    qq{SELECT * FROM "$bytes" LEFT JOIN "$wide" ON ("$wide"."$bytes" = "$bytes"."$wide")}, 'right statement';
};

subtest 'Keys are sorted as characters' => sub {
  my %where = ("\x{e9}t\x{e9}" => 1, "\x{442}" => 2, "\x{e9}" => 3, "z" => 4, "\x{e9}\x{442}" => 5, "\x{100}" => 6);
  $where{"k$_"} = $_ for 10 .. 30;
  my @keys  = sort keys %where;
  my @where = $sql->where(\%where);
  is $where[0], ' WHERE ( ( ' . join(' AND ', map {qq{"$_" = ?}} @keys) . ' ) )', 'right order';
  is_deeply [@where[1 .. $#where]], [@where{@keys}], 'right values';

  delete $where{"k$_"} for 10 .. 30;
  @keys  = sort keys %where;
  @where = $sql->where(\%where);
  is $where[0], ' WHERE ( ( ' . join(' AND ', map {qq{"$_" = ?}} @keys) . ' ) )', 'right order with few keys';
  my @insert = $sql->insert('t', \%where);
  is $insert[0], 'INSERT INTO "t" (' . join(', ', map {qq{"$_"}} @keys) . ') VALUES (?, ?, ?, ?, ?, ?)', 'insert';
  is_deeply [@insert[1 .. $#insert]], [@where{@keys}], 'right values';

  # Every pair of short keys from characters around the borders, with both ways of sorting them
  my @chars = ('a', "\x{7f}", "\x{80}", "\x{bf}", "\x{c0}", "\x{ff}", "\x{100}", "\x{7ff}", "\x{800}", "\x{263a}");
  my @names = (
    @chars,
    map {
      my $first = $_;
      map {"$first$_"} @chars
    } @chars
  );
  my $wrong = 0;
  for my $n (0 .. 12) {
    my %columns = map { $names[($_ * 7 + $n * 13) % @names] => 1 } 0 .. ($n < 6 ? 5 : 40);
    my $expect  = 'INSERT INTO "t" (' . join(', ', map {qq{"$_"}} sort keys %columns) . ')';
    $wrong++ unless index(scalar $sql->insert('t', \%columns), $expect) == 0;
  }
  is $wrong, 0, 'same order as sort for mixed keys';
};

subtest 'Values are not touched' => sub {
  my $binary = "\x{ff}\x{00}\x{fe}";
  my @where  = $sql->where({a => $binary, $wide => $wide, c => $chars});
  is_deeply [@where[1 .. 3]], [$binary, $chars, $wide], 'right values';
  ok !utf8::is_utf8($where[1]), 'bytes are still bytes';
  ok utf8::is_utf8($where[2]),  'characters are still characters';
  ok utf8::is_utf8($where[3]),  'characters are still characters';
  ok !utf8::is_utf8($binary),   'argument is unchanged';
  ok !utf8::is_utf8($bytes),    'name is unchanged';
};

subtest 'Columns of bind values' => sub {
  my $columns = SQL::Abstract::XS->new(bindtype => 'columns', quote_char => '"');
  my @where   = $columns->where({$wide => 1, $bytes => 2, a => 3});
  is_deeply [@where[1 .. 3]], [['a', 3], [$bytes, 2], [$wide, 1]], 'right values';
  ok utf8::is_utf8($where[3][0]),  'character name';
  ok !utf8::is_utf8($where[1][0]), 'byte name';
};

subtest 'Quoting' => sub {
  is scalar $sql->select(qq{$wide"$wide.$bytes"}), qq{SELECT * FROM "$wide""$wide"."$bytes"""}, 'quotes in names';
  my $brackets = SQL::Abstract::XS->new(quote_char => ['[', ']'], name_sep => '.', escape_char => '\\');
  is scalar $brackets->select("$wide]$bytes.$wide"), "SELECT * FROM [$wide\\]$bytes].[$wide]", 'brackets';
  my $plain = SQL::Abstract::XS->new;
  is scalar $plain->select("$wide.$bytes"), "SELECT * FROM $wide.$bytes", 'no quoting';
  my $lower = SQL::Abstract::XS->new(case => 'lower');
  is scalar $lower->select('T', '*', {$wide => {-LIKE => 'X'}}), "select * from T where $wide like ?",
    'only keywords are lower case';
};

subtest 'Errors' => sub {
  eval { $sql->where({"$wide..x" => 1}) };
  like $@, qr/^Identifier "\Q$wide\E\.\.x" has an empty part at/, 'characters in the message';
  eval { $sql->where({"$bytes..x" => 1}) };
  like $@, qr/^Identifier "\Q$bytes\E\.\.x" has an empty part at/, 'bytes in the message';
  eval { $sql->where({a => {$wide => 1}}) };
  like $@, qr/^Operator /, 'operators are ASCII';
  eval { $sql->where({("\x{442}" x 100) . '..' => 1}) };
  like $@, qr/^Identifier "\x{442}{30}" has an empty part at/, 'long names are cut between characters';
  eval { $sql->where({"a\0b" => 1}) };
  like $@, qr/^Identifiers must not contain NUL bytes at/, 'NUL';
};

done_testing;
