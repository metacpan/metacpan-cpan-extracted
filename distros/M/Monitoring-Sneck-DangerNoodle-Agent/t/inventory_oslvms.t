#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use System::InvAndConf;
use System::InvAndConf::Network::Inventory::Listening;
use System::InvAndConf::Users;
use System::InvAndConf::Storage::Inventory::Mounts;
use System::InvAndConf::Locale;
use System::InvAndConf::Locale::Inventory::Default;
use System::InvAndConf::Locale::Inventory::Available;
use Monitoring::Sneck::DangerNoodle::Agent::Inventory;

# How each part reaches a OSLVM is tested in System::InvAndConf. This
# checks what it collects there is laid out as the report the server
# takes, for every section also holding the rows inside OSLVMs.

my $I = 'Monitoring::Sneck::DangerNoodle::Agent::Inventory';

my @oslvms = (
	{ kind => 'jail',   name => 'www',   running => 1 },
	{ kind => 'jail',   name => 'db',    running => 1 },
	{ kind => 'jail',   name => 'old',   running => 0 },
	{ kind => 'lxc',    name => 'build', running => 1, pid => 4242 },
	{ kind => 'nspawn', name => 'shell', running => 1, pid => 4343 },
	{ kind => 'docker', name => 'redis', running => 1 },
);

# What the parts return per target, by option and value.
my %listening = (
	'jail www' =>
		[ { protocol => 'tcp', address => '192.0.2.80', port => 80, commands => 'nginx', users => 'www' } ],
	'pid 4242' => [ { protocol => 'tcp', address => '0.0.0.0', port => 22, commands => 'sshd', users => 'root' } ],
	'pid 4343' => [],
);
my @asked;
no warnings qw(redefine once);
local *System::InvAndConf::Network::Inventory::Listening::collect = sub {
	my ( $class, %opts ) = @_;
	my ($option) = grep { defined( $opts{$_} ) } qw(jail pid);
	my $label = $option . ' ' . $opts{$option};
	push( @asked, $label );
	return $listening{$label} // die("gone\n");
};
local *System::InvAndConf::Users::collect = sub {
	my ( $class, %opts ) = @_;
	return undef if $opts{target}{jail} eq 'db';
	return {
		users => [
			{
				name          => 'jdoe',
				uid           => 2001,
				primary_group => 'jdoe',
				groups        => [ 'ops', 'wheel' ],
				ssh_keys      => undef
			}
		],
		groups => [ { name => 'ops', gid => 2000, members => [ 'jdoe', 'other' ] } ],
	};
}; ## end *System::InvAndConf::Users::collect = sub
# www has a fstab of its own, db can not be read
local *System::InvAndConf::Storage::Inventory::Mounts::collect = sub {
	my ( $class, %opts ) = @_;
	return { error => 'jail db is not running', items => undef } if $opts{target}{jail} eq 'db';
	return { items => [ { kind => 'mount', mountpoint => '/srv/data', device => '/data/www', mounted => 1 } ] };
};
use warnings;

my @both      = ( 'network.listening', 'users' );
my $inventory = { virtualization => { oslvms => \@oslvms }, skipped => [], errors => {} };
$inventory->{oslvm} = System::InvAndConf->collect_oslvms( $inventory, want => \@both );
my $report = $I->can('report')->($inventory);
$I->can('add_oslvms')->( $report, $inventory, \@both );

is_deeply( \@asked, [ 'jail www', 'jail db', 'pid 4242', 'pid 4343' ], 'running jails and containers with a pid' );
is_deeply(
	$report->{oslvm_listening},
	[
		{
			oslvm    => 'jail/www',
			protocol => 'tcp',
			address  => '192.0.2.80',
			port     => 80,
			commands => 'nginx',
			users    => 'www'
		},
		{
			oslvm    => 'lxc/build',
			protocol => 'tcp',
			address  => '0.0.0.0',
			port     => 22,
			commands => 'sshd',
			users    => 'root'
		},
	],
	'listening, labeled by OSLVM'
);
is_deeply( $report->{skipped_oslvm_listening}, ['jail/db'], 'one that could not be read is skipped' );
is_deeply(
	$report->{oslvm_users},
	[
		{
			oslvm         => 'jail/www',
			name          => 'jdoe',
			uid           => 2001,
			primary_group => 'jdoe',
			groups        => [ 'ops', 'wheel' ],
			ssh_keys      => undef
		}
	],
	'users, of running jails only, as the tree has them'
);
is_deeply(
	$report->{oslvm_groups},
	[ { oslvm => 'jail/www', name => 'ops', gid => 2000, members => [ 'jdoe', 'other' ] } ],
	'groups too'
);
is_deeply( $report->{skipped_oslvm_users}, ['jail/db'], 'a jail that could not be read, once for users and groups' );
is_deeply(
	[ sort( grep { /\Aoslvm_/ } @{ $report->{skipped} } ) ],
	[
		qw(oslvm_fstab oslvm_holds oslvm_interpreters oslvm_language_modules oslvm_locale oslvm_locales oslvm_packages oslvm_repos
			oslvm_running_packages oslvm_services oslvm_vulnerabilities)
	],
	'none skipped as a whole, but what was not asked for'
);

# a part that is there without its rows, as it could not tell them
{
	my $with_fstab = { virtualization => { oslvms => \@oslvms }, skipped => [], errors => {} };
	$with_fstab->{oslvm} = System::InvAndConf->collect_oslvms( $with_fstab, want => ['storage.mounts'] );
	my $fstab_report = $I->can('report')->($with_fstab);
	$I->can('add_oslvms')->( $fstab_report, $with_fstab, ['storage.mounts'] );
	is_deeply(
		$fstab_report->{oslvm_fstab},
		[
			{
				oslvm      => 'jail/www',
				kind       => 'mount',
				mountpoint => '/srv/data',
				device     => '/data/www',
				mounted    => 1
			}
		],
		'fstab, of the jails read'
	);
	is_deeply( $fstab_report->{skipped_oslvm_fstab}, ['jail/db'], 'a jail read without its rows is skipped' );
	ok( !( grep { $_ eq 'oslvm_fstab' } @{ $fstab_report->{skipped} } ), 'not skipped as a whole' );
}

# only some of it collected there
$report = $I->can('report')->($inventory);
$I->can('add_oslvms')->( $report, $inventory, ['users'] );
is_deeply(
	[ sort( grep { /\Aoslvm_/ } @{ $report->{skipped} } ) ],
	[
		qw(oslvm_fstab oslvm_holds oslvm_interpreters oslvm_language_modules oslvm_listening oslvm_locale oslvm_locales oslvm_packages
			oslvm_repos oslvm_running_packages oslvm_services oslvm_vulnerabilities)
	],
	'what was not collected there, skipped'
);
is_deeply( $report->{oslvm_listening}, [], 'and empty' );
is( scalar( @{ $report->{oslvm_users} } ), 1, 'the rest still there' );

# no OSLVMs known
$report = $I->can('report')->( { skipped => ['virtualization.oslvms'], errors => {} } );
$I->can('add_oslvms')->( $report, { skipped => ['virtualization.oslvms'], errors => {} }, \@both );
is_deeply(
	[ sort( grep { /\Aoslvm_/ } @{ $report->{skipped} } ) ],
	[
		qw(oslvm_fstab oslvm_groups oslvm_holds oslvm_interpreters oslvm_language_modules oslvm_listening oslvm_locale oslvm_locales
			oslvm_packages oslvm_repos oslvm_running_packages oslvm_services oslvm_users oslvm_vulnerabilities)
	],
	'no OSLVMs known, all skipped'
);

# services and what is running, from each OSLVM's tree as the late parts
# left it
{
	my $with_services = {
		virtualization => { oslvms => \@oslvms },
		oslvm          => {
			'jail/www' => {
				services =>
					{ rows => [ { name => 'nginx', enabled => 1, stale => 1, stale_files => '/lib/libssl.so' } ] },
				packages => { running => [ { package => 'nginx', commands => ['nginx'], services => ['nginx'] } ] },
				skipped  => [],
				errors   => {}
			},
			'jail/db'      => { skipped => [ 'services', 'packages.running' ], errors => {} },
			'nspawn/shell' =>
				{ services => { rows => [ { name => 'sshd', enabled => 1 } ] }, skipped => [], errors => {} },
			'docker/redis' => { skipped => [], errors => {} },
		},
		skipped => [],
		errors  => {}
	};
	my @paths           = ( 'services', 'packages.running' );
	my $services_report = $I->can('report')->($with_services);
	$I->can('add_oslvms')->( $services_report, $with_services, \@paths );
	is_deeply(
		$services_report->{oslvm_services},
		[
			{ oslvm => 'jail/www',     name => 'nginx', enabled => 1, stale => 1, stale_files => '/lib/libssl.so' },
			{ oslvm => 'nspawn/shell', name => 'sshd',  enabled => 1 },
		],
		'services, of jails and nspawn containers, a jail\'s marked with what is stale'
	);
	is_deeply( $services_report->{skipped_oslvm_services},
		['jail/db'], 'one whose services could not be listed is skipped' );
	is_deeply(
		$services_report->{oslvm_running_packages},
		[ { oslvm => 'jail/www', package => 'nginx', commands => ['nginx'], services => ['nginx'] } ],
		'the packages running in each'
	);
	is_deeply( $services_report->{skipped_oslvm_running_packages},
		['jail/db'], 'one whose processes could not be listed is skipped' );
}

# parts reached as their area says, here the locale of jails, by their root
{
	no warnings qw(redefine once);
	local *System::InvAndConf::Packages::Target::same_root           = sub { return 0 };
	local *System::InvAndConf::Locale::Inventory::Default::inventory = sub {
		my ( $class, %opts ) = @_;
		die("reached through a symlink\n") if $opts{root} eq '/jails/db';
		return { lang => 'C.UTF-8', vars => { LANG => 'C.UTF-8' }, source => '/etc/login.conf', os => $opts{os} };
	};
	local *System::InvAndConf::Locale::Inventory::Available::inventory
		= sub { return [ { name => 'C' }, { name => 'en_US.UTF-8' } ] };
	my @locale_paths = ( 'locale.default', 'locale.available' );
	my $with_locale  = {
		virtualization => {
			oslvms => [
				{ kind => 'jail', name => 'www', running => 1, path => '/jails/www' },
				{ kind => 'jail', name => 'db',  running => 1, path => '/jails/db' },
				{ kind => 'jail', name => 'old', running => 1 },
			]
		},
		skipped => [],
		errors  => {}
	};
	$with_locale->{oslvm} = System::InvAndConf->collect_oslvms( $with_locale, want => \@locale_paths );
	my $locale_report = $I->can('report')->($with_locale);
	$I->can('add_oslvms')->( $locale_report, $with_locale, \@locale_paths );
	is_deeply(
		$locale_report->{oslvm_locale},
		[
			{
				oslvm  => 'jail/www',
				lang   => 'C.UTF-8',
				vars   => { LANG => 'C.UTF-8' },
				source => '/etc/login.conf',
				os     => 'freebsd'
			}
		],
		'the default locale of a jail, its one row, read as FreeBSD by its root'
	);
	is_deeply(
		[ map { $_->{oslvm} . ' ' . $_->{name} } @{ $locale_report->{oslvm_locales} } ],
		[ 'jail/db C', 'jail/db en_US.UTF-8', 'jail/www C', 'jail/www en_US.UTF-8' ],
		'the locales of each'
	);
	is_deeply( $locale_report->{skipped_oslvm_locale}, ['jail/db'], 'one whose default could not be read is skipped' );

	# only the default, with locales off
	$with_locale->{oslvm} = System::InvAndConf->collect_oslvms( $with_locale, want => ['locale.default'] );
	$locale_report = $I->can('report')->($with_locale);
	$I->can('add_oslvms')->( $locale_report, $with_locale, ['locale.default'] );
	is( scalar( @{ $locale_report->{oslvm_locale} } ), 1, 'the default alone' );
	ok( ( grep { $_ eq 'oslvm_locales' } @{ $locale_report->{skipped} } ), 'the locales there skipped' );
}

# the host's users, as is
$report = $I->can('report')->(
	{
		users => {
			users  => [ { name => 'jdoe', primary_group => 'jdoe', groups  => ['ops'] } ],
			groups => [ { name => 'ops',  gid           => 2000,   members => ['jdoe'] } ]
		},
		skipped => [],
		errors  => {}
	}
);
is( $report->{users}[0]{primary_group}, 'jdoe', 'users.users to users' );
is_deeply( $report->{groups}[0]{members}, ['jdoe'], 'users.groups to groups, members left a array for the server' );
$report = $I->can('report')->( { skipped => ['users'], errors => { users => 'nope' } } );
is_deeply(
	[ grep { /\A(?:users|groups)\z/ } @{ $report->{skipped} } ],
	[ 'groups', 'users' ],
	'users failing, both skipped'
);
is( $report->{system}{raw}{errors}{groups}, 'nope', 'with why, under the first' );

done_testing;
