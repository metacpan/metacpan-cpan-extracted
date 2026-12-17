#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp  qw(tempdir);
use File::Path  qw(make_path);
use File::Slurp qw(read_file write_file);
use JSON;
use System::InvAndConf::Util;
use System::InvAndConf::Test  qw(plan_ok);
use System::InvAndConf::Steps qw();
use System::InvAndConf::Locale::Config;

no warnings qw(redefine once);

my $M = 'System::InvAndConf::Locale::Config';

# config checks
is_deeply( [ $M->check_config( {} ) ], [], 'empty config' );
is_deeply(
	[
		$M->check_config(
			{
				default => {
					LC_ALL   => 'C',
					LC_FOO   => 'C',
					LANG     => 'en US',
					LANGUAGE => 'en us',
					LC_TIME  => 'en_GB.UTF-8'
				},
				available       => [ 'en_US.UTF-8', 'en_US.utf8', 'bad name' ],
				remove          => [ 'C', 'en_GB.UTF-8', 'en_US.UTF-8', 'de_DE.UTF-8' ],
				available_exact => [],
				exclude_jails   => [ '*', '-x' ],
				other           => 1,
			}
		)
	],
	[
		'unknown key "other", only default, available, remove, available_exact, and exclude_jails',
		'default LANG "en US" is not a locale name, such as en_US.UTF-8',
		'default LANGUAGE "en us" is not a list of languages, such as en_US:en',
		'default can not set LC_ALL, as it overrides the rest',
		'default "LC_FOO" is not LANG, LANGUAGE, or an LC_ category',
		'available lists en_US.utf8 twice',
		'available "bad name" is not a locale name, such as en_US.UTF-8',
		'remove can not remove C, as libc always has it',
		'remove lists en_GB.UTF-8, which default uses',
		'en_US.UTF-8 is in both available and remove',
		'available_exact is not true or false',
		'exclude_jails "-x" is not a jail name',
	],
	'config errors'
);
is_deeply(
	[ $M->check_config( { available_exact => JSON::true(), remove => ['de_DE.UTF-8'] } ) ],
	['remove can not be used with available_exact, which removes all not in available'],
	'exact and remove'
);
is_deeply(
	[ $M->check_config( { available => ['en_US.UTF-8'], available_exact => 'no' } ) ],
	['available_exact is not true or false'],
	'a string such as no is not a flag, as it would be true'
);
is_deeply(
	[ $M->check_config( { default => 'C', available => 'C', exclude_jails => 'www' } ) ],
	[
		'default is not a hash of LANG, LC_*, and LANGUAGE to locales',
		'available is not an array of locale names',
		'exclude_jails is not an array of jail names, or "*" for all',
	],
	'wrong types'
);
ok( $M->can('excluded')->( { exclude_jails  => ['*'] },   'www' ), 'all jails excluded' );
ok( $M->can('excluded')->( { exclude_jails  => ['www'] }, 'www' ), 'one excluded' );
ok( !$M->can('excluded')->( { exclude_jails => ['db'] },  'www' ), 'not excluded' );

# locale.gen
my $supported = $M->can('parse_supported')->("en_US.UTF-8 UTF-8\nen_US ISO-8859-1\nde_DE.UTF-8 UTF-8\nbad name x\n");
is_deeply(
	$supported,
	{
		'en_US.utf8' => { name => 'en_US.UTF-8', charset => 'UTF-8' },
		en_US        => { name => 'en_US',       charset => 'ISO-8859-1' },
		'de_DE.utf8' => { name => 'de_DE.UTF-8', charset => 'UTF-8' },
	},
	'parse_supported'
);
my $locale_gen = "# This file lists locales that you wish to have built.\n# en_GB.UTF-8 UTF-8\nen_US.UTF-8 UTF-8\n";
is_deeply(
	$M->can('parse_locale_gen')->($locale_gen),
	[
		{ line => 1, name => 'en_GB.UTF-8', charset => 'UTF-8', active => 0 },
		{ line => 2, name => 'en_US.UTF-8', charset => 'UTF-8', active => 1 },
	],
	'parse_locale_gen, prose comments left out'
);
is(
	$M->can('edit_locale_gen')->(
		$locale_gen,
		add    => [ { name => 'en_GB.UTF-8' }, { name => 'de_DE.UTF-8', charset => 'UTF-8' } ],
		remove => ['en_US.UTF-8']
	),
	"# This file lists locales that you wish to have built.\nen_GB.UTF-8 UTF-8\n# en_US.UTF-8 UTF-8\nde_DE.UTF-8 UTF-8\n",
	'edit_locale_gen, uncommented, commented out, and added'
);

# env files
is(
	$M->can('replace_env')
		->( "# set by hand\nLANG=C\nFOO=1\nLC_TIME=C\n", { LC_TIME => 'en_GB.UTF-8', LANG => 'en_US.UTF-8' } ),
	"# set by hand\nLANG=en_US.UTF-8\nLC_TIME=en_GB.UTF-8\nFOO=1\n",
	'replace_env, where the first was, in order'
);
is(
	$M->can('replace_env')
		->( "export CHARSET=UTF-8\nexport LANG=\${LANG:-C.UTF-8}\n", { LANG => 'en_US.UTF-8' }, export => 1 ),
	"export CHARSET=UTF-8\nexport LANG=en_US.UTF-8\n",
	'replace_env, exported'
);
is( $M->can('replace_env')->( undef, {} ), '', 'nothing to nothing' );

# login.conf
my $login_conf = <<'EOF';
# a comment
default:\
	:passwd_format=sha512:\
	:setenv=BLOCKSIZE=K,LC_TIME=en_GB.UTF-8:\
	:umask=022:\
	:charset=UTF-8:\
	:lang=C.UTF-8:

standard:\
	:tc=default:
EOF
is( $M->can('edit_login_conf')->( $login_conf, { LANG => 'en_US.UTF-8', LC_COLLATE => 'C' } ),
	<<'EOF', 'login.conf, setenv merged, lang and charset moved' );
# a comment
default:\
	:lang=en_US.UTF-8:\
	:charset=UTF-8:\
	:passwd_format=sha512:\
	:setenv=BLOCKSIZE=K,LC_COLLATE=C:\
	:umask=022:

standard:\
	:tc=default:
EOF
is(
	$M->can('edit_login_conf')->( "default:\\\n\t:umask=022:\n", { LANG => 'C', LC_TIME => 'en_GB.UTF-8' } ),
	"default:\\\n\t:lang=C:\\\n\t:setenv=LC_TIME=en_GB.UTF-8:\\\n\t:umask=022:\n",
	'a new setenv, no codeset no charset'
);
is( $M->can('edit_login_conf')->( "default:\\\n\t:setenv=LANG=C:\\\n\t:lang=C:\n", {} ),
	"default:\n", 'all cleared, the empty setenv dropped, no backslash left at the end' );
is(
	$M->can('edit_login_conf')->( "default:umask=022:lang=C:\n", { LANG => 'en_US.UTF-8' } ),
	"default:umask=022:\\\n\t:lang=en_US.UTF-8:\\\n\t:charset=UTF-8:\n",
	'one line class'
);
is( $M->can('edit_login_conf')->( "standard:\\\n\t:tc=default:\n", {} ), undef, 'no default class' );

# planning
my $facts_for = sub {
	my (%extra) = @_;
	return {
		os          => 'linux',
		root        => 1,
		jail        => undef,
		target_root => '',
		systemd     => 1,
		family      => 'debian',
		default     =>
			{ source => '/etc/default/locale', vars => { LANG => 'en_US.UTF-8' }, text => "LANG=en_US.UTF-8\n" },
		available   => [ 'C', 'C.UTF-8', 'POSIX', 'en_US.UTF-8' ],
		locale_gen  => { path => '/etc/locale.gen', text => $locale_gen },
		supported   => $supported,
		locales_all => 0,
		tools       => { 'locale-gen' => '/usr/sbin/locale-gen', localectl => '/usr/bin/localectl', cap_mkdb => undef },
		%extra,
	};
}; ## end $facts_for = sub
my $summaries = sub {
	return [ map { $_->{summary} } @{ $_[0]{steps} } ];
};
my $commands = sub {
	return [ map { join( ' ', @{ $_->{command} } ) } grep { $_->{command} } @{ $_[0]{steps} } ];
};

my $plan = $M->plan(
	config => { default => { LANG => 'en_GB.UTF-8', LC_TIME => 'C' }, available => ['en_GB.UTF-8'] },
	facts  => $facts_for->()
);
plan_ok( $plan, 'the plan is well formed' );
is_deeply(
	$summaries->($plan),
	[
		'add en_GB.UTF-8 in /etc/locale.gen',
		'make the locales in /etc/locale.gen',
		'set the default locale to LANG=en_GB.UTF-8, LC_TIME=C'
	],
	'Debian with systemd, locale.gen then the default'
);
is_deeply( $commands->($plan), [ 'locale-gen', 'localectl set-locale LANG=en_GB.UTF-8 LC_TIME=C' ], 'its commands' );
is(
	$plan->{steps}[0]{content},
	"# This file lists locales that you wish to have built.\nen_GB.UTF-8 UTF-8\nen_US.UTF-8 UTF-8\n",
	'locale.gen uncommented'
);
is_deeply( $plan->{steps}[1]{env}, { LC_ALL => 'C', PATH => $System::InvAndConf::Steps::PATH }, 'env' );
is_deeply(
	[ map { $_->{group} } @{ $plan->{steps} } ],
	[ ('locale') x @{ $plan->{steps} } ],
	'all in the locale group'
);
is_deeply( $plan->{skipped}, [], 'nothing skipped' );

$plan = $M->plan(
	config => { default => { LANG => 'en_US.utf8' }, available => ['en_US.UTF-8'] },
	facts  => $facts_for->()
);
is_deeply( $plan->{steps}, [], 'already so' );

$plan = $M->plan( config => { default => { LANG => 'fr_FR.UTF-8' } }, facts => $facts_for->() );
is_deeply( $plan->{steps}, [], 'a default not there' );
is_deeply( $plan->{skipped},
	[ { kind => 'default', name => 'LANG fr_FR.UTF-8', why => 'not there, add it to available', fail => 1 } ],
	'is refused' );

$plan = $M->plan( config => { available => ['xx_XX.UTF-8'] }, facts => $facts_for->() );
is_deeply( $plan->{steps}, [], 'one glibc can not make' );
is( $plan->{skipped}[0]{why}, 'not in /usr/share/i18n/SUPPORTED, so glibc can not make it here', 'is refused' );

$plan = $M->plan(
	config => { default => {}, available => ['de_DE.UTF-8'] },
	facts  => $facts_for->( systemd => 0, available => [ 'C', 'POSIX', 'de_DE.UTF-8', 'en_US.UTF-8' ] )
);
is_deeply( $summaries->($plan), ['clear the default locale'], 'cleared without systemd' );
is( $plan->{steps}[0]{name},    'edit', 'by editing the file' );
is( $plan->{steps}[0]{content}, '',     'to nothing' );

$plan = $M->plan(
	config =>
		{ default => { LANG => 'en_US.UTF-8' }, available_exact => JSON::true(), available => ['de_DE.UTF-8'] },
	facts => $facts_for->( available => [ 'C', 'C.UTF-8', 'POSIX', 'de_DE.UTF-8', 'en_US.UTF-8', 'fr_FR.UTF-8' ] )
);
is_deeply( $summaries->($plan), ['remove fr_FR.UTF-8 via locale-gen'], 'exact, the default and built in kept' );

$plan = $M->plan( config => { remove => [ 'en_US.UTF-8', 'de_DE.UTF-8' ] }, facts => $facts_for->() );
is_deeply( $plan->{steps}, [], 'removing the current default' );
is_deeply(
	$plan->{skipped},
	[ { kind => 'available', name => 'en_US.UTF-8', why => 'the default uses it, so it is left', fail => 0 } ],
	'leaves it, one not there ignored'
);

$plan = $M->plan(
	config => { remove => ['fr_FR.UTF-8'] },
	facts  => $facts_for->( locales_all => 1, available => [ 'C', 'en_US.UTF-8', 'fr_FR.UTF-8' ] )
);
like( $plan->{skipped}[0]{why}, qr/locales-all is installed/, 'removing with locales-all refused' );
ok( $plan->{skipped}[0]{fail}, 'and fails' );

$plan = $M->plan( config => { available => ['de_DE.UTF-8'] }, facts => $facts_for->( tools => {} ) );
is( $plan->{skipped}[0]{why}, 'locale-gen is not installed, install locales via System::InvAndConf::Packages::Config', 'no locale-gen' );

$plan = $M->plan(
	config => { available => [ 'de_DE.UTF-8', 'C.UTF-8' ], remove => ['fr_FR.UTF-8'] },
	facts  =>
		$facts_for->( family => 'rhel', locale_gen => undef, available => [ 'C', 'en_US.UTF-8', 'fr_FR.UTF-8' ] )
);
is_deeply(
	$plan->{skipped},
	[
		{
			kind => 'available',
			name => 'de_DE.UTF-8',
			why  => 'not installed, install glibc-langpack-de via System::InvAndConf::Packages::Config',
			fail => 1
		},
		{
			kind => 'available',
			name => 'fr_FR.UTF-8',
			why  => 'each language is a glibc-langpack package, remove it via System::InvAndConf::Packages::Config',
			fail => 1
		},
	],
	'RHEL refuses both, built in ignored'
);

$plan = $M->plan(
	config => { default => { LANG => 'en_US.UTF-8' }, available => ['de_DE.UTF-8'] },
	facts  => $facts_for->(
		family     => 'alpine',
		systemd    => 0,
		locale_gen => undef,
		available  => undef,
		default    => {
			source => '/etc/profile.d/locale.sh',
			vars   => { LANG => 'C.UTF-8' },
			text   => "export CHARSET=UTF-8\nexport LANG=\${LANG:-C.UTF-8}\n"
		}
	)
);
is_deeply( $plan->{skipped}, [], 'Alpine takes any name' );
is( $plan->{steps}[0]{content}, "export CHARSET=UTF-8\nexport LANG=en_US.UTF-8\n", 'exported in its profile' );

$plan = $M->plan(
	config => { default => { LANG => 'C.UTF-8' } },
	facts  => $facts_for->(
		family     => 'gentoo',
		systemd    => 0,
		locale_gen => { path   => '/etc/locale.gen',     text => '' },
		default    => { source => '/etc/env.d/02locale', vars => {}, text => undef }
	)
);
is_deeply(
	[ map { $_->{name} } @{ $plan->{steps} } ],
	[ 'write', 'env-update' ],
	'Gentoo with OpenRC, written then env-update'
);
is( $plan->{steps}[0]{path}, '/etc/env.d/02locale', 'its file' );

# a FreeBSD jail
my $jail_facts = $facts_for->(
	os          => 'freebsd',
	jail        => 'www',
	target_root => '/jails/www',
	systemd     => 0,
	family      => undef,
	locale_gen  => undef,
	available   => [ 'C', 'POSIX', 'C.UTF-8', 'en_US.UTF-8', 'de_DE.UTF-8' ],
	default     =>
		{ source => '/etc/login.conf', vars => { LANG => 'C.UTF-8', LC_TIME => 'en_GB.UTF-8' }, text => $login_conf },
);
$plan = $M->plan( config => { default => { LANG => 'de_DE.UTF-8' }, available => ['xx_XX.UTF-8'] },
	facts => $jail_facts );
is_deeply( [ map { $_->{name} } @{ $plan->{steps} } ], [ 'edit', 'cap_mkdb' ], 'jail, login.conf then cap_mkdb' );
is( $plan->{steps}[0]{path},     '/jails/www/etc/login.conf', 'the path on the host' );
is( $plan->{steps}[0]{root},     '/jails/www',                'the jail root' );
is( $plan->{steps}[0]{relative}, '/etc/login.conf',           'the path in it' );
is_deeply(
	$plan->{steps}[1]{command},
	[ 'jexec', 'www', 'cap_mkdb', '/etc/login.conf' ],
	'cap_mkdb run inside the jail'
);
is_deeply(
	$plan->{skipped},
	[ { kind => 'available', name => 'xx_XX.UTF-8', why => 'not in /usr/share/locale', fail => 1 } ],
	'one FreeBSD does not have'
);
$plan = $M->plan(
	config => { default => { LANG => 'C.UTF-8' }, available_exact => JSON::true(), available => [] },
	facts  => $jail_facts
);
is_deeply(
	$plan->{skipped},
	[
		{
			kind => 'available',
			name => 'de_DE.UTF-8, en_US.UTF-8',
			why  => 'the base system has them all, so one can not be removed',
			fail => 1
		}
	],
	'exact on FreeBSD is refused'
);

# root, and dry runs
$plan = $M->plan( config => { default => { LANG => 'de_DE.UTF-8' } }, facts => $jail_facts, dry_run => 1 );
is_deeply( $plan->{steps}, [], 'dry run, no steps' );
is( scalar( @{ $plan->{not_run} } ), 2, 'but not run' );
eval { $M->plan( config => { default => { LANG => 'C' } }, facts => $facts_for->( root => 0 ) ) };
like( $EVAL_ERROR, qr/need to run as root/, 'needs root' );
eval { $M->plan( config => { default => 'C' }, facts => $facts_for->() ) };
like( $EVAL_ERROR, qr/the config is not valid/, 'a config not valid' );
eval { $M->facts( os => 'linux', target => { jail => 'www', root => '/jails/www' } ) };
like( $EVAL_ERROR, qr/only managed on FreeBSD/, 'jails only on FreeBSD' );
eval { $M->facts( os => 'freebsd', target => { jail => 'www' } ) };
like( $EVAL_ERROR, qr/root of jail www is not known/, 'jails need a root' );
eval { $M->facts( os => 'freebsd', target => { machine => 'www' } ) };
like( $EVAL_ERROR, qr/unknown target key machine/, 'only a jail and its root' );
eval { $M->facts( os => 'freebsd', target => { jail => '-x', root => '/jails/x' } ) };
like( $EVAL_ERROR, qr/jail name "-x" is not valid/, 'a jail name not valid' );

# facts and files in a jail's root
my $root = tempdir( CLEANUP => 1 );
make_path( map { $root . '/jails/www/usr/share/locale/' . $_ } qw(en_US.UTF-8) );
write_file( $root . '/jails/www/usr/share/locale/en_US.UTF-8/LC_CTYPE', '' );
make_path( $root . '/jails/www/etc' );
write_file( $root . '/jails/www/etc/login.conf', $login_conf );
{
	local $System::InvAndConf::Util::ROOT = $root;
	my $facts = $M->facts( os => 'freebsd', target => { jail => 'www', root => '/jails/www' } );
	is_deeply( $facts->{available}, [ 'C', 'POSIX', 'en_US.UTF-8' ], 'facts, the jail locales' );
	is( $facts->{default}{text}, $login_conf, 'its login.conf' );
	$facts->{root} = 1;
	$plan = $M->plan( config => { default => { LANG => 'en_US.UTF-8' } }, facts => $facts );
	my ( $exit, $output ) = System::InvAndConf::Steps::apply_file_step( $plan->{steps}[0] );
	is( $exit,   0,                                    'applied' );
	is( $output, "edited /jails/www/etc/login.conf\n", 'saying so' );
	like( read_file( $root . '/jails/www/etc/login.conf' ), qr/^\t:lang=en_US\.UTF-8:\\$/m, 'written' );
	( $exit, $output ) = System::InvAndConf::Steps::apply_file_step( $plan->{steps}[0] );
	is( $output, "/jails/www/etc/login.conf changed since the plan was made\n", 'not twice' );

	# the jail's etc becoming a symlink after the plan was made
	rename( $root . '/jails/www/etc', $root . '/jails/www/etc.real' ) or die($OS_ERROR);
	symlink( '/etc', $root . '/jails/www/etc' )                       or die($OS_ERROR);
	( $exit, $output ) = System::InvAndConf::Steps::apply_file_step( $plan->{steps}[0] );
	is( $exit, 1, 'refused through a symlink' );
	like( $output, qr/reached through a symlink inside the jail/, 'saying why' );
	eval { $M->facts( os => 'freebsd', target => { jail => 'www', root => '/jails/www' } ) };
	like( $EVAL_ERROR, qr/symlink/, 'facts refuse it too' );

	( $exit, $output )
		= System::InvAndConf::Steps::apply_file_step(
			{ name => 'write', path => '/etc/locale.conf', content => "LANG=C\n" } );
	is( $exit,                                   0,          'a write on the host' );
	is( read_file( $root . '/etc/locale.conf' ), "LANG=C\n", 'written' );
}

# doing the steps, a failure stopping the rest
{
	local $System::InvAndConf::Util::ROOT = $root;
	my $result = $M->apply(
		{
			steps => [
				{
					group   => 'locale',
					name    => 'write',
					item    => '/etc/locale.conf',
					path    => '/etc/locale.conf',
					content => "LANG=C.UTF-8\n"
				},
				{
					group   => 'locale',
					name    => 'localedef',
					item    => 'C.UTF-8',
					command => [ '/bin/sh', '-c', 'echo made' ],
					env     => {}
				},
				{
					group   => 'locale',
					name    => 'localedef',
					item    => 'x',
					command => [ '/bin/sh', '-c', 'exit 2' ],
					env     => {}
				},
				{
					group   => 'locale',
					name    => 'write',
					item    => '/etc/never',
					path    => '/etc/never',
					content => "x\n"
				},
			]
		}
	);
	is( $result->{ok}, 0, 'apply, not ok' );
	is_deeply( [ map { $_->{exit} } @{ $result->{steps} } ], [ 0, 0, 2, -1 ], 'the step after the failure not done' );
	is( $result->{steps}[1]{output},             "made\n",         'the output of a command' );
	is( read_file( $root . '/etc/locale.conf' ), "LANG=C.UTF-8\n", 'a file written' );
	ok( !-e $root . '/etc/never', 'and the one after the failure not' );
	is_deeply( $M->apply( { steps => [] } ), { ok => 1, steps => [] }, 'nothing to do' );
}

# the families table
{
	my $F     = 'System::InvAndConf::Locale::Families';
	my %known = map { $_->{family} => 1 } @System::InvAndConf::OSRelease::FAMILIES;
	is_deeply( [ grep { !$known{$_} } sort( keys(%System::InvAndConf::Locale::Families::FAMILIES) ) ],
		[], 'every family is one OSRelease knows' );
	is(
		$F->can('lookup')->( 'freebsd', 'debian' ),
		$System::InvAndConf::Locale::Families::FREEBSD,
		'FreeBSD whatever the family'
	);
	is_deeply( $F->can('lookup')->( 'linux', 'openwrt' ), {}, 'a family not there gets the defaults' );
	is_deeply( $F->can('lookup')->( 'linux', undef ),     {}, 'as does none' );
	my $plan = $M->plan(
		config => { available => ['en_GB.UTF-8'] },
		facts  => $facts_for->( family => 'arch', tools => { 'locale-gen' => undef } )
	);
	is( $plan->{skipped}[0]{why}, 'locale-gen is not installed', 'no package named where the family has none' );
}

done_testing;
