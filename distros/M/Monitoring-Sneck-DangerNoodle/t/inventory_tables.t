#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use Test::More;
use Monitoring::Sneck::DangerNoodle::InventoryTables;

my $T = 'Monitoring::Sneck::DangerNoodle::InventoryTables';

# index names past PostgreSQL's 63 characters are cut with a hash
is( $T->can('index_name')->('inventory_cpus_history_time'), 'inventory_cpus_history_time', 'a short name is kept' );
my $long = 'inventory_network_neighbors_history_inventory_network_neighbor_id';
my $cut  = $T->can('index_name')->($long);
is( length($cut), 63, 'a long name is cut to 63' );
like( $cut, qr/\Ainventory_network_neighbors_history_inventory_network__[0-9a-f]{8}\z/, 'with a hash on the end' );
isnt(
	$T->can('index_name')->( $long . '_a' ),
	$T->can('index_name')->( $long . '_b' ),
	'two long names alike to 63 do not collide'
);

# history id from the table
is(
	$T->can('history_id')->( { table => 'invarea_cpu_vulnerabilities' } ),
	'invarea_cpu_vulnerabilities_id',
	'history id from the table'
);

# history and mtime ignore lists
my %base = (
	source   => 'InventoryThing',
	table    => 'inventory_things',
	fields   => { name => 'text', size => 'bigint', signal => 'double precision' },
	volatile => ['signal'],
);
is_deeply( $T->can('mtime_ignore')->( {%base} ),   [ 'last_seen', 'signal' ], 'mtime ignores last_seen and volatile' );
is_deeply( $T->can('history_ignore')->( {%base} ), [ 'last_seen', 'signal' ], 'full history ignores the same' );
is_deeply(
	$T->can('history_ignore')->( { %base, history => { ignore => ['size'] } } ),
	[ 'last_seen', 'signal', 'size' ],
	'ignore adds to it'
);
is_deeply(
	$T->can('history_ignore')->( { %base, history => { track => ['size'] } } ),
	[qw(id instance_id key name signal raw first_seen last_seen ctime mtime)],
	'track ignores all but the tracked, present, and removed_at'
);
is_deeply(
	$T->can('history_ignore')->( { %base, history => { mode => 'presence' } } ),
	[qw(id instance_id key name signal size raw first_seen last_seen ctime mtime)],
	'presence only logs appearing and disappearing'
);
is( $T->can('history_ignore')->( { %base, history => { mode => 'none' } } ), undef, 'none has no history' );

# a type with no history gets no history table or trigger
my $none_sql = $T->can('create_sql')->( { %base, history => { mode => 'none' } } );
unlike( $none_sql, qr/inventory_things_history/, 'no history table for none' );
like( $none_sql, qr/CREATE TRIGGER inventory_things_mtime/, 'still a mtime trigger' );

# what the migrations get for a real type
my $sql = $T->can('create_sql')->( $T->can('definition')->('wireless_stations') );
like(
	$sql,
	qr/dn_set_mtime\('last_seen', 'signal', 'tx_bitrate', 'rx_bitrate', 'connected_time', 'inactive_ms'\)/,
	'wireless station mtime ignores its volatile fields'
);
like(
	$sql,
	qr/CREATE INDEX invarea_wireless_stations_lower_mac ON invarea_wireless_stations \( \( "mac"::text \) \)/,
	'find fields get a lower index'
);
is(
	$T->can('drop_sql')->( $T->can('definition')->('cpus') ),
	"DROP TABLE IF EXISTS invarea_cpus_history;\nDROP TABLE IF EXISTS invarea_cpus;\n",
	'drop SQL'
);
ok( !eval { $T->can('definition')->('oslvm_packages'); 1 }, 'a oslvm_ type has no table of its own' );

done_testing;
