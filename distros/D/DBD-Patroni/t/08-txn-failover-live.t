#!/usr/bin/env perl
#
# Transaction safety on connection loss against a real PostgreSQL (GitHub
# issue #3). The "cluster" is a single node described by a file:// Patroni
# URL; connection losses are produced with pg_terminate_backend().
#
# Skipped unless DBD_PATRONI_TEST_PG_URL is set, e.g.:
#   DBD_PATRONI_TEST_PG_URL=postgres://postgres:secret@localhost:5432/postgres
# The user must be allowed to create tables and to terminate backends.
# DBD_PATRONI_TEST_ROUNDS sets the number of stress test rounds (default 20).

use strict;
use warnings;
use Test::More;
use DBI;
use POSIX ();
use File::Temp qw(tempdir);
use Scalar::Util qw(refaddr);

my $url = $ENV{DBD_PATRONI_TEST_PG_URL}
  or plan skip_all => 'DBD_PATRONI_TEST_PG_URL not set, skipping live tests';

my ( $user, $pass, $host, $port, $db ) =
  $url =~ m{^postgres(?:ql)?://([^:@/]+)(?::([^@/]*))?@([^:/]+)(?::(\d+))?/([^?]+)}
  or plan skip_all => "cannot parse DBD_PATRONI_TEST_PG_URL $url";
$port ||= 5432;
my $rounds = $ENV{DBD_PATRONI_TEST_ROUNDS} || 20;

use_ok('DBD::Patroni');

my $dir     = tempdir( CLEANUP => 1 );
my $cluster = "$dir/cluster.json";
open my $fh, '>', $cluster or die "$cluster: $!";
print $fh
qq({"members":[{"name":"pg0","role":"leader","state":"running","host":"$host","port":$port}]});
close $fh;
my $dsn =
  "dbi:Patroni:dbname=$db;patroni_url=file://$cluster;patroni_lb=leader_only";

my $admin = DBI->connect( "dbi:Pg:dbname=$db;host=$host;port=$port",
    $user, $pass, { AutoCommit => 1, RaiseError => 1, PrintError => 0 } );
my $table = "dbd_patroni_txn_$$";
$admin->do("CREATE TABLE $table (id int PRIMARY KEY, bal int NOT NULL)");

my @warnings;
$SIG{__WARN__} = sub { push @warnings, $_[0] };

sub reset_table {
    $admin->do("DELETE FROM $table");
    $admin->do("INSERT INTO $table VALUES (1, 100), (2, 0)");
}

sub balances {
    return $admin->selectcol_arrayref("SELECT bal FROM $table ORDER BY id");
}

sub kill_backend {
    my ($dbh) = @_;
    my $pid = $dbh->{patroni_leader_dbh}{pg_pid};
    $admin->selectrow_array( 'SELECT pg_terminate_backend(?, 5000)',
        undef, $pid );
}

my $DEBIT  = "UPDATE $table SET bal = bal - 10 WHERE id = 1";
my $CREDIT = "UPDATE $table SET bal = bal + 10 WHERE id = 2";

subtest 'AutoCommit=0: no replay inside a transaction' => sub {
    reset_table();
    my $dbh = DBI->connect( $dsn, $user, $pass,
        { AutoCommit => 0, RaiseError => 0, PrintError => 0 } );
    ok( $dbh, 'connected' ) or return;

    ok( defined $dbh->do($DEBIT), 'first statement' );
    kill_backend($dbh);
    ok( !defined $dbh->do($CREDIT), 'statement after the cut fails' );
    is( $dbh->state, '08006', 'SQLSTATE 08006' );
    like( $dbh->errstr, qr/connection lost inside a transaction/, 'errstr' );
    ok( !defined $dbh->do($CREDIT), 'next statement refused' );
    is( $dbh->state, '25P02', 'SQLSTATE 25P02' );
    ok( !$dbh->commit, 'commit fails' );
    is_deeply( balances(), [ 100, 0 ], 'nothing committed' );

    ok( defined $dbh->do($DEBIT),  'next transaction (1)' );
    ok( defined $dbh->do($CREDIT), 'next transaction (2)' );
    ok( $dbh->commit,              'commit' );
    is_deeply( balances(), [ 90, 10 ], 'next transaction committed' );
    $dbh->disconnect;
};

subtest 'AutoCommit=0, RaiseError=1: rollback then next transaction' => sub {
    reset_table();
    my $dbh = DBI->connect( $dsn, $user, $pass,
        { AutoCommit => 0, RaiseError => 1, PrintError => 0 } );
    $dbh->do($DEBIT);
    kill_backend($dbh);
    eval { $dbh->do($CREDIT) };
    like( $@, qr/connection lost inside a transaction/, 'raised' );
    eval { $dbh->do($CREDIT) };
    like( $@, qr/rollback required/, 'refusal raised' );
    ok( $dbh->rollback, 'rollback' );
    ok( eval { $dbh->do($DEBIT); $dbh->do($CREDIT); $dbh->commit },
        'next transaction' )
      or diag $@;
    is_deeply( balances(), [ 90, 10 ], 'committed once' );
    $dbh->disconnect;
};

subtest 'begin_work: no replay' => sub {
    reset_table();
    my $dbh = DBI->connect( $dsn, $user, $pass,
        { AutoCommit => 1, RaiseError => 0, PrintError => 0 } );
    ok( $dbh->begin_work, 'begin_work' );
    $dbh->do($DEBIT);
    kill_backend($dbh);
    ok( !defined $dbh->do($CREDIT), 'not replayed' );
    ok( !$dbh->commit,              'commit fails' );
    is_deeply( balances(), [ 100, 0 ], 'nothing committed' );
    ok( defined $dbh->do($DEBIT), 'autocommit statement works afterwards' );
    is_deeply( balances(), [ 90, 0 ], 'applied' );
    $dbh->disconnect;
};

subtest 'begin_work + commit on a terminated connection fails' => sub {
    reset_table();
    my $dbh = DBI->connect( $dsn, $user, $pass,
        { AutoCommit => 1, RaiseError => 0, PrintError => 0 } );
    ok( $dbh->begin_work, 'begin_work' );
    $dbh->do($DEBIT);
    my $old = $dbh->{patroni_leader_dbh};
    kill_backend($dbh);
    ok( !$dbh->commit, 'commit fails (DBD::Pg returns true with an error)' );
    is( $dbh->state, '08006', 'SQLSTATE 08006' );
    like( $dbh->errstr, qr/may or may not have been committed/, 'errstr' );
    isnt( $dbh->{patroni_leader_dbh}, $old, 'reconnected' );
    is_deeply( balances(), [ 100, 0 ], 'nothing committed' );
    ok( $dbh->begin_work, 'next begin_work' );
    ok( defined $dbh->do($DEBIT), 'first statement works' );
    ok( $dbh->commit, 'commit' );
    is_deeply( balances(), [ 90, 0 ], 'committed' );
    $dbh->disconnect;
};

subtest 'AutoCommit=1: statement retried after reconnection' => sub {
    reset_table();
    my $dbh = DBI->connect( $dsn, $user, $pass,
        { AutoCommit => 1, RaiseError => 0, PrintError => 0 } );
    ok( defined $dbh->do($DEBIT), 'first statement' );
    kill_backend($dbh);
    ok( defined $dbh->do($CREDIT), 'second statement retried' )
      or diag $dbh->errstr;
    is_deeply( balances(), [ 90, 10 ], 'both applied once' );

    # Prepared statement: re-prepared on the new connection (refaddr check
    # against a real DBD::Pg handle)
    my $sth = $dbh->prepare("SELECT bal FROM $table WHERE id = ?");
    ok( $sth->execute(1), 'execute' );
    my $old_real = $sth->{patroni_real_sth};
    is( refaddr( $old_real->{Database} ),
        refaddr( $dbh->{patroni_leader_dbh} ),
        'real sth Database is the DBD::Pg leader handle' );
    $sth->finish;
    kill_backend($dbh);
    ok( $sth->execute(1), 'execute retried after the cut' )
      or diag $sth->errstr;
    is( ( $sth->fetchrow_array )[0], 90, 'result' );
    isnt( refaddr( $sth->{patroni_real_sth} ),
        refaddr($old_real), 'statement re-prepared' );
    is( refaddr( $sth->{patroni_real_sth}{Database} ),
        refaddr( $dbh->{patroni_leader_dbh} ),
        'on the new leader connection' );
    $sth->finish;
    $dbh->disconnect;
};

subtest 'transactions sent as SQL: comments, AND CHAIN, multi-statement' => sub {
    for my $begin ( '/* app */ BEGIN', "-- app\nBEGIN", 'SELECT 1; BEGIN',
        'START TRANSACTION' )
    {
        reset_table();
        my $dbh = DBI->connect( $dsn, $user, $pass,
            { AutoCommit => 1, RaiseError => 0, PrintError => 0 } );
        ( my $name = $begin ) =~ s/\n/\\n/;
        $dbh->do($begin);
        $dbh->do($DEBIT);
        kill_backend($dbh);
        ok( !defined $dbh->do($CREDIT), "$name: not replayed" );
        $dbh->do('COMMIT');
        is_deeply( balances(), [ 100, 0 ], "$name: nothing half-committed" );
        $dbh->disconnect;
    }

    reset_table();
    my $dbh = DBI->connect( $dsn, $user, $pass,
        { AutoCommit => 1, RaiseError => 0, PrintError => 0 } );
    $dbh->do('BEGIN');
    $dbh->do($DEBIT);
    $dbh->do('COMMIT AND CHAIN');
    $dbh->do($DEBIT);
    kill_backend($dbh);
    ok( !defined $dbh->do($CREDIT), 'COMMIT AND CHAIN: not replayed' );
    ok( !defined $dbh->do('COMMIT'), 'COMMIT refused' );
    is_deeply( balances(), [ 90, 0 ], 'only the first transaction committed' );

    # ROLLBACK sent as SQL after a connection loss: success
    $dbh->do('BEGIN');
    $dbh->do($DEBIT);
    kill_backend($dbh);
    ok( defined $dbh->do('ROLLBACK'), 'ROLLBACK after the cut succeeds' );
    ok( defined $dbh->do($DEBIT),     'next statement reconnects' );
    is_deeply( balances(), [ 80, 0 ], 'applied once' );
    $dbh->disconnect;
};

subtest 'errors of delegated methods, user exceptions' => sub {
    my $dbh = DBI->connect( $dsn, $user, $pass,
        { AutoCommit => 1, RaiseError => 1, PrintError => 0 } );
    eval { $dbh->last_insert_id( undef, undef, $table, undef ) };
    like( $@, qr/last_insert_id failed/, 'last_insert_id error raised' );
    my $sth = $dbh->prepare('SELECT 1');
    eval { $sth->fetchrow_arrayref };
    like( $@, qr/fetchrow_arrayref failed/, 'fetch without execute raises' );
    my $info = $dbh->table_info( undef, undef, $table );
    ok( $info->{RaiseError}, 'catalog statement handle has RaiseError' );

    @warnings = ();
    eval {
        $dbh->do(
            q{DO $$BEGIN RAISE EXCEPTION 'server closed the connection'; END$$});
    };
    like( $@, qr/server closed the connection/, 'user exception raised' );
    is( $dbh->state, 'P0001', 'with its SQLSTATE' );
    ok( !( grep { /rediscovering/ } @warnings ), 'not taken for a connection loss' );
    $dbh->disconnect;
};

subtest 'connected callback and bindings across reconnections' => sub {
    reset_table();
    my $connected = 0;
    my $dbh = DBI->connect(
        $dsn, $user, $pass,
        {
            AutoCommit => 1,
            RaiseError => 1,
            PrintError => 0,
            Callbacks  => {
                connected => sub {
                    $connected++;
                    $_[0]->do("SET application_name = 'dbd_patroni_cb'");
                    return;
                }
            },
        }
    );
    is( $connected, 1, 'connected callback ran once (leader_only)' );
    is( $dbh->selectrow_array('SHOW application_name'),
        'dbd_patroni_cb', 'session configured' );

    my $sth = $dbh->prepare("SELECT id, bal FROM $table ORDER BY id");
    $sth->execute;
    my ( $id, $bal );
    $sth->bind_columns( \$id, \$bal );
    my @seen;
    push @seen, "$id=$bal" while $sth->fetch;
    my $one = $dbh->prepare("SELECT bal FROM $table WHERE id = ?");
    $one->bind_param( 1, 1 );
    $one->execute;
    is( ( $one->fetchrow_array )[0], 100, 'bind_param before' );

    kill_backend($dbh);
    ( $id, $bal ) = ( 'STALE', 'STALE' );
    $sth->execute;
    my @after;
    push @after, "$id=$bal" while $sth->fetch;
    is_deeply( \@after, \@seen, 'bound columns after reconnection' );
    ok( eval { $one->execute }, 'bound parameter replayed' ) or diag $@;
    is( ( $one->fetchrow_array )[0], 100, 'result' );
    is( $connected, 2, 'connected callback ran for the new connection' );
    is( $dbh->selectrow_array('SHOW application_name'),
        'dbd_patroni_cb', 'new session configured' );
    $dbh->disconnect;
};

subtest 'leaving degraded mode never interrupts a fetch' => sub {
    reset_table();
    no warnings 'once';
    local $DBD::Patroni::DEGRADED_RETRY_INTERVAL = 0;
    my $later = "$dir/later.json";
    unlink $later;
    my $dbh = DBI->connect(
"dbi:Patroni:dbname=$db;host=$host;port=$port;patroni_url=file://$later;patroni_lb=leader_only",
        $user, $pass, { AutoCommit => 1, RaiseError => 1, PrintError => 0 } );
    ok( $dbh->{patroni_config}{degraded}, 'degraded (Patroni unreachable)' );

    $admin->do("INSERT INTO $table SELECT g, 0 FROM generate_series(3, 6) g");
    my $sth = $dbh->prepare("SELECT id FROM $table ORDER BY id");
    $sth->execute;
    my $id;
    $sth->bind_columns( \$id );
    my ( @seen, $i );
    @warnings = ();
    while ( $sth->fetch ) {
        push @seen, $id;
        if ( ++$i == 2 ) {    # Patroni comes back
            open my $fh, '<', $cluster or die;
            open my $out, '>', $later or die;
            print {$out} <$fh>;
            close $out;
        }
        $dbh->do( "UPDATE $table SET bal = bal WHERE id = ?", undef, $id );
    }
    is_deeply( \@seen, [ 1 .. 6 ], 'fetch loop not truncated' );
    ok( $dbh->{patroni_config}{degraded}, 'still degraded during the fetch' );
    ok( !( grep { /invalidates/ } @warnings ), 'no DBI warning' );
    $dbh->do("UPDATE $table SET bal = bal WHERE id = 1");
    ok( !$dbh->{patroni_config}{degraded}, 'normal mode restored after it' );
    $sth->execute;
    my @again;
    push @again, $id while $sth->fetch;
    is_deeply( \@again, [ 1 .. 6 ], 're-prepared statement and bound column' );
    $dbh->disconnect;
};

subtest 'MaxRows, batch loops, Active' => sub {
    reset_table();
    $admin->do("INSERT INTO $table SELECT g, 0 FROM generate_series(3, 5) g");
    for my $ac ( 1, 0 ) {
        my $dbh = DBI->connect( $dsn, $user, $pass,
            { AutoCommit => $ac, RaiseError => 1, PrintError => 0 } );
        my $q   = "SELECT id FROM $table ORDER BY id";
        my $all = $dbh->selectall_arrayref( $q, { MaxRows => 2 } );
        is( scalar(@$all), 2, "AutoCommit=$ac: MaxRows=2" );
        my $sth = $dbh->prepare($q);
        $sth->execute;
        ok( $sth->{Active}, 'Active after execute' );
        my @batches;
        while ( my $batch = $sth->fetchall_arrayref( undef, 2 ) ) {
            last unless @$batch;
            push @batches, scalar @$batch;
        }
        is_deeply( \@batches, [ 2, 2, 1 ], "AutoCommit=$ac: batches" );
        ok( !$sth->{Active}, 'not Active at end of data' );
        $dbh->commit unless $ac;
        $dbh->disconnect;
    }
};

subtest 'replica fetch loop survives a leader connection loss' => sub {
    reset_table();
    $admin->do("INSERT INTO $table SELECT g, 0 FROM generate_series(3, 5) g");
    my $two = "$dir/two.json";
    open my $fh, '>', $two or die;
    print {$fh}
qq({"members":[{"name":"pg0","role":"leader","host":"$host","port":$port},{"name":"pg1","role":"replica","host":"$host","port":$port}]});
    close $fh;
    for my $re ( 0, 1 ) {
        my $dbh = DBI->connect( "dbi:Patroni:dbname=$db;patroni_url=file://$two",
            $user, $pass, { AutoCommit => 1, RaiseError => $re, PrintError => 0 } );
        isnt( $dbh->{patroni_replica_dbh}, $dbh->{patroni_leader_dbh},
            'distinct replica connection' );
        my $sel = $dbh->prepare("SELECT id FROM $table ORDER BY id");
        $sel->execute;
        my ( @seen, $i );
        @warnings = ();
        eval {
            while ( my ($id) = $sel->fetchrow_array ) {
                push @seen, $id;
                kill_backend($dbh) if ++$i == 2;
                $dbh->do( "UPDATE $table SET bal = bal + 1 WHERE id = ?", undef, $id );
            }
            1;
        } or diag $@;
        is_deeply( \@seen, [ 1 .. 5 ], "RaiseError=$re: all rows seen" );
        ok( !( grep { /invalidates/ } @warnings ), 'no DBI warning' );
        $dbh->disconnect;
    }
    is( $admin->selectrow_array("SELECT sum(bal) FROM $table WHERE id > 2"),
        6, 'all updates applied' );
};

subtest 'rows, COMMIT AND CHAIN and ROLLBACK after a connection loss' => sub {
    reset_table();
    my $dbh = DBI->connect( $dsn, $user, $pass,
        { AutoCommit => 1, RaiseError => 0, PrintError => 0 } );
    my $u = $dbh->prepare("UPDATE $table SET bal = bal WHERE id < 3");
    $u->execute;
    $dbh->do('UPDAT bad');
    $dbh->{RaiseError} = 1;
    is( eval { $u->rows }, 2, 'rows after an unrelated failure' ) or diag $@;
    $dbh->{RaiseError} = 0;

    $dbh->do('BEGIN');
    $dbh->do($DEBIT);
    kill_backend($dbh);
    ok( !defined $dbh->do('COMMIT AND CHAIN'), 'COMMIT AND CHAIN lost' );
    like( $dbh->errstr, qr/may or may not have been committed/, 'outcome unknown' );
    ok( $dbh->rollback, 'rollback' );

    $dbh->do('BEGIN');
    $dbh->do($DEBIT);
    kill_backend($dbh);
    ok( defined $dbh->do('ROLLBACK'), 'ROLLBACK after the cut' );
    ok( $dbh->begin_work, 'begin_work' );
    ok( defined $dbh->do($DEBIT), 'first statement runs on a live connection' );
    ok( $dbh->commit, 'commit' );
    is_deeply( balances(), [ 90, 0 ], 'only the last transaction applied' );
    $dbh->disconnect;
};

# The stress test of issue #3: a worker runs two statements in a transaction,
# the parent terminates its backend in between.
subtest "stress test ($rounds rounds)" => sub {
    sub wait_eof { my ($h) = @_; my $b; 1 while sysread( $h, $b, 1 ) }

    my ( $partial, $done, $reported_error, $setup_failed ) = ( 0, 0, 0, 0 );
    for my $r ( 1 .. $rounds ) {
        reset_table();
        pipe( my $pid_r, my $pid_w ) or die;
        pipe( my $go_r,  my $go_w )  or die;
        my $kid = fork // die "fork: $!";
        if ( !$kid ) {
            close $pid_r;
            close $go_w;
            local $SIG{__WARN__} = sub { };
            my $code = eval {
                my $dbh = DBI->connect( $dsn, $user, $pass,
                    { AutoCommit => 0, RaiseError => 0, PrintError => 0 } )
                  or die "connect: $DBI::errstr";
                defined $dbh->do($DEBIT)
                  or die "first statement: " . $dbh->errstr;
                my ($bpid) = $dbh->selectrow_array('SELECT pg_backend_pid()');
                die "no backend pid" unless $bpid;
                syswrite $pid_w, "$bpid\n";
                close $pid_w;
                wait_eof($go_r);    # the leader goes away here
                my $rv = eval { $dbh->do($CREDIT) };
                return 2 unless defined $rv;
                return 2 unless $dbh->commit;
                $dbh->disconnect;
                0;
            };
            unless ( defined $code ) { print STDERR "worker: $@"; $code = 3 }
            POSIX::_exit($code);
        }
        close $pid_w;
        close $go_r;
        my $line = '';
        {
            my $b;
            while ( sysread( $pid_r, $b, 1 ) ) {
                last if $b eq "\n";
                $line .= $b;
            }
        }
        close $pid_r;
        if ( $line =~ /^(\d+)$/ ) {
            $admin->selectrow_array( 'SELECT pg_terminate_backend(?, 5000)',
                undef, $1 );
        }
        close $go_w;
        waitpid $kid, 0;
        my $code = $? >> 8;
        if ( $code == 0 ) {
            $done++;
            my ($sum) = $admin->selectrow_array("SELECT sum(bal) FROM $table");
            $partial++ if $sum != 100;
        }
        elsif ( $code == 2 ) { $reported_error++ }
        else                 { $setup_failed++ }
    }
    diag(
"stress: $done reported success, $reported_error reported an error, $setup_failed failed to set up, $partial half-committed"
    );
    is( $setup_failed, 0, 'every worker ran' );
    is( $partial, 0, 'no transaction cut by a connection loss was half-committed' );
    is( $reported_error, $rounds, 'every cut transaction was reported as failed' );
};

$admin->do("DROP TABLE $table");
$admin->disconnect;

done_testing();
