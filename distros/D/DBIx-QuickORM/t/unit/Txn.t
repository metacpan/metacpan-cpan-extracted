# Test origin: AI
use Test2::V0;

use lib 't/lib';
use DBIx::QuickORM::Test::SQLite;

use DBI;
use File::Spec;
use File::Temp qw/tempdir/;
use DBIx::QuickORM;

my $FILE = __FILE__;

sub orm {
    my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    $dbh->do("CREATE TABLE t (id INTEGER PRIMARY KEY, v TEXT)");
    return DBIx::QuickORM->new(dbh => $dbh, row_class => undef);
}

# Records the SQL prepared, and fails the statements named in %FAIL. @PREPARED also holds the attributes passed to
# prepare() and whether AutoCommit was on.
my (@SQL, @PREPARED, %FAIL);
my $mock = mock 'DBI::db' => (
    around => [
        prepare => sub {
            my ($orig, $dbh, $sql, @rest) = @_;
            push @SQL      => $sql;
            push @PREPARED => [$sql, $rest[0], $dbh->{AutoCommit}];
            die "$sql refused\n" if $FAIL{$sql};
            return $dbh->$orig($sql, @rest);
        },
    ],
);

# A cached handle is not prepared again, so its reuse is recorded here.
$mock->around(
    prepare_cached => sub {
        my ($orig, $dbh, $sql, @rest) = @_;
        die "$sql refused\n" if $FAIL{$sql};
        my $seen = @SQL;
        my $sth  = $dbh->$orig($sql, @rest);
        push @SQL => $sql if @SQL == $seen;
        return $sth;
    }
);

subtest attributes => sub {
    my $orm  = orm();
    my $line = __LINE__ + 1;
    my $txn  = $orm->txn;
    ref_is($txn->connection, $orm->connection, "connection");
    like($txn->name, qr/^qorm_txn_\d+$/, "name");
    is($txn->depth,     1,                              "depth");
    is($txn->caller,    [__PACKAGE__, __FILE__, $line], "caller is where the ORM's txn was called");
    is($txn->opened_at, "$FILE line $line",             "opened_at");
    $txn->rollback;

    my $frame = ['My::Wrapper', 'Wrapper.pm', 42];
    is($orm->txn(caller => $frame, sub { $_[0]->opened_at }), 'Wrapper.pm line 42', "caller => \@frame names another place");
    $line = __LINE__ + 1;
    is($orm->txn(caller => undef, sub { $_[0]->opened_at }), "$FILE line $line", "caller => undef names the line of the call");
};

subtest sql => sub {
    my $orm = orm();
    @SQL = ();
    my $txn = $orm->txn;
    my $sp1 = $orm->txn;
    $sp1->commit;
    my $sp2 = $orm->txn;
    $sp2->rollback;
    $txn->commit;
    $orm->txn->rollback;

    my ($n1, $n2) = ($sp1->name, $sp2->name);
    is(\@SQL, ['BEGIN', "SAVEPOINT $n1", "RELEASE SAVEPOINT $n1", "SAVEPOINT $n2", "ROLLBACK TO SAVEPOINT $n2", "RELEASE SAVEPOINT $n2", 'COMMIT', 'BEGIN', 'ROLLBACK'], "Transactions are SQL statements");
    ok($orm->connection->dbh->{AutoCommit}, "DBI's AutoCommit is never turned off");
};

subtest savepoints_prepared_once => sub {
    my $orm = orm();
    $orm->connection;
    @PREPARED = ();
    for (1 .. 3) {
        $orm->txn(sub {
            $orm->txn(sub { });
            $orm->txn(sub { $_[0]->rollback });
        });
    }
    is([map { $_->[0] } @PREPARED], ['BEGIN', 'SAVEPOINT qorm_txn_2', 'RELEASE SAVEPOINT qorm_txn_2', 'ROLLBACK TO SAVEPOINT qorm_txn_2', 'COMMIT'], "Nested transactions of one depth share their prepared statements");
};

subtest commit_fails => sub {
    my $orm  = orm();
    my $conn = $orm->connection;
    my $txn  = $orm->txn;
    $orm->insert(t => {id => 1, v => 'x'});

    local $FAIL{COMMIT} = 1;
    is(dies { $txn->commit },                                 "COMMIT refused\n", "A refused commit rethrows the database's error");
    is($conn->txns,                                           [],                 "after rolling back");
    is($conn->dbh->selectrow_array('SELECT COUNT(*) FROM t'), 0,                  "so the write is gone");
};

subtest commit_and_rollback_fail => sub {
    my $orm  = orm();
    my $conn = $orm->connection;
    my $pre  = $orm->insert(t => {id => 2, v => 'y'});
    $orm->insert(t => {id => 3, v => 'z'});
    my $txn  = $orm->txn;
    my $row  = $orm->insert(t => {id => 1, v => 'x'});
    my $read = $orm->find(t => 3);

    {
        local @FAIL{qw/COMMIT ROLLBACK/} = (1, 1);
        like(dies { $txn->commit }, qr/^The outcome of the transaction opened at \Q$FILE\E line \d+ is unknown: committing it failed, and so did rolling it back\.\nCommit error: COMMIT refused\nRollback error: ROLLBACK refused/, "A refused commit and rollback report the outcome as unknown");
    }
    is($conn->txns, [], "The transaction is dropped");
    ok(!$conn->lookup->_in_txn && !$orm->is_canon(t => $row), "and the transaction's lookup levels are emptied");
    ok($orm->is_canon(t => $pre), "but a row held from before the transaction is canon again");
    is($orm->canon_status(t => $row),  {cause => 'not_in_db'},   "The transaction's insert is treated as rolled back");
    is($orm->canon_status(t => $read), {cause => 'rolled_back'}, "and so is a row it read");
    like(dies { $orm->update_row(t => $read, {v => 'w'}) }, qr/rolled back/, "which cannot write until refreshed");
    $conn->dbh->do('ROLLBACK');
};

subtest rollback_keeps_error => sub {
    my $orm = orm();
    my $txn = $orm->txn;
    eval { die "x\n" };
    $txn->rollback;
    is($@, "x\n", "A rollback leaves the caller's \$@ alone");
};

subtest rollback_fails => sub {
    my $orm  = orm();
    my $conn = $orm->connection;
    my $txn  = $orm->txn;

    local $FAIL{ROLLBACK} = 1;
    my $cleanup = sub { local $FAIL{ROLLBACK} = 0; $conn->dbh->do('ROLLBACK') };
    is(dies { $txn->rollback }, "ROLLBACK refused\n", "A refused rollback throws");
    is($conn->txns,             [],                   "and still ends the transaction, as on a lost connection");
    is(warnings { undef $txn }, [],                   "so going out of scope does nothing");
    $cleanup->();

    $txn = $orm->txn;
    my $warnings = warnings {
        local $FAIL{ROLLBACK} = 1;
        undef $txn;
    };
    is($warnings,   [match qr/^The transaction opened at \Q$FILE\E line \d+ went out of scope without commit\(\) or rollback\(\), and rolling it back failed: ROLLBACK refused/], "Going out of scope warns when the rollback fails");
    is($conn->txns, [],                                                                                                                                                           "and drops the transaction, which nothing could close any more");
    $cleanup->();

    $txn = $orm->txn;
    $txn->{failed} = "boom\n";
    {
        local $FAIL{ROLLBACK} = 1;
        like(dies { $txn->commit }, qr/was rolled back instead of committed, since a statement in it failed\.\nThe failure: boom\nRolling it back failed too: ROLLBACK refused\n/, "Committing a failed transaction whose rollback fails says so");
    }
    is($conn->txns, [], "and still ends the transaction");
    $cleanup->();

    my $err;
    $warnings = warnings {
        $err = dies {
            $orm->txn(sub { die "block error\n" })
        }
    };
    is($err,        "block error\n",                                                                                                                    "A block's exception propagates when the rollback after it fails");
    is($warnings,   [match qr/^Rolling back the transaction opened at \Q$FILE\E line \d+ after its block threw an exception failed: ROLLBACK refused/], "with one warning about the rollback");
    is($conn->txns, [],                                                                                                                                 "and the transaction is dropped");
    $cleanup->();
};

subtest unknown_outcome_empties_every_txn_level => sub {
    my $orm  = orm();
    my $conn = $orm->connection;

    # Each refuses the savepoint's rollback (and commit) so its outcome is unknown.
    my %paths = (
        commit => sub {
            my $sp = $orm->txn;
            local @FAIL{"RELEASE SAVEPOINT " . $sp->name, "ROLLBACK TO SAVEPOINT " . $sp->name} = (1, 1);
            like(dies { $sp->commit }, qr/is unknown/, "commit: the outcome is unknown");
        },
        block => sub {
            my $name;
            my $w = warnings {
                ok(
                    dies {
                        $orm->txn(sub { $name = "ROLLBACK TO SAVEPOINT " . $_[0]->name; $FAIL{$name} = 1; die "block error\n" })
                    },
                    "block: the block's error propagates"
                );
            };
            delete $FAIL{$name};
            is($w, [], "block: with no warning, since the enclosing transaction carries the failure");
        },
        destroy => sub {
            my $sp = $orm->txn;
            local $FAIL{"ROLLBACK TO SAVEPOINT " . $sp->name} = 1;
            my $w = warnings { undef $sp };
            is(scalar(@$w), 1, "destroy: going out of scope warns");
        },
    );

    for my $path (sort keys %paths) {
        my $txn = $orm->txn;
        my $row = $orm->insert(t => {id => 1, v => $path});
        $paths{$path}->();

        is(scalar(@{$conn->txns}), 1, "$path: the savepoint is dropped and the root stays open");
        like($txn->failed, qr/^Rolling back the transaction opened at \Q$FILE\E line \d+ failed: ROLLBACK TO SAVEPOINT qorm_txn_\d+ refused$/, "$path: the root is marked failed with the rollback's error");
        is(scalar(@{$conn->lookup->stack}), 2, "$path: with one lookup level for it above the outside one");
        ok(!$orm->is_canon(t => $row), "$path: the parent level's row is no longer canon");
        $txn->rollback;
    }
};

{
    # A database that opens transactions through the driver and cannot release a savepoint, as Oracle.
    package TxnT::DriverDialect;
    use parent -norequire, 'DBIx::QuickORM::Dialect::SQLite';
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Dialect::DriverTransactions';
    sub release_savepoint_sql { () }
}

subtest driver_opens_transactions => sub {
    require DBIx::QuickORM::Dialect::SQLite;
    my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    $dbh->do("CREATE TABLE t (id INTEGER PRIMARY KEY, v TEXT)");
    $dbh->do('PRAGMA foreign_keys = ON');
    $dbh->do('CREATE TABLE kid (id INTEGER PRIMARY KEY, t_id INTEGER REFERENCES t (id) DEFERRABLE INITIALLY DEFERRED)');
    my $orm   = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, dialect => 'TxnT::DriverDialect');
    my $count = sub { $dbh->selectrow_array('SELECT COUNT(*) FROM t') };

    @SQL = ();
    $orm->txn(sub {
        is($dbh->{AutoCommit}, '', "The driver opened the transaction");
        $orm->insert(t => {id => 1, v => 'a'});
        $orm->txn(sub { $orm->insert(t => {id => 2, v => 'b'}); $_[0]->rollback });
        $orm->txn(sub { $orm->insert(t => {id => 3, v => 'c'}) });
    });
    is($dbh->{AutoCommit},                                 1,                                                                                    "and committed it, so the handle commits each statement again");
    is($count->(),                                         2,                                                                                    "The inner rollback undid only its own row");
    is([grep { m/SAVEPOINT|BEGIN|COMMIT|ROLLBACK/ } @SQL], ['SAVEPOINT qorm_txn_2', 'ROLLBACK TO SAVEPOINT qorm_txn_2', 'SAVEPOINT qorm_txn_2'], "Only savepoints are SQL, and none is released");

    $orm->txn(sub { $orm->insert(t => {id => 4, v => 'd'}); $_[0]->rollback });
    is($count->(),         2, "A root rollback goes through the driver");
    is($dbh->{AutoCommit}, 1, "and ends the transaction");

    {
        local $@ = "earlier\n";
        my $txn = $orm->txn;
        is($@, "earlier\n", "Opening a driver transaction leaves \$@ alone");
        $txn->rollback;
    }

    # The deferred foreign key of kid makes the COMMIT itself fail.
    my $warnings = warnings {
        like(
            dies {
                $orm->txn(sub { $orm->insert(kid => {id => 1, t_id => 99}) })
            },
            qr/FOREIGN KEY constraint failed/,
            "A failed commit croaks"
        );
    };
    is($warnings,                                         [], "without a warning about the rollback after it");
    is($dbh->{AutoCommit},                                1,  "The handle commits each statement again");
    is($dbh->selectrow_array('SELECT COUNT(*) FROM kid'), 0,  "and the row is gone");
    is(scalar(@{$orm->connection->txns}),                 0,  "The transaction is closed");
};

subtest driver_rollback_fails => sub {
    my $file = File::Spec->catfile(tempdir(CLEANUP => 1), 'rollback.sqlite');
    DBI->connect("dbi:SQLite:dbname=$file", '', '', {RaiseError => 1})->do("CREATE TABLE t (id INTEGER PRIMARY KEY)");
    my $orm = DBIx::QuickORM->new(
        connect   => sub { DBI->connect("dbi:SQLite:dbname=$file", '', '', {RaiseError => 1, AutoCommit => 1}) },
        row_class => undef,
        dialect   => 'TxnT::DriverDialect',
    );

    my $conn = $orm->connection;
    $conn->dbh->{Callbacks} = {rollback => sub { die "rollback refused\n" }};
    like(
        warnings {
            ok(
                dies {
                    $orm->txn(sub { $orm->insert(t => {id => 1}); die "block error\n" })
                },
                "The block fails, and so does the rollback"
            );
        },
        [qr/^Rolling back the transaction opened at .* failed: rollback refused/],
        "The failed rollback warns"
    );
    is($conn->pid, 0, "A failed rollback closes the connection");

    my $next = $orm->connection;
    ok($next != $conn, "The next use opens a new connection");
    is($next->dbh->{AutoCommit},                              1, "which commits each statement");
    is($next->dbh->selectrow_array('SELECT COUNT(*) FROM t'), 0, "and the row is not stored");
};

subtest savepoint_rollback_fails => sub {
    my $orm  = orm();
    my $conn = $orm->connection;

    # As on SQL Server after a deadlock: the database ended the whole transaction, so rolling back to the savepoint fails.
    my ($caught, $next, $warnings);
    my $err = dies {
        $orm->txn(sub {
            $orm->insert(t => {id => 1, v => 'before'});
            $warnings = warnings {
                $caught = dies {
                    $orm->txn(sub { $FAIL{"ROLLBACK TO SAVEPOINT " . $_[0]->name} = 1; die "deadlock\n" })
                };
            };
            %FAIL = ();
            $next = dies { $orm->insert(t => {id => 2, v => 'after'}) };
        });
    };
    is($caught,   "deadlock\n", "The nested block's error propagates");
    is($warnings, [],           "with no warning");
    like($next, qr/^A statement in the transaction opened at \Q$FILE\E line \d+ failed, so the transaction can only be rolled back\..*\nThe failure: Rolling back the transaction opened at \Q$FILE\E line \d+ failed: ROLLBACK TO SAVEPOINT qorm_txn_\d+ refused\n/s, "The enclosing transaction refuses the next statement");
    like($err,  qr/^The transaction opened at \Q$FILE\E line \d+ was rolled back instead of committed, since a statement in it failed\.\nThe failure: Rolling back the transaction opened at /,                                                                        "and its commit rolls back and croaks");
    is($conn->txns,                                           [], "Nothing stays open");
    is($conn->dbh->selectrow_array('SELECT COUNT(*) FROM t'), 0,  "and nothing was committed");
};

{
    # Sends a level statement once the driver has opened the transaction, with the code of the Oracle dialect.
    package TxnT::AfterDialect;
    use parent -norequire, 'TxnT::DriverDialect';
    sub supports_isolation { 1 }
    sub begin_root         { shift->DBIx::QuickORM::Dialect::Oracle::begin_root(@_) }
    sub begin_sql          { ("SELECT 'begin'") }
}

{
    # Sets the level through the driver before the driver opens the transaction, with the code of the Firebird
    # dialect. It records each level it is given, with the value of AutoCommit at that moment.
    package TxnT::DriverLevelDialect;
    use parent -norequire, 'TxnT::DriverDialect';
    our (@LEVELS, $FAIL_LEVEL);
    sub supports_isolation      { 1 }
    sub session_isolation_level { 'REPEATABLE READ' }
    sub session_isolation_sql   { () }
    sub begin_root              { shift->DBIx::QuickORM::Dialect::Firebird::begin_root(@_) }
    sub set_session_level       { shift->DBIx::QuickORM::Dialect::Firebird::set_session_level(@_) }
    sub reset_session_level     { shift->DBIx::QuickORM::Dialect::Firebird::reset_session_level(@_) }

    sub init_session {
        my $self = shift;
        my ($dbh, $time_zone, $level) = @_;
        $self->SUPER::init_session($dbh, $time_zone);
        return;
    }

    sub _set_tx_isolation {
        my ($self, $dbh, $level) = @_;
        die "$level refused\n" if $FAIL_LEVEL && $level eq $FAIL_LEVEL;
        push @LEVELS => [$level, $dbh->{AutoCommit}];
        return;
    }
}

subtest driver_isolation => sub {
    my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    $dbh->do("CREATE TABLE t (id INTEGER PRIMARY KEY, v TEXT)");
    my $orm = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, dialect => 'TxnT::DriverLevelDialect');
    local @TxnT::DriverLevelDialect::LEVELS;
    $orm->connection;

    $orm->txn(sub { 1 });
    is(\@TxnT::DriverLevelDialect::LEVELS, [], "A transaction at the session's level sets none");

    $orm->txn(isolation => 'serializable', sub { 1 });
    is(\@TxnT::DriverLevelDialect::LEVELS, [['SERIALIZABLE', 1], ['READ COMMITTED', 1]], "Another level is set before the driver opens the transaction, and the baseline after it ends");

    @TxnT::DriverLevelDialect::LEVELS = ();
    $orm->txn(isolation => 'serializable', sub { $_[0]->rollback });
    is(\@TxnT::DriverLevelDialect::LEVELS, [['SERIALIZABLE', 1], ['READ COMMITTED', 1]], "and after a rollback");

    @TxnT::DriverLevelDialect::LEVELS = ();
    my $warnings = warnings {
        local $TxnT::DriverLevelDialect::FAIL_LEVEL = 'READ COMMITTED';
        $orm->txn(isolation => 'serializable', sub { 1 });
    };
    is($warnings, [match qr/^Could not return the session to its baseline isolation level after the transaction ended: READ COMMITTED refused/], "If returning to the baseline fails, the ORM only warns");
    @TxnT::DriverLevelDialect::LEVELS = ();
    $orm->txn(sub { 1 });
    is(\@TxnT::DriverLevelDialect::LEVELS, [['READ COMMITTED', 1]], "and the next transaction sets the level again, since the session's level is unknown");
};

{
    # Sets the level for the session before the driver opens the transaction, and sets it back after, with the code of
    # the SQL Server dialect.
    package TxnT::SessionLevelDialect;
    use parent -norequire, 'TxnT::DriverDialect';
    sub supports_isolation    { 1 }
    sub session_isolation_sql { ("SELECT 'session $_[1]'") }
    sub begin_root            { shift->DBIx::QuickORM::Dialect::SQLServer::begin_root(@_) }
    sub set_session_level     { shift->DBIx::QuickORM::Dialect::SQLServer::set_session_level(@_) }
    sub reset_session_level   { shift->DBIx::QuickORM::Dialect::SQLServer::reset_session_level(@_) }

    sub init_session {
        my $self = shift;
        my ($dbh, $time_zone, $level) = @_;
        $self->SUPER::init_session($dbh, $time_zone);
        $dbh->prepare($_)->execute for $level ? $self->session_isolation_sql($level) : ();
        return;
    }

    # A database whose sessions may start at any level, as the MySQL family.
    package TxnT::UnknownLevelDialect;
    use parent -norequire, 'TxnT::SessionLevelDialect';
    sub session_isolation_level { undef }

    # A subclass whose init_session() skipped its parent's setup could leave the session with no baseline level to
    # return to after a transaction. This one does none of that setup, to check that the Connection seeds the baseline.
    package TxnT::OverrideInitDialect;
    use parent -norequire, 'TxnT::SessionLevelDialect';
    sub init_session { return }
}

subtest init_session_override_keeps_tracking => sub {
    my $file = File::Spec->catfile(tempdir(CLEANUP => 1), 'override.db');
    my $orm  = DBIx::QuickORM->new(
        connect   => sub { DBI->connect("dbi:SQLite:dbname=$file", '', '', {RaiseError => 1, AutoCommit => 1}) },
        row_class => undef,
        dialect   => 'TxnT::OverrideInitDialect',
    );
    my $sent = sub {
        @PREPARED = ();
        $orm->txn(@_, sub { 1 });
        return [map { $_->[0] =~ m/^SELECT '(.*)'$/ ? $1 : () } @PREPARED];
    };

    is($sent->(isolation => 'read uncommitted'), ['session READ UNCOMMITTED', 'session READ COMMITTED'], "The Connection seeds the baseline, so the session returns to it after a transaction at another level");
    is($sent->(),                                [],                                                     "and a transaction at the baseline then sends no SET");
};

subtest session_level => sub {
    my $file = File::Spec->catfile(tempdir(CLEANUP => 1), 'level.db');
    my $orm  = DBIx::QuickORM->new(
        connect   => sub { DBI->connect("dbi:SQLite:dbname=$file", '', '', {RaiseError => 1, AutoCommit => 1}) },
        row_class => undef,
        dialect   => 'TxnT::SessionLevelDialect',
    );
    my $sent = sub {
        @PREPARED = ();
        $orm->txn(@_, sub { 1 });
        return [map { $_->[0] =~ m/^SELECT '(.*)'$/ ? $1 : () } @PREPARED];
    };

    is($sent->(),                                                                 [],                                                         "A new session is at read committed, so the default level sends no SET");
    is($sent->(),                                                                 [],                                                         "nor does a second transaction at it");
    is($sent->(isolation => 'serializable'),                                      ['session SERIALIZABLE', 'session READ COMMITTED'],         "Another level is set, and set back after");
    is([map { [@{$_}[1, 2]] } grep { $_->[0] =~ m/^SELECT 'session/ } @PREPARED], [[{odbc_execdirect => 1}, 1], [{odbc_execdirect => 1}, 1]], "both unprepared, while the handle commits each statement");
    @PREPARED = ();
    $orm->txn(isolation => 'serializable', sub { $_[0]->rollback });
    is([map { $_->[0] =~ m/^SELECT '(.*)'$/ ? $1 : () } @PREPARED], ['session SERIALIZABLE', 'session READ COMMITTED'], "The level is set back after a rollback too");
    is($sent->(),                                                   [],                                                 "so the default level after it sends no SET");
    is($sent->(isolation => 'server'),                              [],                                                 "'server' sends none either");

    {
        local $FAIL{"SELECT 'session READ COMMITTED'"} = 1;
        my $warnings = warnings { $sent->(isolation => 'serializable') };
        like($warnings, [qr/^Could not return the session to its baseline isolation level after the transaction ended: SELECT 'session READ COMMITTED' refused/], "A failed reset only warns");
    }
    is($sent->(), ['session READ COMMITTED'], "and leaves the level unknown, so the next transaction sets it");
    is($sent->(), [],                         "after which it is known again");

    {
        local $FAIL{"SELECT 'session READ COMMITTED'"} = 1;
        my $again = warnings { $sent->(isolation => 'serializable') };
        is(scalar(@$again), 1, "Another failed reset warns");
    }
    $orm->reconnect;
    is($sent->(), [], "A new connection starts at read committed again");

    {
        local $FAIL{"SELECT 'session SERIALIZABLE'"} = 1;
        like(
            dies {
                $orm->txn(isolation => 'serializable', sub { 1 })
            },
            qr/refused/,
            "A failed SET croaks"
        );
    }
    is($sent->(), ['session READ COMMITTED'], "and leaves the level unknown");
};

subtest session_baseline => sub {
    my $dir = tempdir(CLEANUP => 1);
    my $n   = 0;
    my $new = sub {
        my $file = File::Spec->catfile($dir, ++$n . '.db');
        @PREPARED = ();
        my $orm = DBIx::QuickORM->new(
            connect   => sub { DBI->connect("dbi:SQLite:dbname=$file", '', '', {RaiseError => 1, AutoCommit => 1}) },
            row_class => undef,
            @_,
        );
        $orm->connection;
        return ($orm, [map { $_->[0] =~ m/^SELECT '(session .*)'$/ ? $1 : () } @PREPARED]);
    };
    my $sent = sub {
        my $orm = shift;
        @PREPARED = ();
        $orm->txn(@_, sub { 1 });
        return [map { $_->[0] =~ m/^SELECT '(.*)'$/ ? $1 : () } @PREPARED];
    };

    my ($orm, $connect) = $new->(dialect => 'TxnT::SessionLevelDialect');
    is($connect, [], "A session that starts at read committed gets no SET by default");

    ($orm, $connect) = $new->(dialect => 'TxnT::SessionLevelDialect', isolation => 'Serializable');
    is($connect,                                     ['session SERIALIZABLE'],                           "An ORM-wide level sets the session once when connecting");
    is($sent->($orm),                                [],                                                 "A transaction at the baseline sends no SET");
    is($sent->($orm, isolation => 'read committed'), ['session READ COMMITTED', 'session SERIALIZABLE'], "Another level is set, and the session returns to the baseline after");
    is($sent->($orm),                                [],                                                 "so the next transaction at the baseline sends none");
    @PREPARED = ();
    $orm->reconnect;
    $orm->connection;
    is([map { $_->[0] =~ m/^SELECT '(session .*)'$/ ? $1 : () } @PREPARED], ['session SERIALIZABLE'], "A new connection sets it again");

    ($orm, $connect) = $new->(dialect => 'TxnT::SessionLevelDialect', isolation => 'server');
    is($connect,                                   [],                                                 "'server' leaves the session alone");
    is($sent->($orm),                              [],                                                 "and its transactions send no level");
    is($sent->($orm, isolation => 'serializable'), ['session SERIALIZABLE', 'session READ COMMITTED'], "A level given to a transaction returns the session to the level it started at");

    ($orm, $connect) = $new->(dialect => 'TxnT::UnknownLevelDialect');
    is($connect,      ['session READ COMMITTED'], "A session whose starting level is not known is set to read committed");
    is($sent->($orm), [],                         "and a transaction at it sends no SET");

    ($orm, $connect) = $new->(dialect => 'TxnT::UnknownLevelDialect', isolation => 'server');
    is($connect, [], "'server' leaves it alone too");
};

subtest driver_begin_fails => sub {
    my $orm = DBIx::QuickORM->new(
        connect   => sub { DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1, AutoCommit => 1}) },
        row_class => undef,
        dialect   => 'TxnT::AfterDialect',
    );
    my $conn = $orm->connection;
    my $dbh  = $conn->dbh;

    {
        local $@ = "earlier\n";
        my $txn = $orm->txn;
        is($@, "earlier\n", "Opening the transaction leaves \$@ alone");
        $txn->rollback;
    }

    {
        local $FAIL{"SELECT 'begin'"} = 1;
        is(
            dies {
                $orm->txn(sub { 1 })
            },
            "SELECT 'begin' refused\n",
            "A failed level statement rethrows the error"
        );
    }
    is($dbh->{AutoCommit}, 1, "after the driver rolls back, so the handle commits each statement again");
    ok($conn->pid, "and the connection stays open");

    $dbh->{Callbacks} = {
        rollback => sub {
            die "rollback refused\n";
        }
    };
    {
        local $FAIL{"SELECT 'begin'"} = 1;
        is(
            dies {
                $orm->txn(sub { 1 })
            },
            "SELECT 'begin' refused\n",
            "When the rollback fails too, the begin error is thrown"
        );
    }
    is($conn->pid, 0, "and the connection is closed");
    ok($orm->connection != $conn, "so the next use opens a new connection");
};

subtest isolation_error_location => sub {
    my $orm = orm();
    my $line;
    my $err = dies {
        $line = __LINE__ + 1;
        $orm->txn(isolation => 'chaos', sub { 1 });
    };
    like($err, qr/^The SQLite dialect cannot set a transaction isolation level, and was given 'chaos'\. Use 'server' at \Q$FILE\E line $line\.$/, "An isolation level the dialect lacks croaks at the caller's line");

    $line = __LINE__ + 1;
    $err  = dies { $orm->connection->txn(isolation => 'serializable') };
    like($err, qr/ at \Q$FILE\E line $line\.$/, "on the connection too, without a block");
};

subtest arguments => sub {
    my $orm = orm();
    like(dies { $orm->connection->txn(bogus => 1) }, qr/^Unknown argument\(s\) to txn\(\): bogus\. It takes: caller, isolation, retry at/, "Unknown arguments croak");
};

subtest program_exit => sub {
    my $file = File::Spec->catfile(tempdir(CLEANUP => 1), 'exit.sqlite');
    my $dbh  = DBI->connect("dbi:SQLite:dbname=$file", '', '', {RaiseError => 1});
    $dbh->do("CREATE TABLE t (id INTEGER PRIMARY KEY)");

    # A script file, not -e: cmd.exe does not take single quotes.
    my $script = File::Spec->catfile(tempdir(CLEANUP => 1), 'exit.pl');
    open(my $fh, '>', $script) or die "Could not write $script: $!";
    print $fh 'our $O = DBIx::QuickORM->new(credentials => {dsn => "dbi:SQLite:dbname=$ARGV[0]"}); our $T = $O->txn; $O->insert(t => {id => 1}); print "ready\n";';
    close($fh) or die "Could not write $script: $!";
    my $out = `"$^X" -Ilib -MDBIx::QuickORM "$script" "$file" 2>&1`;
    is($?,                                              0,         "A program exits cleanly with a transaction open in a global");
    is($out,                                            "ready\n", "quietly");
    is($dbh->selectrow_array('SELECT COUNT(*) FROM t'), 0,         "leaving the transaction uncommitted");
};

done_testing;
