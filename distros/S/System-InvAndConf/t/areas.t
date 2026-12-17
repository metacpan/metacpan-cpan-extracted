#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use Test::More;
use System::InvAndConf;
use System::InvAndConf::Area;
use System::InvAndConf::Storage;
use System::InvAndConf::Test qw(part_problems);

my $N = 'System::InvAndConf';
my $A = 'System::InvAndConf::Area';

{
	package Fake::Declares;
	our %AREA       = ( configs => [ { key => 'declares', module => 'Fake::Declares::Config' } ] );
	our %SECTIONS   = ( declares_things => { path => 'declares.things', key => ['name'] } );
	our @PARTS      = ( { key => 'things', module => 'Fake::Declares::Things' } );
	our @LATE_PARTS = ( { key => 'late', module => 'Fake::Declares::Late' } );
	our %SYSTEM     = ( 'declares.things' => { name => [ 'thing', 'string' ] } );

	package Fake::DeclaresNothing;

	package main;
}
$INC{$_} = 1 foreach qw(Fake/Declares.pm Fake/DeclaresNothing.pm);

# what an area declares
is_deeply(
	$A->can('declaration')->('Fake::Declares'),
	{
		area       => \%Fake::Declares::AREA,
		sections   => \%Fake::Declares::SECTIONS,
		parts      => \@Fake::Declares::PARTS,
		late_parts => \@Fake::Declares::LATE_PARTS,
		system     => \%Fake::Declares::SYSTEM,
	},
	'all an area declares'
);
is( $A->can('declaration')->('Fake::Declares')->{parts}, \@Fake::Declares::PARTS, 'its own variables, not copies' );
is_deeply(
	$A->can('declaration')->('Fake::DeclaresNothing'),
	{ area => {}, sections => {}, parts => [], late_parts => [], system => {} },
	'empty for one declaring nothing'
);
is( $A->can('declaration')->('System::InvAndConf::Storage')->{parts}[0]{key}, 'block_devices', 'an area here' );
ok( !eval { $A->can('declaration')->('Fake::NotThere'); 1 }, 'one that does not load dies' );
like( $@, qr/\ACan't locate Fake\/NotThere\.pm in \@INC/, 'as require does' );

# paths
ok( $A->can('wanted')->( undef, 'packages' ), 'all wanted without want' );
ok( $A->can('wanted')->( ['storage'],      'storage' ),      'the area asked for' );
ok( $A->can('wanted')->( ['storage'],      'storage.raid' ), 'a part of the area asked for' );
ok( $A->can('wanted')->( ['storage.san'],  'storage' ),      'the area of a part asked for' );
ok( $A->can('wanted')->( ['storage.san'],  'storage.san' ),  'the part asked for' );
ok( !$A->can('wanted')->( ['storage.san'], 'storage.raid' ), 'not another part' );
ok( !$A->can('wanted')->( ['storage'],     'storagex' ),     'not an area starting the same' );
ok( !$A->can('wanted')->( [ 'cpu', 'pci.devices' ], 'storage' ), 'not an area not asked for' );
ok( !$A->can('wanted')->( [], 'storage' ), 'nothing wanted' );

is_deeply( $A->can('found')->( { storage => { raid => [1] } }, 'storage.raid' ), [1], 'found' );
is( $A->can('found')->( { storage => { raid => [1] } }, 'storage.san' ), undef, 'not found' );
is( $A->can('found')->( { storage => [] }, 'storage.san' ), undef, 'not a hash' );
is( $A->can('found')->( undef, 'storage.san' ), undef, 'no report' );

# an area of parts
{

	package Fake::Part;
	our @called;

	sub collect {
		my ( $class, %opts ) = @_;
		push( @called, [ 'collect', \%opts ] );
		return [ $opts{collected}{fake}{first} ? 'saw first' : 'first' ];
	}

	sub broken { die("boom\n") }
	sub empty  { return undef }
	sub spread { return { one => 1, two => 2, three => 3 } }

	package main;

	$INC{'Fake/Part.pm'} = 1;
	my @parts = (
		{ key  => 'first',      module => 'Fake::Part' },
		{ key  => 'second',     module => 'Fake::Part' },
		{ key  => 'broken',     module => 'Fake::Part', method => 'broken' },
		{ key  => 'empty',      module => 'Fake::Part', method => 'empty' },
		{ keys => [qw(one two)], module => 'Fake::Part', method => 'spread' },
	);

	my %report = ( skipped => [], errors => {} );
	my $tree   = $A->can('collect_parts')->(
		'fake', \@parts,
		os        => 'linux',
		first     => { only => 'first' },
		shared    => 'all',
		collected => \%report,
	);
	is( $tree, $report{fake}, 'tree put in the report' );
	is_deeply(
		$tree,
		{ first => ['first'], second => ['saw first'], one => 1, two => 2 },
		'parts by key, a later part seeing an earlier one, spread keys only'
	);
	is_deeply( $report{skipped}, [qw(fake.broken fake.empty)], 'skipped by path' );
	is_deeply( $report{errors},  { 'fake.broken' => 'boom' },  'error for the one that died' );
	is( $Fake::Part::called[0][1]{only}, 'first', 'part options given to the part' );
	is( $Fake::Part::called[1][1]{only}, undef,   'not to another' );
	ok( !exists( $Fake::Part::called[1][1]{first} ), 'nor the part options key' );
	is( $Fake::Part::called[1][1]{shared}, 'all',   'shared options given to each' );
	is( $Fake::Part::called[1][1]{os},     'linux', 'os too' );
	ok( !exists( $Fake::Part::called[0][1]{want} ), 'want not passed on' );

	@Fake::Part::called = ();
	%report             = ( skipped => [], errors => {} );
	$tree               = $A->can('collect_parts')->( 'fake', \@parts, want => ['fake.second'], collected => \%report );
	is_deeply( $tree, { second => ['first'] }, 'only the part wanted' );
	is( scalar(@Fake::Part::called), 1, 'and only it called' );

	%report = ( skipped => [], errors => {} );
	$A->can('collect_parts')->( 'fake', \@parts, want => ['fake.two'], collected => \%report );
	is_deeply( $report{fake}, { one => 1, two => 2 }, 'a spread part for one of its keys' );

	no warnings 'redefine';
	local *Fake::Part::spread = sub { return undef };
	%report = ( skipped => [], errors => {} );
	$A->can('collect_parts')->( 'fake', \@parts, want => ['fake.one'], collected => \%report );
	is_deeply( $report{skipped}, [qw(fake.one fake.two)], 'a spread part skipped by each key' );

	is_deeply(
		$A->can('collect_parts')->( 'fake', [ { key => 'first', module => 'Fake::Part' } ] ),
		{ first => ['first'] },
		'without a report'
	);
}

# an entry of @PARTS, filled in, or refused saying why
{
	my $part_entry = $A->can('part_entry');
	is_deeply(
		$part_entry->( { key => 'raid', module => 'Fake::Part' } ),
		{ key => 'raid', keys => ['raid'], module => 'Fake::Part', method => 'collect', oslvm => undef },
		'one key, the method by default'
	);
	my $how = sub { return {} };
	is_deeply(
		$part_entry->( { keys => [qw(one two)], module => 'Fake::Part', method => 'spread', oslvm => $how } ),
		{ key => undef, keys => [qw(one two)], module => 'Fake::Part', method => 'spread', oslvm => $how },
		'several keys, a method, and how it reaches an OSLVM'
	);
	foreach my $bad (
		[ [ raid => 'Fake::Part' ], qr/\Aa part is not a hash ref\n\z/ ],
		[ { key  => 'raid', keys => ['raid'], module => 'Fake::Part' }, qr/\Aa part has both key and keys\n\z/ ],
		[ { key  => 'raid.disks', module => 'Fake::Part' }, qr/\Aa part has a key not of letters, digits, and _\n\z/ ],
		[ { module => 'Fake::Part' },             qr/\Aa part has neither a key nor keys/ ],
		[ { keys   => [], module => 'Fake::Part' }, qr/\Aa part has neither a key nor keys/ ],
		[
			{ key => 'raid', module => 'Fake::Part', methd => 'inventory' },
			qr/\Apart raid has an unknown key "methd", only key, keys, module, method, and oslvm\n\z/
		],
		[ { key => 'raid' }, qr/\Apart raid has no module\n\z/ ],
		[ { key => 'raid', module => 'Fake::Part', method => '' },     qr/\Apart raid has a method not of letters/ ],
		[ { key => 'raid', module => 'Fake::Part', oslvm  => 'jail' }, qr/\Apart raid has an oslvm that is not a code ref\n\z/ ],
		)
	{
		ok( !eval { $part_entry->( $bad->[0] ); 1 }, 'refused' );
		like( $@, $bad->[1], 'saying why' );
	} ## end foreach my $bad (...)
	ok(
		!eval {
			$A->can('collect_parts')->( 'fake', [ { key => 'first', module => 'Fake::Part' }, ['second'] ] );
			1;
		},
		'collect_parts dies on a bad entry'
	);
}

# an area collected by the collect it inherits
{

	package Fake::Inherits;
	use parent -norequire, 'System::InvAndConf::Area';
	our @PARTS = (
		{ key => 'first',  module => 'Fake::Part' },
		{ key => 'broken', module => 'Fake::Part', method => 'broken' }
	);

	# doing more first, as Boot does
	package Fake::Overrides;
	use parent -norequire, 'System::InvAndConf::Area';
	our @PARTS = ( { key => 'first', module => 'Fake::Part' } );

	sub collect {
		my ( $class, %opts ) = @_;
		return undef if $opts{leave_out};
		return $class->SUPER::collect(%opts);
	}

	package main;

	$INC{$_} = 1 foreach qw(Fake/Inherits.pm Fake/Overrides.pm);
	is( $A->can('area_key')->('System::InvAndConf::Poudriere'), 'poudriere', 'an area named for its module' );

	@Fake::Part::called = ();
	my %report = ( skipped => [], errors => {} );
	is_deeply(
		Fake::Inherits->collect( os => 'linux', first => { only => 'first' }, collected => \%report ),
		{ first => ['first'] },
		'its parts collected'
	);
	is_deeply( $report{skipped}, ['inherits.broken'],             'under its key' );
	is_deeply( $report{errors},  { 'inherits.broken' => 'boom' }, 'with why' );
	is_deeply(
		$Fake::Part::called[0][1],
		{ os => 'linux', only => 'first', collected => \%report },
		'its options passed on'
	);
	is_deeply( Fake::Inherits->collect( want => ['inherits.broken'], skip => ['inherits.broken'] ),
		{}, 'want and skip as for collect_parts' );
	is( Fake::Overrides->collect( leave_out => 1 ), undef, 'an override doing more' );
	is_deeply( Fake::Overrides->collect, { first => ['first'] }, 'and then collecting as inherited' );
}

# the top level, by area
{

	package Fake::Area;
	our @called;

	sub collect {
		my ( $class, %opts ) = @_;
		push( @called, \%opts );
		return { opts => \%opts };
	}

	package Fake::Empty;
	sub collect { return undef }

	package Fake::Broken;

	sub collect {
		my ( $class, %opts ) = @_;
		$opts{collected}{broken} = { partial => 1 };
		die("boom\n");
	}

	package main;

	$INC{'Fake/Area.pm'}   = 1;
	$INC{'Fake/Empty.pm'}  = 1;
	$INC{'Fake/Broken.pm'} = 1;
	local @System::InvAndConf::AREAS = (
		[ services => 'Fake::Area' ],
		[ users    => 'Fake::Area' ],
		[ empty    => 'Fake::Empty' ],
		[ broken   => 'Fake::Broken' ],
	);

	my $report = $N->collect(
		os       => 'linux',
		want     => [qw(services users.local empty broken)],
		services => { target => 'host' },
		kernel   => '6.12',
	);
	is_deeply( [ sort( keys( %{$report} ) ) ], [qw(errors services skipped users)], 'areas collected' );
	is_deeply( $report->{skipped},             [qw(empty broken)],                  'undef and dying areas skipped' );
	is_deeply( $report->{errors},              { broken => 'boom' },                'error by area' );
	is( $Fake::Area::called[0]{target}, 'host', 'area options given to the area' );
	ok( !exists( $Fake::Area::called[1]{target} ),   'not to another' );
	ok( !exists( $Fake::Area::called[1]{services} ), 'nor the area options key' );
	is( $Fake::Area::called[1]{kernel},    '6.12',  'a non hash option given to each' );
	is( $Fake::Area::called[1]{collected}, $report, 'given the report' );
	is_deeply( $Fake::Area::called[1]{want}, [qw(services users.local empty broken)], 'given want' );

	@Fake::Area::called = ();
	$report             = $N->collect( os => 'linux', want => ['users'] );
	is_deeply( [ sort( keys( %{$report} ) ) ], [qw(errors skipped users)], 'only the area wanted' );
	is( scalar(@Fake::Area::called), 1, 'and only it called' );

	@Fake::Area::called = ();
	$report             = $N->collect( os => 'linux' );
	is( scalar(@Fake::Area::called), 2, 'every area without want' );
}

# cpu.totals from cpu.packages
{
	require System::InvAndConf::CPU::Inventory::CPUs;
	my $C        = 'System::InvAndConf::CPU::Inventory::CPUs';
	my $packages = [ { package_id => 0, cores => 4, threads => 8 }, { package_id => 1, cores => 4, threads => 8 } ];
	no warnings 'redefine';
	local *System::InvAndConf::CPU::Inventory::CPUs::collect = sub { return [ { package_id => 0, cores => 2 } ] };
	is_deeply(
		$C->collect_totals( collected => { cpu => { packages => $packages } } ),
		{ packages => 2, cores => 8, threads => 16 },
		'totals of cpu.packages in the report'
	);
	is( $C->collect_totals->{cores}, 2, 'collected if not in the report' );
	local *System::InvAndConf::CPU::Inventory::CPUs::collect = sub { return undef };
	is( $C->collect_totals, undef, 'undef if they can not be collected' );
}

# target is not taken flat
ok( !eval { $N->collect( os => 'linux', want => [], target => { jail => 'www' } ); 1 }, 'flat target dies' );
like( $@, qr/target must go under an area or part/, 'saying where it goes' );

# every area's entry point loads, collects, and the part based ones have parts that load
foreach my $area (@System::InvAndConf::AREAS) {
	my ( $key, $module ) = @{$area};
	( my $file = $module . '.pm' ) =~ s{::}{/}g;
	ok( eval { require $file; 1 } && $module->can('collect'), $key . ' area via ' . $module );
	no strict 'refs';
	foreach my $part ( @{ $module . '::PARTS' } ) {
		my $entry = System::InvAndConf::Area::part_entry($part);
		( my $part_file = $entry->{module} . '.pm' ) =~ s{::}{/}g;
		ok( eval { require $part_file; 1 } && $entry->{module}->can( $entry->{method} ),
			$key . '.' . join( ',', @{ $entry->{keys} } ) . ' via ' . $entry->{module} );
	}
} ## end foreach my $area (@System::InvAndConf::AREAS)

is_deeply(
	[ map { $_->{key} // $_->{keys}[0] } @System::InvAndConf::Storage::PARTS ],
	[
		qw(block_devices partitions filesystems pools volumes controllers raid enclosures san multipath mounts zfs swap)
	],
	'storage parts'
);

# every core part is as a part should be, its backends listed in its POD
foreach my $area_entry (@System::InvAndConf::AREAS) {
	my ( $key, $module ) = @{$area_entry};
	( my $file = $module . '.pm' ) =~ s{::}{/}g;
	require $file;
	no strict 'refs';
	foreach my $part_entry ( @{ $module . '::PARTS' } ) {
		my $part = System::InvAndConf::Area::part_entry($part_entry);
		is_deeply( [ part_problems( @{$part}{qw(module method)} ) ], [], $key . ' part ' . $part->{module} );
	}
} ## end foreach my $area_entry (@System::InvAndConf::AREAS)

# fields that change on their own, by report section
is_deeply(
	$N->volatile,
	{
		wireless_interfaces => [qw(signal tx_bitrate)],
		wireless_stations   => [qw(signal tx_bitrate rx_bitrate connected_time inactive_ms)],
		wireless_seen       => [qw(signal interface associated)],
		pci_devices         => [qw(link_speed link_speed_max link_width link_width_max)],
		pci_slots           => [qw(speed)],
		block_devices       => [qw(smart_passed bad_sectors wear available_spare power_on_hours data_written)],
	},
	'volatile by report section'
);
{

	package Fake::SectionsArea;
	our %SECTIONS = ( fake_rows => { fields => { name => 'text' }, key => ['name'], volatile => ['nope'] } );
}
{
	local $INC{'Fake/SectionsArea.pm'} = 1;
	local @System::InvAndConf::AREAS = ( [ fake => 'Fake::SectionsArea' ] );
	ok( !eval { $N->sections; 1 }, 'a section naming a field it lacks dies' );
	like( $@ // '', qr/section fake_rows whose volatile names "nope"/, 'saying why' );
}
{

	package Fake::PathArea;
	our %SECTIONS = ( fake_rows => { path => 'other.rows', fields => { name => 'text' }, key => ['name'] } );
}
{
	local $INC{'Fake/PathArea.pm'} = 1;
	local @System::InvAndConf::AREAS = ( [ fake => 'Fake::PathArea' ] );
	ok( !eval { $N->sections; 1 }, 'a section whose path is of another area dies' );
	like( $@ // '', qr/section fake_rows whose path other\.rows is not of the area/, 'saying why' );
}
is_deeply(
	[ grep { $_->[0] ne lc( ( split( /::/, $_->[1] ) )[-1] ) } @System::InvAndConf::AREAS ],
	[], 'every area here named for its module, the last part of it, lower cased'
);
is( scalar( keys( %{ $N->sections } ) ), 87, 'every section of the areas here' );
is_deeply(
	[ sort( grep { $N->sections->{$_}{transient} } keys( %{ $N->sections } ) ) ],
	[
		qw(arp bridge_fdb cpu_vulnerabilities network_neighbors time time_servers vulnerabilities wireless_seen wireless_stations)
	],
	'the sections whose rows come and go on their own'
);
is_deeply( $N->sections->{users}{index}, ['name'], 'what a section is looked up by' );
{

	package Fake::IndexArea;
	our %SECTIONS
		= ( fake_rows => { fields => { name => 'text' }, key => ['name'], index => [ 'name', [ 'name', 'nope' ] ] } );

	package Fake::IndexShape;
	our %SECTIONS = ( fake_rows => { fields => { name => 'text' }, key => ['name'], index => 'name' } );
}
{
	local @INC{qw(Fake/IndexArea.pm Fake/IndexShape.pm)} = ( 1, 1 );
	local @System::InvAndConf::AREAS = ( [ fake => 'Fake::IndexArea' ] );
	ok( !eval { $N->sections; 1 }, 'an index naming a field the section lacks dies' );
	like( $@ // '', qr/section fake_rows whose index names "nope"/, 'saying why' );
	local @System::InvAndConf::AREAS = ( [ fake => 'Fake::IndexShape' ] );
	ok( !eval { $N->sections; 1 }, 'an index that is not an array dies' );
	like( $@ // '', qr/whose index is not an array of field names, or arrays of them/, 'saying why' );
}

# what the areas add to system
{
	my $system = $N->sections->{system};
	is( $system->{path}, 'host.system', 'system, the row at its path' );
	is_deeply(
		[ map { $_->[0] } @{ $system->{from} } ],
		[
			qw(host.watchdog cpu.power cpu.totals cpu.virtualization memory.totals storage.swap kernel.crash_dumps kernel.taint
				packages.security packages.security.scanners.trivy packages.totals)
		],
		'and what is added to it, by area then path'
	);
	my ($totals) = grep { $_->[0] eq 'cpu.totals' } @{ $system->{from} };
	is_deeply(
		$totals->[1],
		{ packages => 'cpu_packages', cores => 'cpu_cores', threads => 'cpu_threads' },
		'each with its keys to their fields'
	);
	is( $system->{fields}{cpu_cores}, 'bigint', 'a field added, with its type' );
	is( $system->{fields}{os},        'str',    'its own fields kept' );
	ok( !exists( $System::InvAndConf::Host::SECTIONS{system}{fields}{cpu_cores} ),
		'the area\'s own definition left alone' );
}
{

	package Fake::SystemBase;
	our %SECTIONS = ( system => { single => 1, fields => { os => 'str' } } );

	package Fake::SystemTwice;
	our %SYSTEM = ( 'twice.totals' => { name => [ os => 'str' ] } );

	package Fake::SystemElsewhere;
	our %SYSTEM = ( 'other.totals' => { count => [ things => 'bigint' ] } );

	package Fake::SystemType;
	our %SYSTEM = ( 'type.totals' => { count => [ things => 'number' ] } );
}
{
	local @INC{qw(Fake/SystemBase.pm Fake/SystemTwice.pm Fake/SystemElsewhere.pm Fake/SystemType.pm)} = ( 1, 1, 1, 1 );
	foreach my $bad (
		[ twice     => 'Fake::SystemTwice', qr/adds twice\.totals to system with field os, which system already has/ ],
		[ elsewhere => 'Fake::SystemElsewhere', qr/adds other\.totals to system which is not a path of the area/ ],
		[ type      => 'Fake::SystemType', qr/adds type\.totals to system with field things of a type not one of/ ],
		)
	{
		local @System::InvAndConf::AREAS = ( [ host => 'Fake::SystemBase' ], [ $bad->[0] => $bad->[1] ] );
		ok( !eval { $N->sections; 1 }, $bad->[1] . ' dies' );
		like( $@ // '', $bad->[2], 'saying why' );
	} ## end foreach my $bad ( [ twice => 'Fake::SystemTwice'...])
	local @System::InvAndConf::AREAS = ( [ twice => 'Fake::SystemTwice' ] );
	ok( !eval { $N->sections; 1 }, 'adding to system without one dies' );
	like( $@ // '', qr/but there is no system section/, 'saying why' );
}

# every path of a section here starts with a part of its area, or for a
# area without parts, is in the area
{
	my %part_paths;
	foreach my $area_entry (@System::InvAndConf::AREAS) {
		my ( $key, $module ) = @{$area_entry};
		no strict 'refs';
		my @parts = @{ $module . '::PARTS' };
		$part_paths{$key} = 1 if !@parts;
		foreach my $part ( @parts, @{ $module . '::LATE_PARTS' } ) {
			$part_paths{ $key . '.' . $_ } = 1 foreach @{ System::InvAndConf::Area::part_entry($part)->{keys} };
		}
	}
	my $sections       = $N->sections;
	my @pathless_parts = grep {
		my $path = $sections->{$_}{path};
		my ( $area, $part ) = split( /\./, $path // '' );
		defined($path) && !$part_paths{$area} && !$part_paths{ $area . '.' . ( $part // '' ) }
	} sort( keys( %{$sections} ) );
	is_deeply( \@pathless_parts, [], 'section paths start with a part of their area' );
	is( $sections->{pci_devices}{path}, 'pci.devices', 'a path given' );
	is( $sections->{audit}{path},       'audit',       'a path that is an area without parts, its one row' );
}
is_deeply( $N->sections->{cpus}{key}, ['package_id'], 'with its key, the fields telling its rows apart' );
ok( !$N->sections->{cpus}{under_areas}, 'and not of an area from another distro' );
is_deeply( [ grep { ref( $N->sections->{$_}{key} ) ne 'ARRAY' } sort( keys( %{ $N->sections } ) ) ], ['system'],
	'every key data, but for system, the one row' );

# the key of a row
{
	my $sections = $N->sections;
	my $key      = sub { return $N->row_key( $_[0], $sections->{ $_[0] }, $_[1] ) };
	is( $key->( 'packages', { name => 'curl', arch => 'amd64' } ), 'packages|curl|amd64', 'a key, the section then its fields' );
	is( $key->( 'packages', { name => 'curl' } ),                    'packages|curl|',      'a field the row lacks, empty' );
	is( $key->( 'time',     { timezone => 'UTC' } ),                 'time',                'a section of only ever one row' );
	is( $key->( 'arp', { interface => 'em0', family => 'inet6', address => 'FE80::1' } ), 'arp|em0|inet6|fe80::1', 'lower cased' );
	is( $key->( 'block_devices', { wwn => '5000C5', serial => 'S4EW', name => 'da0' } ), 'block_devices|5000C5', 'the first alternative had' );
	is( $key->( 'block_devices', { serial => 'S4EW', name => 'da0' } ), 'block_devices|S4EW', 'else the next' );
	is( $key->( 'block_devices', {} ),                                  'block_devices|',     'or none of them' );
	is(
		$key->( 'usb_devices', { vendor_id => '8086', product_id => '0001', serial => 'X1', name => 'ugen0.2' } ),
		'usb_devices|8086:0001:X1', 'fields used together, joined by a colon'
	);
	is( $key->( 'usb_devices', { vendor_id => '8086', name => 'ugen0.2' } ), 'usb_devices|ugen0.2', 'only if the row has all of them' );
	is( $key->( 'fstab', { kind => 'swap',  device     => '/dev/ada0p3' } ),                  'fstab|swap|/dev/ada0p3', 'swap by its device' );
	is( $key->( 'fstab', { kind => 'mount', mountpoint => '/srv', device => '/dev/ada1p1' } ), 'fstab|mount|/srv',       'a mount by where' );
	is( $key->( 'users', { name => [ 'not', 'a', 'name' ] } ), 'users|', 'a value that is an array, empty' );
	is_deeply( $N->key_fields( $sections->{packages} ), [qw(name arch)], 'key_fields, the fields a key names' );
	is_deeply(
		$N->key_fields( $sections->{usb_devices} ),
		[qw(port_path vendor_id product_id serial name)],
		'its alternatives included, each once'
	);
	is_deeply( [ $N->key_fields( $sections->{time} ), $N->key_fields( $sections->{system} ) ], [ [], [] ], 'none for a section of one row' );
}
{

	package Fake::KeyArea;
	our %SECTIONS = ( fake_rows => { fields => { name => 'text' }, key => [ [ 'name', [qw(name nope)] ] ] } );

	package Fake::KeyShape;
	our %SECTIONS = ( fake_rows => { fields => { name => 'text' }, key => [ [] ] } );

	package Fake::KeySub;
	our %SECTIONS = ( fake_rows => { fields => { name => 'text' }, key => sub { return 'x' } } );
}
{
	local @INC{qw(Fake/KeyArea.pm Fake/KeyShape.pm Fake/KeySub.pm)} = ( 1, 1, 1 );
	foreach my $bad (
		[ 'Fake::KeyArea',  qr/section fake_rows whose key names "nope"/,   'a key alternative naming a field the section lacks' ],
		[ 'Fake::KeyShape', qr/section fake_rows without a key, an array of/, 'a key part with no alternatives' ],
		[ 'Fake::KeySub',   qr/section fake_rows without a key, an array of/, 'a key that is a sub' ],
		)
	{
		local @System::InvAndConf::AREAS = ( [ fake => $bad->[0] ] );
		ok( !eval { $N->sections; 1 }, $bad->[2] . ' dies' );
		like( $@ // '', $bad->[1], 'saying why' );
	}
}

# inside OSLVMs, by what says how it reaches one
{

	# a part reaching running jails
	package Fake::OSLVMPart;
	our @asked;

	sub oslvm_options {
		my ( $class, $oslvm ) = @_;
		return undef if !$oslvm->{running} || $oslvm->{kind} ne 'jail';
		return { jail => $oslvm->{name} };
	}

	sub collect {
		my ( $class, %opts ) = @_;
		push( @asked, \%opts );
		die("jexec failed\n") if ( $opts{jail} // '' ) eq 'db';
		return [ { port => 80, jail => $opts{jail} } ];
	}

	# a part that does not reach any
	package Fake::HostPart;
	sub collect { return ['host only'] }

	package Fake::OSLVMParts;
	our @PARTS = ( { key => 'listening', module => 'Fake::OSLVMPart' }, { key => 'routes', module => 'Fake::HostPart' } );

	sub collect {
		my ( $class, %opts ) = @_;
		return System::InvAndConf::Area::collect_parts( 'network', \@PARTS, %opts );
	}

	# an area without parts, reaching any running OSLVM
	package Fake::OSLVMWhole;

	sub oslvm_options {
		my ( $class, $oslvm ) = @_;
		return $oslvm->{running} ? { target => { name => $oslvm->{name} } } : undef;
	}

	sub collect {
		my ( $class, %opts ) = @_;
		return undef if defined( $opts{target} ) && $opts{target}{name} eq 'build';
		return { users => [ { name => 'root', in => defined( $opts{target} ) ? $opts{target}{name} : 'host' } ] };
	}

	package Fake::OSLVMs;

	sub collect {
		return {
			oslvms => [
				{ kind => 'jail', name => 'www',   running => 1 },
				{ kind => 'jail', name => 'db',    running => 1 },
				{ kind => 'jail', name => 'old',   running => 0 },
				{ kind => 'lxc',  name => 'build', running => 1 },
				{ kind => 'lxc',  name => undef,   running => 1 },
			]
		};
	} ## end sub collect
}
{
	local @INC{qw(Fake/OSLVMPart.pm Fake/HostPart.pm Fake/OSLVMParts.pm Fake/OSLVMWhole.pm Fake/OSLVMs.pm)} = (1) x 5;
	local @System::InvAndConf::AREAS
		= ( [ virtualization => 'Fake::OSLVMs' ], [ network => 'Fake::OSLVMParts' ], [ users => 'Fake::OSLVMWhole' ] );

	my $report = $N->collect( os => 'linux' );
	ok( !exists( $report->{oslvm} ), 'nothing collected inside OSLVMs unless asked' );

	@Fake::OSLVMPart::asked = ();
	$report = $N->collect( os => 'linux', oslvms => [qw(network users)], network => { only => 'host' } );
	is_deeply( $report->{network}{listening}, [ { port => 80, jail => undef } ], 'the host still collected' );
	is_deeply(
		[ sort( keys( %{ $report->{oslvm} } ) ) ],
		[qw(jail/db jail/old jail/www lxc/build)],
		'a tree for each named'
	);
	is_deeply(
		$report->{oslvm}{'jail/www'},
		{
			network => { listening => [ { port => 80,     jail => 'www' } ] },
			users   => { users     => [ { name => 'root', in   => 'www' } ] },
			skipped => [],
			errors  => {}
		},
		'an OSLVM its parts reach, as the report is laid out, less the parts that reach none'
	);
	is_deeply(
		$report->{oslvm}{'jail/db'},
		{
			network => {},
			users   => { users => [ { name => 'root', in => 'db' } ] },
			skipped => ['network.listening'],
			errors  => { 'network.listening' => 'jexec failed' }
		},
		'a part failing there, skipped in its tree, with why'
	);
	is_deeply( $report->{oslvm}{'jail/old'}, { skipped => [], errors => {} }, 'one not reached by any, nothing' );
	is_deeply(
		$report->{oslvm}{'lxc/build'},
		{ skipped => ['users'], errors => {} },
		'an area without parts giving nothing there, skipped'
	);
	is_deeply( $report->{skipped}, [], 'none of it skipped for the host' );
	is( $Fake::OSLVMPart::asked[1]{os}, 'linux', 'shared options given there' );
	ok( !exists( $Fake::OSLVMPart::asked[1]{only} ), 'but not those of an area' );

	$report = $N->collect( os => 'linux', oslvms => ['users'] );
	ok( !exists( $report->{oslvm}{'jail/www'}{network} ), 'only the paths asked for' );

	$report = $N->collect( os => 'linux', want => ['network'], oslvms => ['network'] );
	ok( !exists( $report->{oslvm} ), 'no OSLVMs collected, so nothing known of any' );
	is( $N->collect_oslvms( {}, want => ['network'] ), undef, 'as collect_oslvms says' );
}

# inside OSLVMs, what does not load, as it can not be known if it reaches one
{

	package Fake::BrokenParts;
	our @PARTS
		= ( { key => 'listening', module => 'Fake::OSLVMPart' }, { key => 'routes', module => 'Fake::NoSuchPart' } );

	package Fake::BadEntries;
	our @PARTS = ( { key => 'fine', module => 'Fake::OSLVMPart' }, { module => 'Fake::OSLVMPart' } );

	package main;
}
{
	local @INC{qw(Fake/OSLVMPart.pm Fake/BrokenParts.pm Fake/BadEntries.pm)} = (1) x 3;
	local @System::InvAndConf::AREAS
		= ( [ network => 'Fake::BrokenParts' ], [ gone => 'Fake::NoSuchArea' ], [ bad => 'Fake::BadEntries' ], );
	my $report = { virtualization => { oslvms => [ { kind => 'jail', name => 'www', running => 1 } ] } };

	my $tree = $N->collect_oslvms($report)->{'jail/www'};
	is_deeply( $tree->{network}, { listening => [ { port => 80, jail => 'www' } ] }, 'the parts that load still read' );
	is_deeply( $tree->{skipped}, [qw(network.routes gone bad)], 'those that do not, skipped there' );
	like( $tree->{errors}{'network.routes'}, qr/\ACan't locate Fake\/NoSuchPart\.pm in \@INC/, 'a part, with why' );
	like( $tree->{errors}{gone},             qr/\ACan't locate Fake\/NoSuchArea\.pm in \@INC/, 'an area, with why' );
	like( $tree->{errors}{bad}, qr/\Aa part has neither a key nor keys/, 'a bad entry failing its whole area' );
	ok( !exists( $tree->{bad} ), 'so none of it read' );

	is_deeply( $N->collect_oslvms( $report, want => ['network.listening'] )->{'jail/www'}{skipped},
		[], 'not when not wanted' );
	is_deeply( $N->collect_oslvms( $report, skip => [qw(network.routes gone bad)] )->{'jail/www'}{skipped},
		[], 'nor when skipped' );

}
{
	# the host not asked for one, so only said inside the OSLVMs
	local @INC{qw(Fake/OSLVMs.pm)} = (1);
	local @System::InvAndConf::AREAS = ( [ virtualization => 'Fake::OSLVMs' ], [ gone => 'Fake::NoSuchArea' ] );
	my $report = $N->collect( want => ['virtualization'], oslvms => ['gone'] );
	is_deeply( $report->{skipped}, [], 'not said for the host' );
	is_deeply(
		[ map { $report->{oslvm}{$_}{skipped} } sort( keys( %{ $report->{oslvm} } ) ) ],
		[ ( ['gone'] ) x 4 ],
		'but inside each OSLVM'
	);
}
# what is left out, on the host, inside OSLVMs, and of the late parts
ok( $A->can('skipped')->( ['storage.san'],  'storage.san' ),    'the path left out' );
ok( $A->can('skipped')->( ['storage.san'],  'storage.san.fc' ), 'what is in it' );
ok( !$A->can('skipped')->( ['storage.san'], 'storage' ),        'not what it is in' );
ok( !$A->can('skipped')->( ['storage.san'], 'storage.sanity' ), 'nor one starting the same' );
ok( !$A->can('skipped')->( undef, 'storage' ), 'nothing left out' );
{
	local @INC{qw(Fake/OSLVMPart.pm Fake/HostPart.pm Fake/LatePart.pm Fake/OSLVMWhole.pm Fake/OSLVMs.pm)} = (1) x 5;

	package Fake::SkipArea;
	our @PARTS = (
		{ key => 'listening', module => 'Fake::OSLVMPart' },
		{ key => 'routes', module => 'Fake::HostPart' },
		{ keys => [qw(one two)], module => 'Fake::Part', method => 'spread' }
	);
	our @LATE_PARTS = ( { key => 'summary', module => 'Fake::LatePart', method => 'summary' } );

	sub collect {
		my ( $class, %opts ) = @_;
		return System::InvAndConf::Area::collect_parts( 'network', \@PARTS, %opts );
	}

	package main;
	local $INC{'Fake/SkipArea.pm'} = 1;
	local @System::InvAndConf::AREAS
		= ( [ virtualization => 'Fake::OSLVMs' ], [ network => 'Fake::SkipArea' ], [ users => 'Fake::OSLVMWhole' ] );

	@Fake::OSLVMPart::asked = ();
	my $report = $N->collect( os => 'linux', oslvms => [qw(network users)],
		skip => [qw(network.listening network.two users)] );
	is_deeply(
		[ sort( keys( %{ $report->{network} } ) ) ],
		[qw(one routes summary)],
		'parts left out, one of several included'
	);
	ok( !exists( $report->{users} ), 'an area left out' );
	is_deeply( $report->{skipped},           [], 'none of it skipped, as it was not tried' );
	is_deeply( $report->{oslvm}{'jail/www'}, { skipped => [], errors => {} }, 'nor collected inside OSLVMs' );
	is( scalar(@Fake::OSLVMPart::asked), 0, 'the part never called' );
	is_deeply(
		$Fake::LatePart::given[-1]{skip},
		[qw(network.listening network.two users)],
		'what is left out given to the parts'
	);

	$report = $N->collect( os => 'linux', skip => ['network.summary'] );
	ok( !exists( $report->{network}{summary} ) && exists( $report->{network}{listening} ), 'a late part left out' );
	$report = $N->collect( os => 'linux', want => ['network'], skip => ['network'] );
	ok( !exists( $report->{network} ), 'left out even if wanted' );
}

# the late parts, collected after the areas and the OSLVMs, given all of it
{

	package Fake::LatePart;
	our @given;

	sub summary {
		my ( $class, %opts ) = @_;
		push( @given, \%opts );
		die("no processes\n") if $opts{fail};
		# adds to the rows of another part, on the host and in each OSLVM
		my @trees = ( $opts{collected}, values( %{ $opts{collected}{oslvm} // {} } ) );
		foreach my $listening ( grep { defined($_) }
			map { System::InvAndConf::Area::found( $_, 'network.listening' ) } @trees )
		{
			$_->{seen} = 1 foreach @{$listening};
		}
		return {
			oslvms => scalar( keys( %{ $opts{collected}{oslvm} // {} } ) ),
			users  => defined( $opts{collected}{users} ) ? 1 : 0
		};
	} ## end sub summary

	package Fake::LateArea;
	our @PARTS      = ( { key => 'listening', module => 'Fake::OSLVMPart' } );
	our @LATE_PARTS = ( { key => 'summary', module => 'Fake::LatePart', method => 'summary' } );

	sub collect {
		my ( $class, %opts ) = @_;
		return System::InvAndConf::Area::collect_parts( 'network', \@PARTS, %opts );
	}
}
{
	local @INC{qw(Fake/OSLVMPart.pm Fake/LatePart.pm Fake/LateArea.pm Fake/OSLVMWhole.pm Fake/OSLVMs.pm)} = (1) x 5;
	local @System::InvAndConf::AREAS
		= ( [ virtualization => 'Fake::OSLVMs' ], [ network => 'Fake::LateArea' ], [ users => 'Fake::OSLVMWhole' ] );

	@Fake::LatePart::given = ();
	my $report
		= $N->collect( os => 'linux', oslvms => ['network'], network => { summary => { only => 'it' }, depth => 2 } );
	is_deeply(
		$report->{network}{summary},
		{ oslvms => 4, users => 1 },
		'a late part, in its area\'s tree, given the areas after its own and the OSLVMs'
	);
	is( $report->{network}{listening}[0]{seen},                    1, 'adding to the rows of another part' );
	is( $report->{oslvm}{'jail/www'}{network}{listening}[0]{seen}, 1, 'and of an OSLVM\'s tree' );
	is_deeply( $Fake::LatePart::given[0]{oslvms}, ['network'], 'given the paths asked for inside OSLVMs' );
	is_deeply(
		[ @{ $Fake::LatePart::given[0] }{qw(os depth only)} ],
		[ 'linux', 2, 'it' ],
		'and the options of all, its area, and itself'
	);

	$report = $N->collect( os => 'linux', network => { summary => { fail => 1 } } );
	is_deeply( $report->{skipped}, ['network.summary'],                     'one failing is skipped by its path' );
	is_deeply( $report->{errors},  { 'network.summary' => 'no processes' }, 'with why' );
	ok( exists( $report->{network}{listening} ), 'the rest of its area still there' );

	@Fake::LatePart::given = ();
	$report                = $N->collect( os => 'linux', want => ['network.listening'] );
	is( scalar(@Fake::LatePart::given), 0, 'not collected unless wanted' );
	$report = $N->collect( os => 'linux', want => ['users'] );
	is( scalar(@Fake::LatePart::given), 0, 'nor for an area that was not' );
	ok( !exists( $report->{network} ), 'which is left out' );

	# options for inside OSLVMs
	@Fake::OSLVMPart::asked = ();
	$N->collect( os => 'linux', oslvms => ['network.listening'], oslvm => { network => { inside => 'only' } } );
	is_deeply(
		[ map { $_->{inside} } @Fake::OSLVMPart::asked ],
		[ undef, 'only', 'only' ],
		'the options of an area inside OSLVMs, given there and not to the host'
	);
}
{

	package Fake::Oslvm;
	our %AREA = ();
}
{
	local $INC{'Fake/Oslvm.pm'} = 1;
	ok( !eval { $N->register_area('Fake::Oslvm'); 1 }, 'an area named a key of the report dies' );
	like( $@ // '', qr/area oslvm of Fake::Oslvm is a key the report has of its own/, 'saying why' );
}

# what a report says it was made by
{
	my $versions = $N->versions;
	is( $versions->{library}, $System::InvAndConf::VERSION, 'the version of the library' );
	is_deeply(
		[ sort( keys( %{ $versions->{areas} } ) ) ],
		[ sort( map { $_->{key} } @{ $N->areas } ) ],
		'a version for each area'
	);
	is( $versions->{areas}{cpu}, $System::InvAndConf::CPU::VERSION, 'that of its entry point' );
	is_deeply(
		[ sort( keys( %{ $versions->{sections} } ) ) ],
		[ sort( keys( %{ $N->sections } ) ) ],
		'a digest for each section'
	);
	my %cpus = %{ $N->sections->{cpus} };
	like( $versions->{sections}{cpus}, qr/\A[0-9a-f]{16}\z/, '16 hex characters' );
	is( $N->section_digest( \%cpus ), $versions->{sections}{cpus}, 'the same for the same definition' );
	is( $N->section_digest( { %cpus, find => ['model'], volatile => ['model'], max => 2, index => [] } ),
		$versions->{sections}{cpus}, 'and for one differing in what is not of a row' );
	isnt( $N->section_digest( { %cpus, fields => { %{ $cpus{fields} }, added => 'text' } } ),
		$versions->{sections}{cpus}, 'but not with another field' );
	isnt( $N->section_digest( { %cpus, fields => { %{ $cpus{fields} }, model => 'bigint' } } ),
		$versions->{sections}{cpus}, 'a field of another type' );
	isnt( $N->section_digest( { %cpus, key => [ [qw(package_id model)] ] } ),
		$versions->{sections}{cpus}, 'another key' );
	isnt( $N->section_digest( { %cpus, key_lc => 1 } ), $versions->{sections}{cpus}, 'or a key lower cased' );
	my $renamed = { %cpus, fields => { %{ $cpus{fields} }, model => { type => $cpus{fields}{model}, was => 'name' } } };
	is( $N->section_digest($renamed), $versions->{sections}{cpus}, 'a field saying what it was is the same' );
}

# sections are kept till the areas change
{
	is( $N->sections, $N->sections, 'the same hash while the areas are the same' );
	my $before = $N->sections;
	{

		package Fake::Cached;
		our %AREA     = ();
		our %SECTIONS = ( cached_rows => { path => 'cached.rows', key => ['name'], unreported => ['pid'] } );
		sub collect { return {} }
	}
	local $INC{'Fake/Cached.pm'} = 1;
	{
		local @System::InvAndConf::AREAS = @System::InvAndConf::AREAS;
		$N->register_area('Fake::Cached');
		is_deeply( $N->sections->{cached_rows}{unreported}, ['pid'], 'worked out again with an area more' );
	}
	ok( !exists( $N->sections->{cached_rows} ), 'and with it gone' );
	is_deeply( $N->sections, $before, 'as it was' );

	local @System::InvAndConf::AREAS = @System::InvAndConf::AREAS;
	local $Fake::Cached::SECTIONS{cached_rows}
		= { path => 'cached.rows', key => ['name'], fields => { name => 'text' }, unreported => ['name'] };
	ok( !eval { $N->register_area('Fake::Cached'); 1 }, 'unreported naming a field dies' );
	like( $@ // '', qr/whose unreported names "name", which is one of its fields/, 'saying why' );
	$Fake::Cached::SECTIONS{cached_rows} = { path => 'cached.rows', key => ['name'], unreported => 'pid' };
	ok( !eval { $N->register_area('Fake::Cached'); 1 }, 'unreported that is not an array dies' );
}

# partial, where rows are read from, and the list of those not read
{
	package Fake::Partial;
	our %SECTIONS;
}
{
	local $INC{'Fake/Partial.pm'} = 1;
	local @System::InvAndConf::AREAS = ( [ fake => 'Fake::Partial' ] );
	my %base = ( path => 'fake.rows', key => [qw(source name)], fields => { source => 'text', name => 'text' } );
	# the sections worked out again, as they are kept while the areas are the same
	my $forget = sub {
		local @System::InvAndConf::AREAS = ();
		$N->sections;
	};
	local %Fake::Partial::SECTIONS = ( fake_rows => { %base, partial => { by => 'source', path => 'fake.unread' } } );
	is_deeply( $N->sections->{fake_rows}{partial}, { by => 'source', path => 'fake.unread' }, 'partial' );
	foreach my $case (
		[ { by => 'nope', path => 'fake.unread' },            qr/whose partial by names "nope"/, 'by not a field' ],
		[ { by => 'source' },                                 qr/whose partial is not a hash/,   'no path' ],
		[ { by => 'source', path => 'unread' },               qr/whose partial is not a hash/,   'path not a path' ],
		[ { by => 'source', path => 'fake.unread', x => 1 }, qr/whose partial is not a hash/,   'something else' ],
		[ 'source',                                           qr/whose partial is not a hash/,   'not a hash' ],
		)
	{
		my ( $partial, $why, $name ) = @{$case};
		local %Fake::Partial::SECTIONS = ( fake_rows => { %base, partial => $partial } );
		$forget->();
		ok( !eval { $N->sections; 1 }, 'partial, ' . $name . ', dies' );
		like( $@ // '', $why, 'saying why' );
	}
	local %Fake::Partial::SECTIONS
		= ( fake_rows => { path => 'fake.rows', key => ['name'], partial => { by => 'name', path => 'fake.unread' } } );
	$forget->();
	ok( !eval { $N->sections; 1 }, 'partial without fields dies' );
}
is_deeply(
	[ map { $N->sections->{$_}{partial} } qw(raid_controllers raid_volumes raid_disks) ],
	[ ( { by => 'controller', path => 'storage.raid.unread' } ) x 3 ],
	'RAID rows are partial by controller'
);

done_testing;
