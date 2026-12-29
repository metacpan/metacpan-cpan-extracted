use strict;
use warnings;

# Taint mode cannot be switched on from here, and not every perl has it, so the checks run in a child process
use Test::More;
use IPC::Open3 qw(open3);

if (@ARGV && $ARGV[0] eq 'child') {
  require Scalar::Util;
  require SQL::Abstract::XS;
  $| = 1;
  print "taint mode: ${^TAINT}\n";
  my $taint = substr "$0$^X", 0, 0;
  my $sql   = SQL::Abstract::XS->new(name_sep => '.', quote_char => '"');
  my $check = sub {
    my ($name, @result) = @_;
    print "$name: ", join(' ', map { Scalar::Util::tainted($_) ? 1 : 0 } @result), "\n";
  };

  $check->('clean',          $sql->select('t', ['a'], {b => 1}, {order_by => 'c', limit => 5}));
  $check->('table',          $sql->select("t$taint",                    ['a'],              {b => 1}));
  $check->('join',           $sql->select(['t', ["u$taint", a => 'b']], '*',                {b => 1}));
  $check->('field',          $sql->select('t',                          ["a$taint"],        {b => 1}));
  $check->('fields',         $sql->select('t',                          "a$taint",          {b => 1}));
  $check->('alias',          $sql->select('t',                          [[a => "b$taint"]], {b => 1}));
  $check->('literal',        $sql->select('t',                          '*', \"a = b$taint"));
  $check->('literal values', $sql->select('t',                          '*', \["a = ?$taint", 1]));
  $check->('column literal', $sql->select('t',                          '*', {a => \"= b$taint"}));
  $check->('identifier',     $sql->select('t',                          '*', {a => {-ident => "b$taint"}}));
  $check->('order',          $sql->select('t', '*', {a => 1}, "b$taint"));
  $check->('order literal',  $sql->select('t', '*', {a => 1}, \"b$taint"));
  $check->('group',          $sql->select('t', '*', {a => 1}, {group_by => ["b$taint"]}));
  $check->('returning',      $sql->insert('t', {a => 1}, {returning => "b$taint"}));
  $check->('conflict',       $sql->insert('t', {a => 1}, {on_conflict => \"DO NOTHING$taint"}));
  $check->('insert literal', $sql->insert('t', {a => \"now()$taint"}));
  $check->('update literal', $sql->update('t', {a => \"now()$taint"}, {b => 1}));
  $check->('delete table',   $sql->delete("t$taint", {b => 1}));
  $check->('where',          $sql->where(\"a$taint"));
  $check->('value',          $sql->select('t', '*', {a => "1$taint", b => 2}));
  $check->('limit',          $sql->select('t', '*', {a => 1}, {limit => "5$taint"}));
  $check->('insert value',   $sql->insert('t', {a => "1$taint", b => 2}));
  $check->('values',         $sql->values({a => "1$taint", b => 2}));
  $check->('clean again',    $sql->select('t', ['a'], {b => 1}));

  my $quote = SQL::Abstract::XS->new(quote_char => "`$taint");
  $check->('option', $quote->select('t'));
  exit 0;
}

my $pid   = open3(my $in, my $out, undef, $^X, '-T', (map {"-I$_"} grep { !ref } @INC), $0, 'child');
my %lines = map { /^(.+): (.*?)\s*$/ ? ($1 => $2) : () } <$out>;
waitpid $pid, 0;
plan skip_all => 'Taint mode required' unless $lines{'taint mode'};
is $?, 0, 'child finished';

# Names and literal SQL taint the statement
is $lines{$_}, '1 0', "statement is tainted ($_)"
  for 'table', 'join', 'field', 'fields', 'alias', 'literal values', 'order', 'returning', 'update literal',
  'delete table', 'group', 'order literal';
is $lines{$_},       '1',   "statement is tainted ($_)" for 'column literal', 'identifier', 'insert literal';
is $lines{literal},  '1',   'statement is tainted (literal)';
is $lines{conflict}, '1 0', 'statement is tainted (conflict)';
is $lines{where},    '1',   'statement is tainted (where)';

# Values only taint themselves
is $lines{value},          '0 1 0', 'only the value is tainted';
is $lines{limit},          '0 0 1', 'only the limit is tainted';
is $lines{'insert value'}, '0 1 0', 'only the value is tainted';
is $lines{values},         '1 0',   'only the value is tainted';

is $lines{clean},         '0 0 0', 'nothing is tainted';
is $lines{'clean again'}, '0 0',   'taint does not stick to the object';
is $lines{option},        '1',     'options that end up in the statement taint it';

done_testing;
