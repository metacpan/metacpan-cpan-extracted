# How long it takes to generate typical Mojo::Pg statements: perl -Mblib xt/bench.pl
#
# Compares with SQL::Abstract::Pg if it is installed, and with the cost of returning the finished statement from a
# plain Perl sub ("by hand"), which is as fast as it could possibly get. The arguments are built once, outside of
# the loops. Times are the best of five runs, in microseconds per statement.
use strict;
use warnings;

use SQL::Abstract::XS;
use Time::HiRes qw(time);

my @options = (array_datatypes => 1, name_sep => '.', quote_char => '"');
my $xs      = SQL::Abstract::XS->new(@options);
my $pg      = eval { require SQL::Abstract::Pg; SQL::Abstract::Pg->new(@options) };

my $user  = {name => 'sri', email => 's@example.com', role => 'admin', active => 1};
my @cases = (
  ['select by key', select => 'users', '*', {id => 23}],
  [
    'select typical',
    select => 'users',
    [qw(id name email)], {active => 1, role => {-in => [qw(admin editor author)]}, created => {'>' => '2026-01-01'}},
    {order_by => {-desc => 'created'}, limit => 10, offset => 20}
  ],
  [
    'select with join',
    select => ['users', ['posts', user_id => 'id']],
    ['users.name', 'posts.title'], {'users.id' => 23, 'posts.published' => 1}, {order_by => 'posts.id', limit => 5}
  ],
  [
    'select with or',
    select => 'users',
    undef, {-or => [{name => {-like => 'sri%'}}, {email => {-like => 'sri%'}}], deleted => undef}
  ],
  ['insert',        insert => 'users', $user, {returning => 'id'}],
  ['insert upsert', insert => 'users', $user, {on_conflict => [email => {name => 'sri'}], returning => 'id'}],
  ['update',        update => 'users', {name => 'sri', email => 's@example.com'}, {id => 23}],
  ['delete',        delete => 'users', {id => 23}],
);

sub usec {
  my ($n, $cb) = @_;
  my $best;
  for (1 .. 5) {
    my $start = time;
    $cb->() for 1 .. $n;
    my $elapsed = (time - $start) / $n * 1e6;
    $best = $elapsed if !defined $best || $elapsed < $best;
  }
  return $best;
}

my @sum = (0, 0, 0);
printf "%-18s %14s %14s %9s %10s\n", '', 'SQL::Abstract::XS', 'SQL::Abstract::Pg', 'faster', 'by hand';
for my $case (@cases) {
  my ($name, $method, @args) = @$case;
  my @result = $xs->$method(@args);
  my @time   = (
    usec(300_000, sub { my @r = $xs->$method(@args) }),
    $pg ? usec(3000, sub { my @r = $pg->$method(@args) }) : 0,
    usec(300_000, sub { my @r = @result })
  );
  $sum[$_] += $time[$_] for 0 .. 2;
  printf "%-18s %14.2f %17.1f %8.0fx %10.2f\n", $name, @time[0, 1], $time[1] / $time[0], $time[2];
}
printf "%-18s %14.2f %17.1f %8.0fx %10.2f\n", 'mean', (map { $_ / @cases } @sum[0, 1]), $sum[1] / $sum[0],
  $sum[2] / @cases;
