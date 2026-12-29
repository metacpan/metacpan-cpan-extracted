# Whole queries against PostgreSQL with Mojo::Pg: TEST_ONLINE=postgres://... perl -Mblib xt/bench-pg.pl
#
# The same two queries with SQL::Abstract::Pg (what Mojo::Pg uses), with SQL::Abstract::XS, and with SQL that was
# written by hand. Everything happens in a temporary table that goes away with the connection. Times are the best
# of five runs, in microseconds per query.
use strict;
use warnings;

use Mojo::Pg;
use SQL::Abstract::XS;
use Time::HiRes qw(time);

my $pg = Mojo::Pg->new($ENV{TEST_ONLINE} or die "TEST_ONLINE is not set\n");
my $xs = Mojo::Pg->new($ENV{TEST_ONLINE})
  ->abstract(SQL::Abstract::XS->new(array_datatypes => 1, name_sep => '.', quote_char => '"'));
my %db = (pg => $pg->db, xs => $xs->db);

$_->query('CREATE TEMP TABLE users (id SERIAL PRIMARY KEY, name TEXT, email TEXT UNIQUE, role TEXT, active INT)')
  ->db->query("INSERT INTO users (name, email, role, active) SELECT 'user' || i, i || '\@example.com', 'admin', 1"
    . ' FROM generate_series(1, 10000) i')->db->query('ANALYZE users')
  for values %db;

sub usec {
  my $cb = shift;
  my $best;
  for (1 .. 5) {
    my $start = time;
    $cb->() for 1 .. 5000;
    my $elapsed = (time - $start) / 5000 * 1e6;
    $best = $elapsed if !defined $best || $elapsed < $best;
  }
  return $best;
}

my @select = ('users', '*', {id => 23});
my @update = ('users', {name => 'sri', role => 'editor'}, {id => 23});
printf "%-16s %18s %18s %10s\n", '', 'SQL::Abstract::Pg', 'SQL::Abstract::XS', 'by hand';
printf "%-16s %18.1f %18.1f %10.1f\n", 'select by key', usec(sub { $db{pg}->select(@select)->hash }),
  usec(sub { $db{xs}->select(@select)->hash }),
  usec(sub { $db{pg}->query('SELECT * FROM "users" WHERE "id" = ?', 23)->hash });
printf "%-16s %18.1f %18.1f %10.1f\n", 'update by key', usec(sub { $db{pg}->update(@update) }),
  usec(sub { $db{xs}->update(@update) }),
  usec(sub { $db{pg}->query('UPDATE "users" SET "name" = ?, "role" = ? WHERE "id" = ?', 'sri', 'editor', 23) });
