#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use System::InvAndConf::Packages;
use System::InvAndConf::Packages::Target;
use System::InvAndConf::Packages::Inventory::Installed;
use System::InvAndConf::Packages::Config;

my $T = 'System::InvAndConf::Packages::Target';

ok( System::InvAndConf::Util::valid_jail_name('web_01.example'), 'jail name' );
ok( !System::InvAndConf::Util::valid_jail_name('.hidden'),       'no leading dot' );
ok( !System::InvAndConf::Util::valid_jail_name('-x'),            'no leading dash' );
ok( !System::InvAndConf::Util::valid_jail_name( 'a' x 201 ),     'not too long' );
ok( $T->can('same_root')->('/'),                                 'same root' );
ok( !$T->can('same_root')->( tempdir( CLEANUP => 1 ) ),          'other root' );
ok( !$T->can('same_root')->('/nonexistent/root'),                'unreadable is not the same' );

# a container root goes by its own os-release
my $root = tempdir( CLEANUP => 1 );
make_path("$root/alpine/etc");
make_path("$root/unknown/etc");
open( my $fh, '>', "$root/alpine/etc/os-release" ) or die($OS_ERROR);
print $fh qq{ID=alpine\nPRETTY_NAME="Alpine Linux v3.20"\n};
close($fh);
open( $fh, '>', "$root/unknown/etc/os-release" ) or die($OS_ERROR);
print $fh qq{ID=nixos\n};
close($fh);
is( $T->can('family')->( { root => "$root/alpine" },  'linux' ), 'alpine', 'root family' );
is( $T->can('family')->( { root => "$root/unknown" }, 'linux' ), undef,    'unknown root family' );
is( $T->can('family')->( {}, 'freebsd' ), undef, 'no family on FreeBSD' );
is(
	System::InvAndConf::Packages::Inventory::Installed->backend(
		os     => 'linux',
		target => { root => "$root/alpine" }
	),
	'System::InvAndConf::Packages::Inventory::Installed::backends::Linux::Alpine',
	'backend by the root family'
);
is(
	System::InvAndConf::Packages::Inventory::Installed->backend(
		os     => 'linux',
		target => { root => "$root/unknown" }
	),
	'System::InvAndConf::Packages::Inventory::Installed::backends::Linux',
	'unknown root falls back to the OS backend'
);
is(
	System::InvAndConf::Packages::Inventory::Installed->collect(
		os     => 'linux',
		target => { root => "$root/unknown" }
	),
	undef,
	'nothing known for an unknown family'
);
is(
	System::InvAndConf::Packages::Config->backend( os => 'freebsd', target => { jail => 'www' } ),
	'System::InvAndConf::Packages::Config::backends::FreeBSD',
	'FreeBSD backend for a jail'
);
require System::InvAndConf::Packages::Config::backends::Linux::Debian;
ok(
	System::InvAndConf::Packages::Config::backends::Linux::Debian->isa(
		'System::InvAndConf::Packages::Config::backends::Linux'),
	'distro backend subclasses the OS one'
);

# skipped and errors
{
	require System::InvAndConf::Packages::Inventory::Installed::backends::Linux::Debian;
	require System::InvAndConf::Packages::Inventory::Holds::backends::Linux::Debian;
	no warnings qw(redefine once);
	local *System::InvAndConf::Packages::Inventory::Installed::backends::Linux::Debian::collect = sub { die("boom\n") };
	local *System::InvAndConf::Packages::Inventory::Holds::backends::Linux::Debian::collect     = sub { return undef };
	my %report   = ( skipped => [], errors => {} );
	my $packages = System::InvAndConf::Packages->collect(
		os        => 'linux',
		family    => 'debian',
		want      => [qw(packages.installed packages.holds)],
		collected => \%report
	);
	is_deeply( $report{skipped}, [qw(packages.installed packages.holds)], 'failed and unknown parts skipped' );
	is_deeply( $report{errors},  { 'packages.installed' => 'boom' },      'error kept for the failed one only' );
	is_deeply( $packages,        {},                                      'only the parts asked for' );
	is( $report{packages}, $packages, 'the tree in the report' );
}

# how the packages of an OSLVM are reached
{
	my $of = $T->can('of_oslvm');
	no warnings qw(redefine once);
	local *System::InvAndConf::Packages::Target::same_root
		= sub { return ( $_[0] // '' ) =~ m{\A(?:/|/proc/1/root)\z} ? 1 : 0 };
	local *System::InvAndConf::Packages::Target::family
		= sub { return $_[0]{root} eq '/proc/4242/root' ? 'alpine' : undef };
	my %jail = ( kind => 'jail', name => 'www', running => 1, path => '/jails/www', runtime_id => 3 );

	is_deeply(
		$of->( {%jail} ),
		{ os => 'freebsd', target => { root => '/jails/www', jail => 3 } },
		'a running jail, by its path and ID'
	);
	is_deeply( $of->( {%jail}, 'jail_root' ), $of->( {%jail} ), 'the same for jails only' );
	is_deeply(
		$of->( {%jail}, 'jail' ),
		{ os => 'freebsd', target => { jail => 3 } },
		'or by its ID alone, for what is run inside it'
	);
	is( $of->( { %jail, running => 0 } ),   undef, 'not one stopped' );
	is( $of->( { %jail, path    => '/' } ), undef, 'nor one sharing the host\'s root' );
	ok( !eval { $of->( { %jail, path => undef } ); 1 }, 'one without a path dies' );
	like( $EVAL_ERROR, qr/\Ajail has no path/, 'saying why' );

	is_deeply(
		$of->( { kind => 'lxc', name => 'build', running => 1, pid => 4242 } ),
		{ os => 'linux', family => 'alpine', target => { root => '/proc/4242/root' } },
		'a running container, by the root of its pid, with its own family'
	);
	is( $of->( { kind => 'lxc', name => 'build', running => 1, pid => 4242 }, 'jail' ),
		undef, 'not when only jails are read' );
	is( $of->( { kind => 'lxc',    name => 'build', running => 1, pid => 4242 }, 'jail_root' ), undef, 'either way' );
	is( $of->( { kind => 'nspawn', name => 'host',  running => 1, pid => 1 } ),
		undef, 'nor one sharing the host\'s root' );
	ok( !eval { $of->( { kind => 'incus', name => 'web', running => 1 } ); 1 }, 'one without a pid dies' );
	like( $EVAL_ERROR, qr/\Ano pid to reach its root by/, 'saying why' );
	ok( !eval { $of->( { kind => 'lxd', name => 'web', running => 1, pid => 77 } ); 1 },
		'as does one whose family is not known' );
	like( $EVAL_ERROR, qr/\Aunknown package family/, 'saying why' );
	is( $of->( { kind => 'docker', name => 'redis', running => 1, pid => 9 } ),
		undef, 'Docker containers are not read this way' );
}

done_testing;
