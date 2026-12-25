#!/usr/bin/env perl
#
# Transaction safety on connection loss (GitHub issue #3): a statement must
# never be replayed on a new connection inside an open transaction.
#
# Runs against a simulated cluster (t/lib/FakePg.pm), no PostgreSQL needed.

use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use Scalar::Util qw(refaddr);

use DBI;
use FakePg;

FakePg::install();

my @warnings;
$SIG{__WARN__} = sub { push @warnings, $_[0] };

my $DEBIT  = 'UPDATE acct SET bal = bal - 10 WHERE id = 1';
my $CREDIT = 'UPDATE acct SET bal = bal + 10 WHERE id = 2';
my $ABORTED_RE = qr/transaction aborted by a connection loss, rollback required/;

# Fresh cluster: pg1 leader, pg2 replica. Returns the nodes.
sub setup {
    FakePg::reset();
    @warnings = ();
    my $pg1 = FakePg::add_node( host => 'pg1', role => 'leader' );
    my $pg2 = FakePg::add_node( host => 'pg2', role => 'replica' );
    FakePg::topology_from_nodes();
    return ( $pg1, $pg2 );
}

sub connect_patroni {
    my ( $attr, $lb ) = @_;
    $lb //= 'leader_only';
    my $dbh = DBI->connect(
        "dbi:Patroni:dbname=test;patroni_url=http://patroni/cluster;patroni_lb=$lb",
        'u', 'p', { PrintError => 0, RaiseError => 0, %{ $attr || {} } } );
    die "connect failed: $DBI::errstr" unless $dbh;
    return $dbh;
}

sub balances { my $node = shift; return [ @{ $node->{data} }{ 1, 2 } ] }

# ---- AutoCommit=0, RaiseError=0: the scenario of the issue ------------------

subtest 'AutoCommit=0: connection loss between two statements' => sub {
    my ($pg1) = setup();
    my $dbh = connect_patroni( { AutoCommit => 0 } );
    my $old_leader = $dbh->{patroni_leader_dbh};

    ok( defined $dbh->do($DEBIT), 'first statement succeeds' );
    ok( $dbh->{patroni_in_txn},   'transaction tracked as open' );

    FakePg::kill_backends($pg1);    # pg_terminate_backend()

    my $rv = $dbh->do($CREDIT);
    ok( !defined $rv, 'statement after the connection loss fails' );
    is( $dbh->state, '08006', 'SQLSTATE 08006' );
    like( $dbh->errstr, qr/connection lost inside a transaction/,
        'errstr explains the transaction was lost' );
    like( $dbh->errstr, qr/server closed the connection/,
        'errstr contains the original error' );
    ok( $dbh->{patroni_txn_aborted}, 'transaction marked aborted' );
    is( scalar( grep { /rediscovering cluster/ } @warnings ),
        1, 'rediscovery warned once' );
    isnt( refaddr( $dbh->{patroni_leader_dbh} ),
        refaddr($old_leader), 'a new leader connection was opened' );
    is_deeply( $pg1->{log}, [$DEBIT],
        'the failing statement was not replayed on the new connection' );

    ok( !defined $dbh->do($CREDIT), 'next statement refused' );
    is( $dbh->state, '25P02', 'refusal has SQLSTATE 25P02' );
    like( $dbh->errstr, $ABORTED_RE, 'refusal message' );

    my $sth = $dbh->prepare('SELECT bal FROM acct WHERE id = 1');
    ok( $sth, 'prepare still works' );
    ok( !defined $sth->execute, 'execute refused too' );
    is( $sth->state, '25P02', 'execute refusal has SQLSTATE 25P02' );

    ok( !$dbh->commit, 'commit fails' );
    is( $dbh->state, '25P02', 'commit failure has SQLSTATE 25P02' );
    like( $dbh->errstr, qr/nothing committed/, 'commit failure message' );
    is_deeply( balances($pg1), [ 100, 0 ], 'nothing was committed' );
    is( FakePg::sum($pg1), 100, 'sum unchanged' );

    ok( !$dbh->{patroni_txn_aborted}, 'commit cleared the aborted state' );
    ok( defined $dbh->do($DEBIT),     'next transaction: statement 1' );
    ok( defined $dbh->do($CREDIT),    'next transaction: statement 2' );
    ok( $dbh->commit,                 'next transaction commits' );
    is_deeply( balances($pg1), [ 90, 10 ], 'next transaction applied' );
};

subtest 'AutoCommit=0: rollback clears the aborted state' => sub {
    my ($pg1) = setup();
    my $dbh = connect_patroni( { AutoCommit => 0 } );

    $dbh->do($DEBIT);
    FakePg::kill_backends($pg1);
    ok( !defined $dbh->do($CREDIT), 'statement fails' );
    ok( !defined $dbh->do($CREDIT), 'still refused' );

    ok( $dbh->rollback, 'rollback succeeds' );
    ok( !$dbh->{patroni_txn_aborted} && !$dbh->{patroni_in_txn},
        'flags cleared' );

    ok( defined $dbh->do($DEBIT),  'new transaction works' );
    ok( defined $dbh->do($CREDIT), 'new transaction works (2)' );
    ok( $dbh->commit,              'commit' );
    is_deeply( balances($pg1), [ 90, 10 ], 'only the new transaction applied' );
};

subtest 'AutoCommit=0: RaiseError=1 raises, through DBI' => sub {
    my ($pg1) = setup();
    my $dbh = connect_patroni( { AutoCommit => 0, RaiseError => 1 } );

    $dbh->do($DEBIT);
    FakePg::kill_backends($pg1);

    eval { $dbh->do($CREDIT) };
    like( $@, qr/DBD::Patroni::db do failed: .*connection lost inside a transaction/,
        'connection loss raised by DBI' );
    eval { $dbh->do($CREDIT) };
    like( $@, $ABORTED_RE, 'refusal raised' );

    my $sth = $dbh->prepare($CREDIT);
    eval { $sth->execute };
    like( $@, qr/DBD::Patroni::st execute failed: .*$ABORTED_RE/,
        'execute refusal raised' );

    eval { $dbh->commit };
    like( $@, qr/commit failed: .*nothing committed/, 'commit raises' );
    is_deeply( balances($pg1), [ 100, 0 ], 'nothing committed' );

    ok( eval { $dbh->do($DEBIT); $dbh->do($CREDIT); $dbh->commit },
        'next transaction works' )
      or diag $@;
    is_deeply( balances($pg1), [ 90, 10 ], 'next transaction applied' );
};

subtest 'AutoCommit=0: execute() path (prepared statements)' => sub {
    my ($pg1) = setup();
    my $dbh = connect_patroni( { AutoCommit => 0 } );
    my $debit  = $dbh->prepare($DEBIT);
    my $credit = $dbh->prepare($CREDIT);

    ok( defined $debit->execute, 'first execute' );
    FakePg::kill_backends($pg1);
    ok( !defined $credit->execute, 'execute after the connection loss fails' );
    is( $credit->state, '08006', 'SQLSTATE 08006' );
    like( $credit->errstr, qr/connection lost inside a transaction/,
        'error visible on the statement handle' );
    like( $dbh->errstr, qr/connection lost inside a transaction/,
        'and on the database handle' );
    ok( !defined $debit->execute, 'next execute refused' );
    ok( $dbh->rollback,           'rollback' );

    ok( defined $debit->execute,  're-prepared on the new connection' );
    ok( defined $credit->execute, 'second statement' );
    ok( $dbh->commit,             'commit' );
    is_deeply( balances($pg1), [ 90, 10 ], 'only the new transaction applied' );
};

subtest 'AutoCommit=0: first statement of a transaction is retried' => sub {
    my ($pg1) = setup();
    my $dbh = connect_patroni( { AutoCommit => 0 } );

    $dbh->do($DEBIT);
    $dbh->commit;
    ok( !$dbh->{patroni_in_txn}, 'commit ends the transaction' );

    FakePg::kill_backends($pg1);
    ok( defined $dbh->do($CREDIT), 'first statement of next transaction retried' );
    ok( $dbh->{patroni_leader_dbh}{AutoCommit} == 0,
        'new connection has AutoCommit off' );
    ok( $dbh->commit, 'commit' );
    is_deeply( balances($pg1), [ 90, 10 ], 'both transactions applied once' );
};

# ---- AutoCommit=1 -----------------------------------------------------------

subtest 'AutoCommit=1: statement is retried once after reconnection' => sub {
    my ($pg1) = setup();
    my $dbh = connect_patroni( { AutoCommit => 1 } );

    ok( defined $dbh->do($DEBIT), 'first statement' );
    FakePg::kill_backends($pg1);
    ok( defined $dbh->do($CREDIT), 'second statement retried and succeeds' );
    ok( !$dbh->err, 'no error' );
    is( scalar( grep { /rediscovering cluster/ } @warnings ),
        1, 'one rediscovery' );
    is( scalar( grep { $_ eq $CREDIT } @{ $pg1->{log} } ),
        1, 'statement executed exactly once' );
    is_deeply( balances($pg1), [ 90, 10 ], 'both statements applied' );
    ok( !$dbh->{patroni_in_txn}, 'no transaction tracked' );

    # Prepared statement
    my $sth = $dbh->prepare($DEBIT);
    FakePg::kill_backends($pg1);
    ok( defined $sth->execute, 'execute retried after reconnection' );
    is( $pg1->{data}{1}, 80, 'applied once' );
};

subtest 'AutoCommit=1: failed replay reports an error through DBI' => sub {
    my ($pg1) = setup();
    my $dbh = connect_patroni( { AutoCommit => 1 } );

    FakePg::node_down($pg1);    # Patroni still reports pg1 as leader
    ok( !defined $dbh->do($DEBIT), 'statement fails' );
    is( $dbh->state, '08006', 'SQLSTATE 08006' );
    like( $dbh->errstr, qr/rediscovery failed: Cannot connect to leader pg1/,
        'errstr mentions the failed rediscovery' );

    $dbh->{RaiseError} = 1;
    eval { $dbh->do($DEBIT) };
    like( $@, qr/DBD::Patroni::db do failed: .*no connection to the server/,
        'RaiseError=1 raises' );

    FakePg::node_up($pg1);
    ok( eval { $dbh->do($DEBIT) }, 'works again once the node is back' );
};

subtest 'begin_work (outer AutoCommit stays 1)' => sub {
    my ($pg1) = setup();
    my $dbh = connect_patroni( { AutoCommit => 1 } );

    ok( $dbh->begin_work,        'begin_work' );
    ok( $dbh->{AutoCommit},      'outer AutoCommit still 1' );
    ok( $dbh->{patroni_in_txn},  'transaction tracked' );
    ok( defined $dbh->do($DEBIT), 'first statement' );
    FakePg::kill_backends($pg1);
    ok( !defined $dbh->do($CREDIT), 'second statement fails, not replayed' );
    is( $dbh->state, '08006', 'SQLSTATE 08006' );
    ok( !defined $dbh->do($CREDIT), 'refused until rollback' );
    ok( !$dbh->commit,              'commit fails' );
    is_deeply( balances($pg1), [ 100, 0 ], 'nothing committed' );

    ok( defined $dbh->do($DEBIT), 'next statement autocommits' );
    is( $pg1->{data}{1}, 90, 'applied' );

    ok( $dbh->begin_work, 'new begin_work' );
    $dbh->do($DEBIT);
    $dbh->do($CREDIT);
    ok( $dbh->commit, 'commit' );
    is_deeply( balances($pg1), [ 80, 10 ], 'transaction applied' );
};

subtest 'begin_work: connection lost before the first statement' => sub {
    my ($pg1) = setup();
    my $dbh = connect_patroni( { AutoCommit => 1 } );

    ok( $dbh->begin_work, 'begin_work' );
    FakePg::kill_backends($pg1);
    ok( !defined $dbh->do($DEBIT),
        'first statement fails (the begin_work state was lost)' );
    ok( $dbh->rollback, 'rollback' );
    ok( defined $dbh->do($DEBIT), 'works after rollback' );
};

subtest 'routing: every statement goes to the leader inside a transaction' => sub {
    my ( $pg1, $pg2 ) = setup();
    my $READ = 'SELECT bal FROM acct WHERE id = 2';
    my $host = sub { $_[0]{patroni_real_sth}{Database}{node}{host} };

    # AutoCommit=1, outside any transaction: reads on the replica
    my $dbh = connect_patroni( { AutoCommit => 1 }, 'round_robin' );
    is( $dbh->{patroni_replica_dbh}{node}{host}, 'pg2', 'replica connected' );
    my $sth = $dbh->prepare($READ);
    is( $sth->{patroni_target}, 'replica', 'prepared for the replica' );
    ok( $sth->execute, 'execute' );
    is( $host->($sth), 'pg2', 'read on the replica' );
    $sth->finish;

    # begin_work: the same prepared statement moves to the leader
    ok( $dbh->begin_work, 'begin_work' );
    ok( defined $dbh->do($DEBIT), 'write' );
    ok( $sth->execute, 'execute inside the transaction' );
    is( $sth->{patroni_target}, 'leader', 'target is the leader' );
    is( $host->($sth), 'pg1', 're-prepared on the leader' );
    my $locked = $dbh->prepare('SELECT bal FROM acct WHERE id = 1');
    is( $locked->{patroni_target}, 'leader', 'prepared inside: leader' );
    ok( $locked->execute, 'execute' );
    is( ( $locked->fetchrow_array )[0], 90, 'reads its own uncommitted write' );

    # A replica loss no longer affects the leader transaction
    FakePg::kill_backends($pg2);
    ok( $sth->execute, 'read still works (on the leader)' );
    ok( defined $dbh->do($CREDIT), 'write' );
    ok( $dbh->commit, 'commit' );
    is_deeply( balances($pg1), [ 90, 10 ], 'transaction committed' );

    # After the transaction: back to the replica (reconnected)
    ok( $sth->execute, 'execute after commit' );
    is( $sth->{patroni_target}, 'replica', 'target is the replica again' );
    is( $host->($sth), 'pg2', 'read on the replica' );
    $sth->finish;

    # SQL BEGIN: leader until COMMIT
    $dbh->do('BEGIN');
    ok( $sth->execute, 'execute after BEGIN' );
    is( $host->($sth), 'pg1', 'on the leader' );
    $sth->finish;
    $dbh->do('COMMIT');
    ok( $sth->execute, 'execute after COMMIT' );
    is( $host->($sth), 'pg2', 'on the replica' );
    $sth->finish;

    # Locking reads and writing functions always go to the leader
    for my $sql (
        'SELECT bal FROM acct WHERE id = 1 FOR UPDATE',
        'SELECT bal FROM acct WHERE id = 1 FOR NO KEY UPDATE',
        'SELECT bal FROM acct WHERE id = 1 FOR SHARE',
        "SELECT nextval('s')",
      )
    {
        is( $dbh->prepare($sql)->{patroni_target}, 'leader', "$sql: leader" );
    }

    # AutoCommit=0: everything on the leader
    my $ac0 = connect_patroni( { AutoCommit => 0 }, 'round_robin' );
    my $r0  = $ac0->prepare($READ);
    is( $r0->{patroni_target}, 'leader', 'AutoCommit=0: prepared for the leader' );
    ok( $r0->execute, 'execute' );
    is( $host->($r0), 'pg1', 'AutoCommit=0: read on the leader' );
    $r0->finish;
    $ac0->commit;
    ok( $r0->execute, 'execute after commit' );
    is( $host->($r0), 'pg1', 'AutoCommit=0: still the leader' );
    $r0->finish;
    is( scalar( @{ $pg2->{log} } ), 3, 'replica only got the reads made outside transactions' );

    # do() follows the same rule
    @{ $pg2->{log} } = ();
    $dbh->begin_work;
    $dbh->do($READ);
    $dbh->commit;
    is( scalar( @{ $pg2->{log} } ), 0, 'do() inside a transaction: leader' );
    $dbh->do($READ);
    is( scalar( @{ $pg2->{log} } ), 1, 'do() outside: replica' );
};

subtest 'BEGIN/COMMIT sent as SQL' => sub {
    my ($pg1) = setup();
    my $dbh = connect_patroni( { AutoCommit => 1 } );

    $dbh->do('BEGIN');
    ok( $dbh->{patroni_in_txn}, 'BEGIN tracked' );
    $dbh->do($DEBIT);
    FakePg::kill_backends($pg1);
    ok( !defined $dbh->do($CREDIT), 'not replayed inside BEGIN' );
    ok( !defined $dbh->do($CREDIT), 'refused' );
    ok( defined $dbh->do('ROLLBACK'), 'ROLLBACK sent as SQL clears the state' );
    ok( !$dbh->{patroni_txn_aborted}, 'aborted state cleared' );
    is_deeply( balances($pg1), [ 100, 0 ], 'nothing committed' );

    $dbh->do('BEGIN');
    $dbh->do($DEBIT);
    $dbh->do('COMMIT');
    ok( !$dbh->{patroni_in_txn}, 'COMMIT tracked' );
    FakePg::kill_backends($pg1);
    ok( defined $dbh->do($CREDIT), 'retried outside the transaction' );
    is_deeply( balances($pg1), [ 90, 10 ], 'applied' );
};

subtest 'SQL transactions: comments, AND CHAIN, multi-statement texts' => sub {
    my @cases = (
        [ 'comment before BEGIN', '/* app */ BEGIN' ],
        [ 'line comment before BEGIN', "-- app\nBEGIN" ],
        [ 'BEGIN after another statement', 'SELECT 1; BEGIN' ],
        [ 'START TRANSACTION', 'START TRANSACTION' ],
    );
    for my $case (@cases) {
        my ( $name, $begin ) = @$case;
        my ($pg1) = setup();
        my $dbh = connect_patroni( { AutoCommit => 1 } );
        ok( defined $dbh->do($begin), "$name: sent" );
        ok( $dbh->{patroni_in_txn}, "$name: transaction tracked" );
        $dbh->do($DEBIT);
        FakePg::kill_backends($pg1);
        ok( !defined $dbh->do($CREDIT), "$name: not replayed" );
        $dbh->do('COMMIT');
        is( FakePg::sum($pg1), 100, "$name: nothing half-committed" );
    }

    for my $chain ( 'COMMIT AND CHAIN', 'ROLLBACK AND CHAIN',
        '/* x */ commit and chain' )
    {
        my ($pg1) = setup();
        my $dbh = connect_patroni( { AutoCommit => 1 } );
        $dbh->do('BEGIN');
        $dbh->do($DEBIT);
        $dbh->do($chain);
        ok( $dbh->{patroni_in_txn}, "$chain: still in a transaction" );
        $dbh->do($DEBIT);
        FakePg::kill_backends($pg1);
        ok( !defined $dbh->do($CREDIT), "$chain: not replayed" );
        is( $pg1->{data}{2}, 0, "$chain: credit not applied alone" );
    }

    my ($pg1) = setup();
    my $dbh = connect_patroni( { AutoCommit => 1 } );
    $dbh->do('BEGIN');
    $dbh->do($DEBIT);
    ok( defined $dbh->do('COMMIT'), 'COMMIT' );
    ok( !$dbh->{patroni_in_txn}, 'COMMIT ends the transaction' );
    $dbh->do('BEGIN; SELECT 1; COMMIT');
    ok( !$dbh->{patroni_in_txn}, 'BEGIN ...; COMMIT in one text: closed' );

    # A failed text may have stopped after its BEGIN: assume still open
    ok( !defined $dbh->do('BEGIN; BOGUS; COMMIT'), 'failing multi-statement text' );
    ok( $dbh->{patroni_in_txn}, 'failed text ending in COMMIT: still open' );
    ok( !defined $dbh->do('COMMIT BOGUS'), 'failing single statement' );
    ok( $dbh->{patroni_in_txn}, 'a failed single statement changes nothing' );
    ok( defined $dbh->do('ROLLBACK'), 'ROLLBACK' );
    ok( !$dbh->{patroni_in_txn}, 'closed' );
    ok( !defined $dbh->do('BEGIN ISOLATION LEVEL BOGUS'), 'failing BEGIN' );
    ok( !$dbh->{patroni_in_txn}, 'a failed single BEGIN opens nothing' );
};

subtest 'SQL ROLLBACK/COMMIT and connection losses' => sub {
    my ($pg1) = setup();
    my $dbh = connect_patroni( { AutoCommit => 1 } );

    # ROLLBACK hitting the connection loss: the server rolled back anyway
    $dbh->do('BEGIN');
    $dbh->do($DEBIT);
    FakePg::kill_backends($pg1);
    ok( defined $dbh->do('ROLLBACK'), 'ROLLBACK after a connection loss succeeds' );
    ok( !$dbh->err, 'no error' );
    ok( !$dbh->{patroni_in_txn} && !$dbh->{patroni_txn_aborted}, 'state cleared' );
    ok( defined $dbh->do($DEBIT), 'next statement reconnects' );
    is( $pg1->{data}{1}, 90, 'applied once' );

    # COMMIT sent as SQL while aborted: fails like commit(), clears the state
    $dbh->do('BEGIN');
    $dbh->do($DEBIT);
    FakePg::kill_backends($pg1);
    ok( !defined $dbh->do($CREDIT), 'transaction aborted' );
    ok( !defined $dbh->do('COMMIT'), 'COMMIT refused' );
    is( $dbh->state, '25P02', 'SQLSTATE 25P02' );
    like( $dbh->errstr, qr/nothing committed/, 'message' );
    ok( !$dbh->{patroni_txn_aborted}, 'state cleared' );
    is_deeply( balances($pg1), [ 90, 0 ], 'nothing committed' );

    # COMMIT hitting the connection loss: outcome unknown, state cleared
    $dbh->do('BEGIN');
    $dbh->do($DEBIT);
    FakePg::kill_backends($pg1);
    ok( !defined $dbh->do('COMMIT'), 'COMMIT fails' );
    like( $dbh->errstr, qr/connection lost during COMMIT/, 'outcome unknown' );
    ok( !$dbh->{patroni_in_txn} && !$dbh->{patroni_txn_aborted}, 'state cleared' );
    ok( defined $dbh->do($DEBIT), 'next statement works' );

    # ROLLBACK AND CHAIN while aborted: a new transaction is opened
    $dbh->do('BEGIN');
    $dbh->do($DEBIT);
    FakePg::kill_backends($pg1);
    $dbh->do($CREDIT);
    ok( defined $dbh->do('ROLLBACK AND CHAIN'), 'ROLLBACK AND CHAIN while aborted' );
    ok( $dbh->{patroni_in_txn}, 'new transaction tracked' );
    ok( $dbh->{patroni_leader_dbh}{manual}, 'and opened on the server' );
    $dbh->do($CREDIT);
    $dbh->do('ROLLBACK');
    is( $pg1->{data}{2}, 0, 'chained transaction was a real transaction' );
};

subtest 'COMMIT AND CHAIN lost mid-commit' => sub {
    my ($pg1) = setup();
    my $dbh = connect_patroni( { AutoCommit => 1 } );
    $dbh->do('BEGIN');
    $dbh->do($DEBIT);
    FakePg::kill_backends($pg1);
    ok( !defined $dbh->do('COMMIT AND CHAIN'), 'COMMIT AND CHAIN fails' );
    like( $dbh->errstr, qr/during COMMIT AND CHAIN, the transaction may or may not have been committed/,
        'outcome unknown' );
    like( $dbh->errstr, qr/chained transaction is aborted/, 'chained transaction aborted' );
    ok( $dbh->{patroni_txn_aborted}, 'aborted state' );
    ok( !defined $dbh->do($CREDIT), 'refused' );
    ok( $dbh->rollback, 'rollback' );
    ok( defined $dbh->do($CREDIT), 'works again' );
};

subtest 'reconnection after a rollback/commit that hit the connection loss' => sub {
    my ($pg1) = setup();
    my $dbh = connect_patroni( { AutoCommit => 1 } );

    for my $end (
        [ 'SQL ROLLBACK', sub { $dbh->do('ROLLBACK') }, 1 ],
        [ 'rollback()',   sub { $dbh->rollback },       1 ],
        [ 'commit()',     sub { $dbh->commit },         0 ],
      )
    {
        my ( $name, $code, $succeeds ) = @$end;
        $name eq 'SQL ROLLBACK' ? $dbh->do('BEGIN') : $dbh->begin_work;
        $dbh->do($DEBIT);
        my $old = $dbh->{patroni_leader_dbh};
        FakePg::kill_backends($pg1);
        my $rv = $code->();
        if ($succeeds) { ok( $rv, "$name succeeds" ) }
        else           { ok( !$rv, "$name fails" ) }
        ok( !$dbh->{patroni_in_txn} && !$dbh->{patroni_txn_aborted},
            "$name: state cleared" );
        isnt( refaddr( $dbh->{patroni_leader_dbh} ), refaddr($old),
            "$name: reconnected at once" );
        ok( $dbh->begin_work, 'next begin_work' );
        ok( defined $dbh->do($DEBIT), "$name: first statement of the next transaction works" );
        ok( $dbh->commit, 'commit' );
    }
};

subtest 'begin_work + commit on a terminated connection must fail' => sub {
    my ($pg1) = setup();
    for my $ac ( 1, 0 ) {
        my $dbh = connect_patroni( { AutoCommit => $ac } );
        $dbh->begin_work if $ac;
        ok( defined $dbh->do($DEBIT), "AutoCommit=$ac: write" );
        my $old = $dbh->{patroni_leader_dbh};
        FakePg::kill_backends($pg1);
        ok( !$dbh->commit, "AutoCommit=$ac: commit fails" );
        is( $dbh->state, '08006', 'SQLSTATE 08006' );
        like( $dbh->errstr, qr/connection lost during commit, the transaction may or may not have been committed/,
            'outcome unknown' );
        isnt( refaddr( $dbh->{patroni_leader_dbh} ), refaddr($old), 'reconnected' );
        ok( !$dbh->{patroni_in_txn}, 'transaction over' );
        is_deeply( balances($pg1), [ 100, 0 ], 'nothing committed' );

        $dbh->begin_work if $ac;
        $dbh->do($DEBIT);
        my $old2 = $dbh->{patroni_leader_dbh};
        FakePg::kill_backends($pg1);
        ok( $dbh->rollback, "AutoCommit=$ac: rollback succeeds" );
        isnt( refaddr( $dbh->{patroni_leader_dbh} ), refaddr($old2), 'reconnected' );
        $dbh->disconnect;
    }

    # commit() after a BEGIN sent as SQL is a no-op in DBD::Pg: the
    # transaction stays tracked as open
    my $dbh = connect_patroni( { AutoCommit => 1 } );
    $dbh->do('BEGIN');
    $dbh->do($DEBIT);
    $dbh->commit;
    ok( $dbh->{patroni_in_txn}, 'SQL BEGIN + commit(): still open' );
    $dbh->do('ROLLBACK');
    ok( !$dbh->{patroni_in_txn}, 'closed by ROLLBACK' );
};

subtest 'failed rediscovery inside a transaction' => sub {
    my ($pg1) = setup();
    my $dbh = connect_patroni( { AutoCommit => 0 } );

    $dbh->do($DEBIT);
    $FakePg::patroni_up = 0;
    FakePg::kill_backends($pg1);

    ok( !defined $dbh->do($CREDIT), 'statement fails' );
    ok( $dbh->{patroni_txn_aborted}, 'transaction aborted' );
    ok( !$dbh->{patroni_leader_dbh}, 'no connection left' );
    ok( !defined $dbh->do($CREDIT), 'refused' );
    is( $dbh->state, '25P02', 'refusal SQLSTATE' );
    ok( $dbh->rollback, 'rollback succeeds without a connection' );

    ok( !defined $dbh->do($DEBIT), 'Patroni still down: statement fails' );
    like( $dbh->errstr, qr/no connection to the server/,
        'clean connection error, no Perl error' );

    $FakePg::patroni_up = 1;
    ok( defined $dbh->do($DEBIT), 'reconnects once Patroni is back' );
    ok( $dbh->commit, 'commit' );
    is_deeply( balances($pg1), [ 90, 0 ], 'only the last transaction applied' );
};

done_testing();
