#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use Test::More;
use File::Path  qw(make_path);
use File::Slurp qw(write_file);
use File::Temp  qw(tempdir);
use System::InvAndConf;
use System::InvAndConf::Test
	qw(area_ok part_ok unit_ok plan_ok section_ok report_ok area_problems part_problems unit_problems plan_problems section_problems report_problems
	fake_commands);

{

	package Fake::Good::Config;
	sub facts { return { root => 1 } }

	sub check_config {
		my ( $class, $config ) = @_;
		return map { 'unknown key ' . $_ } keys( %{$config} );
	}
	sub plan  { return {} }
	sub apply { return { ok => 1 } }

	package Fake::Lacking::Config;
	sub plan { return {} }

	sub check_config {
		my ( $class, $config ) = @_;
		die("no name\n") if !defined( $config->{name} );
		return ();
	}

	# check_config as a function, which it is not called as
	package Fake::Function::Config;
	sub facts { return { root => 1 } }
	sub plan  { return {} }
	sub apply { return { ok => 1 } }

	sub check_config {
		my ($config) = @_;
		return ('it is not a hash') if ref($config) ne 'HASH';
		return defined( $config->{name} ) ? () : ('no name');
	}

	# collected by the collect it inherits, or that with nothing to collect
	package Fake::Inherits;
	use parent -norequire, 'System::InvAndConf::Area';
	our %AREA  = ();
	our @PARTS = ( { key => 'jails', module => 'Fake::Good' } );

	package Fake::Partless;
	use parent -norequire, 'System::InvAndConf::Area';
	our %AREA = ();

	package Fake::Good;
	our %AREA = ( configs => [ { key => 'fake_good', module => 'Fake::Good::Config' } ] );
	sub collect { return {} }

	package Fake::Bad;
	our %AREA  = ( configs => [ { key => 'fake_bad', module => 'Fake::Lacking::Config' } ] );
	our @PARTS = ( { key => 'thing', module => 'Fake::Bad', method => 'thing' } );

	package Fake::Sectioned;
	our %AREA     = ();
	our %SECTIONS = (
		sectioned_jails => { path => 'sectioned.jails',      key => ['name'] },
		sectioned_ports => { path => 'sectioned.ports.tree', key => ['name'] },
	);
	our @PARTS = ( { key => 'jails', module => 'Fake::Good' } );
	sub collect { return {} }

	# named as an area here is
	package Fake::Host;
	our %AREA = ();
	sub collect { return {} }

	package main;
}
# so require finds them loaded
$INC{$_} = __FILE__
	foreach
	qw(Fake/Good/Config.pm Fake/Lacking/Config.pm Fake/Function/Config.pm Fake/Good.pm Fake/Bad.pm Fake/Sectioned.pm Fake/Host.pm
	Fake/Inherits.pm Fake/Partless.pm);

my @areas = @System::InvAndConf::AREAS;

# areas and units
area_ok('Fake::Good');
unit_ok('Fake::Good::Config');
is_deeply(
	[ area_problems('Fake::Bad') ],
	[
		'no collect',
		'part thing: no thing',
		'config unit fake_bad: no facts',
		'config unit fake_bad: no apply',
		'config unit fake_bad: check_config dies on an empty config'
	],
	'an area lacking things'
);
is_deeply(
	[ area_problems('Fake::Sectioned') ],
	['section sectioned_ports: sectioned.ports.tree is not in one of its parts'],
	'a section not in a part'
);
area_ok('Fake::Inherits');
is_deeply(
	[ area_problems('Fake::Partless') ],
	['no parts, and no collect of its own'],
	'one inheriting collect without parts'
);
like( ( area_problems('Fake::Host') )[0], qr/\Ait can not be registered, area host is already/, 'a name taken' );
like( ( unit_problems('Fake::Missing::Config') )[0], qr/\Ait does not load, /,                  'a unit not there' );
is_deeply(
	[ unit_problems('Fake::Function::Config') ],
	['check_config does not read its config, as if written as a function, but is called as a method'],
	'a check_config written as a function'
);
unit_ok( $_->{module}, $_->{key} . ' of those here is a config unit' ) foreach @{ System::InvAndConf->config_units };
is_deeply( \@System::InvAndConf::AREAS, \@areas, 'nothing left registered' );

# parts, with backends found beside them
my $lib = tempdir( CLEANUP => 1 );
make_path( $lib . '/FakePart/Listed/backends', $lib . '/FakePart/Unlisted/backends' );
write_file(
	$lib . '/FakePart/Listed.pm',
	"package FakePart::Listed;\nsub collect { return {} }\n1;\n\n=head1 METHODS\n\n=head2 Backends\n\n"
		. "- Linux :: L<FakePart::Listed::backends::Linux>\n\n- Plan9 :: L<FakePart::Listed::backends::Plan9>\n\n=cut\n"
);
write_file( $lib . '/FakePart/Listed/backends/Linux.pm', "package FakePart::Listed::backends::Linux;\n1;\n" );
write_file( $lib . '/FakePart/Listed/backends/FreeBSD.pm',
	"package FakePart::Listed::backends::FreeBSD;\ndie(\"broken\\n\");\n" );
write_file( $lib . '/FakePart/Unlisted.pm', "package FakePart::Unlisted;\nsub collect { return {} }\n1;\n" );
write_file( $lib . '/FakePart/Unlisted/backends/Linux.pm', "package FakePart::Unlisted::backends::Linux;\n1;\n" );
{
	local @INC = ( $lib, @INC );
	part_ok('Fake::Good');
	my @problems = part_problems('FakePart::Listed');
	like(
		$problems[0],
		qr/\Abackend FakePart::Listed::backends::FreeBSD does not load, broken/,
		'a backend not loading'
	);
	is_deeply(
		[ @problems[ 1, 2 ] ],
		[
			'its POD does not list the backend FakePart::Listed::backends::FreeBSD',
			'its POD lists FakePart::Listed::backends::Plan9, which is not there'
		],
		'backends and the POD differing'
	);
	is_deeply( [ part_problems('FakePart::Unlisted') ], ['its POD has no Backends section'], 'no Backends POD' );
	is_deeply( [ part_problems( 'FakePart::Unlisted', 'links' ) ], ['no links'],             'lacking its method' );
	like( ( part_problems('FakePart::Missing') )[0], qr/\Ait does not load, /, 'a part not there' );
}

# plans
my %plan = (
	dry_run => 0,
	steps   => [
		{ name => 'write', summary => 'write /etc/x', path => '/etc/x', group => 'x' },
		{
			name    => 'restart',
			summary => 'restart x',
			command => [ 'service', 'x', 'restart' ],
			needs   => [ 'x', 'y' ]
		},
	],
	not_run => [],
	skipped => [ { kind => 'file', name => '/etc/y', why => 'already so', fail => 0 } ],
);
plan_ok( \%plan, 'a needs without steps is fine' );
is_deeply(
	[ plan_problems( {} ) ],
	[ 'dry_run is not 0 or 1', map { $_ . ' is not an array ref' } qw(steps not_run skipped) ],
	'an empty hash'
);
is_deeply(
	[
		plan_problems(
			{
				dry_run => 1,
				steps   => [ { name => 'restart', summary => 'restart x', command => ['service'], needs => 'x' } ],
				not_run =>
					[ { name => 'restart', command => [] }, { name => 'make', summary => 'make x', path => '/x' } ],
				skipped => [ { kind => 'file', why => 'already so' }, 'x' ],
			}
		)
	],
	[
		'a dry run with steps to do',
		'not_run 1, ?: no summary',
		'not_run 1, ?: an empty command',
		'not_run 2, make x: a file step name of make',
		'skipped 1 has no name',
		'skipped 2 is not a hash ref',
	],
	'what is wrong with each'
);
is_deeply(
	[
		plan_problems(
			{
				dry_run => 0,
				steps   => [
					{ name => 'restart', summary => 'restart x', command => ['service'], needs => 'x' },
					{ name => 'write',   summary => 'write /x',  path    => '/x',        group => 'x' },
				],
				not_run => [],
				skipped => [],
			}
		)
	],
	['steps 1, restart x: needs x, which is only in later steps'],
	'needing a later group'
);

# rows held to their section
{
	my @good = (
		{ name => 'nginx', enabled => 1, running => 1, pid => 812, raw => { any => ['thing'] } },
		{ name => 'sshd',  enabled => 0, vars    => { sshd_flags => '-4' } },
	);
	section_ok( 'services', \@good, 'fields, raw, and what is unreported' );
	is_deeply( [ section_problems( 'services', [] ) ], [], 'no rows is fine' );
	is_deeply(
		[
			section_problems(
				'services', [ { name => 'nginx', runing => 1 }, { name => 'sshd', runing => 0 }, 'cron' ]
			)
		],
		[ 'a row is not a hash', 'runing is not one of its fields' ],
		'something not a field, said once, and a row not a hash'
	);
	is_deeply(
		[ section_problems( 'services', [ { name => ['nginx'], enabled => [1], running => {} } ] ) ],
		[ 'enabled is a boolean but holds an array', 'running is a boolean but holds a hash' ],
		'an array or hash where it can not be, text as a list being fine'
	);
	is_deeply(
		[ section_problems( 'users', [ { name => 'jdoe', groups => [ 'wheel', ['staff'] ] } ] ) ],
		['groups is a text_empty but holds more than a list of strings and numbers'],
		'a list of more than strings and numbers'
	);
	is_deeply( [ section_problems( 'nope', [] ) ], ['nope is not a section of an area registered'], 'no such section' );
	is_deeply(
		[ section_problems( 'services', 'nginx' ) ],
		['the rows are not an array or a hash'],
		'rows that are not'
	);
	section_ok( 'time', { timezone => 'UTC' }, 'a hash as the one row' );
	is_deeply(
		[ section_problems( 'time', [ { timezone => 'UTC' }, { timezone => 'CET' } ] ) ],
		['there are 2 rows, but it only ever has one'],
		'two rows where there is only ever one'
	);
	section_ok(
		'resolver',
		{ search => ['example.com'], nameservers => [ { address => '192.0.2.53' } ], hosts => [] },
		'what another section under its path is at'
	);

	# a whole report, the host's and that inside OSLVMs
	my %report = (
		services => { rows          => \@good },
		time     => { errors        => 'not a section path' },
		oslvm    => { 'jail/www'    => { services => { rows => [ { name => 'nginx', runing => 1 } ] } } },
		skipped  => { 'network.arp' => 'not asked for' },
	);
	is_deeply(
		[ report_problems( \%report ) ],
		['jail/www services: runing is not one of its fields'],
		'a report, each problem after its section, and its OSLVM'
	);
	delete( $report{oslvm} );
	report_ok( \%report, 'a report with only what is declared' );
}

# fake_commands
{
	no warnings 'redefine';
	my @ran;
	my %commands = ( 'zfs list -H' => "tank\n", 'zpool status' => [ "pool: tank\n", 1 ] );
	local *System::InvAndConf::Util::run_command_status = fake_commands( \%commands, ran => \@ran );
	is_deeply(
		[ System::InvAndConf::Util::run_command_status( 'zfs', 'list', '-H' ) ],
		[ "tank\n", 0 ],
		'an answer, exit 0'
	);
	is_deeply(
		[ System::InvAndConf::Util::run_command_status( 'zpool', 'status' ) ],
		[ "pool: tank\n", 1 ],
		'output and exit'
	);
	is( System::InvAndConf::Util::run_command( 'zfs', 'list', '-H' ), "tank\n", 'run_command faked too' );
	is( System::InvAndConf::Util::run_command('nope'),                undef,    'not in the table, not found' );
	$commands{nope} = "later\n";
	is( System::InvAndConf::Util::run_command('nope'), "later\n", 'the table read as it is when run' );
	is_deeply( \@ran, [ 'zfs list -H', 'zpool status', 'zfs list -H', 'nope', 'nope' ], 'what ran' );
	local *System::InvAndConf::Util::run_command_status = fake_commands( {}, missing => [ '', 1 ] );
	is_deeply( [ System::InvAndConf::Util::run_command_status('nope') ], [ '', 1 ], 'missing given' );
}

# every area here, its parts and units included
area_ok( $_->[1], $_->[0] . ' is an area' ) foreach @System::InvAndConf::AREAS;

done_testing;
