#!/usr/bin/env perl
#
# Error reporting of delegated methods, callbacks, parameter/column bindings
# across reconnections, package configuration variables, SQLSTATEs.
#
# Runs against a simulated cluster (t/lib/FakePg.pm), no PostgreSQL needed.

use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";

# Package configuration set before DBI loads the driver must be kept
BEGIN { $DBD::Patroni::DEGRADED_RETRY_INTERVAL = 7 }
use DBD::Patroni;
is( $DBD::Patroni::DEGRADED_RETRY_INTERVAL, 7,
    '$DEGRADED_RETRY_INTERVAL set before loading the driver is kept' );

use DBI;
use FakePg;

FakePg::install();

my @warnings;
$SIG{__WARN__} = sub { push @warnings, $_[0] };

my $DEBIT = 'UPDATE acct SET bal = bal - 10 WHERE id = 1';

sub setup {
    FakePg::reset();
    @warnings = ();
    my $pg1 = FakePg::add_node( host => 'pg1', role => 'leader' );
    my $pg2 = FakePg::add_node( host => 'pg2', role => 'replica' );
    FakePg::topology_from_nodes();
    return ( $pg1, $pg2 );
}

sub connect_patroni {
    my ( $attr, $dsn_extra ) = @_;
    my $dbh = DBI->connect(
        'dbi:Patroni:dbname=test;patroni_url=http://patroni/cluster'
          . ( $dsn_extra // ';patroni_lb=leader_only' ),
        'u', 'p', { PrintError => 0, RaiseError => 0, %{ $attr || {} } } );
    die "connect failed: $DBI::errstr" unless $dbh;
    return $dbh;
}

# ---- Errors of delegated methods (B2) ---------------------------------------

subtest 'delegated database methods report errors through DBI' => sub {
    setup();
    my $dbh = connect_patroni( { RaiseError => 1 } );
    eval { $dbh->last_insert_id( undef, undef, 'no_seq', undef ) };
    like( $@, qr/DBD::Patroni::db last_insert_id failed: No suitable column/,
        'last_insert_id error raised' );
    is( $dbh->last_insert_id( undef, undef, 'with_seq', undef ),
        42, 'last_insert_id value' );
    is( $dbh->get_info(17), 'FakePg', 'get_info value' );

    my $sth = $dbh->table_info( undef, undef, 'acct' );
    ok( $sth, 'table_info returns a statement handle' );
    is( $sth->{RaiseError}, 1, 'with our RaiseError' );
    ok( !$sth->{PrintError}, 'and our PrintError' );

    $dbh->{RaiseError} = 0;
    ok( !defined $dbh->last_insert_id( undef, undef, 'no_seq', undef ),
        'RaiseError=0: undef' );
    like( $dbh->errstr, qr/No suitable column/, 'errstr set' );
    my $quiet = $dbh->table_info( undef, undef, 'acct' );
    ok( !$quiet->{RaiseError}, 'catalog sth follows RaiseError=0' );
};

subtest 'delegated statement methods report errors through DBI' => sub {
    setup();
    my $dbh = connect_patroni( { RaiseError => 1 } );
    my $sth = $dbh->prepare('SELECT 1');
    eval { $sth->fetchrow_arrayref };
    like( $@, qr/DBD::Patroni::st fetchrow_arrayref failed: no statement executing/,
        'fetch without execute raises' );
    eval { $sth->fetchrow_array };
    like( $@, qr/fetchrow_array failed: no statement executing/,
        'fetchrow_array without execute raises' );

    my $upd = $dbh->prepare('UPDATE acct SET bal = bal - 10 WHERE id = ?');
    eval { $upd->bind_param( 0, 1 ) };
    like( $@, qr/bind_param failed: Cannot bind unknown placeholder 0/,
        'bind_param error raised' );

    ok( $sth->execute, 'execute' );
    is_deeply( [ $sth->fetchrow_array ], [1], 'fetchrow_array' );
    is( $sth->fetchrow_arrayref, undef, 'end of data' );
    ok( !$sth->err, 'end of data is not an error' );
};

subtest 'DBI generic fetch methods work through fetch()' => sub {
    setup();
    my $dbh  = connect_patroni( { RaiseError => 1 } );
    my $rows = $dbh->selectall_arrayref('SELECT id, bal FROM acct ORDER BY id');
    is_deeply( $rows, [ [ 1, 100 ], [ 2, 0 ] ], 'selectall_arrayref' );
    my $sth = $dbh->prepare('SELECT id, bal FROM acct ORDER BY id');
    $sth->execute;
    is_deeply( $sth->fetchrow_hashref, { col1 => 1, col2 => 100 },
        'fetchrow_hashref' );
    $sth->execute;
    is_deeply( $sth->fetchall_arrayref, [ [ 1, 100 ], [ 2, 0 ] ],
        'fetchall_arrayref' );
    is_deeply( [ $dbh->selectrow_array( 'SELECT bal FROM acct WHERE id = ?',
                undef, 1 ) ], [100], 'selectrow_array with bind values' );
};

# ---- Callbacks (B3) ------------------------------------------------------------

subtest 'connected callback runs on every PostgreSQL connection' => sub {
    my ( $pg1, $pg2 ) = setup();
    my ( @connected, $do_calls );
    my $dbh = connect_patroni(
        {
            Callbacks => {
                connected => sub {
                    push @connected, $_[0];
                    $_[0]->do("SET application_name = 'cbset'");
                    return;
                },
                do => sub { $do_calls++; return },
            },
        },
        ''    # round_robin: leader + replica
    );
    is( scalar(@connected), 2, 'connected ran for the leader and the replica' );
    ok( !( grep { ref($_) =~ /Patroni/ || $_ == $dbh } @connected ),
        'not on the DBD::Patroni handle' );
    ok( !exists $dbh->{Callbacks}{connected},
        'connected callback not kept on our handle' );
    for my $attrs (@FakePg::connect_attrs) {
        is_deeply( [ sort keys %{ $attrs->{Callbacks} } ],
            ['connected'], 'only the connected callback is passed to DBD::Pg' );
        is( $attrs->{RaiseError}, 0, 'RaiseError off on DBD::Pg handles' );
    }
    is( $dbh->{patroni_leader_dbh}{settings}{application_name},
        'cbset', 'leader session configured' );
    is( $dbh->{patroni_replica_dbh}{settings}{application_name},
        'cbset', 'replica session configured' );

    $dbh->do($DEBIT);
    is( $do_calls, 1, 'method callback runs once, on our handle' );

    FakePg::kill_backends($pg1);
    ok( defined $dbh->do($DEBIT), 'reconnection' );
    is( scalar(@connected), 4, 'connected ran again for the new connections' );
    is( $dbh->{patroni_leader_dbh}{settings}{application_name},
        'cbset', 'new leader session configured' );
};

subtest 'connected callback on the fallback connection' => sub {
    setup();
    $FakePg::patroni_up = 0;
    my $n   = 0;
    my $dbh = connect_patroni( { Callbacks => { connected => sub { $n++; return } } },
        ';host=pg1' );
    ok( $dbh->{patroni_config}{degraded}, 'degraded' );
    is( $n, 1, 'connected ran once, for the fallback connection' );
};

# ---- Bindings survive re-preparation (H1) -------------------------------------

subtest 'bind_columns and bind_param after a reconnection' => sub {
    my ($pg1) = setup();
    my $dbh = connect_patroni( { RaiseError => 1 } );

    my $sth = $dbh->prepare('SELECT id, bal FROM acct ORDER BY id');
    $sth->execute;
    my ( $id, $bal );
    $sth->bind_columns( \$id, \$bal );
    my @seen;
    push @seen, "$id=$bal" while $sth->fetch;
    is_deeply( \@seen, [ '1=100', '2=0' ], 'bound columns before' );

    FakePg::kill_backends($pg1);
    ( $id, $bal ) = ( 'STALE', 'STALE' );
    $sth->execute;
    @seen = ();
    push @seen, "$id=$bal" while $sth->fetch;
    is_deeply( \@seen, [ '1=100', '2=0' ], 'bound columns after re-preparation' );

    my $one = $dbh->prepare('SELECT bal FROM acct WHERE id = ?');
    $one->bind_param( 1, 2 );
    $one->execute;
    is( ( $one->fetchrow_array )[0], 0, 'bind_param before' );
    FakePg::kill_backends($pg1);
    ok( eval { $one->execute }, 'execute after reconnection' ) or diag $@;
    is( ( $one->fetchrow_array )[0], 0, 'bound parameter replayed' );
    ok( $one->execute(1), 'explicit bind values still override' );
    is( ( $one->fetchrow_array )[0], 100, 'explicit value used' );
};

# ---- Active flag, row counts, fast paths (N1, N3) ----------------------------

subtest 'Active flag, fetchall_arrayref with a row count, MaxRows' => sub {
    for my $ac ( 1, 0 ) {
        setup();
        my $dbh = connect_patroni( { RaiseError => 1, AutoCommit => $ac } );
        my $q   = 'SELECT id, bal FROM acct ORDER BY id';
        FakePg::node('pg1')->{data}{$_} = $_ for 3 .. 5;

        my $all = $dbh->selectall_arrayref( $q, { MaxRows => 2 } );
        is( scalar(@$all), 2, "AutoCommit=$ac: selectall_arrayref MaxRows=2" );

        my $sth = $dbh->prepare($q);
        ok( !$sth->{Active}, 'not Active before execute' );
        $sth->execute;
        ok( $sth->{Active}, 'Active after execute' );
        my @batches;
        while ( my $batch = $sth->fetchall_arrayref( undef, 2 ) ) {
            last unless @$batch;
            push @batches, scalar @$batch;
        }
        is_deeply( \@batches, [ 2, 2, 1 ], "AutoCommit=$ac: batches of 2" );
        ok( !$sth->{Active}, 'not Active at end of data' );

        $sth->execute;
        my @rows;
        while ( my $row = $sth->fetch ) { push @rows, $row->[0] }
        is_deeply( \@rows, [ 1 .. 5 ], 'fetch loop' );
        ok( !$sth->{Active}, 'not Active after the fetch loop' );

        $sth->execute;
        $sth->fetch;
        ok( $sth->{Active}, 'Active while rows remain' );
        $sth->finish;
        ok( !$sth->{Active}, 'not Active after finish' );

        my $bad = $dbh->prepare('SELECT bogus');
        eval { $bad->execute };
        ok( !$bad->{Active}, 'not Active after a failed execute' );
        $dbh->commit unless $ac;
    }
};

subtest 'bulk fetches are delegated unless columns are bound' => sub {
    setup();
    my $dbh = connect_patroni( { RaiseError => 1 } );
    my $sth = $dbh->prepare('SELECT id, bal FROM acct ORDER BY id');
    $sth->execute;
    is_deeply( $sth->fetchall_arrayref, [ [ 1, 100 ], [ 2, 0 ] ],
        'fetchall_arrayref' );
    is( $sth->{patroni_real_sth}{fetchall_calls}, 1, 'delegated to DBD::Pg' );
    $sth->execute;
    is_deeply( $sth->fetchall_arrayref( [1] ), [ [100], [0] ], 'array slice' );
    is( $sth->{patroni_real_sth}{fetchall_calls}, 2, 'delegated' );
    $sth->execute;
    is_deeply( $sth->fetchall_arrayref( {} ),
        [ { col1 => 1, col2 => 100 }, { col1 => 2, col2 => 0 } ],
        'hash slice (DBI generic)' );
    is( $sth->{patroni_real_sth}{fetchall_calls}, 2, 'not delegated' );

    $sth->execute;
    my ( $id, $bal );
    $sth->bind_columns( \$id, \$bal );
    my $rows = $sth->fetchall_arrayref;
    is( scalar(@$rows), 2, 'bound columns: DBI generic fetchall_arrayref' );
    is( "$id=$bal", '2=0', 'bound columns updated' );
    is( $sth->{patroni_real_sth}{fetchall_calls}, 2, 'not delegated' );
};

subtest 'Kids and ActiveKids are those of our handle' => sub {
    setup();
    my $dbh = connect_patroni( { RaiseError => 1 }, '' );
    my $sth = $dbh->prepare('SELECT id, bal FROM acct ORDER BY id');
    $sth->execute;
    is( $sth->{patroni_real_sth}{Database}{node}{host}, 'pg2', 'on the replica' );
    is( $dbh->{ActiveKids}, 1, 'ActiveKids counts our active statement' );
    cmp_ok( $dbh->{Kids}, '>=', 1, 'Kids counts our statements' );
    $sth->finish;
    is( $dbh->{ActiveKids}, 0, 'ActiveKids after finish' );
};

subtest 'rows() does not pick up an unrelated error' => sub {
    setup();
    my $dbh = connect_patroni( { RaiseError => 1 } );
    my $upd = $dbh->prepare('UPDATE acct SET bal = bal - 10 WHERE id = 1');
    $upd->execute;
    eval { $dbh->do('BOGUS') };
    ok( $@, 'unrelated failure' );
    my $rows = eval { $upd->rows };
    is( $@, '', 'rows does not die' );
    ok( defined $rows, 'rows returns a value' );
};

subtest 'a replica fetch loop survives a leader connection loss' => sub {
    my ( $pg1, $pg2 ) = setup();
    $pg2->{data}{$_} = $pg1->{data}{$_} = 0 for 3 .. 5;
    my $dbh = connect_patroni( { RaiseError => 1, AutoCommit => 1 }, '' );
    my $sel = $dbh->prepare('SELECT id, bal FROM acct ORDER BY id');
    $sel->execute;
    is( $sel->{patroni_real_sth}{Database}{node}{host}, 'pg2', 'on the replica' );
    my ( @seen, $i );
    while ( my ($id) = $sel->fetchrow_array ) {
        push @seen, $id;
        FakePg::kill_backends($pg1) if ++$i == 2;
        $dbh->do("UPDATE acct SET bal = bal + 1 WHERE id = $id");
    }
    is_deeply( \@seen, [ 1 .. 5 ], 'all rows fetched after the reconnection' );
    is( $pg1->{data}{5}, 1, 'all updates applied' );
};

# ---- Lexer performance (N4) --------------------------------------------------

subtest 'SQL analysis is linear' => sub {
    require Time::HiRes;
    my $sql = 'BEGIN; INSERT INTO t VALUES ' . join( ',',
        map { "($_, 'n $_', CASE WHEN x THEN 1 END, \$\$a\$\$, \"q\", E'\\\\x') /* c */" }
          1 .. 40000 );
    cmp_ok( length $sql, '>', 2_000_000, 'statement larger than 2MB' );
    my $t    = Time::HiRes::time();
    my $info = DBD::Patroni::_sql_info($sql);
    my $d    = Time::HiRes::time() - $t;
    is( $info->{effect}, 1, 'analyzed' );
    cmp_ok( $d, '<', 3, sprintf( 'lexed in %.2fs (quadratic code took ~25s)', $d ) );

    my $bulk = 'INSERT INTO t VALUES '
      . join( ',', map { "($_, CASE WHEN x THEN 1 END)" } 1 .. 40000 );
    $t = Time::HiRes::time();
    is_deeply( DBD::Patroni::_sql_info($bulk), {}, 'bulk INSERT with CASE ... END' );
    cmp_ok( Time::HiRes::time() - $t, '<', 1, 'is not lexed (pre-filter)' );
};

# ---- SQLSTATEs (M2, M3) ----------------------------------------------------------

subtest 'specific SQLSTATE is trusted over the message' => sub {
    setup();
    my $dbh = connect_patroni();
    ok( !defined $dbh->do('RAISE P0001 server closed the connection'),
        'user exception fails' );
    is( $dbh->state, 'P0001', 'original SQLSTATE' );
    ok( !( grep { /rediscovering/ } @warnings ), 'no rediscovery' );
};

subtest 'final failure keeps a specific SQLSTATE' => sub {
    my ($pg1) = setup();
    my $dbh = connect_patroni();

    # Patroni wrongly reports pg1 (now a replica) as the leader
    $pg1->{role} = 'replica';
    ok( !defined $dbh->do($DEBIT), 'write fails after the retry' );
    is( $dbh->state, '25006', 'read-only SQLSTATE kept (not 08006)' );
    like( $dbh->errstr, qr/read-only transaction/, 'original message' );
};

done_testing();
