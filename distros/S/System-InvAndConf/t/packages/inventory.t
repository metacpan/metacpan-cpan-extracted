#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp ();
use File::Path ();
use System::InvAndConf::Util;
use System::InvAndConf;
use System::InvAndConf::Packages;
use System::InvAndConf::Packages::Inventory::Installed;
use System::InvAndConf::Packages::Inventory::Holds;
use System::InvAndConf::Packages::Inventory::Repos;

# The parts of the packages area as the rows of an inventory. What each
# reads is tested with its backends.

my $P = 'System::InvAndConf::Packages';

no warnings qw(redefine once);
local *System::InvAndConf::Packages::Inventory::Installed::collect = sub {
	return [ { name => 'curl', version => '8.9.0' }, { name => 'zsh', version => '5.9' }, { version => '1' } ];
};
local *System::InvAndConf::Packages::Inventory::Holds::collect = sub {
	my ( $class, %opts ) = @_;
	return $opts{none} ? undef : [ 'nginx', 'curl' ];
};
local *System::InvAndConf::Packages::Inventory::Repos::collect = sub {
	my ( $class, %opts ) = @_;
	return undef if $opts{none};
	return [
		{
			name  => 'epel',
			url   => 'https://repo.example.com/epel',
			key   => '/etc/pki/epel',
			extra => { url_type => 'metalink' }
		},
		{ name => 'base', url => 'https://repo.example.com/base', key => undef },
	];
}; ## end *System::InvAndConf::Packages::Inventory::Repos::collect = sub
use warnings;

# installed, with what is pending
my $updates = [ { name => 'curl', new_version => '8.9.1' }, { name => 'zsh' }, { new_version => '2' } ];
is_deeply(
	[
		map { $_->{update_version} } @{ System::InvAndConf::Packages::Inventory::Installed->inventory(
				collected => { packages => { updates => $updates } }
			)
		}
	],
	[ '8.9.1', 'unknown', '' ],
	'installed, the version each update brings, unknown if not said, none for one without'
);
is_deeply(
	[
		map { $_->{update_version} } @{ System::InvAndConf::Packages::Inventory::Installed->inventory(
				collected => { packages => { updates => [] } }
			)
		}
	],
	[ '', '', '' ],
	'nothing pending'
);
is_deeply(
	[
		map { $_->{update_version} }
			@{ System::InvAndConf::Packages::Inventory::Installed->inventory( collected => { packages => {} } ) }
	],
	[ undef, undef, undef ],
	'updates not collected, so not known'
);
is_deeply(
	[ map { $_->{update_version} } @{ System::InvAndConf::Packages::Inventory::Installed->inventory } ],
	[ undef, undef, undef ],
	'nor without a report'
);

# totals
is_deeply( $P->totals( collected => { packages => { updates => $updates } } ), { pending_updates => 3 }, 'totals' );
is( $P->totals( collected => { packages => {}, errors => {} } ), undef, 'no totals without updates' );
ok( !eval { $P->totals( collected => { errors => { 'packages.updates' => 'apt-get failed' } } ); 1 },
	'dying if they failed' );
like( $EVAL_ERROR, qr/\Aapt-get failed/, 'with their error' );

# holds and repos as rows
is_deeply(
	System::InvAndConf::Packages::Inventory::Holds->inventory,
	[ { name => 'nginx' }, { name => 'curl' } ],
	'holds, a row each'
);
is( System::InvAndConf::Packages::Inventory::Holds->inventory( none => 1 ), undef, 'not known, no rows' );
is_deeply(
	System::InvAndConf::Packages::Inventory::Repos->inventory,
	[
		{
			name        => 'epel',
			url         => 'https://repo.example.com/epel',
			signing_key => '/etc/pki/epel',
			raw         => { url_type => 'metalink' }
		},
		{ name => 'base', url => 'https://repo.example.com/base', signing_key => undef, raw => {} },
	],
	'repos, key as signing_key and extra as raw'
);
is( System::InvAndConf::Packages::Inventory::Repos->inventory( none => 1 ), undef, 'not known, no rows' );

# what the area adds to system
my $system = System::InvAndConf->sections->{system};
my %from   = map { $_->[0] => $_->[1] } @{ $system->{from} };
is_deeply( $from{'packages.totals'}, { pending_updates => 'pending_updates' }, 'pending updates to system' );
is_deeply(
	$from{'packages.security'},
	{ source => 'vuln_source', db_time => 'vuln_db_time' },
	'what checked for vulnerabilities, and when its database is from'
);
is_deeply(
	$from{'packages.security.scanners.trivy'},
	{ db_time => 'trivy_db_time', scanned_at => 'trivy_scan_time' },
	'and the times of Trivy'
);

# what is running, a late part, on the host and in its OSLVMs
{
	require System::InvAndConf::Packages::Processes;
	my $root = File::Temp::tempdir( CLEANUP => 1 );
	File::Path::make_path("$root/proc/4242/ns");
	symlink( 'mnt:[4026532001]', "$root/proc/4242/ns/mnt" );
	local $System::InvAndConf::Util::ROOT = $root;

	my $report = sub {
		return {
			virtualization => {
				oslvms => [
					{ kind => 'jail',   name => 'www',   running => 1 },
					{ kind => 'lxc',    name => 'build', running => 1, pid => 4242 },
					{ kind => 'docker', name => 'redis', running => 1 },
					{ kind => 'jail',   name => 'old',   running => 0 },
				]
			},
			network => {
				listening => [
					{ port => 22, pids => [812] },
					{ port => 80, pids => [ 900, 999 ] },
					{ port => 53, pids => [999] }
				]
			},
			services => { rows => [ { name => 'sshd', pid => 812 } ] },
			oslvm    => {
				'jail/www' => {
					network  => { listening => [ { port => 80,      pids => [2204] } ] },
					services => { rows      => [ { name => 'nginx', pid  => 2204 } ] },
					skipped  => [],
					errors   => {}
				},
				'lxc/build'    => { skipped => [], errors => {} },
				'docker/redis' => { skipped => [], errors => {} },
			},
			skipped => [],
			errors  => {},
		};
	}; ## end $report = sub

	my %files
		= ( 812 => ['openssh-server'], 900 => [ 'nginx', 'libssl3' ], 2204 => ['nginx'], 5000 => ['gcc'], 6000 => [] );
	my ( %asked, @lookups );
	no warnings qw(redefine once);
	local *System::InvAndConf::Packages::Processes::packages = sub {
		my (%opts) = @_;
		push( @lookups, \%opts );
		return { map { $_ => $files{$_} } grep { defined( $files{$_} ) } @{ $opts{pids} } };
	};
	local *System::InvAndConf::Packages::Processes::processes = sub {
		my (%opts) = @_;
		%asked = %opts;
		die("ps failed\n") if $opts{os} && $opts{os} eq 'failing';
		return [
			{ pid => 812,  command => 'sshd',  service => 'sshd',  jail => undef, other_root => 0 },
			{ pid => 900,  command => 'nginx', service => undef,   jail => undef, other_root => 0 },
			{ pid => 2204, command => 'nginx', service => 'nginx', jail => 'www', other_root => 0 },
			{
				pid        => 5000,
				command    => 'cc',
				service    => undef,
				jail       => undef,
				other_root => 1,
				mnt_ns     => 'mnt:[4026532001]'
			},
			{
				pid        => 6000,
				command    => 'redis',
				service    => undef,
				jail       => undef,
				other_root => 1,
				mnt_ns     => 'mnt:[4026532999]'
			},
			{ pid => 7000, command => 'sh', service => undef, jail => 'gone', other_root => 0 },
		];
	}; ## end *System::InvAndConf::Packages::Processes::processes = sub
	use warnings;

	my $collected = $report->();
	my $running   = $P->running( collected => $collected, oslvms => ['packages.running'], libraries => 0 );
	is_deeply(
		$running,
		[
			{ package => 'libssl3',        commands => ['nginx'], services => [] },
			{ package => 'nginx',          commands => ['nginx'], services => [] },
			{ package => 'openssh-server', commands => ['sshd'],  services => ['sshd'] },
		],
		'running, the packages of the host\'s own processes'
	);
	is_deeply(
		$asked{services},
		[ { name => 'sshd', pid => 812, jail => undef }, { name => 'nginx', pid => 2204, jail => 'www' } ],
		'the processes listed with the services of the host and its jails'
	);
	is( $lookups[0]{libraries}, 0, 'libraries as given' );
	is_deeply(
		[ map { $_->{packages} } @{ $collected->{network}{listening} } ],
		[ ['openssh-server'], [ 'libssl3', 'nginx' ], undef ],
		'what listens given its packages, those of every process holding it, undef if none are known'
	);
	is_deeply( $collected->{oslvm}{'jail/www'}{network}{listening}[0]{packages},
		['nginx'], 'and what listens in an OSLVM' );
	is_deeply(
		$collected->{oslvm}{'jail/www'}{packages}{running},
		[ { package => 'nginx', commands => ['nginx'], services => ['nginx'] } ],
		'the processes of a jail, by its name, in its tree'
	);
	is_deeply(
		$collected->{oslvm}{'lxc/build'}{packages}{running},
		[ { package => 'gcc', commands => ['cc'], services => [] } ],
		'those of a container, by the mount namespace of its pid'
	);
	ok(
		!exists( $collected->{oslvm}{'docker/redis'}{packages} ),
		'an OSLVM whose processes are not told apart has none'
	);

	$collected = $report->();
	$P->running( collected => $collected, oslvms => ['users'] );
	ok( !exists( $collected->{oslvm}{'jail/www'}{packages} ), 'not asked for inside OSLVMs, none there' );
	ok( !exists( $collected->{oslvm}{'jail/www'}{network}{listening}[0]{packages} ), 'nor for what listens there' );
	is_deeply( $collected->{network}{listening}[0]{packages}, ['openssh-server'], 'the host still done' );

	$collected = $report->();
	ok( !eval { $P->running( collected => $collected, oslvms => ['packages.running'], os => 'failing' ); 1 },
		'dying if the processes can not be listed' );
	like( $EVAL_ERROR, qr/\Aps failed/, 'with why' );
	is_deeply(
		[ map { $collected->{oslvm}{$_}{skipped} } sort( keys( %{ $collected->{oslvm} } ) ) ],
		[ ['packages.running'], ['packages.running'], ['packages.running'] ],
		'each OSLVM then skipped for it too'
	);

	is( System::InvAndConf->sections->{running_packages}{path}, 'packages.running', 'the section, at its path' );
	is( System::InvAndConf->sections->{stale_processes}{path},
		'services.stale_processes', 'as is that of what is stale' );
}

# inside OSLVMs, each part reached as its entry says
{
	require System::InvAndConf::Packages::Inventory::Updates;
	require System::InvAndConf::Packages::Inventory::Security;
	require System::InvAndConf::Packages::Inventory::Interpreters;
	require System::InvAndConf::Packages::Inventory::LanguageModules;
	my @asked;
	no warnings qw(redefine once);
	local *System::InvAndConf::Packages::Target::same_root = sub { return 0 };
	local *System::InvAndConf::Packages::Target::family    = sub { return 'debian' };
	my $answer = sub {
		my ( $part, $rows ) = @_;
		return sub {
			my ( $class, %opts ) = @_;
			push( @asked, [ $part, { map { $_ => $opts{$_} } qw(os family target) } ] );
			die("pkg -j failed\n") if $part eq 'holds' && ( $opts{target}{jail} // 0 ) == 4;
			# a copy, as each OSLVM is given rows of its own
			return { %{$rows} } if ref($rows) eq 'HASH';
			return [ map { ref($_) ? { %{$_} } : $_ } @{$rows} ];
		};
	}; ## end $answer = sub
	local *System::InvAndConf::Packages::Inventory::Updates::collect
		= $answer->( 'updates', [ { name => 'curl', new_version => '8.9.1' } ] );
	local *System::InvAndConf::Packages::Inventory::Installed::collect
		= $answer->( 'installed', [ { name => 'curl', version => '8.9.0' } ] );
	local *System::InvAndConf::Packages::Inventory::Holds::collect = $answer->( 'holds', ['curl'] );
	local *System::InvAndConf::Packages::Inventory::Repos::collect
		= $answer->( 'repos', [ { name => 'FreeBSD', key => undef } ] );
	local *System::InvAndConf::Packages::Inventory::Security::collect
		= $answer->( 'security',
			{ items => [ { package => 'curl', vuln_id => 'CVE-2026-1' } ], source => 'pkg audit' } );
	local *System::InvAndConf::Packages::Inventory::Interpreters::collect
		= $answer->( 'interpreters', [ { name => 'perl' } ] );
	local *System::InvAndConf::Packages::Inventory::LanguageModules::collect
		= $answer->( 'language_modules', [ { module => 'JSON' } ] );
	use warnings;

	my $report = {
		virtualization => {
			oslvms => [
				{ kind => 'jail',   name => 'www',   running => 1, path => '/jails/www', runtime_id => 3 },
				{ kind => 'jail',   name => 'db',    running => 1, path => '/jails/db',  runtime_id => 4 },
				{ kind => 'lxc',    name => 'build', running => 1, pid  => 4242 },
				{ kind => 'incus',  name => 'web',   running => 1 },
				{ kind => 'docker', name => 'redis', running => 1, raw => { image_id => 'sha256:aa' } },
			]
		},
		skipped => [],
		errors  => {}
	};
	my $trees = System::InvAndConf->collect_oslvms( $report, want => ['packages'] );

	my $jail = $trees->{'jail/www'};
	is_deeply(
		[ sort( keys( %{ $jail->{packages} } ) ) ],
		[qw(holds installed interpreters language_modules repos security updates)],
		'a jail, every part that reaches one, and not those of the host alone'
	);
	is( $jail->{packages}{installed}[0]{update_version}, '8.9.1', 'its packages marked with its own updates' );
	is_deeply( $jail->{packages}{holds},                        [ { name => 'curl' } ], 'its holds as rows' );
	is_deeply( [ @{ $jail->{skipped} }, %{ $jail->{errors} } ], [],                     'none of it skipped' );
	my %asked_of_www = map { $_->[0] => $_->[1] } grep { ( $_->[1]{target}{jail} // 0 ) == 3 } @asked;
	is_deeply(
		$asked_of_www{installed},
		{ os => 'freebsd', family => undef, target => { root => '/jails/www', jail => 3 } },
		'what reads its package database, by its root and ID'
	);
	is_deeply( $asked_of_www{security}, $asked_of_www{installed}, 'as is what checks it' );
	is_deeply(
		[ map { $asked_of_www{$_}{target} } qw(updates interpreters language_modules) ],
		[ { jail => 3 }, { jail => 3 }, { jail => 3 } ],
		'what runs inside it, by its ID alone'
	);

	is_deeply( $trees->{'jail/db'}{skipped}, ['packages.holds'], 'a part failing in one, skipped there' );
	is( $trees->{'jail/db'}{errors}{'packages.holds'}, 'pkg -j failed', 'with why' );
	ok( exists( $trees->{'jail/db'}{packages}{installed} ), 'the rest of it still read' );

	my $container = $trees->{'lxc/build'};
	is_deeply(
		[ sort( keys( %{ $container->{packages} } ) ) ],
		[qw(holds installed repos)],
		'a container, only what reads its package database'
	);
	is( $container->{packages}{installed}[0]{update_version}, undef, 'its updates not known' );
	my ($asked_of_build)
		= grep { $_->[0] eq 'installed' && ( $_->[1]{target}{root} // '' ) eq '/proc/4242/root' } @asked;
	is_deeply(
		$asked_of_build->[1],
		{ os => 'linux', family => 'debian', target => { root => '/proc/4242/root' } },
		'read through the root of its pid, as its own family'
	);

	is_deeply(
		$trees->{'incus/web'}{skipped},
		[qw(packages.installed packages.holds packages.repos)],
		'a container that can not be reached, skipped for what would read it'
	);
	is( $trees->{'incus/web'}{errors}{'packages.installed'}, 'no pid to reach its root by', 'with why' );
	is_deeply( $trees->{'docker/redis'}, { skipped => [], errors => {} }, 'a Docker container, not read this way' );

	@asked = ();
	$trees = System::InvAndConf->collect_oslvms( $report, want => ['packages.holds'] );
	is_deeply( [ sort( keys( %{ $trees->{'jail/www'}{packages} } ) ) ], ['holds'], 'only the paths asked for' );
	is_deeply( $trees->{'incus/web'}{skipped},                          ['packages.holds'], 'and only those skipped' );
}

# what Trivy finds, added to the trees of the OSLVMs
{
	require System::InvAndConf::Packages::Inventory::Security::scanners::Trivy;
	my $report = sub {
		return {
			virtualization => {
				oslvms => [
					{ kind => 'lxc',    name => 'build',  running => 1, pid  => 4242 },
					{ kind => 'lxc',    name => 'new',    running => 1, pid  => 4343 },
					{ kind => 'lxc',    name => 'unread', running => 1, pid  => 4444 },
					{ kind => 'jail',   name => 'www',    running => 1, path => '/jails/www' },
					{ kind => 'docker', name => 'redis',  running => 1, raw  => { image_id => 'sha256:aa' } },
					{ kind => 'podman', name => 'old',    running => 0, raw  => { image_id => 'sha256:bb' } },
					{ kind => 'docker', name => 'odd',    running => 1, raw  => {} },
				]
			},
			oslvm => {
				'lxc/build'  => { packages => { installed => [ { name => 'curl' } ] }, skipped => [], errors => {} },
				'lxc/new'    => { packages => { installed => [] }, skipped => [], errors => {} },
				'lxc/unread' => { skipped => ['packages.installed'], errors => {} },
				'jail/www'   => {
					packages => { installed => [], security => { items => [], source => 'pkg audit' } },
					skipped  => [],
					errors   => {}
				},
				'docker/redis' => { skipped => [], errors => {} },
				'podman/old'   => { skipped => [], errors => {} },
				'docker/odd'   => { skipped => [], errors => {} },
			},
			skipped => [],
			errors  => {},
		};
	}; ## end $report = sub

	my ( %roots_asked, %images_asked );
	my $trivy_there = 1;
	no warnings qw(redefine once);
	local *System::InvAndConf::Packages::Inventory::Security::scanners::Trivy::roots = sub {
		my ( $class, %opts ) = @_;
		%roots_asked = %opts;
		return undef if !$trivy_there;
		return {
			'lxc/build' => {
				items => [
					{ package => 'curl', vuln_id => 'CVE-2026-1', target => 'proc/4242/root/usr/bin/curl' },
					{
						package => 'flask',
						vuln_id => 'CVE-2026-2',
						target  => '/proc/4242/root/srv/app/requirements.txt',
						source  => 'trivy pip'
					},
					{ package => 'libc', vuln_id => 'CVE-2026-3' },
				]
			}
		};
	}; ## end *System::InvAndConf::Packages::Inventory::Security::scanners::Trivy::roots = sub
	local *System::InvAndConf::Packages::Inventory::Security::scanners::Trivy::images = sub {
		my ( $class, %opts ) = @_;
		%images_asked = %opts;
		return undef if !$trivy_there;
		return {
			'sha256:aa' => {
				packages => [ { name    => 'redis' } ],
				items    => [ { package => 'redis', vuln_id => 'CVE-2026-4', source => 'trivy' } ]
			}
		};
	}; ## end *System::InvAndConf::Packages::Inventory::Security::scanners::Trivy::images = sub
	use warnings;

	my $collected = $report->();
	my $scans     = $P->oslvm_scans(
		collected => $collected,
		oslvms    => ['packages'],
		state_dir => '/var/db/agent',
		trivy     => { interval => 3600 }
	);
	is_deeply( $scans, { roots => 2, images => 2 }, 'oslvm_scans, how many roots and images were asked of Trivy' );
	is_deeply(
		$roots_asked{targets},
		{ 'lxc/build' => '/proc/4242/root', 'lxc/new' => '/proc/4343/root' },
		'every container whose packages were read, in one call'
	);
	is_deeply(
		[ @roots_asked{qw(state_dir interval)} ],
		[ '/var/db/agent', 3600 ],
		'with the state dir and Trivy options'
	);
	is_deeply(
		$images_asked{images},
		{ 'sha256:aa' => 'docker', 'sha256:bb' => 'podman' },
		'every image, running or not, in one call'
	);
	is_deeply(
		$collected->{oslvm}{'lxc/build'}{packages}{security},
		{
			items => [
				{ package => 'curl', vuln_id => 'CVE-2026-1', target => '/usr/bin/curl', source => 'trivy' },
				{
					package => 'flask',
					vuln_id => 'CVE-2026-2',
					target  => '/srv/app/requirements.txt',
					source  => 'trivy pip'
				},
				{ package => 'libc', vuln_id => 'CVE-2026-3', source => 'trivy' },
			],
			sources => ['trivy'],
			source  => 'trivy'
		},
		'a container\'s findings, files as seen inside it, source kept or trivy'
	);
	is_deeply( $collected->{oslvm}{'lxc/new'}{packages}{security}{items}, [], 'one not scanned yet has none' );
	ok( !exists( $collected->{oslvm}{'lxc/unread'}{packages} ), 'one whose packages were not read is left alone' );
	is( $collected->{oslvm}{'jail/www'}{packages}{security}{source}, 'pkg audit', 'as is a jail, checked natively' );
	is_deeply(
		$collected->{oslvm}{'docker/redis'}{packages}{installed},
		[ { name => 'redis' } ],
		'a Docker container, the packages of its image'
	);
	is_deeply(
		$collected->{oslvm}{'docker/redis'}{packages}{security}{items},
		[ { package => 'redis', vuln_id => 'CVE-2026-4', source => 'trivy image' } ],
		'and its findings, as of an image'
	);
	is_deeply(
		[
			map {
				[
					$collected->{oslvm}{$_}{skipped},
					@{ $collected->{oslvm}{$_}{errors} }{qw(packages.installed packages.security)}
				]
			} 'podman/old',
			'docker/odd'
		],
		[
			[ [qw(packages.installed packages.security)], ('its image has not been scanned yet') x 2 ],
			[ [qw(packages.installed packages.security)], ('no image ID') x 2 ],
		],
		'one not scanned yet, or without an image ID, skipped for both, with why for both'
	);

	$trivy_there = 0;
	$collected   = $report->();
	$P->oslvm_scans( collected => $collected, oslvms => ['packages'] );
	is_deeply(
		[ map { $collected->{oslvm}{$_}{skipped} } 'lxc/build', 'docker/redis' ],
		[ ['packages.security'],                                [qw(packages.installed packages.security)] ],
		'without Trivy, the findings of containers skipped, and all of those from images'
	);
	is( $collected->{oslvm}{'docker/redis'}{errors}{'packages.installed'}, 'trivy is off or not installed',
		'with why' );

	is( $P->oslvm_scans( collected => $report->(), oslvms => ['users'] ),
		undef, 'nothing done unless asked for inside OSLVMs' );
	is( $P->oslvm_scans( collected => { skipped => [], errors => {} }, oslvms => ['packages'] ),
		undef, 'nor without any' );
}

done_testing;
