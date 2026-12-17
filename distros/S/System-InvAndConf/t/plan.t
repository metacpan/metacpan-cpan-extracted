#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use Test::More;
use System::InvAndConf;
use File::Path               qw(make_path);
use File::Slurp              qw(write_file);
use File::Temp               qw(tempdir);
use System::InvAndConf::Test qw(unit_ok);

my $N = 'System::InvAndConf';

# every core unit's module has what a unit needs
foreach my $entry ( @{ $N->config_units } ) {
	my ( $unit, $module ) = @{$entry}{qw(key module)};
	unit_ok( $module, $unit . ' via ' . $module );
}

# where an entry goes
my $position = System::InvAndConf->can('_position');
my @list     = qw(kernel zfs mounts services);
is( $position->( \@list, 'new', {} ),                                              4, 'at the end by default' );
is( $position->( \@list, 'new', { after => ['zfs'] } ),                            4, 'after alone, at the end' );
is( $position->( \@list, 'new', { before => [qw(services mounts)] } ),             2, 'before the first it must' );
is( $position->( \@list, 'new', { after => ['zfs'], before => ['services'] } ),    3, 'between' );
is( $position->( \@list, 'new', { after => ['missing'], before => ['missing'] } ), 4, 'names not there left out' );
ok( !eval { $position->( \@list, 'new', { after => ['services'], before => ['zfs'] } ); 1 }, 'both not met dies' );
like( $@, qr/new can not go after services/, 'saying why' );

# the order units go in
my $order = sub { return [ map { $_->{key} } @{ System::InvAndConf->can('_order_units')->(@_) } ] };
is_deeply( $order->( [ { key => 'a' }, { key => 'b' }, { key => 'c' } ] ), [qw(a b c)], 'as given by default' );
is_deeply( $order->( [ { key => 'a', after => ['c'] }, { key => 'b' }, { key => 'c' } ] ),
	[qw(b c a)], 'after another' );
is_deeply( $order->( [ { key => 'a', needs => ['c'] }, { key => 'b' }, { key => 'c' } ] ),
	[qw(b c a)], 'after one it needs' );
is_deeply( $order->( [ { key => 'a' }, { key => 'b' }, { key => 'c', before => ['a'] } ] ),
	[qw(b c a)], 'before another, only keeping it ahead of that one' );
is_deeply( $order->( [ { key => 'a', after => ['c'] }, { key => 'b', after => ['c'] }, { key => 'c' } ] ),
	[qw(c a b)], 'those free at once as given' );
is_deeply( $order->( [ { key => 'a', after => ['missing'], before => ['missing'], needs => ['missing'] } ] ),
	['a'], 'names not there left out' );
ok( !eval { $order->( [ { key => 'a', after => ['b'] }, { key => 'b', needs => ['a'] }, { key => 'c', after => ['b'] } ] ); 1 },
	'units waiting on each other die' );
like( $@, qr/\Aconfig units a, b, and c can not be placed, as each waits on another of them\n\z/, 'naming those left' );
ok( !eval { $order->( [ { key => 'a', after => ['a'] } ] ); 1 }, 'one after itself dies' );

# fake units, recording what they were given
{

	package Fake::Unit;
	our @planned;
	our @applied;
	our %fail;

	sub plan {
		my ( $class, %opts ) = @_;
		my $unit = $opts{config}{name};
		push( @planned, [ $unit, { %opts, planned => { %{ $opts{planned} } } } ] );
		die("bad config\n") if $opts{config}{die};
		return { unit => $unit };
	}

	sub apply {
		my ( $class, $plan, %opts ) = @_;
		push( @applied, [ $plan->{unit}, \%opts ] );
		die("apply died\n") if $fail{ $plan->{unit} } && $fail{ $plan->{unit} } eq 'die';
		return { ok => ( $fail{ $plan->{unit} } ? 0 : 1 ) };
	}

	# needing first, so not applied if it fails, but only placed after
	# second and before third, so applied if either fails
	package Fake::Plugin;
	our %AREA = (
		before  => ['second'],
		configs =>
			[ { key => 'plugin', module => 'Fake::Unit', needs => ['first'], after => ['second'], before => ['third'] } ],
	);
	sub collect { return { here => 1 } }

	package Fake::Plain;
	sub collect { return { plain => 1 } }

	# the areas of the units here, the order they go in by them
	package Fake::First;
	our @ISA  = ('Fake::Plain');
	our %AREA = ( configs => [ { key => 'first', module => 'Fake::Unit' } ] );

	package Fake::Second;
	our @ISA  = ('Fake::Plain');
	our %AREA = ( configs => [ { key => 'second', module => 'Fake::Unit' } ] );

	package Fake::Third;
	our @ISA  = ('Fake::Plain');
	our %AREA = (
		configs => [
			{ key => 'third',  module => 'Fake::Unit', needs => ['second'] },
			{ key => 'fourth', module => 'Fake::Unit' },
		],
	);

	# units waiting on each other
	package Fake::Cycle;
	our %AREA = (
		configs => [
			{ key => 'cycle_a', module => 'Fake::Unit', after => ['cycle_b'] },
			{ key => 'cycle_b', module => 'Fake::Unit', needs => ['cycle_a'] },
		],
	);

	# a name that can not be an area's
	package Fake::Bad_Name;
	our %AREA = ();

	# as areas gave them before
	package Fake::OldKey;
	our %AREA = ( key => 'oldkey' );

	package Fake::OldSections;
	our %AREA = ( sections => [ [ jails => 'jails', { key => ['name'] } ] ] );

	package Fake::Taken;
	our %AREA = ( configs => [ { key => 'first', module => 'Fake::Unit' } ] );

	package Fake::Reserved;
	our %AREA = ( configs => [ { key => 'dry_run', module => 'Fake::Unit' } ] );

	package Fake::Sections;
	our %AREA     = ();
	our %SECTIONS = ( sections_jails => { path => 'sections.jails.active', key => [qw(host name)], find => ['ip'] } );
	sub collect { return {} }

	package Fake::BadSections;
	our %AREA = ();
	our %SECTIONS;

	package Fake::Clash;
	our %AREA = ( after => ['third'], before => ['first'] );

	# named as Fake::Plugin is
	package Other::Plugin;
	our %AREA = ();

	# an area here with a section named as if of another
	package Fake::Holder;
	our %SECTIONS = ( badsections_held => { key => ['a'] } );

	package main;
}
$INC{$_} = 1 foreach qw(Fake/Unit.pm Fake/Plugin.pm Fake/Plain.pm Fake/Bad_Name.pm Fake/OldKey.pm Fake/OldSections.pm
	Fake/Taken.pm Fake/Reserved.pm Fake/Clash.pm Fake/Sections.pm Fake/BadSections.pm Other/Plugin.pm Fake/Holder.pm
	Fake/First.pm Fake/Second.pm Fake/Third.pm Fake/Cycle.pm);

{
	local @System::InvAndConf::AREAS
		= ( [ first => 'Fake::First' ], [ second => 'Fake::Second' ], [ third => 'Fake::Third' ], );
	is_deeply( [ map { $_->{key} } @{ $N->config_units } ], [qw(first second third fourth)], 'units of the areas' );

	# registering
	ok( !eval { $N->register_area('Fake::Bad_Name'); 1 }, 'a module whose name can not be an area\'s dies' );
	like( $@, qr/can not be an area, as bad_name, its name, is not letters and digits/, 'saying why' );
	ok( !eval { $N->register_area('Fake::OldKey'); 1 }, 'a key in %AREA dies' );
	like(
		$@,
		qr/has a key in its %AREA, but an area is now named for its module, here oldkey/,
		'saying what it is named'
	);
	ok( !eval { $N->register_area('Fake::OldSections'); 1 }, 'sections in %AREA die' );
	like( $@, qr/has sections in its %AREA, which now go in its %SECTIONS/, 'saying where they go' );
	ok( !eval { $N->register_area('Fake::Taken'); 1 }, 'a unit taken dies' );
	like( $@, qr/Fake::Taken has config unit first, which first already gives/, 'saying which' );
	is( scalar(@System::InvAndConf::AREAS), 3, 'and its area not added' );
	ok( !eval { $N->register_area('Fake::Cycle'); 1 }, 'units that can not be placed die' );
	like( $@, qr/config units cycle_a and cycle_b can not be placed/, 'saying which' );
	is( scalar(@System::InvAndConf::AREAS), 3, 'and their area not added' );
	ok( !eval { $N->register_area('Fake::Reserved'); 1 }, 'a unit named an option dies' );
	ok( !eval { $N->register_area('Fake::Clash');    1 }, 'order not met dies' );
	ok( !eval { $N->register_area('not a module');   1 }, 'not a module name dies' );
	ok( !eval { $N->register_area('Fake::Missing');  1 }, 'a module not there dies' );

	# sections, each named for the area, at a path of it
	my $path = 'badsections.jails';
	foreach my $bad (
		[
			{ badsections_x => { path => 'other.jails', key => ['a'] } },
			qr/section badsections_x without a path of the area/,
			'a path of another area'
		],
		[ { badsections_x => { key => ['a'] } }, qr/section badsections_x without a path of the area/, 'no path' ],
		[
			{ x => { path => $path, key => ['a'] } },
			qr/section x not named badsections_ and more/,
			'a name not of the area'
		],
		[
			{ badsections_X => { path => $path, key => ['a'] } },
			qr/section badsections_X not named badsections_/,
			'a name not lower case'
		],
		[ { badsections_x => { path => $path } }, qr/section badsections_x without a key/, 'no key' ],
		[
			{ badsections_x => { path => $path, key => ['a'], find => 'ip' } },
			qr/section badsections_x whose find is not/,
			'a find not an array'
		],
		[
			{ 'badsections_' . 'x' x 50 => { path => $path, key => ['a'] } },
			qr/longer than 47 characters/,
			'a name too long'
		],
		[
			{ badsections_x => { path => $path, key => ['a'], fields => { a => 'nope' } } },
			qr/field "a" of a type not one of/,
			'an unknown type'
		],
		[
			{ badsections_x => { path => $path, key => ['a'], fields => { a => 'text', mtime => 'text' } } },
			qr/field "mtime", the name of a column/,
			'a standard column'
		],
		[
			{ badsections_x => { path => $path, key => ['a'], fields => { a => 'text', B => 'text' } } },
			qr/field "B", not lowercase/,
			'a field not lower case'
		],
		[
			{ badsections_x => { path => $path, key => ['b'], fields => { a => 'text' } } },
			qr/whose key names "b", not one of its fields/,
			'a key not a field'
		],
		[
			{ badsections_x => { path => $path, key => ['a'], history => { mode => 'none' } } },
			qr/with history but no fields/,
			'history without fields'
		],
		[
			{
				badsections_x => {
					path     => $path,
					key      => ['a'],
					fields   => { a => 'text', b => 'bigint' },
					volatile => ['b'],
					history  => { track => ['b'] }
				}
			},
			qr/tracks "b" in history but calls it volatile/,
			'tracking a volatile field'
		],
		[
			{
				badsections_x => {
					path    => $path,
					key     => ['a'],
					fields  => { a      => 'text' },
					history => { ignore => ['a'], track => ['a'] }
				}
			},
			qr/both ignore and track/,
			'ignore and track'
		],
		[
			{
				badsections_x =>
					{ path => $path, key => ['a'], fields => { a => { type => 'text', was => 'Old' } } }
			},
			qr/whose was is not a field name/,
			'a bad was'
		],
		)
	{
		my ( $sections, $error, $name ) = @{$bad};
		local %Fake::BadSections::SECTIONS = %{$sections};
		ok( !eval { $N->register_area('Fake::BadSections'); 1 }, $name . ' dies' );
		like( $@, $error, $name . ', saying why' );
	} ## end foreach my $bad ( [ { badsections_x => { path =>...}}])
	is( scalar(@System::InvAndConf::AREAS), 3, 'none added' );
	{
		# one an area already registered gives is refused, not found out later
		local @System::InvAndConf::AREAS   = ( @System::InvAndConf::AREAS, [ holder => 'Fake::Holder' ] );
		local %Fake::BadSections::SECTIONS = ( badsections_held => { path => $path, key => ['a'] } );
		ok( !eval { $N->register_area('Fake::BadSections'); 1 }, 'a section another area gives dies' );
		like( $@, qr/section badsections_held that holder already gives/, 'saying which' );
		is( scalar(@System::InvAndConf::AREAS), 4, 'and it is not added' );
	}
	{
		local %Fake::BadSections::SECTIONS = ( badsections_one => { path => $path, key => [] } );
		$N->register_area('Fake::BadSections');
		is_deeply( $N->sections->{badsections_one}{key}, [], 'an empty key, for a section of only ever one row' );
		@System::InvAndConf::AREAS = grep { $_->[0] ne 'badsections' } @System::InvAndConf::AREAS;
	}

	$N->register_area('Fake::Sections');
	is_deeply(
		( grep { $_->{key} eq 'sections' } @{ $N->areas } )[0],
		{ key => 'sections', module => 'Fake::Sections', registered => 1 },
		'listed by areas, named for its module, as registered'
	);
	is_deeply(
		$N->sections->{sections_jails},
		{
			area        => 'sections',
			under_areas => 1,
			path        => 'sections.jails.active',
			key         => [qw(host name)],
			find        => ['ip']
		},
		'its section listed with the rest, as of an area from another distro'
	);
	@System::InvAndConf::AREAS = grep { $_->[0] ne 'sections' } @System::InvAndConf::AREAS;
	{
		local %Fake::Sections::SECTIONS = (
			sections_jails => {
				path   => 'sections.jails.active',
				key    => ['name'],
				fields => {
					name    => 'text',
					ip      => 'inet',
					release => { type => 'str', was => 'version' },
					signal  => 'bigint'
				},
				volatile => ['signal'],
				history  => { keep_days => 30 },
			}
		);
		$N->register_area('Fake::Sections');
		is_deeply( $N->volatile->{sections_jails}, ['signal'], 'an area section volatile by its name' );
		is_deeply(
			$N->sections->{sections_jails}{fields}{release},
			{ type => 'str', was => 'version' },
			'its fields as given, a renamed one with what it was'
		);
		@System::InvAndConf::AREAS = grep { $_->[0] ne 'sections' } @System::InvAndConf::AREAS;
	}

	$N->register_area('Fake::Plugin');
	is_deeply( [ map { $_->[0] } @System::InvAndConf::AREAS ], [qw(first plugin second third)], 'area placed' );
	is_deeply( [ map { $_->{key} } @{ $N->config_units } ], [qw(first second plugin third fourth)],
		'unit placed' );
	$N->register_area('Fake::Plugin');
	is( scalar(@System::InvAndConf::AREAS), 4, 'registering again does nothing' );
	ok( !eval { $N->register_area('Other::Plugin'); 1 }, 'an area name taken by another module dies' );
	like( $@, qr/area plugin is already Fake::Plugin/, 'saying by what' );

	# collected with the rest, its options its own
	my $report = $N->collect( os => 'linux', want => [qw(first plugin)], plugin => { only => 1 } );
	is_deeply( $report->{plugin}, { here => 1 }, 'a registered area collected' );

	# planning
	ok( !eval { $N->plan( config => [] );             1 }, 'config not a hash dies' );
	ok( !eval { $N->plan( config => { nope => {} } ); 1 }, 'an unknown unit dies' );
	like( $@, qr/no config unit named nope/, 'naming it' );
	foreach my $flat (qw(target protect)) {
		ok( !eval { $N->plan( config => {}, $flat => 1 ); 1 }, $flat . ' flat dies' );
		like( $@, qr/\A\Q$flat\E must go under a unit/, 'saying where it goes' );
	}
	foreach my $flag (qw(force allow_remove)) {
		ok( !eval { $N->plan( config => {}, $flag => 1 ); 1 }, $flag . ' flat dies' );
		like( $@, qr/\A\Q$flag\E goes in the config/, 'saying where it goes' );
	}
	ok( !eval { $N->plan( config => {}, second => { allow_remove => 1 } ); 1 }, 'a flag under a unit dies' );
	like( $@,
		qr/the options of second has an unknown key "allow_remove", only target and protect, flags go in its config/,
		'saying so' );

	@Fake::Unit::planned = ();
	my $plan = $N->plan(
		config => {
			fourth => { name => 'fourth' },
			plugin => { name => 'plugin' },
			first  => { name => 'first', die => 1 },
			second => { name => 'second' },
			third  => undef,
		},
		second  => { protect => ['/srv'] },
		dry_run => 1,
	);
	is_deeply( $plan->{order},         [qw(second plugin fourth)], 'planned in order, undef left alone' );
	is_deeply( $plan->{skipped},       ['first'],                  'one that died skipped' );
	is_deeply( $plan->{errors},        { first => 'bad config' },  'with why' );
	is_deeply( $plan->{plans}{plugin}, { unit => 'plugin' },       'its plan' );
	my %given = map { $_->[0] => $_->[1] } @Fake::Unit::planned;
	is_deeply( $given{second}{protect}, ['/srv'], 'unit options to the unit' );
	ok( !exists( $given{plugin}{protect} ), 'not to another' );
	ok( !exists( $given{plugin}{second} ),  'nor the unit options key' );
	is( $given{plugin}{dry_run}, 1, 'flat options to each' );
	is_deeply( [ sort( keys( %{ $given{plugin}{planned} } ) ) ], ['second'],          'planned, those before it' );
	is_deeply( [ sort( keys( %{ $given{fourth}{planned} } ) ) ], [qw(plugin second)], 'and later, more' );

	# applying, those needing a failed or unplanned unit not applied
	@Fake::Unit::applied = ();
	my $result = $N->apply( $plan, timeout => 30, fourth => { timeout => 60 } );
	is( $result->{ok}, 0, 'not ok, as first was not planned' );
	is_deeply( [ map { $_->[0] } @Fake::Unit::applied ], [qw(second fourth)], 'plugin needs first, so not applied' );
	is( $result->{errors}{plugin},           'not applied, as first failed', 'saying why' );
	is( $Fake::Unit::applied[0][1]{timeout}, 30,                             'flat options to each' );
	is( $Fake::Unit::applied[1][1]{timeout}, 60,                             'unit options over them' );

	$plan = $N->plan( config => { map { $_ => { name => $_ } } qw(first second plugin third fourth) } );
	local %Fake::Unit::fail = ( second => 1, fourth => 'die' );
	@Fake::Unit::applied = ();
	$result              = $N->apply($plan);
	is_deeply( [ map { $_->[0] } @Fake::Unit::applied ], [qw(first second plugin fourth)], 'third needs second' );
	is( $result->{errors}{third}, 'not applied, as second failed', 'one it needs failing' );
	ok( !exists( $result->{errors}{plugin} ), 'one only after it applied all the same' );
	is( $result->{errors}{fourth}, 'apply died',                    'an apply that died' );
	is_deeply( $result->{results}{second}, { ok => 0 }, 'a failed result kept' );
	is( $result->{ok}, 0, 'not ok' );

	local %Fake::Unit::fail = ( plugin => 1 );
	@Fake::Unit::applied = ();
	$result              = $N->apply($plan);
	is_deeply( [ map { $_->[0] } @Fake::Unit::applied ], [qw(first second plugin third fourth)],
		'one placed before another failing, that one applied all the same' );
	is_deeply( [ keys( %{ $result->{errors} } ) ], [], 'without an error' );

	local %Fake::Unit::fail = ();
	is_deeply( $N->apply($plan),
		{ ok => 1, errors => {}, results => { map { $_ => { ok => 1 } } qw(first second plugin third fourth) } },
		'all ok' );
}

is( scalar( grep { $_->[0] eq 'plugin' } @System::InvAndConf::AREAS ), 0, 'core areas as they were' );

# a %SYSTEM not valid, or an %AREA not as in Extending, refused when
# registered, so it can not break sections or the ordering later
{

	package Fake::SystemHost;
	our %SECTIONS = ( system => { single => 1, fields => { os => 'str' } } );

	package Fake::Twicesystem;
	our %AREA   = ();
	our %SYSTEM = ( 'twicesystem.totals' => { name => [ os => 'str' ] } );

	package Fake::Shapesystem;
	our %AREA   = ();
	our %SYSTEM = ( 'shapesystem.totals' => 'cpu_cores' );

	package Fake::Fieldsystem;
	our %AREA   = ();
	our %SYSTEM = ( 'fieldsystem.totals' => { count => 'things' } );

	package Fake::Goodsystem;
	our %AREA   = ();
	our %SYSTEM = ( 'goodsystem.totals' => { count => [ things => 'bigint' ] } );

	package Fake::Stringafter;
	our %AREA = ( after => 'host' );

	package Fake::Arrayunit;
	our %AREA = ( configs => [ [ arrayunit => 'Fake::Unit', { after => ['host'] } ] ] );

	package Fake::Unitafter;
	our %AREA = ( configs => [ { key => 'unitafter', module => 'Fake::Unit', before => 'host' } ] );

	package Fake::Unitkey;
	our %AREA = ( configs => [ { key => 'unitkey', module => 'Fake::Unit', aftr => ['host'] } ] );

	package Fake::Arraypart;
	our %AREA  = ();
	our @PARTS = ( [ jails => 'Fake::Unit' ] );

	package Fake::Latepartkey;
	our %AREA       = ();
	our @LATE_PARTS = ( { key => 'jails', module => 'Fake::Unit', methd => 'jails' } );

	package main;
}
{
	local @INC{
		qw(Fake/SystemHost.pm Fake/Twicesystem.pm Fake/Shapesystem.pm Fake/Fieldsystem.pm Fake/Goodsystem.pm
			Fake/Stringafter.pm Fake/Arrayunit.pm Fake/Unitafter.pm Fake/Unitkey.pm Fake/Arraypart.pm Fake/Latepartkey.pm)
	} = (1) x 11;
	local @System::InvAndConf::AREAS = ( [ host => 'Fake::SystemHost' ] );
	foreach my $bad (
		[ 'Fake::Twicesystem', qr/adds twicesystem\.totals to system with field os, which system already has/ ],
		[ 'Fake::Shapesystem', qr/adds shapesystem\.totals to system that is not a hash ref of keys to fields/ ],
		[
			'Fake::Fieldsystem',
			qr/adds fieldsystem\.totals to system with count not an array ref of its field and type/
		],
		[ 'Fake::Stringafter', qr/has an %AREA after that is not an array ref of names/ ],
		[ 'Fake::Arrayunit', qr/has a config unit in its %AREA that is not a hash ref of its key, module, and placing/ ],
		[ 'Fake::Unitafter',   qr/has config unit unitafter whose before is not an array ref of names/ ],
		[ 'Fake::Unitkey', qr/has config unit unitkey with an unknown key "aftr", only key, module, after, before, and needs/ ],
		[ 'Fake::Arraypart', qr/Fake::Arraypart has a bad entry in its \@PARTS, a part is not a hash ref/ ],
		[
			'Fake::Latepartkey',
			qr/Fake::Latepartkey has a bad entry in its \@LATE_PARTS, part jails has an unknown key "methd"/
		],
		)
	{
		ok( !eval { $N->register_area( $bad->[0] ); 1 }, $bad->[0] . ' refused' );
		like( $@ // '', $bad->[1], 'saying why' );
		is_deeply( [ map { $_->[0] } @System::InvAndConf::AREAS ], ['host'], 'and not added' );
	} ## end foreach my $bad ( [ 'Fake::Twicesystem', ...])
	ok( eval { $N->sections; 1 }, 'sections still fine' );
	$N->register_area('Fake::Goodsystem');
	is( $N->sections->{system}{fields}{things}, 'bigint', 'and a good one after registered, its field added' );
}

# finding areas installed, in a lib dir of their own
{
	my $lib = tempdir( CLEANUP => 1 );
	make_path("$lib/System/InvAndConf/Webfarm");
	my $area = sub {
		my ( $name, $body ) = @_;
		write_file( "$lib/System/InvAndConf/$name.pm",
			"package System::InvAndConf::$name;\nuse strict;\nuse warnings;\n$body\nsub collect { return {} }\n1;\n"
		);
	};
	# found second by name, but its unit goes after the other's
	$area->( 'Appserver', "our %AREA = ( configs => [ { key => 'appserver', module => 'Fake::Unit', after => ['webfarm'] } ] );" );
	$area->( 'Webfarm',   "our %AREA = ( configs => [ { key => 'webfarm', module => 'Fake::Unit', after => ['users'] } ] );" );
	# found before the area its after names, and declaring its %AREA with
	# others, indented
	$area->( 'Aaafirst', "  our ( %AREA, %SECTIONS );\n%AREA = ( after => ['zzzlast'] );" );
	$area->( 'Zzzlast',  'our %AREA = ();' );
	$area->( 'Broken',   "our %AREA = ();\ndie(\"broken on purpose\\n\");" );
	$area->( 'Oldkey',   "our %AREA = ( key => 'oldkey' );" );
	# an %AREA not as in Extending, which the ordering would die on
	$area->( 'Badafter', "our %AREA = ( after => 'webfarm' );" );
	# not an area, so not loaded, and dying if it were
	$area->( 'Helper', "die(\"loaded a helper\\n\");" );

	local @INC                       = ( $lib, @INC );
	local @System::InvAndConf::AREAS = @System::InvAndConf::AREAS;
	my $found = $N->register_installed;
	my %place = map { $found->{registered}[$_] => $_ } 0 .. $#{ $found->{registered} };
	is_deeply(
		[ sort( keys(%place) ) ],
		[ map { 'System::InvAndConf::' . $_ } qw(Aaafirst Appserver Webfarm Zzzlast) ],
		'registered, one declaring its AREA among others too'
	);
	ok( $place{'System::InvAndConf::Appserver'} < $place{'System::InvAndConf::Webfarm'},
		'registered by name, though its unit goes after the other\'s' );
	ok( $place{'System::InvAndConf::Zzzlast'} < $place{'System::InvAndConf::Aaafirst'}, 'and by its area' );
	is_deeply(
		[ sort( keys( %{ $found->{errors} } ) ) ],
		[ 'System::InvAndConf::Badafter', 'System::InvAndConf::Broken', 'System::InvAndConf::Oldkey' ],
		'those that can not be left out'
	);
	like(
		$found->{errors}{'System::InvAndConf::Badafter'},
		qr/\ASystem::InvAndConf::Badafter has an %AREA after that is not an array ref of names\z/,
		'an %AREA not as described, saying why'
	);
	is( $found->{errors}{'System::InvAndConf::Broken'}, 'broken on purpose', 'saying why' );
	ok( !$INC{'System/InvAndConf/Helper.pm'}, 'a module without an AREA not loaded' );
	my @units = map { $_->{key} } @{ $N->config_units };
	ok(
		( grep { $units[$_] eq 'users' } 0 .. $#units )[0] < ( grep { $units[$_] eq 'webfarm' } 0 .. $#units )[0]
			&& ( grep { $units[$_] eq 'webfarm' } 0 .. $#units )[0]
			< ( grep { $units[$_] eq 'appserver' } 0 .. $#units )[0],
		'units in order'
	);
	is_deeply(
		( grep { $_->{key} eq 'appserver' } @{ $N->config_units } )[0],
		{
			key        => 'appserver',
			module     => 'Fake::Unit',
			area       => 'appserver',
			after      => ['webfarm'],
			before     => [],
			needs      => [],
			registered => 1
		},
		'a unit listed, as registered'
	);
	is_deeply(
		( grep { $_->{key} eq 'appserver' } @{ $N->areas } )[0],
		{ key => 'appserver', module => 'System::InvAndConf::Appserver', registered => 1 },
		'an area listed'
	);
	my $again = $N->register_installed;
	is_deeply( $again->{registered}, [], 'again, those registered left alone' );
	is_deeply(
		[ sort( keys( %{ $again->{errors} } ) ) ],
		[ sort( keys( %{ $found->{errors} } ) ) ],
		'and those that can not still said'
	);
}
is_deeply(
	$N->areas->[0],
	{ key => 'host', module => 'System::InvAndConf::Host', registered => 0 },
	'areas, the first'
);
is_deeply(
	[ map { $_->{key} } @{ $N->config_units } ],
	[qw(bmc kernel network dhcp_server zfs mounts boot locale logging time users services shares)],
	'the units here, in order, each after what it relies on'
);
is_deeply(
	( grep { $_->{key} eq 'shares' } @{ $N->config_units } )[0],
	{
		key        => 'shares',
		module     => 'System::InvAndConf::Shares::Config',
		area       => 'shares',
		after      => [],
		before     => [],
		needs      => [qw(zfs mounts users)],
		registered => 0
	},
	'a unit here, not registered'
);

done_testing;
