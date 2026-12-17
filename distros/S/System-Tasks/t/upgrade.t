#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp  qw(tempdir);
use File::Slurp ();
use System::Tasks::Type::package;
use System::Tasks;

my $upgrade = 'System::Tasks::Type::package';

my %facts = (
	family    => 'debian',
	release   => { ID => 'debian' },
	installed => [ { name => 'openssl', version => '3.0.13-1' }, { name => 'curl', version => '8.5-1' } ],
	held      => ['curl'],
	root      => 1,
	dnf       => 1,
);
my $plan    = sub { return $upgrade->can('plan')->( %facts, @_ ) };
my $refused = sub {
	my $error = '';
	if ( !eval { $plan->(@_); 1 } ) {
		$error = $EVAL_ERROR;
	}
	return $error;
};

my $named = $plan->( details => { packages => [ 'openssl', 'curl', 'zsh' ] } );
is_deeply( $named->{packages}, ['openssl'], 'only installed and not held' );
is_deeply(
	$named->{skipped},
	[ { name => 'curl', why => 'held' }, { name => 'zsh', why => 'not installed' } ],
	'skipped with why'
);
is( scalar( @{ $named->{steps} } ), 1, 'no refresh by default' );
is_deeply(
	$named->{steps}[0]{command},
	[
		'apt-get',                         'install', '--only-upgrade',                  '-y',
		'-q',                              '-o',      'Dpkg::Options::=--force-confdef', '-o',
		'Dpkg::Options::=--force-confold', '-o',      'DPkg::Lock::Timeout=300',         'openssl'
	],
	'apt only upgrades'
);
is_deeply(
	{
		map { $_ => $named->{steps}[0]{env}{$_} }
			qw(DEBIAN_FRONTEND APT_LISTCHANGES_FRONTEND APT_LISTBUGS_FRONTEND NEEDRESTART_MODE LC_ALL)
	},
	{
		DEBIAN_FRONTEND          => 'noninteractive',
		APT_LISTCHANGES_FRONTEND => 'none',
		APT_LISTBUGS_FRONTEND    => 'none',
		NEEDRESTART_MODE         => 'l',
		LC_ALL                   => 'C'
	},
	'apt env'
);
my $full = $plan->( details => { full => 1, update_db => 1, packages => ['ignored'] } );
is_deeply( [ map { $_->{command}[1] } @{ $full->{steps} } ], [ 'update', 'dist-upgrade' ],
	'refresh then dist-upgrade' );
is_deeply( $full->{packages}, [], 'named packages ignored for full' );
is( scalar( @{ $plan->( details => { packages => ['zsh'] } )->{steps} } ), 0, 'nothing to do' );

like( $refused->( details => {} ),                                   qr/no packages given/, 'something to do needed' );
like( $refused->( details => { packages => ['-y'] } ),               qr/not valid/,         'bad name' );
like( $refused->( root => 0, details => { full => 1 } ),             qr/as root/,           'needs root' );
like( $refused->( family => undef, details => { full => 1 } ),       qr/no supported/,      'unknown family' );
like( $refused->( dpkg_interrupted => 1, details => { full => 1 } ), qr/dpkg --configure -a/, 'interrupted dpkg' );

my $command = sub {
	my ( $family, $details, %extra ) = @_;
	return [ map { join( ' ', @{ $_->{command} } ) }
			@{ $plan->( %extra, family => $family, details => $details )->{steps} } ];
};
my %one = ( packages => ['openssl'] );
is_deeply( $command->( 'freebsd', \%one ), ['pkg upgrade -y -U openssl'], 'pkg without refresh' );
is_deeply(
	$command->( 'freebsd', { %one, update_db => 1 } ),
	[ 'pkg update', 'pkg upgrade -y openssl' ],
	'pkg with refresh'
);
is( $plan->( family => 'freebsd', details => \%one )->{steps}[0]{env}{ASSUME_ALWAYS_YES}, 'yes', 'pkg env' );
is_deeply( $command->( 'rhel', { %one, update_db => 1 } ), [ 'dnf -y makecache', 'dnf -y upgrade openssl' ], 'dnf' );
is_deeply( $command->( 'rhel', \%one, dnf => 0 ), ['yum -y update openssl'], 'yum without dnf' );
is_deeply( $command->( 'suse', \%one ), ['zypper -n --no-refresh update --auto-agree-with-licenses openssl'],
	'zypper' );
is_deeply(
	$command->(
		'suse', { full => 1 }, release => { ID => 'opensuse-tumbleweed' }
	),
	['zypper -n --no-refresh dup --auto-agree-with-licenses'],
	'Tumbleweed full is dup'
);
is_deeply(
	$command->( 'suse', { full => 1 }, release => { ID => 'opensuse-leap' } ),
	['zypper -n --no-refresh update --auto-agree-with-licenses'],
	'Leap full is update'
);
is_deeply( $command->( 'alpine', \%one ), ['apk upgrade openssl'], 'apk' );
is_deeply(
	$command->( 'gentoo', { full => 1, update_db => 1 } ),
	[ 'emaint sync -a', 'emerge --update --deep --newuse --ask=n --quiet-build @world' ],
	'emerge full'
);
like( $refused->( family => 'arch', details => \%one ), qr/allow_full/, 'Arch needs allow_full' );
is_deeply( $command->( 'arch', { %one, allow_full => 1 } ), ['pacman -Syu --noconfirm'], 'Arch full upgrade' );

my $report = $upgrade->can('report')->(
	[
		{ name => 'openssl', version => '1' },
		{ name => 'zlib',    version => '2' },
		{ name => 'gone',    version => '3' }
	],
	[
		{ name => 'openssl', version => '1.1' },
		{ name => 'zlib',    version => '2' },
		{ name => 'new',     version => '4' }
	],
	{ full => 1, packages => [], skipped => [] }
);
is( $report, "removed gone 3\ninstalled new 4\nupgraded openssl 1 -> 1.1\n", 'full report' );
# a name given as Gentoo installs it, without its category
my $gentoo_plan = $plan->( family => 'gentoo', os => 'linux', details => { packages => ['openssl'], dry_run => 1 } );
is( $gentoo_plan->{family}, 'gentoo', 'the family kept in the plan' );
$gentoo_plan->{dry_run} = 0;
is(
	$upgrade->can('report')->(
		[ { name => 'dev-libs/openssl', version => '3.0.13' } ],
		[ { name => 'dev-libs/openssl', version => '3.0.15' } ],
		{ %{$gentoo_plan}, packages => ['openssl'], skipped => [] }
	),
	"upgraded dev-libs/openssl 3.0.13 -> 3.0.15\n",
	'a name given without its category is matched to what is installed'
);
like(
	$upgrade->can('report')->(
		[],
		[],
		{
			full     => 0,
			packages => [],
			skipped  => [ { name => 'zsh', why => 'not installed' } ]
		}
	),
	qr/\Askipped zsh, not installed\n\z/,
	'skipped report'
);

# jails
my %freebsd = (
	family    => 'freebsd',
	release   => {},
	installed => [ { name => 'curl', version => '8.10.0' } ],
	held      => [],
	root      => 1,
	jails     => {
		www => {
			installed => [ { name => 'nginx', version => '1.26.1' }, { name => 'openssl', version => '3.0.13,1' } ],
			held      => ['openssl'],
		},
	},
);
my $jail_plan = $upgrade->can('plan')->(
	%freebsd,
	details => {
		jails => {
			www => [ 'nginx', 'openssl', 'zsh' ],
			db  => ['postgresql17-server']
		}
	}
);
is_deeply(
	[ map { $_->{command} } @{ $jail_plan->{steps} } ],
	[ [ 'pkg', '-j', 'www', 'upgrade', '-y', '-U', 'nginx' ] ],
	'only the jail is upgraded, with pkg -j'
);
is_deeply( $jail_plan->{packages}, [], 'host left alone' );
is_deeply(
	$jail_plan->{jails}{www}{skipped},
	[ { name => 'openssl', why => 'held' }, { name => 'zsh', why => 'not installed' } ],
	'jail skips'
);
is_deeply(
	$jail_plan->{jails}{db}{skipped},
	[
		{
			name => 'postgresql17-server',
			why  => 'jail not running or without pkg'
		}
	],
	'jail not running'
);
my $both_plan = $upgrade->can('plan')
	->( %freebsd, details => { packages => ['curl'], update_db => 1, jails => { www => ['nginx'] } } );
is_deeply(
	[ map { join( ' ', @{ $_->{command} } ) } @{ $both_plan->{steps} } ],
	[ 'pkg update', 'pkg upgrade -y curl', 'pkg -j www update', 'pkg -j www upgrade -y nginx' ],
	'host first, then the jails'
);
ok(
	!eval {
		$upgrade->can('plan')->( %freebsd, details => { jails => { '-x' => ['nginx'] } } );
		1;
	},
	'bad jail name refused'
);
ok(
	!eval {
		$upgrade->can('plan')->( %facts, details => { jails => { www => ['nginx'] } } );
		1;
	},
	'jails only on FreeBSD'
);
is(
	$upgrade->can('report')->(
		$freebsd{installed},
		$freebsd{installed},
		$jail_plan,
		$freebsd{jails},
		{
			www => { installed => [ { name => 'nginx', version => '1.26.2' } ] }
		}
	),
	"jail db: skipped postgresql17-server, jail not running or without pkg\n"
		. "jail www: upgraded nginx 1.26.1 -> 1.26.2\n"
		. "jail www: skipped openssl, held\n"
		. "jail www: skipped zsh, not installed\n",
	'report per jail'
);

# phased updates
like(
	join(
		' ',
		@{
			$upgrade->can('plan')->(
				%facts, details => { packages => ['openssl'], include_phased => 1 }
			)->{steps}[0]{command}
		}
	),
	qr/ -o APT::Get::Always-Include-Phased-Updates=true openssl\z/,
	'include_phased passed on to apt'
);

# package tasks, other actions and dry runs
my $install = $upgrade->can('plan')->(
	%facts,
	action  => 'install',
	details => { packages => [ 'tmux', 'openssl' ] }
);
is_deeply( $install->{packages}, ['tmux'], 'install only what is not installed' );
like( join( ' ', @{ $install->{steps}[0]{command} } ), qr/\Aapt-get install -y .* tmux\z/, 'apt-get install' );
is_deeply(
	$upgrade->can('plan')->(
		%facts,
		action  => 'remove',
		details => { packages => [ 'openssl', 'curl' ] }
	)->{skipped},
	[ { name => 'curl', why => 'held' } ],
	'held packages are not removed'
);
is_deeply(
	[
		map { join( ' ', @{ $_->{command} } ) }
			@{ $upgrade->can('plan')->( %facts, action => 'refresh', details => {} )->{steps} }
	],
	['apt-get update -q'],
	'refresh, no packages needed'
);
ok(
	!eval {
		$upgrade->can('plan')->( %facts, action => 'frob', details => { packages => ['x'] } );
		1;
	},
	'bad action'
);
ok(
	!eval {
		$upgrade->can('plan')->( %facts, action => 'install', details => {} );
		1;
	},
	'install needs packages'
);
my $dry = $upgrade->can('plan')->(
	%facts,
	root    => 0,
	action  => 'install',
	details => { packages => ['tmux'], update_db => 1, dry_run => 1 }
);
is( $dry->{dry_run}, 1, 'dry run, without root' );
like( join( ' ', @{ $dry->{steps}[0]{command} } ), qr/ -s tmux\z/, 'simulated' );
is(
	$upgrade->can('report')->( $facts{installed}, $facts{installed}, $dry ),
	"dry run, nothing was changed\nnot run, as it is a change: apt-get update -q\nwould install tmux\n",
	'dry run report'
);
is(
	$upgrade->can('report')->(
		[],
		[],
		{
			action   => 'refresh',
			packages => [],
			skipped  => [],
			steps    => [ {} ],
			jails    => {}
		}
	),
	"refreshed the package database\n",
	'refresh report'
);

# hold and unhold
my $hold = $plan->( action => 'hold', details => { packages => [ 'openssl', 'curl' ] } );
is_deeply( [ map { join( ' ', @{ $_->{command} } ) } @{ $hold->{steps} } ],
	['apt-mark hold openssl'], 'apt-mark hold' );
is(
	$upgrade->can('report')->( $facts{installed}, $facts{installed}, $hold, {}, {}, [ 'curl', 'openssl' ] ),
	"held openssl\nskipped curl, already held\n",
	'hold report'
);
my $dry_hold = $plan->(
	root    => 0,
	action  => 'hold',
	details => { packages => ['openssl'], dry_run => 1 }
);
is(
	$upgrade->can('report')->( $facts{installed}, $facts{installed}, $dry_hold ),
	"dry run, nothing was changed\nnot run, as it is a change: apt-mark hold openssl\nwould hold openssl\n",
	'dry run hold report'
);
my $jail_unhold = $upgrade->can('plan')->(
	%freebsd,
	action  => 'unhold',
	details => { jails => { www => [ 'openssl', 'nginx' ] } }
);
is_deeply(
	[ map { join( ' ', @{ $_->{command} } ) } @{ $jail_unhold->{steps} } ],
	['pkg -j www unlock -y openssl'],
	'jail unhold with pkg -j'
);
is(
	$upgrade->can('report')->(
		[], [], $jail_unhold, $freebsd{jails},
		{ www => { installed => $freebsd{jails}{www}{installed}, held => [] } }
	),
	"jail www: unheld openssl\njail www: skipped nginx, not held\n",
	'jail unhold report'
);
my $jail_refresh = $upgrade->can('plan')->(
	%freebsd,
	action  => 'refresh',
	details => { jails => { www => [], db => [] } }
);
is_deeply( [ map { join( ' ', @{ $_->{command} } ) } @{ $jail_refresh->{steps} } ],
	['pkg -j www update'], 'refresh only the running jails asked for, the host left alone' );
is_deeply(
	$jail_refresh->{jails}{db}{skipped},
	[ { name => 'refresh', why => 'jail not running or without pkg' } ],
	'jail not running'
);
is( $jail_refresh->{host_steps},        0, 'no host steps' );
is( $jail_refresh->{jails}{www}{steps}, 1, 'one for the jail' );
is(
	$upgrade->can('report')->( [], [], $jail_refresh, $freebsd{jails}, $freebsd{jails}, undef, ['ok'] ),
	"jail db: skipped refresh, jail not running or without pkg\njail www: refreshed the package database\n",
	'a jail refresh reports no host line'
);
is(
	$upgrade->can('report')->( [], [], $jail_refresh, $freebsd{jails}, $freebsd{jails}, undef, ['failed'] ),
	"jail db: skipped refresh, jail not running or without pkg\njail www: could not refresh the package database\n",
	'a failed jail refresh says so'
);
my $host_refresh = $plan->( action => 'refresh', details => {} );
is( $host_refresh->{host_steps}, scalar( @{ $host_refresh->{steps} } ), 'a host refresh, its steps the host\'s' );
is(
	$upgrade->can('report')->( [], [], $host_refresh, {}, {}, undef, [ ('failed') x $host_refresh->{host_steps} ] ),
	"could not refresh the package database\n",
	'a failed host refresh says so'
);

# the runner, against a fake apt-get
my $bin = tempdir( CLEANUP => 1 );
File::Slurp::write_file( "$bin/apt-get", "#!/bin/sh\necho \"apt-get \$* \$DEBIAN_FRONTEND\"\n" );
chmod( 0755, "$bin/apt-get" );
my $tmp = tempdir( CLEANUP => 1 );
{
	no warnings qw(redefine once);
	local $System::Tasks::Type::package::PATH                          = $bin;
	local *System::Tasks::Type::package::facts                         = sub { return {%facts} };
	local *System::InvAndConf::Packages::Inventory::Installed::collect = sub {
		return [ { name => 'openssl', version => '3.0.15-1' }, { name => 'curl', version => '8.5-1' } ];
	};
	my $runner = System::Tasks->new( tmp_dir => "$tmp/tmp" );
	my $result = $runner->run(
		task => {
			id          => 9,
			job_type    => 'package_upgrade',
			job_details => { packages => [ 'openssl', 'curl' ] },
			run_timeout => 60
		},
		output_dir => "$tmp/out",
	);
	is( $result->{state}, 'ok', 'upgrade ran' );
	my $stdout = File::Slurp::read_file("$tmp/out/stdout");
	like( $stdout, qr/^apt-get install --only-upgrade .* openssl noninteractive$/m, 'apt-get run with its env' );
	like( $stdout, qr/^upgraded openssl 3\.0\.13-1 -> 3\.0\.15-1$/m,                'what changed' );
	# how a skip is worded is the library's, so only that the line names
	# curl and the why the plan gave for skipping it
	my ($curl_skipped) = grep { $_->{name} eq 'curl' } @{ $named->{skipped} };
	like( $stdout, qr/^.*\bcurl\b.*\Q$curl_skipped->{why}\E$/m, 'what was skipped' );

	$result = $runner->run(
		task => {
			id          => 10,
			job_type    => 'package',
			job_details => { action => 'install', packages => ['tmux'], dry_run => 1 },
			run_timeout => 60
		},
		output_dir => "$tmp/out-package",
	);
	is( $result->{state}, 'ok', 'package task ran' );
	$stdout = File::Slurp::read_file("$tmp/out-package/stdout");
	like( $stdout, qr/^apt-get install .* -s tmux noninteractive$/m,        'simulated install run' );
	like( $stdout, qr/^dry run, nothing was changed\nwould install tmux$/m, 'dry run said so' );

	$result = $runner->run(
		task => {
			id          => 11,
			job_type    => 'package',
			job_details => { packages => ['tmux'] },
			run_timeout => 60
		},
		output_dir => "$tmp/out-noaction",
	);
	is( $result->{state}, 'errored', 'package task without a action errors' );
}

done_testing;
