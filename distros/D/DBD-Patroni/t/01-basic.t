#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use utf8;

# Test module loading
use_ok('DBD::Patroni');

# Test _parse_dsn function
my ( $clean_dsn, $params );

( $clean_dsn, $params ) =
  DBD::Patroni::_parse_dsn('dbname=test;patroni_url=http://host:8008/cluster');
is( $clean_dsn,                'dbname=test', 'DSN without patroni params' );
is( $params->{patroni_url},    'http://host:8008/cluster', 'patroni_url extracted' );

( $clean_dsn, $params ) = DBD::Patroni::_parse_dsn(
    'dbname=test;patroni_url=http://host:8008/cluster;patroni_lb=random');
is( $clean_dsn,             'dbname=test',              'DSN with multiple patroni params' );
is( $params->{patroni_url}, 'http://host:8008/cluster', 'patroni_url extracted (multi)' );
is( $params->{patroni_lb},  'random',                   'patroni_lb extracted' );

( $clean_dsn, $params ) = DBD::Patroni::_parse_dsn(
    'dbname=test;host=localhost;patroni_timeout=5;port=5432');
is( $clean_dsn, 'dbname=test;host=localhost;port=5432', 'DSN preserves non-patroni params' );
is( $params->{patroni_timeout}, '5', 'patroni_timeout extracted from middle' );

( $clean_dsn, $params ) = DBD::Patroni::_parse_dsn('dbname=test;host=localhost');
is( $clean_dsn,              'dbname=test;host=localhost', 'DSN unchanged without patroni params' );
is( scalar keys %$params,    0,                            'No patroni params extracted' );

( $clean_dsn, $params ) = DBD::Patroni::_parse_dsn(
    'patroni_url=http://a:8008/cluster,http://b:8008/cluster;dbname=test');
is( $clean_dsn,             'dbname=test',                             'DSN with comma-separated URLs' );
is( $params->{patroni_url}, 'http://a:8008/cluster,http://b:8008/cluster', 'comma-separated URLs preserved' );

# Test SSL options parsing
( $clean_dsn, $params ) = DBD::Patroni::_parse_dsn(
    'dbname=test;patroni_url=https://host:8008/cluster;patroni_ssl_verify=0');
is( $clean_dsn,                   'dbname=test',                 'DSN with SSL verify option' );
is( $params->{patroni_url},       'https://host:8008/cluster',   'patroni_url extracted with SSL' );
is( $params->{patroni_ssl_verify}, '0',                          'patroni_ssl_verify extracted' );

( $clean_dsn, $params ) = DBD::Patroni::_parse_dsn(
    'dbname=test;patroni_ssl_verify=1;patroni_ssl_ca_file=/path/to/ca.pem');
is( $clean_dsn,                    'dbname=test', 'DSN with multiple SSL options' );
is( $params->{patroni_ssl_verify}, '1',           'patroni_ssl_verify=1 extracted' );
is( $params->{patroni_ssl_ca_file}, '/path/to/ca.pem', 'patroni_ssl_ca_file extracted' );

( $clean_dsn, $params ) = DBD::Patroni::_parse_dsn(
    'dbname=test;patroni_ssl_cert_file=/path/to/cert.pem;patroni_ssl_key_file=/path/to/key.pem');
is( $clean_dsn,                      'dbname=test',           'DSN with client cert options' );
is( $params->{patroni_ssl_cert_file}, '/path/to/cert.pem',    'patroni_ssl_cert_file extracted' );
is( $params->{patroni_ssl_key_file},  '/path/to/key.pem',     'patroni_ssl_key_file extracted' );

# Test all SSL options together (don't conflict with DBD::Pg sslmode)
( $clean_dsn, $params ) = DBD::Patroni::_parse_dsn(
    'dbname=test;sslmode=require;patroni_url=https://host:8008/cluster;patroni_ssl_verify=0;patroni_ssl_ca_file=/ca.pem');
is( $clean_dsn, 'dbname=test;sslmode=require', 'DBD::Pg sslmode preserved, patroni SSL options extracted' );
is( $params->{patroni_ssl_verify},  '0',       'patroni_ssl_verify extracted alongside sslmode' );
is( $params->{patroni_ssl_ca_file}, '/ca.pem', 'patroni_ssl_ca_file extracted alongside sslmode' );
ok( !exists $params->{sslmode},                'sslmode not captured as patroni param' );

# Test _build_dsn function
my $dsn;
$dsn = DBD::Patroni::_build_dsn( 'dbname=test', 'newhost', 5433 );
is( $dsn, 'dbname=test;host=newhost;port=5433', '_build_dsn adds host and port' );

$dsn = DBD::Patroni::_build_dsn( 'dbname=test;host=oldhost;port=5432', 'newhost', 5433 );
is( $dsn, 'dbname=test;host=newhost;port=5433', '_build_dsn replaces existing host/port' );

$dsn = DBD::Patroni::_build_dsn( 'host=oldhost;dbname=test;port=5432', 'newhost', 5433 );
is( $dsn, 'dbname=test;host=newhost;port=5433', '_build_dsn handles host/port at start' );

$dsn = DBD::Patroni::_build_dsn( 'dbname=test;;', 'newhost', 5433 );
is( $dsn, 'dbname=test;host=newhost;port=5433', '_build_dsn cleans up multiple semicolons' );

$dsn = DBD::Patroni::_build_dsn( ';dbname=test;', 'newhost', 5433 );
is( $dsn, 'dbname=test;host=newhost;port=5433', '_build_dsn cleans leading/trailing semicolons' );

$dsn = DBD::Patroni::_build_dsn( 'dbname=test;hostaddr=10.0.0.1;port=5432', 'newhost', 5433 );
is( $dsn, 'dbname=test;host=newhost;port=5433', '_build_dsn removes hostaddr (libpq gives it precedence over host)' );

$dsn = DBD::Patroni::_build_dsn( 'hostaddr=10.0.0.1;host=old;dbname=test', 'newhost', 5433 );
is( $dsn, 'dbname=test;host=newhost;port=5433', '_build_dsn removes hostaddr and host at start' );

$dsn = DBD::Patroni::_build_dsn( 'dbname=test;application_name=myhost=1;options=-c x.port=2', 'newhost', 5433 );
is( $dsn, 'dbname=test;application_name=myhost=1;options=-c x.port=2;host=newhost;port=5433',
    '_build_dsn only removes whole host/port keys, not values containing them' );

$dsn = DBD::Patroni::_build_dsn( 'dbname=test;sslhost=x;myport=1', 'newhost', 5433 );
is( $dsn, 'dbname=test;sslhost=x;myport=1;host=newhost;port=5433',
    '_build_dsn keeps keys ending with host/port' );

$dsn = DBD::Patroni::_build_dsn( 'dbname=test; HOST = old ;Port=1', 'newhost', 5433 );
is( $dsn, 'dbname=test;host=newhost;port=5433', '_build_dsn handles case and spaces' );

$dsn = DBD::Patroni::_build_dsn( 'host=old', 'newhost', 5433 );
is( $dsn, 'host=newhost;port=5433', '_build_dsn with nothing else left' );

# Test _is_readonly function
is( DBD::Patroni::_is_readonly('SELECT * FROM users'), 1,
    'SELECT is readonly' );
is( DBD::Patroni::_is_readonly('select id from users'),
    1, 'select (lowercase) is readonly' );
is( DBD::Patroni::_is_readonly('  SELECT * FROM users'),
    1, 'SELECT with leading space is readonly' );
is( DBD::Patroni::_is_readonly('WITH cte AS (SELECT 1) SELECT * FROM cte'),
    1, 'WITH...SELECT is readonly' );
is( DBD::Patroni::_is_readonly('INSERT INTO users (name) VALUES (?)'),
    0, 'INSERT is not readonly' );
is( DBD::Patroni::_is_readonly('UPDATE users SET name = ?'),
    0, 'UPDATE is not readonly' );
is( DBD::Patroni::_is_readonly('DELETE FROM users'),
    0, 'DELETE is not readonly' );
is( DBD::Patroni::_is_readonly('CREATE TABLE foo (id int)'),
    0, 'CREATE is not readonly' );
is( DBD::Patroni::_is_readonly('DROP TABLE foo'), 0, 'DROP is not readonly' );
is( DBD::Patroni::_is_readonly(undef),            0, 'undef is not readonly' );
for my $sql (
    'SELECT * FROM t FOR UPDATE',
    'SELECT * FROM t FOR NO KEY UPDATE',
    'SELECT * FROM t FOR SHARE',
    'SELECT * FROM t FOR KEY SHARE OF t NOWAIT',
    "SELECT nextval('seq')",
    "SELECT setval('seq', 1)",
    "SELECT currval('seq')",
    'SELECT lastval()',
    'SELECT pg_advisory_lock(1)',
    'SELECT pg_try_advisory_xact_lock(1)',
    'SELECT txid_current()',
    'SELECT * INTO newtable FROM t',
    'WITH x AS (DELETE FROM t RETURNING *) SELECT * FROM x',
    'SELECT 1; BEGIN',
  )
{
    is( DBD::Patroni::_is_readonly($sql), 0, "not readonly: $sql" );
}
is( DBD::Patroni::_is_readonly('SELECT * FROM t WHERE a = 1 ORDER BY b'),
    1, 'plain SELECT still readonly' );
is( DBD::Patroni::_is_readonly('SELECT CASE WHEN a THEN 1 END FROM t'),
    1, 'SELECT with CASE ... END still readonly' );

# Test _select_replica function
my @replicas = (
    { host => 'replica1', port => 5432 },
    { host => 'replica2', port => 5432 },
    { host => 'replica3', port => 5432 },
);

# leader_only mode
is( DBD::Patroni::_select_replica( \@replicas, 'leader_only' ),
    undef, 'leader_only returns undef' );

# random mode (just check it returns something valid)
my $random = DBD::Patroni::_select_replica( \@replicas, 'random' );
ok( $random,                          'random mode returns a replica' );
ok( grep { $_ eq $random } @replicas, 'random returns one of the replicas' );

# empty replicas
is( DBD::Patroni::_select_replica( [], 'round_robin' ),
    undef, 'empty replicas returns undef' );
is( DBD::Patroni::_select_replica( undef, 'round_robin' ),
    undef, 'undef replicas returns undef' );

# round_robin mode
# Reset round-robin index for predictable testing
{ no warnings 'once'; $DBD::Patroni::rr_idx = 0; }
my $rr1 = DBD::Patroni::_select_replica( \@replicas, 'round_robin' );
my $rr2 = DBD::Patroni::_select_replica( \@replicas, 'round_robin' );
my $rr3 = DBD::Patroni::_select_replica( \@replicas, 'round_robin' );
my $rr4 = DBD::Patroni::_select_replica( \@replicas, 'round_robin' );

is( $rr1->{host}, 'replica1', 'round_robin first call returns replica1' );
is( $rr2->{host}, 'replica2', 'round_robin second call returns replica2' );
is( $rr3->{host}, 'replica3', 'round_robin third call returns replica3' );
is( $rr4->{host}, 'replica1', 'round_robin fourth call wraps to replica1' );

# Test _is_connection_error function
# Connection errors that should trigger rediscovery
is( DBD::Patroni::_is_connection_error('connection refused'),
    1, 'connection refused is connection error' );
is( DBD::Patroni::_is_connection_error('connection reset by peer'),
    1, 'connection reset is connection error' );
is( DBD::Patroni::_is_connection_error('could not connect to server'),
    1, 'could not connect is connection error' );
is(
    DBD::Patroni::_is_connection_error(
        'server closed the connection unexpectedly'),
    1,
    'server closed is connection error'
);
is( DBD::Patroni::_is_connection_error('no connection to the server'),
    1, 'no connection is connection error' );
is(
    DBD::Patroni::_is_connection_error(
        'terminating connection due to administrator command'),
    1,
    'terminating connection is connection error'
);
is( DBD::Patroni::_is_connection_error('connection timed out'),
    1, 'connection timed out is connection error' );
is( DBD::Patroni::_is_connection_error('lost connection to server'),
    1, 'lost connection is connection error' );

# Read-only errors (leader became replica after failover)
is(
    DBD::Patroni::_is_connection_error(
        'cannot execute INSERT in a read-only transaction'),
    1,
    'read-only INSERT is connection error'
);
is(
    DBD::Patroni::_is_connection_error(
        'cannot execute UPDATE in a read-only transaction'),
    1,
    'read-only UPDATE is connection error'
);
is(
    DBD::Patroni::_is_connection_error(
        'cannot execute DELETE in a read-only transaction'),
    1,
    'read-only DELETE is connection error'
);
is(
    DBD::Patroni::_is_connection_error(
        'ERROR: cannot execute TRUNCATE in a read-only transaction'),
    1,
    'read-only TRUNCATE is connection error'
);

# PostgreSQL recovery/startup errors (node not ready after failover)
is(
    DBD::Patroni::_is_connection_error(
        'FATAL: the database system is starting up'),
    1,
    'database starting up is connection error'
);
is(
    DBD::Patroni::_is_connection_error(
        'FATAL: the database system is in recovery mode'),
    1,
    'database in recovery mode is connection error'
);
is(
    DBD::Patroni::_is_connection_error(
        'FATAL: the database system is shutting down'),
    1,
    'database shutting down is connection error'
);
is( DBD::Patroni::_is_connection_error('recovery is in progress'),
    1, 'recovery in progress is connection error' );
is(
    DBD::Patroni::_is_connection_error(
        'FATAL: the database system is not accepting connections'),
    1,
    'not accepting connections is connection error'
);
is(
    DBD::Patroni::_is_connection_error(
        'FATAL: hot standby mode is disabled'),
    1,
    'hot standby disabled is connection error'
);

# SQL errors that should NOT trigger rediscovery
is( DBD::Patroni::_is_connection_error('syntax error at or near "SELEC"'),
    0, 'syntax error is not connection error' );
is(
    DBD::Patroni::_is_connection_error(
        'relation "nonexistent" does not exist'),
    0,
    'missing relation is not connection error'
);
is(
    DBD::Patroni::_is_connection_error('permission denied for table users'),
    0, 'permission denied is not connection error'
);
is(
    DBD::Patroni::_is_connection_error(
        'duplicate key value violates unique constraint'),
    0,
    'unique violation is not connection error'
);
# SQLSTATE-based detection (locale independent: messages may be translated)
is( DBD::Patroni::_is_connection_error( 'la connexion au serveur a été coupée', '08000' ),
    1, 'SQLSTATE 08000 is connection error whatever the message' );
is( DBD::Patroni::_is_connection_error( 'x', '08006' ), 1, 'SQLSTATE 08006' );
is( DBD::Patroni::_is_connection_error( 'x', '57P01' ), 1, 'SQLSTATE 57P01 (admin shutdown)' );
is( DBD::Patroni::_is_connection_error( 'x', '57P03' ), 1, 'SQLSTATE 57P03 (cannot connect now)' );
is( DBD::Patroni::_is_connection_error( 'x', '25006' ), 1, 'SQLSTATE 25006 (read-only transaction)' );
is( DBD::Patroni::_is_connection_error( 'erreur de syntaxe', '42601' ),
    0, 'SQLSTATE 42601 is not connection error' );
is( DBD::Patroni::_is_connection_error( 'x', '57014' ), 0, 'SQLSTATE 57014 (query canceled) is not' );
is( DBD::Patroni::_is_connection_error( 'server closed the connection unexpectedly', 'S1000' ),
    1, 'message still matched with a generic SQLSTATE' );

# A specific non-connection SQLSTATE wins over the message
is( DBD::Patroni::_is_connection_error( 'ERROR:  server closed the connection', 'P0001' ),
    0, 'user RAISE EXCEPTION with a connection-like message (P0001) is not' );
is( DBD::Patroni::_is_connection_error( 'ERROR:  recovery is in progress', '55000' ),
    1, '"recovery is in progress" (55000) is a connection error' );
is( DBD::Patroni::_is_connection_error( 'ERROR:  object in use', '55000' ),
    0, 'other 55000 errors are not' );
is( DBD::Patroni::_is_connection_error( 'server closed the connection unexpectedly', '' ),
    1, 'message matched without SQLSTATE' );

# SQLSTATE of final failures
is( DBD::Patroni::_failure_state('25006'), '25006', 'specific SQLSTATE kept' );
is( DBD::Patroni::_failure_state('57P01'), '57P01', '57P01 kept' );
is( DBD::Patroni::_failure_state('08000'), '08006', 'generic connection exception -> 08006' );
is( DBD::Patroni::_failure_state(undef),   '08006', 'no SQLSTATE -> 08006' );
is( DBD::Patroni::_failure_state('S1000'), '08006', 'DBI generic SQLSTATE -> 08006' );

# Transaction control sent as SQL
my %effect = (
    'BEGIN'                                  => 1,
    'begin work;'                            => 1,
    '/* app */ BEGIN'                        => 1,
    "-- app\n  START TRANSACTION READ ONLY"  => 1,
    '/* a /* nested */ comment */ BEGIN'     => 1,
    'SELECT 1; BEGIN'                        => 1,
    'COMMIT; BEGIN'                          => 1,
    'COMMIT AND CHAIN'                       => 1,
    'end transaction and chain'              => 1,
    'ROLLBACK AND CHAIN'                     => 1,
    'COMMIT'                                 => 0,
    'ROLLBACK AND NO CHAIN'                  => 0,
    'BEGIN; UPDATE t SET x = 1; COMMIT'      => 0,
    'ABORT'                                  => 0,
    "PREPARE TRANSACTION 'x'"                => 0,
    'ROLLBACK TO SAVEPOINT s'                => undef,
    'ROLLBACK WORK TO s'                     => undef,
    "COMMIT PREPARED 'x'"                    => undef,
    'UPDATE t SET x = 1'                     => undef,
    "SELECT 'BEGIN'"                         => undef,
    'SELECT "commit" FROM t'                 => undef,
    'SELECT CASE WHEN a THEN 1 END FROM t'   => undef,
    q{DO $$ BEGIN PERFORM 1; END $$}         => undef,
    q{DO $f$ BEGIN PERFORM 1; END $f$}       => undef,
    q{SELECT E'it\'s; COMMIT'}              => undef,
    'CREATE FUNCTION f() RETURNS int LANGUAGE sql BEGIN ATOMIC SELECT 1; END' => undef,
    "SELECT 'unterminated; BEGIN"            => 1,
    '/* unterminated BEGIN'                  => 1,
);
for my $sql ( sort keys %effect ) {
    ( my $name = $sql ) =~ s/\n/\\n/g;
    is( DBD::Patroni::_sql_txn_effect($sql), $effect{$sql}, "txn effect of: $name" );
}
is( DBD::Patroni::_sql_txn_end('ROLLBACK'),               'rollback',       '_sql_txn_end ROLLBACK' );
is( DBD::Patroni::_sql_txn_end('/* x */ abort work;'),    'rollback',       '_sql_txn_end ABORT WORK' );
is( DBD::Patroni::_sql_txn_end('COMMIT AND CHAIN'),       'commit_chain',   '_sql_txn_end COMMIT AND CHAIN' );
is( DBD::Patroni::_sql_txn_end('ROLLBACK AND CHAIN'),     'rollback_chain', '_sql_txn_end ROLLBACK AND CHAIN' );
is( DBD::Patroni::_sql_txn_end('END'),                    'commit',         '_sql_txn_end END' );
is( DBD::Patroni::_sql_txn_end('ROLLBACK TO SAVEPOINT s'), undef,           '_sql_txn_end savepoint' );
is( DBD::Patroni::_sql_txn_end('ROLLBACK; BEGIN'),        undef,            '_sql_txn_end multi-statement' );

# Read-only (replica) errors
is( DBD::Patroni::_is_readonly_error('ERROR:  cannot execute UPDATE in a read-only transaction'),
    1, 'read-only transaction message' );
is( DBD::Patroni::_is_readonly_error( 'traduit', '25006' ), 1, 'read-only SQLSTATE' );
is( DBD::Patroni::_is_readonly_error('server closed the connection unexpectedly'),
    0, 'connection loss is not a read-only error' );
is( DBD::Patroni::_is_readonly_error(undef), 0, 'undef is not a read-only error' );

is( DBD::Patroni::_is_connection_error(undef),
    0, 'undef is not connection error' );
is( DBD::Patroni::_is_connection_error(''),
    0, 'empty string is not connection error' );

done_testing();
