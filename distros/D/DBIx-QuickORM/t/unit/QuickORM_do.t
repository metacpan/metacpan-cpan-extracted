# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Value qw/binary sql/;
use DBIx::QuickORM::Test;

my $FROM = qr/\(from do\(\) at \Q${\__FILE__}\E line \d+\)$/;
my %BLOB = (PostgreSQL => 'BYTEA');

do_for_all_dbs {
    my ($db, $set) = @_;
    my $family = $set->{family};

    {
        my $dbh  = $db->connect;
        my $blob = $BLOB{$family} // 'BLOB';
        $dbh->do('CREATE TABLE things (id INTEGER PRIMARY KEY, name VARCHAR(50))');
        $dbh->do("CREATE TABLE blobs (id INTEGER PRIMARY KEY, data $blob)");
        $dbh->do("INSERT INTO things (id, name) VALUES ($_, 'n$_')") for 1 .. 3;
    }

    my $orm  = DBIx::QuickORM->new(connect => sub { $db->connect });
    my $name = sub { $orm->connection->dbh->selectrow_array('SELECT name FROM things WHERE id = ?', undef, $_[0]) };

    subtest returns => sub {
        is($orm->do("UPDATE things SET name = 'x' WHERE id > 1"),             2,     "do() returns the number of rows affected");
        is($orm->do("UPDATE things SET name = 'x' WHERE id > 9"),             '0E0', "and '0E0' when no row was affected");
        is($orm->connection->do("UPDATE things SET name = 'y' WHERE id = 1"), 1,     "do() on the connection returns the count too");
    };

    subtest binds => sub {
        is($orm->do('UPDATE things SET name = ? WHERE id = ?', ['bound', 2]), 1,       "binds are sent in order");
        is($name->(2),                                                        'bound', "and the row holds the bound value");
        is($orm->do('UPDATE things SET name = ? WHERE id = ?', [undef, 3]),   1,       "an undef bind is sent as NULL");
        is($name->(3),                                                        undef,   "and the field is NULL");

        my $bytes = pack('C*', 0, 255, 10, 13);
        $orm->do('INSERT INTO blobs (id, data) VALUES (?, ?)', [1, binary($bytes)]);
        is(($orm->connection->dbh->selectrow_array('SELECT data FROM blobs WHERE id = 1'))[0], $bytes, "a binary() bind is sent as bytes");
    };

    subtest connection_args => sub {
        my $conn = $orm->connection;
        is($conn->do('UPDATE things SET name = ? WHERE id = ?', ['conn', 2]), 1,      "do() on the connection takes its binds as an arrayref");
        is($name->(2),                                                        'conn', "and sends them");
        is($conn->do("UPDATE things SET name = 'n2' WHERE id = 2", undef),    1,      "undef binds send none");

        like(dies { $conn->do('UPDATE things SET name = ? WHERE id = 2', 'x') }, qr/^do\(\) takes its binds as an arrayref/, "a bind not in an arrayref croaks");

        my $frame = [__PACKAGE__, __FILE__, 4242];
        my $err   = dies { $conn->do('UPDATE things SET name = ? WHERE id = 1', [sql('upper(name)')], caller => $frame) };
        like($err, qr/^A sql\(\) marker cannot be bound here/,         "with a caller, a string error keeps its text");
        like($err, qr/\(from do\(\) at \Q${\__FILE__}\E line 4242\)$/, "and names the caller's file and line");
        isa_ok(dies { $conn->do('UPDATE nope SET x = 1', [], caller => $frame) }, ['DBIx::QuickORM::Exception::DB'], "a database error stays its exception object");
    };

    subtest options => sub {
        my $conn  = $orm->connection;
        my $frame = [__PACKAGE__, __FILE__, 4343];

        my $err = dies { $orm->do('UPDATE things SET name = ? WHERE id = 1', [sql('upper(name)')], caller => $frame) };
        like($err, qr/^A sql\(\) marker cannot be bound here/,         "do() on the ORM takes a caller");
        like($err, qr/\(from do\(\) at \Q${\__FILE__}\E line 4343\)$/, "and the error names that frame");

        # The attribute is made up, so the mock records it and keeps it from the driver, which may reject it.
        my %seen;
        my $mock = mock 'DBIx::QuickORM::Connection' => (around => [execute => sub { my $orig = shift; $seen{$_[2]} = $_[4]; $orig->(@_[0 .. 3]) }]);
        my $sql  = "UPDATE things SET name = 'attrs' WHERE id = 1";
        is($orm->do($sql, [], attrs => {qorm_test_attr => 1}), 1,                     "do() on the ORM takes prepare attributes");
        is($seen{$sql},                                        {qorm_test_attr => 1}, "and passes them to execute()");
        $sql = "UPDATE things SET name = 'attrs2' WHERE id = 1";
        is($conn->do($sql, undef, attrs => {qorm_test_attr => 2}, caller => $frame), 1,                     "do() on the connection takes attributes with a caller");
        is($seen{$sql},                                                              {qorm_test_attr => 2}, "and passes them to execute()");
        undef $mock;

        like(dies { $conn->do($sql, [], bogus => 1, also => 2) }, qr/^do\(\) got unknown option\(s\): also, bogus\. It takes: attrs, caller at/, "an unknown option croaks on the connection");
        like(dies { $orm->do($sql, [], bogus => 1) },             qr/^do\(\) got unknown option\(s\): bogus.*$FROM/s,                            "and on the ORM, naming the caller of do()");
        like(dies { $orm->do($sql, 'x') },                        qr/^do\(\) takes its binds as an arrayref/,                                    "binds not in an arrayref croak on the ORM");
        like(dies { $conn->do($sql, {}) },                        qr/^do\(\) takes its binds as an arrayref/,                                    "and a hashref croaks on the connection");

        my $odd = qr/^do\(\) takes its binds as an arrayref and its options as name => value pairs/;
        like(dies { $orm->do('UPDATE things SET name = ? WHERE id = ?', 'x', 1) },  $odd, "binds given as a list croak on the ORM");
        like(dies { $conn->do('UPDATE things SET name = ? WHERE id = ?', 'x', 1) }, $odd, "and on the connection");
        like(dies { $orm->do($sql, [], $frame) },                                   $odd, "and so does an option list of odd length");
    };

    subtest errors => sub {
        my $err = dies { $orm->do('UPDATE things SET name = ? WHERE id = 1', [sql('upper(name)')]) };
        like($err, qr/^A sql\(\) marker cannot be bound here/, "do() croaks on a marker other than binary()");
        like($err, $FROM,                                      "and the error names the caller of do()");

        isa_ok(dies { $orm->do('UPDATE nope SET x = 1') }, ['DBIx::QuickORM::Exception::DB'], "a database error is passed on as its exception object");
        is($orm->do("UPDATE things SET name = 'z' WHERE id = 1"), 1, "and the next do() works");
    };

    subtest txn => sub {
        my $err = dies {
            $orm->txn(sub {
                is($orm->do("UPDATE things SET name = 'in txn' WHERE id = 1"), 1,        "do() works inside txn()");
                is($name->(1),                                                 'in txn', "and the transaction sees the change");
                die "boom\n";
            });
        };
        is($err,       "boom\n", "the block died");
        is($name->(1), 'z',      "and the rollback undid the change");

        $err = dies {
            $orm->txn(sub {
                eval { $orm->do('UPDATE nope SET x = 1'); 1 } and die "did not fail\n";
                $orm->do("UPDATE things SET name = 'after' WHERE id = 1");
            });
        };
        like($err, qr/^A statement in the transaction opened at .* failed, so the transaction can only be rolled back/, "do() croaks in a transaction after a failed statement");
        like($err, $FROM,                                                                                               "and the error names the caller of do()");
        is($name->(1), 'z', "and the row is unchanged");
    };

    subtest connects => sub {
        my $conn = $orm->connection;
        skip_all "$family cannot open a second connection" unless $conn->dialect->supports_second_connection($conn->dbh);
        $orm->disconnect;
        is($orm->do("UPDATE things SET name = 'again' WHERE id = 1"), 1, "do() connects when the ORM has no open connection");
    };

    subtest async_pending => sub {
        skip_all "no async queries on $family" unless $orm->connection->dialect->supports_async;
        my $it  = $orm->handle('things')->async->iter;
        my $err = dies { $orm->do("UPDATE things SET name = 'busy' WHERE id = 1") };
        like($err,                                                       qr/^An async query is still pending on this connection\. Collect its iterator/, "do() croaks while an async query is pending");
        like($err,                                                       $FROM,                                                                          "and the error names the caller of do()");
        like(dies { $orm->connection->do('UPDATE things SET id = id') }, qr/^An async query is still pending/,                                           "do() on the connection croaks too");
        is(scalar(@{[$it->all]}),                                    3, "the async query can still be collected");
        is($orm->do("UPDATE things SET name = 'free' WHERE id = 1"), 1, "after which do() works");
    };
};

done_testing;
