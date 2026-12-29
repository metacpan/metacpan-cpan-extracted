use strict;
use warnings;

use Config;

BEGIN {
  if ($Config{useithreads} && !$ENV{TEST_NO_THREADS}) { require threads; threads->import }
}

use Test::More;
use SQL::Abstract::XS;

plan skip_all => 'Threads required' unless $INC{'threads.pm'};

my $sql    = SQL::Abstract::XS->new(array_datatypes => 1,   name_sep => '.',     quote_char => '"');
my $lower  = SQL::Abstract::XS->new(quote_char      => '`', case     => 'lower', cmp        => 'like');
my $expect = 'SELECT "a" FROM "t" WHERE ( "b" = ? AND "c" IN ( ?, ? ) )  ORDER BY "d" DESC LIMIT ?';

sub generate {
  my $id = shift;
  my @results;
  for my $i (1 .. 500) {
    my @select = $sql->select('t', ['a'], {b => $id, c => {-in => [$i, 2]}}, {order_by => {-desc => 'd'}, limit => 5});
    push @results, join '|', @select unless "@select" eq "$expect $id $i 2 5";
    my $other = $lower->select('t', '*', {a => $id});
    push @results, $other unless $other eq 'select * from `t` where `a` like ?';
  }

  # Objects made in a thread and thrown away in it
  my $own = SQL::Abstract::XS->new(quote_char => '[', name_sep => '.');
  push @results, scalar $own->select('x.y');
  return @results;
}

# The options are copied for every thread
my @threads = map { threads->create({context => 'list'}, \&generate, $_) } 1 .. 4;
is_deeply [$_->join],    ['SELECT * FROM [x[.[y['], 'right results' for @threads;
is_deeply [generate(0)], ['SELECT * FROM [x[.[y['], 'right results in the main thread';

# An object from a thread that is gone
my ($made) = threads->create({context => 'list'}, sub { SQL::Abstract::XS->new(quote_char => '`') })->join;
SKIP: {
  skip 'objects cannot be returned from threads', 1 unless ref $made;
  is scalar $made->select('t'), 'SELECT * FROM `t`', 'object survived its thread';
}

# Nested threads with objects that go away at different times
my $nested = threads->create(sub {
  my $inner = threads->create(sub { scalar $sql->select('inner') });
  undef $lower;
  return join '|', $inner->join, scalar $sql->select('outer');
})->join;
is $nested,                    'SELECT * FROM "inner"|SELECT * FROM "outer"', 'nested threads';
is scalar $lower->select('t'), 'select * from `t`',                           'object is still usable';

done_testing;
