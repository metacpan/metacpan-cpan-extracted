#!perl
use 5.006;
use strict;
use warnings;
use Test::More;
use File::Temp qw( tempdir );
use File::Path qw( make_path );

BEGIN {
	eval { require Ereshkigal::Client; };
	if ($@) {
		plan skip_all => 'Ereshkigal::Client not available';
	}
	eval { require Redis::Fast; };
	if ($@) {
		plan skip_all => 'Redis::Fast not installed';
	}
}

use JSON::MaybeXS ();
use App::Baphomet::Galla ();

# a fake stream handle, injected into a galla's redis backend so the fleet bus
# is exercised end to end with no server
{

	package FakeRedis;
	sub new { return bless { 'streams' => {}, 'seq' => {} }, shift; }
	sub ping { return 'PONG'; }

	sub xadd {
		my ( $s, $stream, @args ) = @_;
		if ( @args >= 3 && $args[0] eq 'MINID' ) { splice( @args, 0, 3 ); }
		shift(@args);
		$s->{seq}{$stream} = ( $s->{seq}{$stream} || 0 ) + 1;
		my $id = $s->{seq}{$stream} . '-0';
		push( @{ $s->{streams}{$stream} }, [ $id, [@args] ] );
		return $id;
	}

	sub xread {
		my ( $s, @args ) = @_;
		my ( $stream, $lastid );
		while (@args) {
			my $tok = shift(@args);
			if ( uc($tok) eq 'COUNT' ) { shift(@args); }
			elsif ( uc($tok) eq 'STREAMS' ) { $stream = shift(@args); $lastid = shift(@args); }
		}
		$lastid = 0 if !defined($lastid) || $lastid eq '';
		$lastid =~ s/-.*//;
		my @out;
		foreach my $entry ( @{ $s->{streams}{$stream} || [] } ) {
			my ($ms) = split( /-/, $entry->[0] );
			if ( $ms > $lastid ) { push( @out, [ $entry->[0], $entry->[1] ] ); }
		}
		return undef if !@out;
		return [ [ $stream, \@out ] ];
	}
}

my $dir = tempdir( CLEANUP => 1 );
make_path( $dir . '/rules/json', $dir . '/run', $dir . '/localA', $dir . '/localA2', $dir . '/localA3',
	$dir . '/localB', $dir . '/cache' );

# a rule that brands the offender IP under the mark 'seen', branding only
open( my $r, '>', $dir . '/rules/json/brand.yaml' ) || die($!);
print $r <<'EOR';
---
mark_only: true
rule_gates:
  - gate:
      - field: event
        values: [ brand ]
  - ban_var:
      - ip
  - mark:
      name: seen
      ttl: 600
EOR
close($r);

sub write_config {
	my ( $name, $host, $localdir ) = @_;
	open( my $c, '>', $dir . '/' . $name . '.toml' ) || die($!);
	print $c <<"EOC";
run_base_dir = "$dir/run"
tablet_base_dir = "$dir/cache"
rules_dir = "$dir/rules"
ereshkigal_socket = "$dir/nonexistent.sock"
ignore_ips = [ "127.0.0.0/8" ]

[ClayTablet]
backend = "redis"

[ClayTablet.options]
host = "$host"
scope = "shared"
reconnect = 3600

[ClayTablet.options.local]
base_dir = "$localdir"

[kur.shared]
max_score = 5

[kur.shared.w]
log = "$dir/log"
parser = "json"
rule = [ "json/brand" ]
EOC
	close($c);
	return $dir . '/' . $name . '.toml';
}

my $cfg_a = write_config( 'a', 'hostA', $dir . '/localA' );
my $cfg_b = write_config( 'b', 'hostB', $dir . '/localB' );

{
	no warnings 'redefine';
	*App::Baphomet::Galla::_send_ban = sub { return; };
}

my $json = JSON::MaybeXS->new( 'canonical' => 1 );

sub feed {
	my ( $galla, %fields ) = @_;
	$galla->_handle_line( 'w', $json->encode( \%fields ), $dir . '/log' );
	return;
}

# both gallas share one injected fake stream
my $bus = FakeRedis->new;

my $a = App::Baphomet::Galla->new( config => $cfg_a, name => 'shared' );
my $b = App::Baphomet::Galla->new( config => $cfg_b, name => 'shared' );

is( $a->{mark_sync}, 1, 'the redis backend gives the galla a mark bus' );
$a->{tablet}{backend}{redis} = $bus;
$b->{tablet}{backend}{redis} = $bus;

# a brand on A lands locally and is published to the bus
feed( $a, event => 'brand', ip => '1.2.3.4' );
ok( defined( $a->{marks}{seen}{'1.2.3.4'} ), 'A brands the offender locally' );

# B has not heard it yet
ok( !defined( $b->{marks}{seen} ), 'B has not seen the brand before a sweep' );

# B sweeps, drains the bus, and converges
$b->_sweep;
ok( defined( $b->{marks}{seen}{'1.2.3.4'} ), 'B ingests the fleet brand on its sweep' );
is( $b->{marks}{seen}{'1.2.3.4'}{expires}, $a->{marks}{seen}{'1.2.3.4'}{expires}, 'with the same expiry, so the fleet agrees' );

# A folds its own brand again in its place in the stream, which changes nothing
my $a_expires = $a->{marks}{seen}{'1.2.3.4'}{expires};
$a->_sweep;
is( $a->{marks}{seen}{'1.2.3.4'}{expires}, $a_expires, 'A folding its own delta on drain leaves it as it was' );

#
# the fold logic directly... extend-only expiry, unset, expired dropped
#

my $now = time;
$b->_ingest_mark_event( { op => 'set', name => 'x', key => 'k', expires => $now + 100 }, $now );
is( $b->{marks}{x}{k}{expires}, $now + 100, 'a set folds in' );
$b->_ingest_mark_event( { op => 'set', name => 'x', key => 'k', expires => $now + 50 }, $now );
is( $b->{marks}{x}{k}{expires}, $now + 100, 'a shorter re-brand does not shorten it (extend-only)' );
$b->_ingest_mark_event( { op => 'set', name => 'x', key => 'k', expires => $now + 500 }, $now );
is( $b->{marks}{x}{k}{expires}, $now + 500, 'a longer re-brand extends it' );
$b->_ingest_mark_event( { op => 'unset', name => 'x', key => 'k' }, $now );
ok( !defined( $b->{marks}{x} ), 'an unset lifts the brand and drops the emptied name' );
$b->_ingest_mark_event( { op => 'set', name => 'x', key => 'old', expires => $now - 1 }, $now );
ok( !defined( $b->{marks}{x} ), 'an already-expired set is dropped' );

# one held that had expired when the delta was made is not carried on from
$b->{marks}{x}{k} = { 'expires' => $now - 5, 'set' => $now - 9999, 'value' => 'old', 'hosts' => { 'hostZ' => 1 } };
$b->_ingest_mark_event( { op => 'set', name => 'x', key => 'k', expires => $now + 60, set => $now, origin => 'hostA' }, $now );
is_deeply( $b->{marks}{x}{k}, { 'expires' => $now + 60, 'set' => $now, 'hosts' => { 'hostA' => 1 } }, 'a lapsed brand set again starts over' );

# which goes by when the bus took it... this one was live then, so whoever drains
# it late comes to what whoever drained it at the time did
$b->{marks}{x}{k} = { 'expires' => $now - 5, 'set' => $now - 50, 'hosts' => { 'hostZ' => 1 } };
$b->_ingest_mark_event(
	{ op => 'set', name => 'x', key => 'k', expires => $now + 60, set => $now - 10, origin => 'hostA', at => $now - 10 }, $now );
is( $b->{marks}{x}{k}{set}, $now - 50, 'one that was live when it was set again is carried on from, however late that is heard' );
is_deeply( $b->{marks}{x}{k}{hosts}, { 'hostA' => 1, 'hostZ' => 1 }, 'by whom it was set as well' );
$b->_ingest_mark_event( { op => 'set', name => 'x', key => 'k', expires => $now + 60, value => 'a', at => $now }, $now );
$b->_ingest_mark_event( { op => 'set', name => 'x', key => 'k', expires => $now + 60, value => '0', at => $now }, $now );
is( $b->{marks}{x}{k}{value}, '0', 'of two as long as each other the later one has the value' );
delete( $b->{marks}{x} );

#
# two gallas acting ahead of hearing of each other come to the same thing
#

# what a galla has of a brand, less which of the hosts it is itself
sub brand_of {
	my ( $galla, $key ) = @_;

	my $mark = $galla->{marks}{m}{$key};
	if ( !defined($mark) ) {
		return undef;
	}
	my @hosts = sort( keys( %{ $mark->{hosts} // {} } ), ( $mark->{here} ? $galla->{tablet}{backend}->origin : () ) );
	return { ( map { $_ => $mark->{$_} } qw( expires value ) ), 'hosts' => \@hosts };
}

sub set_on {
	my ( $galla, $key, $value, $ttl ) = @_;

	Log::Gate::Marks::mark_set( $galla->{marks}, 'm', $key, $value, $ttl, time,
		sub { $galla->{tablet}->mark_publish( 'set', @_ ); return; } );
	return;
}

sub unset_on {
	my ( $galla, $key ) = @_;

	Log::Gate::Marks::mark_unset( $galla->{marks}, 'm', $key, sub { $galla->{tablet}->mark_publish( 'unset', @_ ); return; } );
	return;
}
$a->_sweep;
$b->_sweep;
foreach my $case (
	[ 'lifted by one, then set by the other', 1, sub { set_on( $a, $_[0], 'x', 600 ); $b->_sweep; unset_on( $b, $_[0] ); set_on( $a, $_[0], 'y', 600 ); } ],
	[ 'set by one, then lifted by the other', 0, sub { set_on( $a, $_[0], 'x', 600 ); $b->_sweep; set_on( $a, $_[0], 'y', 600 ); unset_on( $b, $_[0] ); } ],
	[ 'set for longer by one, then for less by the other', 1, sub { set_on( $a, $_[0], 'x', 900 ); set_on( $b, $_[0], 'y', 60 ); } ],
	[ 'set for longer, heard of, and set for less', 1, sub { set_on( $a, $_[0], 'x', 900 ); $b->_sweep; set_on( $b, $_[0], 'y', 60 ); } ],
	[ 'set by both at once to two values', 1, sub { set_on( $a, $_[0], 'z', 600 ); set_on( $b, $_[0], 'a', 600 ); } ],
	)
{
	my ( $desc, $stands, $act ) = @{$case};
	my $key = $desc =~ s/\W+/_/gr;
	$act->($key);
	$_->_sweep foreach ( $a, $b, $a, $b );
	is_deeply( brand_of( $a, $key ), brand_of( $b, $key ), 'a brand ' . $desc . ' is the same on both' );
	is( defined( brand_of( $a, $key ) ) ? 1 : 0, $stands, 'and is ' . ( $stands ? 'there' : 'gone' ) );
}

# a ban is as long as the last one made, on the rest of the fleet too
$a->_brand_banished( '192.0.2.50', 0 );
$b->_sweep;
$a->_brand_banished( '192.0.2.50', 600 );
$_->_sweep foreach ( $b, $a );
foreach my $galla ( $a, $b ) {
	my $left = $galla->{marks}{banished}{'192.0.2.50'}{expires} - time;
	ok( $left > 500 && $left <= 600, 'a shorter ban after a endless one is branded for that long' );
}

#
# two gallas of the one host in the one scope, and one starting with nothing
#

my $beside = App::Baphomet::Galla->new( config => write_config( 'a2', 'hostA', $dir . '/localA2' ), name => 'shared' );
$beside->{tablet}{backend}{redis} = $bus;
$beside->_sweep;
set_on( $a, 'by-one', 'x', 600 );
$beside->_sweep;
is( $beside->{marks}{m}{'by-one'}{value}, 'x', 'a galla hears one beside it on the one host' );
set_on( $beside, 'by-the-other', 'y', 600 );
$a->_sweep;
is( $a->{marks}{m}{'by-the-other'}{value}, 'y', 'and is heard by it' );
is( Log::Gate::Marks::mark_hosts( $beside->{marks}{m}{'by-one'} ), 1, 'the two being the one host to a gate that counts them' );
$b->_sweep;
is( Log::Gate::Marks::mark_hosts( $b->{marks}{m}{'by-one'} ), 1, 'on every host' );

my $cold = App::Baphomet::Galla->new( config => write_config( 'a3', 'hostA', $dir . '/localA3' ), name => 'shared' );
$cold->{tablet}{backend}{redis} = $bus;
$cold->_sweep;
foreach my $key ( 'by-one', 'by-the-other' ) {
	is_deeply( $cold->{marks}{m}{$key}, $a->{marks}{m}{$key}, 'a host that lost its disk has "' . $key . '", which it set itself, back from the bus' );
}
is_deeply( $cold->{marks}{banishments}{'192.0.2.50'}, $a->{marks}{banishments}{'192.0.2.50'}, 'and when it banished' );

# which is kept for as long as it is of any use
ok( $a->{tablet}{backend}{mark_max_ttl} > 7776000, 'the stream is kept for longer than when a address was banished is' );

#
# restart while the bus is down resumes state from the local file
#

my $c = App::Baphomet::Galla->new( config => $cfg_a, name => 'shared' );    # redis stays down, no inject
ok( !$c->{tablet}{backend}{redis}, 'C could not reach the bus' );
$c->{marks} = {};
feed( $c, event => 'brand', ip => '9.9.9.9' );
ok( defined( $c->{marks}{seen}{'9.9.9.9'} ), 'C brands locally even with the bus down' );
is( scalar( @{ $c->{tablet}{backend}{outbox} } ), 1, 'the brand buffers in the outbox for the fleet' );
$c->checkpoint;    # persist to the local file backend

# a fresh galla on the same local dir, bus still down, resumes the brand
my $c2 = App::Baphomet::Galla->new( config => $cfg_a, name => 'shared' );
ok( defined( $c2->{marks}{seen}{'9.9.9.9'} ), 'a restart resumes the mark from local disk with the bus still down' );

#
# the whole thing end to end against a real redis, if one can be had... two
# gallas, a real stream, a brand on one converging into the other on its sweep
#

SKIP: {
	my ( $server, $redis );
	if ( defined( $ENV{BAPHOMET_TEST_REDIS} ) ) {
		$server = $ENV{BAPHOMET_TEST_REDIS};
	} else {
		$redis = eval {
			require Test::RedisServer;
			require Net::EmptyPort;
			Test::RedisServer->new( 'conf' => { 'bind' => '127.0.0.1', 'port' => Net::EmptyPort::empty_port() } );
		};
		skip( 'no Test::RedisServer and redis-server to spin up, and no BAPHOMET_TEST_REDIS', 3 ) if !defined($redis);
		my %connect_info = $redis->connect_info;
		$server = $connect_info{server};
	}

	make_path( $dir . '/liveA', $dir . '/liveB' );
	my $prefix = 'baphomet-marks-sync-' . $$;

	my $write_live = sub {
		my ( $name, $host, $localdir ) = @_;
		open( my $c, '>', $dir . '/' . $name . '.toml' ) || die($!);
		print $c <<"EOC";
run_base_dir = "$dir/run"
tablet_base_dir = "$dir/cache"
rules_dir = "$dir/rules"
ereshkigal_socket = "$dir/nonexistent.sock"
ignore_ips = [ "127.0.0.0/8" ]

[ClayTablet]
backend = "redis"

[ClayTablet.options]
server = "$server"
prefix = "$prefix"
host   = "$host"
scope  = "shared"

[ClayTablet.options.local]
base_dir = "$localdir"

[kur.shared]
max_score = 5

[kur.shared.w]
log = "$dir/log"
parser = "json"
rule = [ "json/brand" ]
EOC
		close($c);
		return $dir . '/' . $name . '.toml';
	};

	my $la = App::Baphomet::Galla->new( config => $write_live->( 'la', 'liveA', $dir . '/liveA' ), name => 'shared' );
	my $lb = App::Baphomet::Galla->new( config => $write_live->( 'lb', 'liveB', $dir . '/liveB' ), name => 'shared' );

	feed( $la, event => 'brand', ip => '4.4.4.4' );
	ok( defined( $la->{marks}{seen}{'4.4.4.4'} ), 'live: A brands locally' );
	$lb->_sweep;
	ok( defined( $lb->{marks}{seen}{'4.4.4.4'} ), 'live: B ingests the brand from the real stream on its sweep' );
	is( $lb->{marks}{seen}{'4.4.4.4'}{expires}, $la->{marks}{seen}{'4.4.4.4'}{expires}, 'live: with the same expiry' );

	# clean up the keys
	eval {
		require Redis::Fast;
		my $r    = Redis::Fast->new( 'server' => $server, 'reconnect' => 0, 'cnx_timeout' => 1 );
		my @keys = $r->keys( $prefix . ':*' );
		$r->del(@keys) if @keys;
	};

	# tear the throwaway server down now
	$redis->stop if defined($redis);
}

done_testing;
