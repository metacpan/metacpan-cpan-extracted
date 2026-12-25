#!/usr/bin/env perl
#
# Connection management: stale shared cache at connect, degraded mode
# (fallback host), missing connections, parameter validation.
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
my $SELECT = 'SELECT bal FROM acct WHERE id = 1';

sub setup {
    FakePg::reset();
    @warnings = ();
    my $pg1 = FakePg::add_node( host => 'pg1', role => 'leader' );
    my $pg2 = FakePg::add_node( host => 'pg2', role => 'replica' );
    FakePg::topology_from_nodes();
    return ( $pg1, $pg2 );
}

sub connect_patroni {
    my ( $dsn_extra, $attr ) = @_;
    return DBI->connect(
        "dbi:Patroni:dbname=test;patroni_url=http://patroni/cluster$dsn_extra",
        'u', 'p', { PrintError => 0, RaiseError => 0, %{ $attr || {} } } );
}

sub host_of { my $h = shift; return $h ? $h->{node}{host} : undef }

# ---- Stale shared cache at connect ------------------------------------------

subtest 'shared cache: cached leader unreachable at connect' => sub {
    my ( $pg1, $pg2 ) = setup();
    my $dsn = ';patroni_shared_cache=1;patroni_lb=leader_only';

    my $dbh1 = connect_patroni($dsn);
    ok( $dbh1, 'first connection fills the cache' );
    is( $FakePg::discover_calls, 1, 'one discovery' );

    my $dbh2 = connect_patroni($dsn);
    is( $FakePg::discover_calls, 1, 'second connection served by the cache' );

    # Failover: pg1 is gone, pg2 is the new leader, the cache is stale
    FakePg::node_down($pg1);
    $pg2->{role} = 'leader';
    FakePg::set_topology( { host => 'pg2', port => 5432, role => 'leader' } );

    my $dbh3 = connect_patroni($dsn);
    ok( $dbh3, 'connect succeeds despite the stale cache' )
      or diag $DBI::errstr;
    is( $FakePg::discover_calls, 2, 'one fresh discovery' );
    is( host_of( $dbh3 && $dbh3->{patroni_leader_dbh} ),
        'pg2', 'connected to the new leader' );
    is( $DBD::Patroni::_cluster_cache{'http://patroni/cluster'}{leader}{host},
        'pg2', 'cache refreshed' );
};

subtest 'shared cache: fresh leader unreachable, no extra discovery' => sub {
    my ($pg1) = setup();
    FakePg::node_down($pg1);
    my $dbh = connect_patroni(';patroni_shared_cache=1');
    ok( !$dbh, 'connect fails' );
    is( $FakePg::discover_calls, 1,
        'the topology was not from the cache: no second discovery' );
    like( $DBI::errstr, qr/Cannot connect to leader pg1:5432/,
        'clear error in $DBI::errstr' );
    like( $DBD::Patroni::errstr, qr/Cannot connect to leader pg1:5432/,
        'and in $DBD::Patroni::errstr' );
    ok( !exists $DBD::Patroni::_cluster_cache{'http://patroni/cluster'},
        'unreachable leader not left in the cache' );
};

subtest 'no shared cache: single discovery' => sub {
    my ($pg1) = setup();
    FakePg::node_down($pg1);
    ok( !connect_patroni(''), 'connect fails' );
    is( $FakePg::discover_calls, 1, 'one discovery' );
};

# ---- Degraded mode -----------------------------------------------------------

subtest 'degraded mode: leaving it (rate limited)' => sub {
    my ( $pg1, $pg2 ) = setup();
    local $DBD::Patroni::DEGRADED_RETRY_INTERVAL = 30;
    $FakePg::patroni_up = 0;

    my $dbh = connect_patroni(';host=pg1');
    ok( $dbh, 'connected through the fallback host' );
    ok( $dbh->{patroni_config}{degraded}, 'degraded' );
    is( $dbh->{patroni_config}{degraded_role}, 'leader', 'fallback is the leader' );
    ok( ( grep { /degraded mode/ } @warnings ), 'degraded mode warned' );
    my $calls = $FakePg::discover_calls;

    ok( defined $dbh->do($DEBIT), 'write works in degraded mode' );
    is( $FakePg::discover_calls, $calls, 'no discovery before the interval' );

    # Interval elapsed, Patroni still down: stay degraded, without error
    $dbh->{patroni_config}{degraded_next_check} = time - 1;
    @warnings = ();
    ok( defined $dbh->do($DEBIT), 'statement still works' );
    is( $FakePg::discover_calls, $calls + 1, 'one discovery attempt' );
    ok( $dbh->{patroni_config}{degraded}, 'still degraded' );
    ok( !$dbh->err, 'no error' );
    is( scalar(@warnings), 0, 'no warning' );
    ok( defined $dbh->do($DEBIT), 'next statement' );
    is( $FakePg::discover_calls, $calls + 1, 'rate limited' );
    cmp_ok( $dbh->{patroni_config}{degraded_next_check}, '>', time + 20,
        'next attempt scheduled' );

    my $sth = $dbh->prepare($SELECT);
    ok( $sth->execute, 'prepared on the fallback connection' );
    my $fallback = $dbh->{patroni_leader_dbh};
    is( refaddr( $sth->{patroni_real_sth}{Database} ),
        refaddr($fallback), 'real statement belongs to the fallback' );

    # Patroni is back, but a statement is still being fetched on the
    # fallback connection: not now
    $FakePg::patroni_up = 1;
    $dbh->{patroni_config}{degraded_next_check} = time - 1;
    $calls = $FakePg::discover_calls;
    ok( defined $dbh->do($DEBIT), 'statement while a fetch is pending' );
    ok( $dbh->{patroni_config}{degraded}, 'still degraded (active statement)' );
    is( $FakePg::discover_calls, $calls, 'no attempt, the slot is not consumed' );
    is( ( $sth->fetchrow_array )[0], 70, 'pending fetch completes' );

    ok( $sth->execute, 'execute works' );
    ok( !$dbh->{patroni_config}{degraded}, 'normal mode restored' );
    is( scalar( grep { /leaving degraded mode/ } @warnings ),
        1, 'restoration warned once' );
    is( host_of( $dbh->{patroni_replica_dbh} ), 'pg2', 'reads go to the replica' );
    is( refaddr( $sth->{patroni_real_sth}{Database} ),
        refaddr( $dbh->{patroni_replica_dbh} ),
        'statement re-prepared on the replica' );
    ok( !$fallback->{Active}, 'fallback connection closed' );
    ok( defined $dbh->do($DEBIT), 'write works in normal mode' );
    is( scalar( grep { /leaving degraded mode/ } @warnings ), 1, 'warned once only' );
};

subtest 'degraded mode: never left inside a transaction' => sub {
    setup();
    local $DBD::Patroni::DEGRADED_RETRY_INTERVAL = 30;
    $FakePg::patroni_up = 0;
    my $dbh = connect_patroni( ';host=pg1', { AutoCommit => 0 } );
    ok( $dbh->{patroni_config}{degraded}, 'degraded' );

    ok( defined $dbh->do($DEBIT), 'statement in a transaction' );
    $FakePg::patroni_up = 1;
    $dbh->{patroni_config}{degraded_next_check} = time - 1;
    my $calls = $FakePg::discover_calls;
    ok( defined $dbh->do($DEBIT), 'second statement of the transaction' );
    is( $FakePg::discover_calls, $calls, 'no discovery inside the transaction' );
    ok( $dbh->{patroni_config}{degraded}, 'still degraded' );
    ok( $dbh->commit, 'commit' );
    is( FakePg::node('pg1')->{data}{1}, 80, 'transaction committed on fallback' );

    ok( defined $dbh->do($DEBIT), 'first statement of the next transaction' );
    ok( !$dbh->{patroni_config}{degraded}, 'normal mode restored between transactions' );
    ok( !$dbh->{patroni_leader_dbh}{AutoCommit}, 'AutoCommit off kept' );
    ok( $dbh->commit, 'commit' );
};

subtest 'degraded mode: begin_work, interval 0 and negative' => sub {
    setup();
    $FakePg::patroni_up = 0;
    my $dbh = connect_patroni(';host=pg1');
    {
        local $DBD::Patroni::DEGRADED_RETRY_INTERVAL = -1;
        $dbh->{patroni_config}{degraded_next_check} = 0;
        $FakePg::patroni_up = 1;
        my $calls = $FakePg::discover_calls;
        $dbh->do($DEBIT);
        is( $FakePg::discover_calls, $calls, 'negative interval: disabled' );
    }
    {
        local $DBD::Patroni::DEGRADED_RETRY_INTERVAL = 0;
        $FakePg::patroni_up = 0;
        my $calls = $FakePg::discover_calls;
        $dbh->do($DEBIT);
        $dbh->do($DEBIT);
        is( $FakePg::discover_calls, $calls + 2, 'interval 0: every statement' );
        $FakePg::patroni_up = 1;
        ok( $dbh->begin_work, 'begin_work' );
        ok( !$dbh->{patroni_config}{degraded}, 'begin_work left degraded mode' );
        ok( $dbh->commit, 'commit' );
    }
};

subtest 'degraded mode on a replica: writes fail without retry' => sub {
    setup();
    $FakePg::patroni_up = 0;
    my $dbh = connect_patroni(';host=pg2;port=5432');
    ok( $dbh, 'connected through the fallback host' );
    is( $dbh->{patroni_config}{degraded_role}, 'replica', 'fallback is a replica' );
    my $calls = $FakePg::discover_calls;
    @warnings = ();

    ok( !defined $dbh->do($DEBIT), 'write fails' );
    like( $dbh->errstr, qr/degraded mode, no leader available/, 'clear message' );
    like( $dbh->errstr, qr/read-only transaction/, 'original error kept' );
    is( $dbh->state, '25006', 'SQLSTATE 25006' );
    is( $FakePg::discover_calls, $calls, 'no rediscovery' );
    ok( !( grep { /rediscovering/ } @warnings ), 'no rediscovery warning' );

    my $sth = $dbh->prepare($SELECT);
    ok( $sth->execute, 'reads work' );
    is( ( $sth->fetchrow_array )[0], 100, 'read result' );

    $dbh->{RaiseError} = 1;
    eval { $dbh->do($DEBIT) };
    like( $@, qr/do failed: .*degraded mode/, 'RaiseError=1 raises' );
};

# ---- Missing connections -----------------------------------------------------

subtest 'no connection left after a failed rediscovery' => sub {
    my ($pg1) = setup();
    my $dbh = connect_patroni(';patroni_lb=leader_only');
    $FakePg::patroni_up = 0;
    FakePg::kill_backends($pg1);

    ok( !defined $dbh->do($DEBIT), 'statement fails' );
    like( $dbh->errstr, qr/rediscovery failed: Cannot discover cluster/,
        'rediscovery failure reported' );
    ok( !$dbh->{patroni_leader_dbh}, 'no leader connection' );

    ok( !defined eval { $dbh->do($DEBIT) }, 'do fails' );
    is( $@, '', 'without a Perl error' );
    is( $dbh->state, '08006', 'SQLSTATE 08006' );
    like( $dbh->errstr, qr/no connection to the server/, 'connection error' );

    ok( !defined eval { $dbh->prepare($SELECT) }, 'prepare fails' );
    is( $@, '', 'without a Perl error' );
    like( $dbh->errstr, qr/no connection to the server \(replica\)/,
        'prepare reports the missing connection' );
    ok( !defined $dbh->last_insert_id( undef, undef, 'acct', 'id' ),
        'delegated method fails cleanly' );
    is( $dbh->quote("it's"), q{'it''s'}, 'quote still works' );

    $FakePg::patroni_up = 1;
    my $sth = $dbh->prepare($SELECT);
    ok( $sth, 'prepare rediscovers the cluster' );
    ok( $sth->execute, 'execute works' );

    $FakePg::patroni_up = 0;
    FakePg::kill_backends($pg1);
    ok( !defined $sth->execute, 'execute fails while Patroni is down' );
    $FakePg::patroni_up = 1;
    ok( $sth->execute, 'execute rediscovers once Patroni is back' );
    ok( defined $dbh->do($DEBIT), 'do works' );
};

subtest 'execute re-prepares when the connection object changed' => sub {
    setup();
    my $dbh = connect_patroni(';patroni_lb=leader_only');
    my $sth = $dbh->prepare($SELECT);
    ok( $sth->execute, 'execute' );
    my $real = $sth->{patroni_real_sth};

    # Same node, new (still active) connection object
    my $new = DBD::Patroni::_pg_connect( 'dbname=test;host=pg1;port=5432',
        'u', 'p', {} );
    my $old = $dbh->{patroni_leader_dbh};
    $dbh->{patroni_leader_dbh}  = $new;
    $dbh->{patroni_replica_dbh} = $new;
    ok( $old->{Active}, 'old connection still active' );
    ok( $sth->execute, 'execute' );
    isnt( refaddr( $sth->{patroni_real_sth} ), refaddr($real),
        're-prepared' );
    is( refaddr( $sth->{patroni_real_sth}{Database} ), refaddr($new),
        'on the current connection' );
    my $again = $sth->{patroni_real_sth};
    ok( $sth->execute, 'execute again' );
    is( refaddr( $sth->{patroni_real_sth} ), refaddr($again),
        'not re-prepared when unchanged' );
};

# ---- Validation --------------------------------------------------------------

subtest 'patroni_cache_ttl validation' => sub {
    setup();
    for my $bad ( 'abc', '-1', '1.5', '', ' 10', "10\n" ) {
        ( my $shown = $bad ) =~ s/\n/\\n/;
        my $dbh = DBI->connect(
            'dbi:Patroni:dbname=test;patroni_url=http://patroni/cluster',
            'u', 'p',
            { PrintError => 0, patroni_cache_ttl => $bad } );
        ok( !$dbh, "patroni_cache_ttl='$shown' rejected" );
        like( $DBD::Patroni::errstr,
            qr/patroni_cache_ttl must be a non-negative integer/,
            "clear \$DBD::Patroni::errstr for '$shown'" );
    }
    is( $FakePg::discover_calls, 0, 'no discovery attempted' );

    ok( !connect_patroni(';patroni_cache_ttl=x'), 'rejected in the DSN too' );
    like( $DBI::errstr, qr/patroni_cache_ttl must be a non-negative integer \(got 'x'\)/,
        '$DBI::errstr set' );
    eval { connect_patroni( ';patroni_cache_ttl=x', { RaiseError => 1 } ) };
    like( $@, qr/connect\(.*\) failed: patroni_cache_ttl must be/,
        'RaiseError=1: connect dies with the message' );

    ok( connect_patroni(';patroni_cache_ttl=0'),  'patroni_cache_ttl=0 accepted' );
    ok( connect_patroni(';patroni_cache_ttl=10'), 'patroni_cache_ttl=10 accepted' );

    ok( !connect_patroni(';patroni_ssl_cert_file=/c.pem'),
        'cert without key rejected' );
    like( $DBD::Patroni::errstr, qr/must be provided together/, 'clear message' );

    ok( !DBI->connect( 'dbi:Patroni:dbname=test', 'u', 'p', { PrintError => 0 } ),
        'missing patroni_url rejected' );
    like( $DBI::errstr, qr/patroni_url is required/, '$DBI::errstr set' );
};

done_testing();
