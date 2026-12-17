#!perl
#
# The inventory of System::InvAndConf areas from other distros, sent under
# "areas", against a real PostgreSQL database, set up as t/pg.t does. With
# Test::PostgreSQL and PostgreSQL's server installed, a throwaway one is
# used, otherwise DANGERNOODLE_TEST_PG, and if neither, it is skipped.
#
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp   qw(tempdir);
use JSON         ();
use MIME::Base64 ();

# Kept until the end, as the server stops when it goes away.
my $test_pg;
my $pg_uri = $ENV{DANGERNOODLE_TEST_PG};
if ( !defined($pg_uri) ) {
	eval { require Test::PostgreSQL; 1 }
		or plan skip_all => 'DANGERNOODLE_TEST_PG not set and Test::PostgreSQL not available';
	$test_pg = Test::PostgreSQL->new(
		base_port => 15432 + int( rand(20000) ),
		dbname    => 'dangernoodle_test'
	) or plan skip_all => 'no throwaway PostgreSQL, ' . ( $Test::PostgreSQL::errstr // 'for no reason given' );
	$pg_uri = $test_pg->uri;
}

use Monitoring::Sneck::DangerNoodle;
use Monitoring::Sneck::DangerNoodle::Daemon;
use Monitoring::Sneck::DangerNoodle::Jobs;
use Monitoring::Sneck::DangerNoodle::Migrations;
use Monitoring::Sneck::DangerNoodle::Audit;
use Monitoring::Sneck::DangerNoodle::Inventory;

my $dir = tempdir( CLEANUP => 1 );
open( my $fh, '>', "$dir/dn.yaml" ) or die $OS_ERROR;
print $fh 'base_dir: "'
	. $dir
	. '/base"' . "\n" . 'pg: "'
	. $pg_uri . '"' . "\n"
	. 'access_log_dir: "'
	. $dir . '/log"' . "\n"
	. 'secret_key_file: "'
	. $dir
	. '/secrets.key"' . "\n";
close($fh);
mkdir("$dir/log") or die $OS_ERROR;
$ENV{DANGERNOODLE_CONFIG} = "$dir/dn.yaml";

my $dn = Monitoring::Sneck::DangerNoodle->new;
Monitoring::Sneck::DangerNoodle::Migrations->migrate( $dn->pg, 0 );
is( $dn->migrate, Monitoring::Sneck::DangerNoodle::Migrations->latest, 'migrated' );

my $schema = $dn->schema;

# inventory_history in the config reaches the history triggers on migrate
{
	my $trigger_args = sub {
		my ($table) = @_;
		my $args = $dn->pg->db->query(
			q{SELECT t.tgargs FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid
			WHERE c.relname = ? AND t.tgname = ? || '_history'}, $table, $table
		)->array;
		return undef if !defined($args);
		return [ grep { $_ ne '' } split( /\0/, $args->[0] ) ];
	};
	is_deeply(
		$trigger_args->('invarea_cpus'),
		[ 'invarea_cpus_history', 'invarea_cpus_id', 'last_seen' ],
		'a type as defined'
	);
	local $dn->{config}{inventory_history} = Monitoring::Sneck::DangerNoodle::Inventory::parse_history_config(
		{ cpus => 'ignore:microcode', arp => 'none' } )->{settings};
	$dn->migrate;
	is_deeply(
		$trigger_args->('invarea_cpus'),
		[ 'invarea_cpus_history', 'invarea_cpus_id', 'last_seen', 'microcode' ],
		'ignore from the config'
	);
	is( $trigger_args->('invarea_arp'), undef, 'none drops the trigger' );
	$dn->{config}{inventory_history} = {};
	$dn->migrate;
	is_deeply(
		$trigger_args->('invarea_cpus'),
		[ 'invarea_cpus_history', 'invarea_cpus_id', 'last_seen' ],
		'back as defined without it'
	);
	ok( defined( $trigger_args->('invarea_arp') ), 'and the trigger back' );
	is( Monitoring::Sneck::DangerNoodle::InventoryTables::sync_history_sql( $dn->pg->db, {} ),
		'', 'nothing to do when in line' );
}

# fake JSONUnix context for calling daemon commands directly
{

	package FakeCtx;
	sub new      { my ( $class, %opts ) = @_; return bless {%opts}, $class }
	sub username { return $_[0]{user} }
	sub uid      { return $_[0]{uid} }
	sub groups   { return $_[0]{groups} }
}
my $daemon = Monitoring::Sneck::DangerNoodle::Daemon->new( dn => $dn );
$daemon->{schema} = $schema;
$daemon->{jobs}   = Monitoring::Sneck::DangerNoodle::Jobs->new(
	schema => $schema,
	config => $dn->config
);
$daemon->{audit} = Monitoring::Sneck::DangerNoodle::Audit->new(
	config  => $dn->config,
	process => 'daemon',
	sink    => sub { }
);
my $root = FakeCtx->new( user => 'root', uid => 0, groups => ['wheel'] );

sub run_cmd {
	my ( $ctx, $command, $args ) = @_;
	return $daemon->_dispatch( $daemon->commands->{$command}, { command => $command, args => $args }, $ctx );
}

my $slug  = $schema->resultset('Slug')->create( { name => 'www' } );
my $group = $schema->resultset('Group')->create( { name => 'build' } );
my %instance_ids;
foreach my $name (qw(builder-01 builder-02)) {
	$instance_ids{$name} = $schema->resultset('Instance')->create(
		{
			name     => $name,
			slug_id  => $slug->id,
			group_id => $group->id,
			api_key  => 'x' x 40,
		}
	)->id;
} ## end foreach my $name (qw(builder-01 builder-02))

my $inventory = Monitoring::Sneck::DangerNoodle::Inventory->new( schema => $schema );

# A report with the given areas, and optionally skipped sections.
my $report = sub {
	my ( $areas, $skipped ) = @_;
	my %report = (
		format_version => 1,
		system         => { os => 'freebsd', hostname => 'builder-01' },
	);
	$report{areas}   = $areas   if defined($areas);
	$report{skipped} = $skipped if defined($skipped);
	return \%report;
}; ## end $report = sub
my %jails = (
	area => 'poudriere',
	key  => ['name'],
	rows => [
		{ name => 'builder', version => '14.1-RELEASE', arch => 'amd64', size => 9 },
		{ name => 'old',     version => '13.4-RELEASE', arch => 'amd64', size => 12 },
	],
);
my %ports = (
	area => 'poudriere',
	key  => [ 'tree', 'method' ],
	rows => [
		{ tree => 'default', method => 'git', enabled => JSON::true() },
		{ tree => 'default', method => 'git', enabled => JSON::false() },
		'not a row',
	],
);

# rows of a instance as key => present
my $rows_of = sub {
	my ($name) = @_;
	my %rows;
	foreach
		my $row ( $schema->resultset('InventoryAreaRow')->search( { instance_id => $instance_ids{$name} } )->all )
	{
		$rows{ $row->key } = $row->present ? 1 : 0;
	}
	return \%rows;
}; ## end $rows_of = sub

my $builder = $instance_ids{'builder-01'};
my $changes
	= $inventory->apply( $builder, $report->( { poudriere_jails => \%jails, poudriere_ports => \%ports } ), 'test' );
is_deeply( $changes->{area_rows}, { added => 4, changed => 0, removed => 0, unchanged => 0 }, 'two sections added' );
is_deeply(
	$rows_of->('builder-01'),
	{
		'poudriere_jails|builder'       => 1,
		'poudriere_jails|old'           => 1,
		'poudriere_ports|default|git'   => 1,
		'poudriere_ports|default|git#2' => 1,
	},
	'row keys are the section and key fields, duplicates numbered'
);
my $stored
	= $schema->resultset('InventoryAreaRow')->find( { instance_id => $builder, key => 'poudriere_jails|builder' } );
is( $stored->area,            'poudriere',       'area stored' );
is( $stored->section,         'poudriere_jails', 'section stored' );
is( $stored->data->{version}, '14.1-RELEASE',    'data stored whole' );

# the same again changes nothing
$changes
	= $inventory->apply( $builder, $report->( { poudriere_jails => \%jails, poudriere_ports => \%ports } ), 'test' );
is_deeply( $changes->{area_rows}, { added => 0, changed => 0, removed => 0, unchanged => 4 }, 'same report unchanged' );

my $history_count = sub {
	return $schema->resultset('InventoryAreaRowHistory')->count;
};
my $history_before = $history_count->();
is( $history_before, 4, 'history has a row for each add' );

# one row changed, one gone
my %jails_changed
	= ( %jails, rows => [ { name => 'builder', version => '14.2-RELEASE', arch => 'amd64', size => 9 }, ], );
$changes = $inventory->apply( $builder, $report->( { poudriere_jails => \%jails_changed, poudriere_ports => \%ports } ),
	'test' );
is_deeply(
	$changes->{area_rows},
	{ added => 0, changed => 1, removed => 1, unchanged => 2 },
	'one changed, one removed, the rest unchanged'
);
is( $rows_of->('builder-01')->{'poudriere_jails|old'}, 0, 'removed row kept, not present' );
ok(
	defined(
		$schema->resultset('InventoryAreaRow')
			->find( { instance_id => $builder, key => 'poudriere_jails|old' } )
			->removed_at
	),
	'and removed_at set'
);
is( $history_count->(), $history_before + 2, 'history for the change and removal' );
my $changed_history
	= $schema->resultset('InventoryAreaRowHistory')
	->search( { inventory_area_row_id => $stored->id }, { order_by => { -desc => 'id' } } )
	->first;
is( $changed_history->get_column('new') =~ /14\.2-RELEASE/ ? 1 : 0, 1, 'history has the new data' );

# a skipped section keeps its rows, even ones it no longer sends
$changes = $inventory->apply( $builder, $report->( { poudriere_ports => { %ports, rows => [] } }, ['poudriere_jails'] ),
	'test' );
is( $rows_of->('builder-01')->{'poudriere_jails|builder'},     1, 'skipped section left alone' );
is( $rows_of->('builder-01')->{'poudriere_ports|default|git'}, 0, 'other section emptied' );
is( $changes->{area_rows}{removed},                            2, 'only the other section removed' );

# a section no longer sent is removed
$inventory->apply( $builder, $report->( { poudriere_ports => \%ports } ), 'test' );
is( $rows_of->('builder-01')->{'poudriere_jails|builder'},     0, 'section no longer sent removed' );
is( $rows_of->('builder-01')->{'poudriere_ports|default|git'}, 1, 'back again set present' );

# no areas at all removes everything
$inventory->apply( $builder, $report->( { poudriere_jails => \%jails } ), 'test' );
$inventory->apply( $builder, $report->(),                                 'test' );
is_deeply( [ grep { $_ } values( %{ $rows_of->('builder-01') } ) ], [], 'no areas removes all' );

# another instance does not touch the first's rows
$inventory->apply( $instance_ids{'builder-02'}, $report->( { poudriere_jails => \%jails } ), 'test' );
$inventory->apply( $builder,                    $report->( { poudriere_jails => \%jails } ), 'test' );
is( $rows_of->('builder-02')->{'poudriere_jails|builder'}, 1, 'instances kept apart' );

# validation
my %bad = (
	'bad name' => [ { 'Poudriere_jails' => {%jails} }, qr/"areas" section "Poudriere_jails" is not lower case/ ],
	'name not prefixed by its area' =>
		[ { 'jails_poudriere' => {%jails} }, qr/does not start with its area and _/ ],
	'name only the area' => [ { 'poudriere_' => {%jails} }, qr/does not start with its area and _/ ],
	'name of a type'     =>
		[ { 'oslvm_packages' => { %jails, area => 'oslvm' } }, qr/is the name of a inventory type/ ],
	'key not a array'  => [ { poudriere_jails => { %jails, key  => 'name' } },    qr/needs "key"/ ],
	'bad key field'    => [ { poudriere_jails => { %jails, key  => ['na-me'] } }, qr/"key" field/ ],
	'rows not a array' => [ { poudriere_jails => { %jails, rows => {} } },        qr/needs "rows"/ ],
	'find not a array' => [ { poudriere_jails => { %jails, find => 'ip' } },      qr/has "find" that is not a array/ ],
	'too many find fields' => [
		{
			poudriere_jails => {
				%jails,
				find =>
					[ map { 'field' . $_ } 1 .. $Monitoring::Sneck::DangerNoodle::Inventory::MAX_AREA_FIND_FIELDS + 1 ]
			}
		},
		qr/has "find" that is not a array of at most \d+/
	],
	'bad find field' => [ { poudriere_jails => { %jails, find => ["ip'"] } }, qr/has a "find" field that is not/ ],
	'too many rows'  => [
		{
			poudriere_jails => {
				%jails,
				rows =>
					[ map { { name => $_ } } 1 .. $Monitoring::Sneck::DangerNoodle::Inventory::MAX_AREA_ROWS + 1 ]
			}
		},
		qr/has more than \d+ rows/
	],
	'row too large' => [
		{
			poudriere_jails => {
				%jails,
				rows => [
					{
						name => 'big',
						blob => 'x' x $Monitoring::Sneck::DangerNoodle::Inventory::MAX_AREA_ROW_BYTES
					}
				]
			}
		},
		qr/has a row larger than/
	],
	'too many sections' => [
		{
			map { ( 'poudriere_s' . $_ => {%jails} ) }
				1 .. $Monitoring::Sneck::DangerNoodle::Inventory::MAX_AREA_SECTIONS + 1
		},
		qr/"areas" has more than \d+ sections/
	],
);
foreach my $what ( sort( keys(%bad) ) ) {
	my ( $areas, $error ) = @{ $bad{$what} };
	ok( !eval { $inventory->normalize( $report->($areas) ); 1 }, $what . ' refused' );
	like( $EVAL_ERROR, $error, $what . ' says why' );
}
is_deeply( $inventory->normalize( $report->('not a hash') )->{areas}, [], 'areas not a hash ignored' );

# queries
my @types = Monitoring::Sneck::DangerNoodle::Inventory::types($schema);
ok( ( grep { $_ eq 'poudriere_jails' } @types ), 'types with the schema has the section' );
ok( !( grep { $_ eq 'poudriere_jails' } Monitoring::Sneck::DangerNoodle::Inventory::types() ),
	'types without it does not' );
is( Monitoring::Sneck::DangerNoodle::Inventory::source_of('poudriere_jails'), 'InventoryAreaRow', 'source_of' );
is_deeply( Monitoring::Sneck::DangerNoodle::Inventory::scope('poudriere_jails'),
	{ section => 'poudriere_jails' }, 'scope' );
is( Monitoring::Sneck::DangerNoodle::Inventory::is_area_section('block_devices'), 0, 'a type is not a area section' );
is( Monitoring::Sneck::DangerNoodle::Inventory::is_area_section('poudriere'),     0, 'nor a name without _' );
ok( Monitoring::Sneck::DangerNoodle::Inventory::parse_iwhere('poudriere_jails=name=builder'),
	'parse_iwhere takes a section' );

my $list = sub {
	my (%extra) = @_;
	return [ sort map { $_->{full_name} . ' ' . $_->{key} }
			@{ run_cmd( $root, 'inventory.list', { type => 'poudriere_jails', %extra } )->{rows} } ];
};
is_deeply(
	$list->(),
	[
		'www:build:builder-01 poudriere_jails|builder',
		'www:build:builder-01 poudriere_jails|old',
		'www:build:builder-02 poudriere_jails|builder',
		'www:build:builder-02 poudriere_jails|old',
	],
	'list a section'
);
is_deeply(
	$list->( where => ['name=builder'], instances => ['builder-01'] ),
	['www:build:builder-01 poudriere_jails|builder'],
	'where on a data field'
);
is_deeply(
	$list->( where => ['version=13.*'], instances => ['builder-01'] ),
	['www:build:builder-01 poudriere_jails|old'],
	'where with a glob'
);
is_deeply(
	$list->( where => ['size>10'], instances => ['builder-01'] ),
	['www:build:builder-01 poudriere_jails|old'],
	'where compared as a number'
);
is_deeply(
	$list->( where => ['nope='], instances => ['builder-01'] ),
	[ 'www:build:builder-01 poudriere_jails|builder', 'www:build:builder-01 poudriere_jails|old' ],
	'a field rows do not have is unset'
);
is_deeply(
	$list->( where => ['key=*old'], instances => ['builder-01'] ),
	['www:build:builder-01 poudriere_jails|old'],
	'where on key'
);
ok( !eval { run_cmd( $root, 'inventory.list', { type => 'poudriere_nope' } ); 1 },
	'a section no instance has is refused' );
like( $EVAL_ERROR, qr/unknown inventory type "poudriere_nope"/, 'as a unknown type' );
is_deeply(
	[
		sort( keys(
				%{ Monitoring::Sneck::DangerNoodle::Inventory::iwhere_ids( $schema, ['poudriere_jails=name=old'] ) }
		) )
	],
	[ sort( values(%instance_ids) ) ],
	'iwhere on a section'
);

my $show = run_cmd( $root, 'inventory.show', { name => 'www:build:builder-01', type => 'poudriere_jails' } );
is_deeply( [ map { $_->{data}{name} } @{ $show->{poudriere_jails} } ], [ 'builder', 'old' ], 'show a section' );
$show = run_cmd( $root, 'inventory.show', { name => 'www:build:builder-01' } );
ok( ref( $show->{poudriere_jails} ) eq 'ARRAY', 'show of everything has the section' );

my $history = run_cmd( $root, 'inventory.history', { name => 'www:build:builder-01', type => 'poudriere_ports' } );
ok( scalar( @{ $history->{rows} } ) > 0, 'history of a section' );
is_deeply( [ grep { $_->{key} !~ /\Apoudriere_ports\|/ } @{ $history->{rows} } ], [], 'only that section' );

# as of a past time
{
	my $before = $dn->pg->db->query('SELECT clock_timestamp()::text')->array->[0];
	$inventory->apply( $builder, $report->( { poudriere_jails => \%jails_changed } ), 'test' );
	is_deeply(
		$list->( instances => ['builder-01'], where => ['version=14.2*'] ),
		['www:build:builder-01 poudriere_jails|builder'],
		'changed now'
	);
	is_deeply( $list->( instances => ['builder-01'], where => ['version=14.2*'], as_of => $before ),
		[], 'but not as of before' );
	is_deeply(
		$list->( instances => ['builder-01'], as_of => $before ),
		[ 'www:build:builder-01 poudriere_jails|builder', 'www:build:builder-01 poudriere_jails|old' ],
		'with the row removed since'
	);
}

# the fields a section is found by, kept per section, last report winning
my %found_jails = (
	%jails,
	find => [ 'ip', 'image_digest' ],
	rows => [
		{ name => 'builder', ip => '192.0.2.40', image_digest => 'sha256:ABC1', key => 'main' },
		{ name => 'old',     ip => '192.0.2.41', image_digest => 'sha256:abc2' },
	],
);
$inventory->apply( $instance_ids{'builder-02'}, $report->( { poudriere_jails => \%found_jails } ), 'test' );
my $area_section = $schema->resultset('InventoryAreaSection')->find( { section => 'poudriere_jails' } );
is( $area_section->area, 'poudriere', 'section area kept' );
is_deeply( $area_section->get_inflated_column('key'),  ['name'],                 'section key kept' );
is_deeply( $area_section->get_inflated_column('find'), [ 'ip', 'image_digest' ], 'section find kept' );

# found rows of a section as full name, key, and the fields matched
my $found_in = sub {
	my ($value) = @_;
	my $found = run_cmd( $root, 'inventory.find', { value => $value } )->{rows};
	return [
		map  { $_->{full_name} . ' ' . $_->{row}{key} . ' ' . join( ',', @{ $_->{matched} } ) }
		grep { $_->{type} eq 'poudriere_jails' } @{$found}
	];
};
is_deeply( $found_in->('192.0.2.40'),  ['www:build:builder-02 poudriere_jails|builder ip'], 'find by a find field' );
is_deeply( $found_in->('SHA256:abc2'), ['www:build:builder-02 poudriere_jails|old image_digest'], 'find ignores case' );
is_deeply( $found_in->('builder'),     [], 'not by a field not named in find' );
is_deeply( $found_in->('192.0.2'),     [], 'nor by part of a value' );

# a list holding the value, and a number, found too
{
	my %listed_jails = (
		%found_jails,
		rows =>
			[ @{ $found_jails{rows} }, { name => 'multi', ip => [ '192.0.2.50', '192.0.2.51' ], image_digest => 42 } ],
	);
	$inventory->apply( $instance_ids{'builder-02'}, $report->( { poudriere_jails => \%listed_jails } ), 'test' );
	is_deeply( $found_in->('192.0.2.51'), ['www:build:builder-02 poudriere_jails|multi ip'], 'find a item of a list' );
	is_deeply( $found_in->('42'), ['www:build:builder-02 poudriere_jails|multi image_digest'], 'find a number' );
	# on one connection, as SET is per connection
	my $db = $dn->pg->db;
	$db->query('SET enable_seqscan = off');
	my $plan = join(
		"\n",
		map { $_->[0] } @{
			$db->query(
				q{EXPLAIN SELECT id FROM inventory_area_rows WHERE lower( data::text )::jsonb @> jsonb_build_object( lower(?), ?::text )},
				'ip', '192.0.2.51'
			)->arrays->to_array
		}
	);
	$db->query('RESET enable_seqscan');
	like( $plan, qr/inventory_area_rows_find/, 'find can use its index' );
	$inventory->apply( $instance_ids{'builder-02'}, $report->( { poudriere_jails => \%found_jails } ), 'test' );
}

# where with data., always a field of the rows
is_deeply(
	$list->( where => ['data.key=main'] ),
	['www:build:builder-02 poudriere_jails|builder'],
	'data.key is the row field'
);
is_deeply( $list->( where => ['key=main'] ), [], 'key without data. is the row key' );
is_deeply(
	$list->( where => ['data.name=old'], instances => ['builder-02'] ),
	['www:build:builder-02 poudriere_jails|old'],
	'data. on a field without a clash'
);
is_deeply(
	$list->( where => ['data.first_seen='], instances => ['builder-02'] ),
	[ 'www:build:builder-02 poudriere_jails|builder', 'www:build:builder-02 poudriere_jails|old' ],
	'data.first_seen is the row field, unset here'
);
ok( !eval { Monitoring::Sneck::DangerNoodle::Inventory::where_condition( 'users', 'data.name=x' ); 1 },
	'data. refused for a inventory type' );
like( $EVAL_ERROR, qr/data\. is only for the row fields of area sections/, 'saying why' );
foreach my $bad_where ( 'data.Name=x', 'data.=x', "data.x'y=1", 'data.data.x=1' ) {
	ok( !eval { Monitoring::Sneck::DangerNoodle::Inventory::where_condition( 'poudriere_jails', $bad_where ); 1 },
		'bad data. field refused, ' . $bad_where );
}

# evidence has the sections a instance has, rows' fields as columns
my $evidence_inventory = sub {
	my (%extra) = @_;
	my $created
		= run_cmd( $root, 'evidence.create', { instances => ['builder-02'], sections => ['inventory'], %extra } );
	my $decoded = JSON::decode_json( MIME::Base64::decode_base64( $created->{documents}[0]{content} ) );
	return $decoded->{instances}[0]{inventory};
};
my $evidence = $evidence_inventory->();
my ($evidence_row) = grep { $_->{key} eq 'poudriere_jails|builder' } @{ $evidence->{poudriere_jails} };
is( $evidence_row->{ip}, '192.0.2.40', 'evidence has a section, with its rows\' fields' );
ok( defined( $evidence_row->{first_seen} ) && defined( $evidence_row->{last_seen} ), 'and first and last seen' );
ok(
	!exists( $evidence_row->{data} )
		&& !exists( $evidence_row->{section} )
		&& !exists( $evidence_row->{instance_id} ),
	'but not data, section, or database columns'
);
ok( !exists( $evidence->{poudriere_ports} ), 'not a section the instance has no rows of' );
is_deeply( [ sort( keys( %{ $evidence_inventory->( types => ['poudriere_jails'] ) } ) ) ],
	['poudriere_jails'], 'a section may be a evidence type' );

# a later report with no find fields wins
$inventory->apply( $instance_ids{'builder-02'},
	$report->( { poudriere_jails => { %found_jails, find => [] } } ), 'test' );
is_deeply( $found_in->('192.0.2.40'), [], 'no find fields, so not found' );

# names only the daemon knows, for shell completion
my $names = run_cmd( $root, 'inventory.names', {} );
is_deeply( $names->{sections}, [ 'poudriere_jails', 'poudriere_ports' ], 'inventory.names sections' );
is( ref( $names->{unit_job_types} ), 'ARRAY', 'inventory.names unit job types' );
my $nobody = FakeCtx->new( user => 'nobody2', uid => 1005, groups => ['nobody2'] );
ok( !eval { run_cmd( $nobody, 'inventory.names', {} ); 1 }, 'inventory.names needs inventory.list' );

# a area section given a table of its own, from a area installed here
{
	my $area_dir = tempdir( CLEANUP => 1 );
	mkdir("$area_dir/System")                                            or die $OS_ERROR;
	mkdir("$area_dir/System/InvAndConf")                                 or die $OS_ERROR;
	open( my $area_fh, '>', "$area_dir/System/InvAndConf/Poudriere.pm" ) or die $OS_ERROR;
	print $area_fh <<'END_AREA';
package System::InvAndConf::Poudriere;
our $VERSION = '0.1.0';
our %AREA     = ();
our %SECTIONS = (
	poudriere_jails => {
		path   => 'poudriere.jails',
		key    => ['name'],
		find   => ['ip'],
		fields => { name => 'text', version => 'str', arch => 'text', size => 'bigint', ip => 'inet' },
	},
);
our @PARTS = ( { key => 'jails', module => 'System::InvAndConf::Poudriere' } );
sub collect { return {} }
1;
END_AREA
	close($area_fh);
	local @INC = ( $area_dir, @INC );
	# areas are found once a process, as on a restart
	local $Monitoring::Sneck::DangerNoodle::Sections::INSTALLED;

	my $state_of = sub {
		my ($section) = @_;
		my ($row)     = grep { $_->{section} eq $section } @{ run_cmd( $root, 'inventory.tables', {} )->{rows} };
		return $row;
	};
	is( $state_of->('poudriere_jails')->{state}, 'installed, no table',     'installed with fields, no table yet' );
	is( $state_of->('poudriere_ports')->{state}, 'reported, not installed', 'a section only reported' );
	my $before_rows = $schema->resultset('InventoryAreaRow')->search( { section => 'poudriere_jails' } )->count;
	ok( $before_rows > 0, 'rows to move' );

	my $created = run_cmd( $root, 'inventory.tables_create', { section => 'poudriere_jails' } );
	is( $created->{moved}, $before_rows, 'rows moved' );
	is( $schema->resultset('InventoryAreaRow')->search( { section => 'poudriere_jails' } )->count,
		0, 'none left in inventory_area_rows' );
	is( $state_of->('poudriere_jails')->{state}, 'created', 'created' );
	ok( !eval { run_cmd( $root, 'inventory.tables_create', { section => 'poudriere_jails' } ); 1 }, 'not twice' );

	my $listed = run_cmd( $root, 'inventory.list', { type => 'poudriere_jails', instances => ['builder-02'] } )->{rows};
	ok( scalar( @{$listed} ) > 0,        'listed from its table' );
	ok( exists( $listed->[0]{version} ), 'with its fields as columns' );

	# reports go to the table, cleaned by its fields
	$inventory->apply(
		$instance_ids{'builder-02'},
		$report->(
			{
				poudriere_jails => {
					area => 'poudriere',
					key  => ['name'],
					rows => [
						{
							name    => 'typed',
							version => '14.2-RELEASE',
							size    => '7',
							ip      => '192.0.2.77',
							speed   => 'fast'
						}
					],
				}
			}
		),
		'test'
	);
	my $typed = $schema->resultset('InvAreaPoudriereJails')
		->search( { instance_id => $instance_ids{'builder-02'}, present => 1 } );
	is_deeply( [ map { $_->key } $typed->all ], ['poudriere_jails|typed'], 'a report to the table, the rest removed' );
	my $typed_row = $typed->first;
	is( $typed_row->size,  7,            'a bigint' );
	is( $typed_row->ip,    '192.0.2.77', 'a inet' );
	is( $typed_row->extra, undef,        'unknown fields dropped by default' );
	is( $schema->resultset('InventoryAreaRow')->search( { section => 'poudriere_jails' } )->count,
		0, 'nothing back in inventory_area_rows' );
	my $found = run_cmd( $root, 'inventory.find', { value => '192.0.2.77' } )->{rows};
	ok( ( grep { $_->{type} eq 'poudriere_jails' } @{$found} ), 'found by a find field' );
	is_deeply(
		[
			map { $_->{key} } @{
				run_cmd( $root, 'inventory.list', { type => 'poudriere_jails', where => ['ip<<=192.0.2.0/24'] } )
					->{rows}
			}
		],
		['poudriere_jails|typed'],
		'where on a inet field'
	);
	# a address two unrelated instances have in a area section is a clone
	$inventory->apply(
		$instance_ids{'builder-01'},
		$report->(
			{
				poudriere_jails => {
					area => 'poudriere',
					key  => ['name'],
					rows => [ { name => 'copy', ip => '192.0.2.77' } ],
				}
			}
		),
		'test'
	);
	my $clones = Monitoring::Sneck::DangerNoodle::Inventory::clones(
		$schema,
		instance_ids => [ @instance_ids{qw(builder-01 builder-02)} ],
		kinds        => ['ip']
	);
	is_deeply( [ map { $_->{value} } @{$clones} ], ['192.0.2.77'], 'a area field address in clones' );
	my $located = $inventory->locate( value => '192.0.2.77', instance_ids => [ values(%instance_ids) ] );
	ok( ( grep { $_->{role} eq 'guest' && $_->{detail} eq 'poudriere_jails typed' } @{ $located->{rows} } ),
		'located as a guest by a area field' );
	$inventory->apply(
		$instance_ids{'builder-01'},
		{
			%{ $report->() },
			arp => [ { interface => 'em0', family => 'inet', address => '192.0.2.77', mac => '52:54:00:aa:bb:77' } ]
		},
		'test'
	);
	ok(
		!(
			grep { $_->{mac} eq '52:54:00:aa:bb:77' }
			@{ $inventory->unmanaged( instance_ids => [ $instance_ids{'builder-01'} ] ) }
		),
		'a address in a area field is managed'
	);
	ok(
		scalar(
			@{
				run_cmd(
					$root, 'inventory.history', { name => 'www:build:builder-02', type => 'poudriere_jails' }
				)->{rows}
			}
		) > 1,
		'history moved and kept'
	);

	# the area adds a field and a find field
	$System::InvAndConf::Poudriere::SECTIONS{poudriere_jails}{fields}{release} = { type => 'str', was => 'version' };
	delete( $System::InvAndConf::Poudriere::SECTIONS{poudriere_jails}{fields}{version} );
	push( @{ $System::InvAndConf::Poudriere::SECTIONS{poudriere_jails}{find} }, 'name' );
	my $outdated = $state_of->('poudriere_jails');
	is( $outdated->{state}, 'outdated', 'outdated' );
	is_deeply( $outdated->{steps}, [ 'rename field version to release', 'find by ip, name' ], 'the steps' );
	is_deeply( run_cmd( $root, 'inventory.tables_update', { section => 'poudriere_jails', plan => 1 } )->{steps},
		$outdated->{steps}, 'planned' );
	run_cmd( $root, 'inventory.tables_update', { section => 'poudriere_jails' } );
	is( $state_of->('poudriere_jails')->{state}, 'created', 'up to date' );
	is( $schema->resultset('InvAreaPoudriereJails')->search( { key => 'poudriere_jails|typed' } )->first->release,
		'14.2-RELEASE', 'renamed, value kept' );
	ok( $dn->pg->db->query(q{SELECT 1 FROM pg_indexes WHERE indexname = 'invarea_poudriere_jails_lower_name'})->rows,
		'find index made' );

	ok( !eval { run_cmd( $root, 'inventory.tables_drop', { section => 'poudriere_jails' } ); 1 },
		'drop refused while installed' );
	run_cmd( $root, 'inventory.tables_drop', { section => 'poudriere_jails', force => 1 } );
	is( $state_of->('poudriere_jails')->{state}, 'installed, no table', 'dropped' );
	ok( !exists( $Monitoring::Sneck::DangerNoodle::Inventory::TYPES{poudriere_jails} ), 'gone from the types' );
	@System::InvAndConf::AREAS = grep { $_->[0] ne 'poudriere' } @System::InvAndConf::AREAS;
}

# rows of a OSLVM that could not be read are left alone
{
	my $builds = sub {
		my (@rows) = @_;
		return { area => 'poudriere', key => [ 'oslvm', 'name' ], rows => \@rows };
	};
	my $builder = $instance_ids{'builder-01'};
	$inventory->apply(
		$builder,
		$report->(
			{
				poudriere_builds =>
					$builds->( { oslvm => 'jail/a', name => 'one' }, { oslvm => 'jail/b', name => 'two' } )
			}
		),
		'test'
	);
	$inventory->apply(
		$builder,
		{
			%{ $report->( { poudriere_builds => $builds->( { oslvm => 'jail/a', name => 'one' } ) } ) },
			area_skipped_oslvms => { poudriere_builds => ['jail/b'] },
		},
		'test'
	);
	is_deeply(
		[
			sort map { $_->key }
				$schema->resultset('InventoryAreaRow')
				->search( { instance_id => $builder, section => 'poudriere_builds', present => 1 } )
				->all
		],
		[ 'poudriere_builds|jail/a|one', 'poudriere_builds|jail/b|two' ],
		'a skipped OSLVM keeps its rows'
	);
	$inventory->apply( $builder,
		{ %{ $report->( { poudriere_builds => $builds->() } ) }, partial => { oslvms => ['jail'] } }, 'test' );
	is(
		$schema->resultset('InventoryAreaRow')
			->search( { instance_id => $builder, section => 'poudriere_builds', present => 1 } )
			->count,
		2,
		'jails not read, the rows inside them kept'
	);
}

# a areas var, drift on the fields of any area section's rows
{
	my @drift = $daemon->_instance_drift_rows(
		$instance_ids{'builder-01'},
		{
			areas => {
				poudriere_builds => {
					'jail/a|one'  => { name => 'one' },
					'jail/a|nope' => { name => 'nope' },
				},
				nosection => {},
			}
		},
		only => ['areas']
	);
	is_deeply(
		[ map { join( ' ', $_->{name}, $_->{status} ) } @drift ],
		[ 'nosection unknown', 'poudriere_builds jail/a|nope name drift', 'poudriere_builds jail/a|one name ok' ],
		'areas drift by row and field'
	);
}

# history settings from the config, as of a past time and in history
{
	my $builder = $instance_ids{'builder-01'};
	my $cpus    = sub {
		my ( $vendor, $model ) = @_;
		return { %{ $report->() }, cpus => [ { package_id => 0, vendor => $vendor, model => $model } ] };
	};
	$dn->{config}{inventory_history}
		= Monitoring::Sneck::DangerNoodle::Inventory::parse_history_config( { cpus => 'track:vendor', arp => 'none' } )
		->{settings};
	$dn->migrate;
	$inventory->apply( $builder, $cpus->( 'AMD', 'EPYC 7302' ), 'test' );
	my $before = $dn->pg->db->query('SELECT clock_timestamp()::text')->array->[0];
	$inventory->apply( $builder, $cpus->( 'AMD',   'EPYC 7402' ), 'test' );
	$inventory->apply( $builder, $cpus->( 'Intel', 'EPYC 7402' ), 'test' );
	my $as_of
		= run_cmd( $root, 'inventory.list', { type => 'cpus', instances => ['builder-01'], as_of => $before } )->{rows};
	is( $as_of->[0]{vendor}, 'AMD', 'a tracked field as of then' );
	is( $as_of->[0]{model},  undef, 'a untracked field blank' );
	ok(
		!eval {
			run_cmd( $root, 'inventory.list',
				{ type => 'cpus', instances => ['builder-01'], as_of => $before, where => ['model=EPYC*'] } );
			1;
		},
		'where on a untracked field refused as of then'
	);
	like( $EVAL_ERROR, qr/model is not kept in the history of cpus/, 'saying why' );
	ok( !eval { run_cmd( $root, 'inventory.list', { type => 'arp', as_of => $before } ); 1 },
		'a none type has no as of' );
	like( $EVAL_ERROR, qr/arp keeps no history/, 'saying why' );
	ok( !eval { run_cmd( $root, 'inventory.history', { name => 'www:build:builder-01', type => 'arp' } ); 1 },
		'no history of a none type' );
	ok( eval { run_cmd( $root, 'inventory.history', { name => 'www:build:builder-01' } ); 1 },
		'history of every type leaves it out' );
	$dn->{config}{inventory_history} = {};
	$dn->migrate;
}

# Tables from before keys were data, their definition kept with sub for
# its key and their rows keyed without the section, are keyed again on
# migrate, those inside a OSLVM too.
{
	my $builder = $instance_ids{'builder-01'};
	$inventory->apply(
		$builder,
		{
			%{ $report->() },
			services       => [ { name  => 'sshd',     enabled => 1, running => 1 } ],
			oslvm_services => [ { oslvm => 'jail/www', name    => 'nginx', enabled => 1, running => 1 } ],
		},
		'test'
	);
	my $table_row = $schema->resultset('InventoryTable')->find( { section => 'services' } );
	my %before    = ( %{ $table_row->definition }, key => 'sub' );
	delete( $before{key_lc} );
	$table_row->update(
		{
			definition        => \%before,
			definition_sha256 => Monitoring::Sneck::DangerNoodle::Sections::definition_sha256( \%before ),
		}
	);
	my $dbh = $schema->storage->dbh;
	$dbh->do(q{UPDATE invarea_services SET key = 'sshd' WHERE key = 'services|sshd'});
	$dbh->do(q{UPDATE invarea_services SET key = 'jail/www|nginx' WHERE key = 'jail/www|services|nginx'});
	$dn->migrate;
	is_deeply(
		$dbh->selectcol_arrayref(
			'SELECT key FROM invarea_services WHERE instance_id = ? ORDER BY key',
			undef, $builder
		),
		[ 'jail/www|services|nginx', 'services|sshd' ],
		'rows of a table from before keys were data keyed again on migrate'
	);
	is_deeply( $schema->resultset('InventoryTable')->find( { section => 'services' } )->definition->{key},
		['name'], 'and its key kept as the fields' );
	$inventory->apply(
		$builder,
		{
			%{ $report->() },
			services       => [ { name  => 'sshd',     enabled => 1, running => 1 } ],
			oslvm_services => [ { oslvm => 'jail/www', name    => 'nginx', enabled => 1, running => 1 } ],
		},
		'test'
	);
	is(
		$dbh->selectrow_array(
			'SELECT count(*) FROM invarea_services WHERE instance_id = ? AND present',
			undef, $builder
		),
		2,
		'the next report matching them, not adding more'
	);
	is( $dbh->selectrow_array( 'SELECT count(*) FROM invarea_services WHERE instance_id = ?', undef, $builder ),
		2, 'nor leaving any behind' );
}

# Closes every database handle while the server is still up, then stops
# it, as t/pg.t does, so cached statements do not fail in cleanup.
DBI->visit_handles(
	sub {
		my ( $handle, $info ) = @_;
		if ( $handle->{Type} eq 'db' ) {
			%{ $handle->{CachedKids} // {} } = ();
			$handle->disconnect;
		}
		return 1;
	}
);
undef $test_pg;

done_testing();
