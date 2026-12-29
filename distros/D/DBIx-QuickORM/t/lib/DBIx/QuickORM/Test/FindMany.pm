package DBIx::QuickORM::Test::FindMany;
use strict;
use warnings;

use Test2::V0;
use Test2::Tools::Mock qw/mock/;

use POSIX ();

use DBIx::QuickORM;

use Exporter qw/import/;
our @EXPORT = qw/find_many_checks/;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Test::FindMany - Check find_many() against one database.

=head1 DESCRIPTION

C<find_many_checks($db)> creates its own tables, then runs subtests for
C<find_many()> on a handle: input order, misses, duplicates, chunks of the
dialect's bind limit, compound keys, and keys stored in another form under
a case-insensitive collation. The acceptance test runs it on every database
set, and the Oracle, SQL Server, Firebird, and Exasol docker tests run it too.

=head1 SYNOPSIS

    use DBIx::QuickORM::Test::FindMany;

    find_many_checks($db);

=head1 EXPORTS

=over 4

=item find_many_checks($db)

C<$db> is any object with a C<connect()> method that returns a new database
handle, such as a L<DBIx::QuickDB> driver or the object from C<docker_db()>.

=back

=cut

sub find_many_checks {
    my ($db) = @_;

    my $dbh = $db->connect;
    my $q   = sub { $dbh->quote_identifier($_[0]) };
    $dbh->do("CREATE TABLE $_")
        for (
        $q->('fm_items') . ' (' . $q->('id') . ' INTEGER NOT NULL PRIMARY KEY, ' . $q->('name') . ' VARCHAR(20))',
        $q->('fm_pairs') . ' (' . $q->('a') . ' INTEGER NOT NULL, ' . $q->('b') . ' INTEGER NOT NULL, ' . $q->('v') . ' INTEGER, PRIMARY KEY (' . $q->('a') . ', ' . $q->('b') . '))',
        $q->('fm_codes') . ' (' . $q->('code') . ' VARCHAR(20) NOT NULL PRIMARY KEY, ' . $q->('n') . ' INTEGER)',
        );

    my $orm   = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1);
    my $limit = $orm->connection->dialect->bind_limit;
    my $items = $limit < 2500 ? 2 * $limit + 5 : 2500;
    $orm->insert_many(fm_items => [map { {id => $_, name => "item $_"} } 1 .. $items], count => 1);
    $orm->insert_many(fm_pairs => [map { {a => $_, b => $_, v => $_} } 1 .. 600],      count => 1);
    $orm->insert_many(fm_codes => [{code => 'ABC', n => 1}, {code => 'xyz', n => 2}],  count => 1);

    my $selects = sub {
        my ($code) = @_;
        my $n      = 0;
        my $guard  = mock 'DBI::st' => (around => [execute => sub { my $orig = shift; $n++ if $_[0]->{Statement} =~ m/^\s*SELECT\b/i; $orig->(@_) }]);
        my $out    = $code->();
        return ($n, $out);
    };

    subtest order_misses_duplicates => sub {
        my $rows = $orm->handle('fm_items')->find_many([3, -1, 1, 3]);
        is([map { $_ && $_->field('name') } @$rows], ['item 3', undef, 'item 1', 'item 3'], "input order, undef for a miss");
        ref_is($rows->[0], $rows->[3], "a duplicate key shares one row object");
    };

    subtest chunks => sub {
        my @keys = (1 .. $items, map { -$_ } 1 .. 10);
        my ($n, $rows) = $selects->(sub { $orm->handle('fm_items')->find_many(\@keys, cache => 0) });
        is(scalar(grep { defined } @$rows), $items,                      "every stored key is found");
        is($n,                              POSIX::ceil(@keys / $limit), "in chunks of bind_limit() keys");
    };

    subtest compound => sub {
        my $per = POSIX::floor($limit / 2);
        $per = 500 if $per > 500;
        my ($n, $rows) = $selects->(sub {
            $orm->handle('fm_pairs')->find_many([map { [$_, $_] } 1 .. 600], cache => 0);
        });
        is(scalar(grep { defined } @$rows), 600,                     "every compound key is found");
        is($n,                              POSIX::ceil(600 / $per), "in chunks of at most 500 groups");
    };

    subtest collation => sub {
        my ($folds) = $dbh->selectrow_array('SELECT COUNT(*) FROM ' . $q->('fm_codes') . ' WHERE ' . $q->('code') . " = 'abc'");
        my $rows = $orm->handle('fm_codes')->find_many(['abc', 'nope', 'xyz'], cache => 0);
        is(
            [map { $_ && $_->field('code') } @$rows],
            [$folds ? 'ABC' : undef, undef, 'xyz'],
            $folds ? "a key finds the row the database stores in another case" : "the database compares exact text",
        );
    };
}

1;
