#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp qw(tempdir);
use System::InvAndConf::Packages::Config;

my $M     = 'System::InvAndConf::Packages::Config';
my $valid = $M->can('valid_package_name');
ok( $valid->( 'libssl3:amd64',     'debian' ), 'arch qualified name' );
ok( $valid->( 'g++',               'rhel' ),   'plus signs' );
ok( $valid->( 'dev-libs/openssl',  'gentoo' ), 'Gentoo atom' );
ok( !$valid->( 'dev-libs/openssl', 'debian' ), 'slash only for Gentoo' );
ok( !$valid->( '-y',               'debian' ), 'no leading dash' );
ok( !$valid->( 'openssh-server-',  'debian' ), 'no trailing dash, which apt takes as remove' );
ok( !$valid->( 'a b',              'debian' ), 'no spaces' );
ok( !$valid->( 'openssl=3.0',      'debian' ), 'no versions' );
ok( !$valid->( '$(reboot)',        'debian' ), 'no shell' );

my %facts = (
	family    => 'debian',
	release   => { ID => 'debian' },
	installed => [ { name => 'openssl', version => '3.0.13-1' }, { name => 'curl', version => '8.5-1' } ],
	held      => ['curl'],
	root      => 1,
	dnf       => 1,
);
my $plan = sub {
	my (%opts) = @_;
	my $facts = { %facts, %{ delete( $opts{facts} ) // {} } };
	return $M->plan(
		os     => 'linux',
		family => $facts->{family},
		facts  => $facts,
		%opts
	);
}; ## end $plan = sub
my $refused = sub {
	my $error = '';
	if ( !eval { $plan->(@_); 1 } ) {
		$error = $EVAL_ERROR;
	}
	return $error;
};
my $commands = sub {
	return [ map { join( ' ', @{ $_->{command} } ) } @{ $plan->(@_)->{steps} } ];
};

# upgrade
my $named = $plan->( action => 'upgrade', packages => [ 'openssl', 'curl', 'zsh' ] );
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
my $full = $plan->(
	action   => 'upgrade',
	full     => 1,
	refresh  => 1,
	packages => ['ignored']
);
is_deeply( [ map { $_->{command}[1] } @{ $full->{steps} } ], [ 'update', 'dist-upgrade' ],
	'refresh then dist-upgrade' );
is_deeply( $full->{packages}, [], 'named packages ignored for full' );
is( scalar( @{ $plan->( action => 'upgrade', packages => ['zsh'] )->{steps} } ), 0, 'nothing to do' );

like( $refused->( action => 'upgrade' ),                     qr/no packages given/, 'something to do needed' );
like( $refused->( action => 'upgrade', packages => ['-y'] ), qr/not valid/,         'bad name' );
like( $refused->( action => 'frob', packages => ['x'] ),     qr/is not install/,    'bad action' );
like( $refused->( action => 'upgrade', full => 1, facts => { root => 0 } ), qr/as root/,      'needs root' );
like( $refused->( action => 'upgrade', full => 1, family => undef ),        qr/no supported/, 'unknown family' );
like(
	$refused->(
		action => 'upgrade',
		full   => 1,
		facts  => { dpkg_interrupted => 1 }
	),
	qr/dpkg --configure -a/,
	'interrupted dpkg'
);
like(
	$refused->(
		action   => 'install',
		packages => ['x'],
		target   => { root => '/proc/1/root' }
	),
	qr/root can not be managed/,
	'roots are not managed'
);
like(
	$refused->(
		action   => 'install',
		packages => ['x'],
		target   => { jail => 'www' }
	),
	qr/only managed on FreeBSD/,
	'jails only on FreeBSD'
);

# install and remove
my $install = $plan->( action => 'install', packages => [ 'tmux', 'openssl' ] );
is_deeply( $install->{packages}, ['tmux'], 'install only what is not installed' );
is_deeply( $install->{skipped},  [ { name => 'openssl', why => 'already installed' } ], 'installed skipped' );
like( join( ' ', @{ $install->{steps}[0]{command} } ), qr/\Aapt-get install -y .* tmux\z/, 'apt-get install' );
my $remove = $plan->( action => 'remove', packages => [ 'openssl', 'curl', 'zsh' ] );
is_deeply( $remove->{packages}, ['openssl'], 'remove only installed and not held' );
like( join( ' ', @{ $remove->{steps}[0]{command} } ), qr/\Aapt-get remove -y .* openssl\z/, 'apt-get remove' );
is_deeply( $commands->( action => 'refresh' ), ['apt-get update -q'], 'refresh only' );

# per family
my %one     = ( packages => ['openssl'] );
my %freebsd = ( os       => 'freebsd', family => undef, facts => { family => 'freebsd' } );
is_deeply( $commands->( %freebsd, action => 'upgrade', %one ), ['pkg upgrade -y -U openssl'], 'pkg without refresh' );
is_deeply(
	$commands->( %freebsd, action => 'upgrade', %one, refresh => 1 ),
	[ 'pkg update', 'pkg upgrade -y openssl' ],
	'pkg with refresh'
);
is( $plan->( %freebsd, action => 'upgrade', %one )->{steps}[0]{env}{ASSUME_ALWAYS_YES}, 'yes', 'pkg env' );
is_deeply(
	$commands->( %freebsd, action => 'install', packages => ['nginx'] ),
	['pkg install -y -U nginx'],
	'pkg install'
);
is_deeply( $commands->( %freebsd, action => 'remove', %one ), ['pkg delete -y openssl'], 'pkg delete' );

my %rhel = ( family => 'rhel', facts => { family => 'rhel' } );
is_deeply( $commands->( %rhel, action => 'upgrade', %one, refresh => 1 ),
	[ 'dnf -y makecache', 'dnf -y upgrade openssl' ], 'dnf' );
is_deeply(
	$commands->(
		%rhel,
		action => 'upgrade',
		%one, facts => { family => 'rhel', dnf => 0 }
	),
	['yum -y update openssl'],
	'yum without dnf'
);
is_deeply( $commands->( %rhel, action => 'install', packages => ['tmux'] ), ['dnf -y install tmux'], 'dnf install' );

my %suse = ( family => 'suse', facts => { family => 'suse' } );
is_deeply( $commands->( %suse, action => 'upgrade', %one ),
	['zypper -n --no-refresh update --auto-agree-with-licenses openssl'], 'zypper' );
is_deeply(
	$commands->(
		%suse,
		action => 'upgrade',
		full   => 1,
		facts  => { release => { ID => 'opensuse-tumbleweed' } }
	),
	['zypper -n --no-refresh dup --auto-agree-with-licenses'],
	'Tumbleweed full is dup'
);
is_deeply(
	$commands->(
		%suse,
		action => 'upgrade',
		full   => 1,
		facts  => { release => { ID => 'opensuse-leap' } }
	),
	['zypper -n --no-refresh update --auto-agree-with-licenses'],
	'Leap full is update'
);
is_deeply( $commands->( %suse, action => 'remove', %one ), ['zypper -n --no-refresh remove openssl'], 'zypper remove' );
is_deeply(
	(
		System::InvAndConf::Packages::Config::backends::Linux::SUSE->steps(
			action   => 'install',
			packages => ['tmux'],
			facts    => {}
		)
	)[0]{ok_exits},
	[ 0, 102, 103, 106, 107 ],
	'zypper reboot needed and the like are not failures'
);

my %alpine = ( family => 'alpine', facts => { family => 'alpine' } );
is_deeply( $commands->( %alpine, action => 'upgrade', %one ),                 ['apk upgrade openssl'], 'apk' );
is_deeply( $commands->( %alpine, action => 'install', packages => ['tmux'] ), ['apk add tmux'],        'apk add' );

my %gentoo = ( family => 'gentoo', facts => { family => 'gentoo' } );
is_deeply(
	$commands->( %gentoo, action => 'upgrade', full => 1, refresh => 1 ),
	[ 'emaint sync -a', 'emerge --update --deep --newuse --ask=n --quiet-build @world' ],
	'emerge full'
);
is_deeply( $commands->( %gentoo, action => 'remove', %one ), ['emerge --depclean --ask=n openssl'], 'emerge depclean' );
is_deeply(
	$commands->(
		%gentoo,
		action => 'remove',
		%one,
		facts =>
			{ family => 'gentoo', installed => [ { name => 'dev-libs/openssl', version => '3.0.13' } ], held => [] }
	),
	['emerge --depclean --ask=n openssl'],
	'a bare Gentoo name matches its category/name'
);
{
	my $gentoo_before  = [ { name => 'dev-libs/openssl', version => '3.3.2' } ];
	my $gentoo_upgrade = $plan->(
		%gentoo,
		action => 'upgrade',
		%one,
		facts => { family => 'gentoo', installed => $gentoo_before, held => [] }
	);
	is(
		$M->changes( $gentoo_before, [ { name => 'dev-libs/openssl', version => '3.4.1' } ], $gentoo_upgrade ),
		"upgraded dev-libs/openssl 3.3.2 -> 3.4.1\n",
		'a bare Gentoo name said as its category/name in changes'
	);
	my $two_categories = [ { name => 'dev-libs/tool', version => '1' }, { name => 'app-misc/tool', version => '2' } ];
	is(
		$M->changes(
			$two_categories,
			[ { name => 'dev-libs/tool', version => '1.1' }, { name => 'app-misc/tool', version => '2' } ],
			{ action => 'upgrade', family => 'gentoo', packages => ['tool'], skipped => [] }
		),
		"unchanged app-misc/tool 2, already the newest\nupgraded dev-libs/tool 1 -> 1.1\n",
		'one in two categories, said as each'
	);
}
{
	my $debian_before = [ { name => 'libssl3t64', version => '3.5.1-1', arch => 'amd64' } ];
	my $arch_upgrade  = $plan->(
		action   => 'upgrade',
		packages => ['libssl3t64:amd64'],
		facts    => { installed => $debian_before, held => [] }
	);
	is_deeply(
		[ $arch_upgrade->{packages}, $arch_upgrade->{skipped} ],
		[ ['libssl3t64:amd64'],      [] ],
		'a Debian name:arch taken as installed'
	);
	is(
		$M->changes(
			$debian_before, [ { name => 'libssl3t64', version => '3.5.2-1', arch => 'amd64' } ],
			$arch_upgrade
		),
		"upgraded libssl3t64 3.5.1-1 -> 3.5.2-1\n",
		'and said as its name in changes'
	);
	is_deeply(
		$plan->(
			%rhel,
			action   => 'upgrade',
			packages => ['openssl:x86_64'],
			facts    => {
				family    => 'rhel',
				installed => [ { name => 'openssl', version => '3.2.2', arch => 'x86_64' } ],
				held      => []
			}
		)->{skipped},
		[ { name => 'openssl:x86_64', why => 'not installed' } ],
		'name:arch only for Debian'
	);
}

my %arch = ( family => 'arch', facts => { family => 'arch' } );
like( $refused->( %arch, action => 'upgrade', %one ), qr/allow_full/, 'Arch needs allow_full' );
is_deeply(
	$commands->( %arch, action => 'upgrade', %one, allow_full => 1 ),
	['pacman -Syu --noconfirm'],
	'Arch full upgrade'
);
is_deeply( $commands->( %arch, action => 'refresh' ), ['pacman --noprogressbar -Sy'], 'Arch refresh' );
is_deeply(
	$commands->( %arch, action => 'install', packages => ['tmux'] ),
	['pacman -S --noconfirm --needed tmux'],
	'pacman install'
);
is_deeply(
	$commands->(
		%arch,
		action     => 'install',
		packages   => ['tmux'],
		refresh    => 1,
		allow_full => 1
	),
	['pacman -Syu --noconfirm --needed tmux'],
	'pacman install after a refresh is a full upgrade with it, never -Sy then -S'
);
like(
	$refused->( %arch, action => 'install', packages => ['tmux'], refresh => 1 ),
	qr/after a refresh without upgrading, a full upgrade needs allow_full/,
	'which needs allow_full'
);
is_deeply(
	$commands->( %arch, action => 'upgrade', full => 1, refresh => 1 ),
	['pacman -Syu --noconfirm'],
	'a full upgrade refreshes on its own'
);

# hold and unhold
my $hold = $plan->(
	action   => 'hold',
	packages => [ 'openssl', 'curl', 'zsh' ],
	refresh  => 1
);
is_deeply( $hold->{packages}, ['openssl'], 'only installed and not held' );
is_deeply( $hold->{skipped}, [ { name => 'curl', why => 'already held' }, { name => 'zsh', why => 'not installed' } ],
	'hold skips' );
is_deeply( [ map { join( ' ', @{ $_->{command} } ) } @{ $hold->{steps} } ],
	['apt-mark hold openssl'], 'apt-mark, no refresh' );
my $unhold = $plan->( action => 'unhold', packages => [ 'curl', 'openssl' ] );
is_deeply( $unhold->{packages}, ['curl'],                                     'only held ones unheld' );
is_deeply( $unhold->{skipped},  [ { name => 'openssl', why => 'not held' } ], 'unhold skips' );
my $dry_hold = $plan->( action => 'hold', packages => ['openssl'], dry_run => 1 );
is_deeply( $dry_hold->{steps}, [], 'a dry run holds nothing' );
is( join( ' ', @{ $dry_hold->{not_run}[0]{command} } ), 'apt-mark hold openssl', 'and lists it as not run' );
like(
	$refused->(
		action   => 'hold',
		packages => ['openssl'],
		facts    => { held_known => 0 }
	),
	qr/could not be listed/,
	'refused if holds can not be listed'
);
is_deeply(
	$commands->(
		%freebsd,
		action   => 'hold',
		packages => ['openssl'],
		facts    => { family => 'freebsd' }
	),
	['pkg lock -y openssl'],
	'pkg lock'
);
is_deeply(
	$commands->(
		%freebsd,
		action   => 'unhold',
		packages => ['curl'],
		facts    => { family => 'freebsd' }
	),
	['pkg unlock -y curl'],
	'pkg unlock'
);
is_deeply(
	$commands->(
		%rhel,
		action => 'hold',
		%one, facts => { family => 'rhel', versionlock => 1 }
	),
	['dnf -y versionlock add openssl'],
	'dnf versionlock'
);
like(
	$refused->(
		%rhel,
		action => 'hold',
		%one, facts => { family => 'rhel', versionlock => 0 }
	),
	qr/versionlock plugin/,
	'RHEL needs versionlock'
);
is_deeply(
	$commands->( %suse, action => 'unhold', packages => ['curl'] ),
	['zypper -n removelock curl'],
	'zypper removelock'
);
like( $refused->( %arch,   action => 'hold', %one ), qr/not supported for arch/,   'not on Arch' );
like( $refused->( %alpine, action => 'hold', %one ), qr/not supported for alpine/, 'not on Alpine' );
is(
	$M->changes(
		[],
		[],
		{
			action   => 'hold',
			packages => [ 'openssl', 'zlib' ],
			skipped  => [ { name => 'curl', why => 'already held' } ]
		},
		held_after => [ 'curl', 'openssl' ]
	),
	"held openssl\nnot held zlib\nskipped curl, already held\n",
	'hold changes'
);
is(
	$M->changes(
		[], [], { action => 'unhold', packages => [ 'curl', 'zlib' ] }, held_after => ['zlib']
	),
	"unheld curl\nstill held zlib\n",
	'unhold changes'
);

# jails
my $jail = $plan->(
	%freebsd,
	action   => 'upgrade',
	packages => [ 'nginx', 'openssl', 'zsh' ],
	target   => { jail => 'www' },
	facts    => {
		family    => 'freebsd',
		installed => [ { name => 'nginx', version => '1.26.1' }, { name => 'openssl', version => '3.0.13,1' } ],
		held      => ['openssl'],
	}
);
is_deeply(
	[ map { $_->{command} } @{ $jail->{steps} } ],
	[ [ 'pkg', '-j', 'www', 'upgrade', '-y', '-U', 'nginx' ] ],
	'jail upgraded with pkg -j'
);
is_deeply( $jail->{skipped}, [ { name => 'openssl', why => 'held' }, { name => 'zsh', why => 'not installed' } ],
	'jail skips' );
my $stopped = $plan->(
	%freebsd,
	action   => 'upgrade',
	packages => ['postgresql17-server'],
	target   => { jail   => 'db' },
	facts    => { family => 'freebsd', installed => undef }
);
is_deeply(
	$stopped->{skipped},
	[
		{
			name => 'postgresql17-server',
			why  => 'jail not running or without pkg'
		}
	],
	'jail not running'
);

# what changed
is(
	$M->changes(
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
		{ action => 'upgrade', full => 1, packages => [], skipped => [] }
	),
	"removed gone 3\ninstalled new 4\nupgraded openssl 1 -> 1.1\n",
	'full changes'
);
is(
	$M->changes(
		[],
		[],
		{
			action   => 'upgrade',
			full     => 0,
			packages => [],
			skipped  => [ { name => 'zsh', why => 'not installed' } ]
		}
	),
	"skipped zsh, not installed\n",
	'skipped changes'
);
is(
	$M->changes(
		[ { name => 'telnet', version => '1' } ],
		[ { name => 'telnet', version => '1' } ],
		{ action => 'remove', packages => ['telnet'] }
	),
	"not removed telnet 1\n",
	'remove that did not'
);

# phased updates, only apt has them
my $phased_option = 'APT::Get::Always-Include-Phased-Updates=true';
like(
	$commands->( action => 'upgrade', %one, include_phased => 1 )->[0],
	qr/\Aapt-get install --only-upgrade .* -o \Q$phased_option\E openssl\z/,
	'phased with named upgrades'
);
like(
	$commands->( action => 'upgrade', full => 1, include_phased => 1 )->[0],
	qr/\Aapt-get dist-upgrade .* -o \Q$phased_option\E\z/,
	'phased with dist-upgrade'
);
unlike( $commands->( action => 'upgrade', %one )->[0], qr/Phased/, 'not unless asked' );
unlike( $commands->( action => 'remove', %one, include_phased => 1 )->[0], qr/Phased/, 'not for remove' );
is_deeply(
	$commands->( %freebsd, action => 'upgrade', %one, include_phased => 1 ),
	['pkg upgrade -y -U openssl'],
	'left be by other families'
);

# dry runs
my $dry = $plan->(
	action => 'upgrade',
	%one,
	refresh => 1,
	dry_run => 1,
	facts   => { root => 0 }
);
is( $dry->{dry_run}, 1, 'dry run, without root' );
like( join( ' ', @{ $dry->{steps}[0]{command} } ), qr/\Aapt-get install --only-upgrade .* -s openssl\z/, 'apt-get -s' );
is( scalar( @{ $dry->{steps} } ), 1, 'refresh not in the steps' );
is_deeply( [ map { join( ' ', @{ $_->{command} } ) } @{ $dry->{not_run} } ], ['apt-get update -q'], 'refresh not run' );
is_deeply( $plan->( action => 'upgrade', %one )->{not_run},                  [], 'nothing left out of a real run' );
my $dry_commands = sub { return $commands->( @_, dry_run => 1 ) };
is_deeply(
	$dry_commands->( %freebsd, action => 'upgrade', %one, refresh => 1 ),
	['pkg upgrade -n -U openssl'],
	'pkg -n, -U as the refresh is not run'
);
is_deeply( $dry_commands->( %freebsd, action => 'remove', %one ), ['pkg delete -n openssl'], 'pkg delete -n' );
is_deeply(
	$plan->(
		%freebsd,
		action   => 'install',
		packages => ['nginx'],
		dry_run  => 1
	)->{steps}[0]{ok_exits},
	[ 0, 1 ],
	'pkg -n exiting 1 is fine'
);
{
	my $pkg_step = $plan->( %freebsd, action => 'install', packages => ['nginx'], dry_run => 1 )->{steps}[0];
	ok(
		defined(
			System::InvAndConf::Steps::check_output(
				$pkg_step,
				"pkg: No packages available to install matching 'nginx' have been found in the repositories\n"
			)
		),
		'but pkg saying an error still fails'
	);
	is( System::InvAndConf::Steps::check_output( $pkg_step, "pkg: Warning: Major OS version upgrade detected\n" ),
		undef, 'a pkg warning does not' );
	my $dnf_step = $plan->( %rhel, action => 'install', packages => ['tmux'], dry_run => 1 )->{steps}[0];
	ok(
		defined(
			System::InvAndConf::Steps::check_output(
				$dnf_step, "No match for argument: tmux\nError: Unable to find a match: tmux\n"
			)
		),
		'nor does dnf --assumeno saying an error'
	);
	is( System::InvAndConf::Steps::check_output( $dnf_step, "Installing:\n tmux\nOperation aborted.\n" ),
		undef, 'its would change exit is fine' );
}
is_deeply(
	$dry_commands->( %rhel, action => 'install', packages => ['tmux'] ),
	['dnf --assumeno install tmux'],
	'dnf --assumeno'
);
is_deeply(
	$dry_commands->( %suse, action => 'upgrade', %one, refresh => 1 ),
	['zypper -n --no-refresh update --dry-run --auto-agree-with-licenses openssl'],
	'zypper --dry-run'
);
is_deeply( $dry_commands->( %arch, action => 'upgrade', full => 1 ), ['pacman -Su --print'], 'pacman --print, no -y' );
is_deeply( $dry_commands->( %arch, action => 'remove',  %one ), ['pacman -R --print openssl'], 'pacman -R --print' );
is_deeply(
	$dry_commands->( %alpine, action => 'install', packages => ['tmux'] ),
	['apk add --simulate tmux'],
	'apk --simulate'
);
is_deeply(
	$dry_commands->( %gentoo, action => 'upgrade', full => 1 ),
	['emerge --update --deep --newuse --ask=n --quiet-build --pretend @world'],
	'emerge --pretend'
);
my $dry_refresh = $plan->( action => 'refresh', dry_run => 1 );
is_deeply(
	[ $dry_refresh->{steps}, map { $_->{command}[0] } @{ $dry_refresh->{not_run} } ],
	[ [],                    'apt-get' ],
	'a dry run refresh only says what it would run'
);
like( $refused->( action => 'upgrade', full => 1, facts => { root => 0 } ), qr/as root/, 'real runs still need root' );

# apply, against a stand in apt-get
my $bin = tempdir( CLEANUP => 1 );
open( my $fh, '>', "$bin/apt-get" ) or die($OS_ERROR);
print $fh "#!/bin/sh\necho \"apt-get \$* \$DEBIAN_FRONTEND\"\necho oops >&2\n[ \"\$1\" = update ] && exit 3\nexit 0\n";
close($fh);
chmod( 0755, "$bin/apt-get" );
{
	local $System::InvAndConf::Steps::PATH = $bin;
	my $steps = $plan->( action => 'upgrade', %one )->{steps};
	$_->{command}[0] = "$bin/apt-get" foreach ( @{$steps} );
	is_deeply( [ map { $_->{group} } @{$steps} ], [ ('packages') x @{$steps} ], 'all in the packages group' );
	my @chunks;
	my $result = $M->apply( { steps => $steps }, on_output => sub { push( @chunks, @_ ) } );
	is( $result->{ok}, 1, 'applied' );
	like(
		$result->{steps}[0]{output},
		qr/^apt-get install --only-upgrade .* openssl noninteractive$/m,
		'run with its env'
	);
	like( $result->{steps}[0]{output}, qr/^oops$/m, 'stderr merged' );
	ok( scalar(@chunks), 'output passed on as it came' );

	my $failing = $plan->( action => 'upgrade', %one, refresh => 1 )->{steps};
	$_->{command}[0] = "$bin/apt-get" foreach ( @{$failing} );
	$result = $M->apply( { steps => $failing } );
	is( $result->{ok},              0, 'a failing step fails it' );
	is( $result->{steps}[1]{exit}, -1, 'stopped at the failing step, the rest not done' );
	is( $result->{steps}[0]{exit},  3, 'exit code' );
	$failing->[0]{ok_exits} = [ 0, 3 ];
	is( $M->apply( { steps => $failing } )->{ok}, 1, 'ok_exits counted as done' );

	# update_package_db, where the stand in fails on update
	ok(
		!eval {
			$M->update_package_db(
				os     => 'linux',
				family => 'debian',
				facts  => {%facts}
			);
			1;
		},
		'failed update dies'
	);
	like( $EVAL_ERROR, qr/\Aupdating the package database failed, apt-get update -q exited 3\n.*oops/s, 'with why' );
}
{
	my $apk_bin = tempdir( CLEANUP => 1 );
	open( my $apk, '>', "$apk_bin/apk" ) or die($OS_ERROR);
	print $apk "#!/bin/sh\necho \"apk \$*\"\n";
	close($apk);
	chmod( 0755, "$apk_bin/apk" );
	local $System::InvAndConf::Steps::PATH = $apk_bin;
	my $result = $M->update_package_db(
		os     => 'linux',
		family => 'alpine',
		facts  => { %facts, family => 'alpine' }
	);
	is( $result->{ok},               1,              q{update_package_db} );
	is( $result->{steps}[0]{output}, "apk update\n", 'apk update run' );
	require System::InvAndConf::Packages;
	is(
		System::InvAndConf::Packages->update_package_db(
			os     => 'linux',
			family => 'alpine',
			facts  => { %facts, family => 'alpine' }
		)->{steps}[0]{output},
		"apk update\n",
		'from the base module too'
	);
}

# a timeout of undef is the 3600 default, not Steps' 600
{
	no warnings qw(redefine once);
	my $given;
	local *System::InvAndConf::Steps::apply
		= sub { my ( $plan, %opts ) = @_; $given = $opts{timeout}; return { ok => 1, steps => [] } };
	$M->apply( { steps => [] }, timeout => undef );
	is( $given, 3600, 'undef timeout is the default' );
}

done_testing;
