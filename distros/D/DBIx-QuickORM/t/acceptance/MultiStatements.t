# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test qw/do_for_all_dbs on_execute/;

# maybe_enable_multi_statements() on the ORM and its connection: it turns multi-statements on for the caller's own SQL
# on the MySQL family, returns 0 elsewhere, and never makes the 'batch' entry of read_back apply. It then checks SQL
# holding several statements. On the MySQL family every result after the first is read, and QuickORM croaks on a later
# error or later rows. Other databases keep their drivers' behavior.

do_for_all_dbs {
    my ($db, $set) = @_;
    my $family = $set->{family};
    my $mysql  = $family eq 'MySQL' || $family eq 'MariaDB';

    $db->connect->do('CREATE TABLE items (id INTEGER PRIMARY KEY, qty INTEGER)');

    # Runs the code, and returns the SQL of each statement it sent.
    my $sent = sub {
        my ($code) = @_;
        my @sql;
        my $guard = on_execute { push @sql => $_[0] };
        $code->();
        return \@sql;
    };
    my $on = sub { $_[0]->connection->dbh->{mariadb_multi_statements} ? 1 : 0 };

    subtest enable => sub {
        my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });
        is($orm->connection->maybe_enable_multi_statements,      $mysql ? 1 : 0, "The connection returns " . ($mysql ? 1 : 0) . " on $family");
        is($orm->maybe_enable_multi_statements,                  $mysql ? 1 : 0, "and so does the ORM");
        is($sent->(sub { $orm->maybe_enable_multi_statements }), [], "Already on, it sends nothing") if $mysql;
    };

    subtest other_databases => sub {
        return pass("The MySQL family is covered below") if $mysql;
        my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });
        my $src = $orm->handle('items')->source;
        $orm->connection->dbh->do('INSERT INTO items VALUES (1, 1)');

        my $sql = 'SELECT id FROM items WHERE id = 1; SELECT 2 AS id';
        if    ($family eq 'SQLite')     { is($orm->connection->select($src, $sql, []), [{id => 1}], "SQLite runs only the first statement") }
        elsif ($family eq 'PostgreSQL') { is($orm->connection->select($src, $sql, []), [{id => 2}], "PostgreSQL returns the last statement's rows") }
        else {
            like(dies { $orm->connection->select($src, $sql, []) }, qr/multiple statements/, "DuckDB refuses");
        }
    };

    subtest no_result_set => sub {
        my $orm  = DBIx::QuickORM->new(connect => sub { $db->connect });
        my $src  = $orm->handle('items')->source;
        my $file = __FILE__;
        my $err  = dies { $orm->connection->select($src, 'UPDATE items SET qty = 1', []) };
        return is($err, undef, "$family reads no rows from an UPDATE without an error") if $family eq 'SQLite' || $family eq 'DuckDB';
        like($err,                                                    qr/^The SQL returns no result set to read\. .* Run SQL that writes with bulk_write\(\) on the connection\.\nThe database error: .*(?:No result set|no statement executing).*\Q$file\E line/s, "select() given an UPDATE croaks, naming the caller's line");
        like(dies { $orm->handle(\'UPDATE items SET qty = 1')->all }, qr/^The SQL returns no result set to read.*\Q$file\E line/s,                                                                                                                                  "and so does a handle read");
    };

    return unless $mysql;

    subtest off => sub {
        my $orm = DBIx::QuickORM->new(connect => sub { $db->connect }, multi_statements => 0, read_back => [qw/returning batch load/]);
        is($on->($orm), 0, "multi_statements => 0 leaves them off");

        is($orm->maybe_enable_multi_statements, 1, "The call turns them on anyway");
        is($on->($orm),                         1, "on the handle");

        my $row = $orm->insert(items => {id => 1, qty => 1});
        is(scalar(@{$sent->(sub { $row->update({qty => 2}) })}), 2, "Writes still read their row back without the batch");

        $orm->reconnect;
        is($on->($orm), 1, "A reconnect repeats the call");

        my $pid = fork // die "Could not fork: $!";
        unless ($pid) {
            my $ok = $on->($orm);
            exit($ok ? 0 : 1);
        }
        waitpid($pid, 0);
        is($?, 0, "and so does the new connection in a forked child");

        my $old = $orm->connection;
        $orm->disconnect;
        is($old->maybe_enable_multi_statements, 0, "A closed connection returns 0");
    };

    subtest refused => sub {
        my $orm = DBIx::QuickORM->new(connect => sub { $db->connect }, multi_statements => 0);

        # A real server accepts the check, so here it fails as a database error, which goes through HandleError.
        my $refuse = mock 'DBI::db' => (
            around => [
                prepare => sub {
                    my $orig = shift;
                    my ($dbh, $sql, @rest) = @_;
                    return $orig->($dbh, $sql eq 'SELECT 1; SELECT 2' ? 'SELECT * FROM no_such_table' : $sql, @rest);
                },
            ],
        );

        my ($got, $failed);
        $orm->txn(sub {
            $got    = $orm->maybe_enable_multi_statements;
            $failed = $orm->connection->txns->[-1]->failed;
        });
        is($got,    0,     "A refused check returns 0");
        is($failed, undef, "and does not mark the transaction it ran in failed");
    };

    subtest later_results => sub {
        my $orm  = DBIx::QuickORM->new(connect => sub { $db->connect }, multi_statements => 1);
        my $conn = $orm->connection;
        my $src  = $orm->handle('items')->source;
        $conn->dbh->do('DELETE FROM items');
        $conn->dbh->do('INSERT INTO items VALUES (1, 1)');
        my $ids   = sub { [map { $_->[0] } @{$conn->dbh->selectall_arrayref('SELECT id FROM items ORDER BY id')}] };
        my $works = sub { is($orm->handle(\'SELECT 42 AS a')->data_only->one, {a => 42}, "The connection still works") };
        my $rows  = qr/^Only the first statement of SQL that holds several may be a query, but a later one is\. Every statement ran/;

        like(dies { $conn->select($src, 'SELECT * FROM items WHERE id = 1; SELECT * FROM nope', []) }, qr/nope/, "An error in a later statement of select() croaks");
        $works->();

        like(dies { $conn->bulk_write($src, 'INSERT INTO items VALUES (9, 9); SELECT * FROM nope', []) }, qr/nope/, "So does one in bulk_write()");
        is($ids->(), [1, 9], "after the first statement ran");
        $works->();
        is($conn->bulk_write($src, 'UPDATE items SET qty = 2 WHERE id = 1; UPDATE items SET qty = 3', []), 1, "bulk_write() returns the first statement's row count");

        like(
            dies {
                $orm->txn(sub {
                    $orm->insert(items => {id => 10, qty => 10});
                    $orm->handle(\'SELECT * FROM items WHERE id = 1; SELECT * FROM nope')->all;
                })
            },
            qr/nope/,
            "So does one in a handle read inside a transaction"
        );
        is($ids->(), [1, 9], "and the transaction is rolled back");

        $orm->txn(sub {
            ok(dies { $orm->handle(\'SELECT * FROM items WHERE id = 1; SELECT * FROM nope')->all }, "An error caught inside a transaction");
            like(dies { $orm->insert(items => {id => 11, qty => 11}) }, qr/can only be rolled back/, "still leaves the transaction failed");
            $_[0]->rollback;
        });

        my $two = $orm->handle(\'SELECT 1 AS a; SELECT 2 AS a')->data_only;
        like(dies { $two->all }, $rows, "A later statement that returns rows croaks");
        like(dies { $two->all }, $rows, "and so does a second read");
        $works->();
        like(dies { $conn->bulk_write($src, 'UPDATE items SET qty = 4; SELECT 1', []) }, $rows, "A write followed by rows croaks too");
        like(dies { $orm->handle(\'SELECT 1 AS a; SELECT 2 AS b')->async->all },         $rows, "So does an async read");
        $works->();
        like(dies { $orm->handle(\'UPDATE items SET qty = 5; SELECT 2 AS a')->all }, qr/^The SQL returns no result set to read/, "A read whose first statement is a write croaks");
        $works->();
        like(dies { $orm->handle(\'DO 1; SELECT 2 AS a')->async->all }, qr/^The SQL returns no result set to read/, "and so does an async one");
        $works->();
        like(
            dies {
                $orm->txn(sub { $conn->select($src, 'SELECT 1 AS id; SELECT 2 AS id', [], async => 1); die "boom\n" })
            },
            qr/^boom$/,
            "An async read cancelled by a rollback"
        );
        $works->();
        like(dies { $orm->handle(\'SELECT 1 AS a; SELECT * FROM nope')->aside->all }, qr/nope/, "and an error in an aside read");
        $works->();

        like(dies { $orm->temp_table(name => 'tt', \'CREATE TEMPORARY TABLE tt (id INTEGER); SELECT * FROM nope') }, qr/nope/, "So does an error in temp_table(\\\$create_sql)");
        $works->();

        is($orm->handle(\"SELECT ';' AS a")->data_only->one, {a => ';'}, "A ; inside a string is still one statement");
    };
};

done_testing;
