# Test origin: AI
use Test2::V0;

use lib 't/lib';
use DBIx::QuickORM::Test::StubConn;
use DBIx::QuickORM::Dialect;
use DBIx::QuickORM::Registry::Dialect;

# Only a lookup or a registration loads the core dialects, and these tests name the classes directly, so this file loads them here.
DBIx::QuickORM::Registry::Dialect->load_core_dialects;
use DBIx::QuickORM::Role::Dialect::DriverTransactions;

my $ROLE = 'DBIx::QuickORM::Role::Dialect::DriverTransactions';

ok("DBIx::QuickORM::Dialect::$_"->DOES($ROLE),  "$_ composes the role")         for qw/Oracle SQLServer Firebird Exasol/;
ok(!"DBIx::QuickORM::Dialect::$_"->DOES($ROLE), "$_ does not compose the role") for qw/PostgreSQL SQLite DuckDB MySQL MariaDB/;

{

    package My::Driver;
    use parent 'DBIx::QuickORM::Dialect';
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Dialect::DriverTransactions';

    # A level that lasts for the session, set and reset through the stand-in connection.
    package My::SessionLevel;
    use parent -norequire, 'My::Driver';
    sub supports_isolation { 1 }
    sub set_session_level  { $_[1]->do("set $_[2]") }

    sub reset_session_level {
        eval { $_[1]->do("reset $_[2]") } ? 1 : 0;
    }
}

subtest driver => sub {
    my $d    = My::Driver->new;
    my $conn = DBIx::QuickORM::Test::StubConn->new;

    $d->begin_root($conn);
    $d->commit_root($conn);
    $d->begin_root($conn);
    $d->rollback_root($conn);
    is(
        $conn->log,
        [
            'guard BEGIN (AutoCommit 1)', 'guard COMMIT (AutoCommit 0)',   'commit() (AutoCommit 0)',
            'guard BEGIN (AutoCommit 1)', 'guard ROLLBACK (AutoCommit 0)', 'rollback() (AutoCommit 0)',
        ],
        "AutoCommit goes off to open the transaction, and on again after commit() or rollback()",
    );
    is($conn->dbh->{AutoCommit}, 1, "and stays on");

    $d->begin_root($conn);
    $conn->fail->{'commit()'} = 1;
    is(dies { $d->commit_root($conn) }, "commit() refused\n", "A failed commit() dies with its error");
    is($conn->dbh->{AutoCommit},        0,                    "and leaves AutoCommit off for the rollback");

    $conn->fail->{'rollback()'} = 1;
    @{$conn->log} = ();
    is(dies { $d->rollback_root($conn) }, "rollback() refused\n",                                                                        "A failed rollback() dies with its error");
    is($conn->log,                        ['guard ROLLBACK (AutoCommit 0)', 'rollback() (AutoCommit 0)', 'lose session (AutoCommit 0)'], "after closing the session");
};

subtest session_level => sub {
    my $d    = My::SessionLevel->new;
    my $conn = DBIx::QuickORM::Test::StubConn->new;
    my $txn  = sub {
        my ($level) = @_;
        @{$conn->log} = ();
        $d->begin_root($conn, $level);
        $d->commit_root($conn);
        return [map { m/^((?:set|reset) [A-Z ]+?) \(/ ? $1 : () } @{$conn->log}];
    };

    $d->init_session_level(undef);
    is($txn->(),                 [],                                           "A session starts at its start level, which is the baseline");
    is($txn->('READ COMMITTED'), [],                                           "so a transaction at it sets nothing");
    is($txn->('SERIALIZABLE'),   ['set SERIALIZABLE', 'reset READ COMMITTED'], "Another level is set, then reset to the baseline");

    $d->init_session_level('SERIALIZABLE');
    is($txn->('SERIALIZABLE'),   [],                                           "A given level is the baseline");
    is($txn->('READ COMMITTED'), ['set READ COMMITTED', 'reset SERIALIZABLE'], "and the session returns to it");

    $conn->fail->{'reset SERIALIZABLE'} = 1;
    is($txn->('READ COMMITTED'), ['set READ COMMITTED', 'reset SERIALIZABLE'], "A failed reset");
    is($txn->(undef),            ['reset SERIALIZABLE'],                       "leaves the level unknown, so the end of the next transaction tries again");
    delete $conn->fail->{'reset SERIALIZABLE'};
    is($txn->('SERIALIZABLE'), ['set SERIALIZABLE'], "and a transaction at the baseline sets it");

    $conn->fail->{'set READ COMMITTED'} = 1;
    ok(dies { $d->begin_root($conn, 'READ COMMITTED') }, "A failed set dies");
    delete $conn->fail->{'set READ COMMITTED'};
    is($txn->('SERIALIZABLE'), ['set SERIALIZABLE'], "and leaves the level unknown too");

    is($txn->(undef), [], "Without a level nothing is set or reset");

    $d->init_session_level('READ COMMITTED');
    @{$conn->log} = ();
    $d->begin_root($conn, 'SERIALIZABLE');
    $d->commit_root($conn);
    is([grep { m/^(?:set|reset) / } @{$conn->log}], ['set SERIALIZABLE (AutoCommit 1)', 'reset READ COMMITTED (AutoCommit 1)'], "begin_root() sets the level before the driver opens the transaction, and commit_root() resets it");
};

subtest default_reset => sub {
    {

        package My::DefaultReset;
        use parent -norequire, 'My::Driver';
        sub supports_isolation { 1 }
        sub set_session_level  { $_[1]->do("set $_[2]") }
    }
    my $d    = My::DefaultReset->new;
    my $conn = DBIx::QuickORM::Test::StubConn->new;
    is($d->reset_session_level($conn, 'READ COMMITTED'), 1, "By default the baseline is set with set_session_level()");
    like($conn->log, [qr/^set READ COMMITTED/], "in one statement");

    $conn->fail->{'set READ COMMITTED'} = 1;
    my $ping = 1;
    my $mock = mock ref($conn->dbh) => (override => [ping => sub { $ping }]);
    my $got;
    like(warnings { $got = $d->reset_session_level($conn, 'READ COMMITTED') }, [qr/^Could not return the session to its baseline isolation level/], "A failure warns");
    is($got, 0, "and returns false");
    $ping = 0;
    ok(no_warnings { $got = $d->reset_session_level($conn, 'READ COMMITTED') }, "On a closed connection it does not warn");
    is($got, 0, "and still returns false");
};

done_testing;
