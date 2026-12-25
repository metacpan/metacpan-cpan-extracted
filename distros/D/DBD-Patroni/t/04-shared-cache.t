#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;

use DBD::Patroni;

# ---- DSN parsing ------------------------------------------------------------

my ( $clean, $params );

( $clean, $params ) = DBD::Patroni::_parse_dsn(
    'dbname=test;patroni_url=http://a:8008/cluster;patroni_shared_cache=1');
is( $clean, 'dbname=test', 'shared_cache stripped from DSN' );
is( $params->{patroni_shared_cache},
    '1', 'patroni_shared_cache extracted' );

( $clean, $params ) = DBD::Patroni::_parse_dsn(
    'dbname=test;patroni_url=http://a:8008/cluster;patroni_shared_cache=1;patroni_cache_ttl=10'
);
is( $params->{patroni_shared_cache}, '1',  'shared_cache=1 extracted' );
is( $params->{patroni_cache_ttl},    '10', 'cache_ttl extracted' );

# ---- Cache key normalization ------------------------------------------------

is( DBD::Patroni::_cache_key('http://a,http://b'),
    DBD::Patroni::_cache_key('http://b,http://a'),
    '_cache_key is order-insensitive'
);
isnt(
    DBD::Patroni::_cache_key('http://a:8008/cluster'),
    DBD::Patroni::_cache_key('http://b:8008/cluster'),
    'different URL lists yield different cache keys'
);

# ---- Cache wrapper behavior -------------------------------------------------
#
# Mock _discover_cluster so we can count calls and observe caching, without
# needing a live Patroni endpoint.

my $call_count = 0;
my $next_topo  = [
    { host => 'leader1',  port => 5432, role => 'leader' },
    [ { host => 'replica1', port => 5432, role => 'replica' } ],
];
{
    no warnings 'redefine';
    *DBD::Patroni::_discover_cluster = sub {
        $call_count++;
        return ( $next_topo->[0], @{ $next_topo->[1] } );
    };
}

%DBD::Patroni::_cluster_cache = ();

# Cache disabled: every call hits _discover_cluster
$call_count = 0;
DBD::Patroni::_discover_cluster_cached( 'http://a', 3, {}, 0, 30 );
DBD::Patroni::_discover_cluster_cached( 'http://a', 3, {}, 0, 30 );
is( $call_count, 2, 'cache disabled: 2 calls trigger 2 discoveries' );

# Cache enabled: second call within TTL is served from cache
$call_count = 0;
%DBD::Patroni::_cluster_cache = ();
my ( $l1, @r1 ) =
  DBD::Patroni::_discover_cluster_cached( 'http://a', 3, {}, 1, 30 );
my ( $l2, @r2 ) =
  DBD::Patroni::_discover_cluster_cached( 'http://a', 3, {}, 1, 30 );
is( $call_count,    1,          'cache enabled: second call is a cache hit' );
is( $l1->{host},    'leader1',  'first call returns leader' );
is( $l2->{host},    'leader1',  'cached call returns same leader' );
is( $r1[0]{host},   'replica1', 'first call returns replica' );
is( $r2[0]{host},   'replica1', 'cached call returns same replica' );

# Different URL set: separate cache entry, so it must trigger a discovery
$call_count = 0;
DBD::Patroni::_discover_cluster_cached( 'http://a', 3, {}, 1, 30 );  # hit
DBD::Patroni::_discover_cluster_cached( 'http://b', 3, {}, 1, 30 );  # miss
is( $call_count, 1, 'different URLs use independent cache entries' );

# TTL expiration: rewriting expires_at in the past forces a refresh
$call_count = 0;
my $key = DBD::Patroni::_cache_key('http://a');
$DBD::Patroni::_cluster_cache{$key}{expires_at} = time - 1;
DBD::Patroni::_discover_cluster_cached( 'http://a', 3, {}, 1, 30 );
is( $call_count, 1, 'expired entry triggers a fresh discovery' );

# Topology change after invalidation: cache returns the new topology
$call_count = 0;
%DBD::Patroni::_cluster_cache = ();
DBD::Patroni::_discover_cluster_cached( 'http://a', 3, {}, 1, 30 );
$next_topo = [
    { host => 'leader2', port => 5432, role => 'leader' },
    [],
];
my ( $cached_leader ) =
  DBD::Patroni::_discover_cluster_cached( 'http://a', 3, {}, 1, 30 );
is( $cached_leader->{host}, 'leader1',
    'cached topology is returned even after the cluster changed' );

DBD::Patroni::_invalidate_cluster_cache('http://a');
my ( $fresh_leader ) =
  DBD::Patroni::_discover_cluster_cached( 'http://a', 3, {}, 1, 30 );
is( $fresh_leader->{host}, 'leader2',
    'invalidation forces rediscovery and picks up the new leader' );
is( $call_count, 2,
    'two discoveries: initial fill and post-invalidation refresh (the in-between read is a cache hit)'
);

# ---- Returned members are copies of the cached ones -------------------------

$call_count = 0;
%DBD::Patroni::_cluster_cache = ();
$next_topo = [
    { host => 'leader1', port => 5432, role => 'leader' },
    [ { host => 'replica1', port => 5432, role => 'replica' } ],
];
my ( $c1_leader, @c1_replicas ) =
  DBD::Patroni::_discover_cluster_cached( 'http://a', 3, {}, 1, 30 );
my ( $c2_leader, @c2_replicas ) =
  DBD::Patroni::_discover_cluster_cached( 'http://a', 3, {}, 1, 30 );
my ( $c3_leader, @c3_replicas ) =
  DBD::Patroni::_discover_cluster_cached( 'http://a', 3, {}, 1, 30 );
is( $call_count, 1, 'one discovery for three calls' );
isnt( $c2_leader, $c3_leader, 'each cache hit returns a distinct leader hash' );
isnt( $c2_replicas[0], $c3_replicas[0],
    'each cache hit returns distinct replica hashes' );
isnt( $c1_leader, $DBD::Patroni::_cluster_cache{'http://a'}{leader},
    'the discovery result is not the hash stored in the cache' );

$c1_leader->{host}      = 'mangled1';
$c2_leader->{host}      = 'mangled2';
$c2_replicas[0]{host}   = 'mangled3';
push @c2_replicas, { host => 'extra' };
my ( $c4_leader, @c4_replicas ) =
  DBD::Patroni::_discover_cluster_cached( 'http://a', 3, {}, 1, 30 );
is( $c4_leader->{host},      'leader1',  'cached leader not altered by callers' );
is( $c4_replicas[0]{host},   'replica1', 'cached replica not altered by callers' );
is( scalar(@c4_replicas),    1,          'cached replica list not altered' );

done_testing();
