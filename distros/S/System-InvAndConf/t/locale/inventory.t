#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp  qw(tempdir);
use File::Path  qw(make_path);
use File::Slurp qw(write_file);
use System::InvAndConf::Util;
use System::InvAndConf::Locale;
use System::InvAndConf::Locale::Names;
use System::InvAndConf::Locale::Inventory::Default;
use System::InvAndConf::Locale::Inventory::Available;

no warnings qw(redefine once);

my $N = 'System::InvAndConf::Locale::Names';
my $D = 'System::InvAndConf::Locale::Inventory::Default';
my $A = 'System::InvAndConf::Locale::Inventory::Available';

# names
ok( $N->can('valid')->($_), 'valid ' . $_ ) foreach qw(C POSIX C.UTF-8 en_US en_US.UTF-8 sr_RS@latin
	ca_ES.UTF-8@valencia zh_Hant_TW.UTF-8 en_US.ISO8859-1 es_419.UTF-8 eo.UTF-8);
ok( !$N->can('valid')->($_),    'not valid ' . $_ ) foreach ( 'en_US;rm', '../x', 'EN_us', '', 'en_US.UTF-8 x' );
ok( !$N->can('valid')->(undef), 'undef not valid' );
is( $N->can('normalize')->('en_US.utf8'),           'en_US.UTF-8',            'utf8' );
is( $N->can('normalize')->('de_DE.iso885915@euro'), 'de_DE.ISO-8859-15@euro', 'iso8859 with a modifier' );
is( $N->can('normalize')->('ja_JP.eucjp'),          'ja_JP.EUC-JP',           'eucjp' );
is( $N->can('normalize')->('zh_CN.gb18030'),        'zh_CN.GB18030',          'upper cased' );
is( $N->can('normalize')->('en_US.ISO8859-1'),      'en_US.ISO8859-1',        'FreeBSD spelling kept' );
is( $N->can('normalize')->('en_US'),                'en_US',                  'no codeset' );
ok( $N->can('same')->( 'en_US.utf8', 'en_US.UTF-8' ),   'same' );
ok( !$N->can('same')->( 'en_US.UTF-8', 'en_GB.UTF-8' ), 'not same' );
ok( $N->can('builtin')->('C.utf8'),                     'C.utf8 built in' );
ok( !$N->can('builtin')->('en_US.UTF-8'),               'en_US not built in' );
is( $N->can('codeset')->('en_US.UTF-8@x'), 'UTF-8', 'codeset' );
is( $N->can('codeset')->('C'),             undef,   'no codeset' );
ok( $N->can('valid_language')->('en_US:en'), 'LANGUAGE list' );
ok( !$N->can('valid_language')->('en US'),   'not a LANGUAGE list' );
ok(
	$N->can('same_vars')
		->( { LANG => 'en_US.utf8', LANGUAGE => 'en' }, { LANG => 'en_US.UTF-8', LANGUAGE => 'en' } ),
	'same vars'
);
ok( !$N->can('same_vars')->( { LANG => 'C' }, { LANG => 'C', LC_TIME => 'C' } ), 'more vars' );

# files
is( $D->can('default_file')->( 'freebsd', undef,    0 ), '/etc/login.conf',          'FreeBSD' );
is( $D->can('default_file')->( 'linux',   'debian', 1 ), '/etc/default/locale',      'Debian' );
is( $D->can('default_file')->( 'linux',   'gentoo', 0 ), '/etc/env.d/02locale',      'Gentoo with OpenRC' );
is( $D->can('default_file')->( 'linux',   'gentoo', 1 ), '/etc/locale.conf',         'Gentoo with systemd' );
is( $D->can('default_file')->( 'linux',   'alpine', 0 ), '/etc/profile.d/locale.sh', 'Alpine' );
is( $D->can('default_file')->( 'linux',   'rhel',   1 ), '/etc/locale.conf',         'RHEL' );

# parsers
is_deeply(
	$D->can('parse_env')->(
		qq{# comment\nLANG="en_US.UTF-8"\nexport LC_TIME=\${LC_TIME:-en_GB.UTF-8}\nLC_ALL=C\nCHARSET=UTF-8\nLC_PAPER=\n}
	),
	{ LANG => 'en_US.UTF-8', LC_TIME => 'en_GB.UTF-8' },
	'parse_env, quotes, Alpine defaults, LC_ALL and others left out'
);
my $login_conf = <<'EOF';
# a comment
default:\
	:passwd_format=sha512:\
	:setenv=BLOCKSIZE=K,LC_TIME=en_GB.UTF-8:\
	:umask=022:\
	:charset=UTF-8:\
	:lang=en_US.UTF-8:

standard:\
	:tc=default:
russian|Russian Users Accounts:\
	:charset=UTF-8:\
	:lang=ru_RU.UTF-8:\
	:tc=default:
EOF
is_deeply(
	$D->can('parse_login_conf')->($login_conf),
	{ LANG => 'en_US.UTF-8', LC_TIME => 'en_GB.UTF-8' },
	'parse_login_conf, the default class only'
);
is_deeply(
	$D->can('parse_login_conf')->("default:\\\n\t:setenv=LANG=C.UTF-8:\\\n\t:lang=en_US.UTF-8:\n"),
	{ LANG => 'C.UTF-8' },
	'setenv wins over lang'
);
is_deeply( $D->can('parse_login_conf')->("standard:\\\n\t:tc=default:\n"), {}, 'no default class' );
my $entry = $D->can('login_conf_entry')->( $login_conf, 'russian' );
is( $entry->{first}, 10, 'a class by its second name, first line' );
is( $entry->{last},  13, 'last line' );
is_deeply( [ map { $_->{name} } @{ $entry->{caps} } ],  [qw(charset lang tc)], 'its caps' );
is_deeply( [ $D->can('split_setenv')->('A=1,B=x\,y') ], [ 'A=1', 'B=x\,y' ],   'split_setenv, escaped commas' );
is_deeply(
	$A->can('parse_locale_a')->("C\nC.utf8\nen_US.utf8\nPOSIX\nen_US.UTF-8\nbad name\n"),
	[ 'C', 'C.UTF-8', 'POSIX', 'en_US.UTF-8' ],
	'parse_locale_a, normalized and unique'
);

# a FreeBSD jail's root, read from the host
my $root = tempdir( CLEANUP => 1 );
my $jail = '/jails/www';
make_path( map { $root . $jail . '/usr/share/locale/' . $_ } qw(en_US.UTF-8 de_DE.UTF-8 C.UTF-8 nope) );
make_path( $root . $jail . '/etc' );
write_file( $root . $jail . '/usr/share/locale/' . $_ . '/LC_CTYPE', '' ) foreach qw(en_US.UTF-8 de_DE.UTF-8 C.UTF-8);
write_file( $root . $jail . '/etc/login.conf',                       $login_conf );
{
	local $System::InvAndConf::Util::ROOT = $root;
	is_deeply(
		System::InvAndConf::Locale->collect( os => 'freebsd', root => $jail ),
		{
			default => {
				lang   => 'en_US.UTF-8',
				source => '/etc/login.conf',
				vars   => { LANG => 'en_US.UTF-8', LC_TIME => 'en_GB.UTF-8' }
			},
			available => [ map { { name => $_ } } 'C', 'C.UTF-8', 'POSIX', 'de_DE.UTF-8', 'en_US.UTF-8' ],
		},
		'jail by its root, as rows, dirs without LC_CTYPE left out'
	);
	no warnings qw(redefine once);
	local *System::InvAndConf::Packages::Target::same_root = sub { return $_[0] eq '/' ? 1 : 0 };
	is_deeply(
		System::InvAndConf::Locale->oslvm_options( { kind => 'jail', name => 'www', running => 1, path => $jail } ),
		{ os => 'freebsd', root => $jail },
		'a running jail reached by its root'
	);
	is_deeply(
		[
			map { System::InvAndConf::Locale->oslvm_options($_) } (
				{ kind => 'jail', name => 'www',   running => 0, path => $jail },
				{ kind => 'jail', name => 'www',   running => 1 },
				{ kind => 'jail', name => 'host',  running => 1, path => '/' },
				{ kind => 'lxc',  name => 'build', running => 1, path => $jail },
			)
		],
		[ undef, undef, undef, undef ],
		'not one stopped, without a path, sharing the host\'s root, or a container'
	);
	my %failed = ( skipped => [], errors => {} );
	local *System::InvAndConf::Locale::Inventory::Default::collect
		= sub { return { source => '/etc/login.conf', vars => {}, error => 'reached through a symlink' } };
	System::InvAndConf::Locale->collect( os => 'freebsd', root => $jail, collected => \%failed );
	is_deeply(
		$failed{errors},
		{ 'locale.default' => 'reached through a symlink' },
		'a default with an error is skipped'
	);

	# a symlink inside the jail is not followed
	my $other = '/jails/evil';
	make_path( $root . $other );
	symlink( '/etc', $root . $other . '/etc' ) or die($OS_ERROR);
	is( System::InvAndConf::Util::under_root( $other, '/etc/login.conf' ), undef, 'under_root refuses a symlink' );
	is( System::InvAndConf::Util::under_root( $jail,  '/etc/../x' ),       undef, 'and ..' );
	is(
		System::InvAndConf::Util::under_root( $jail, '/etc/login.conf' ),
		$root . $jail . '/etc/login.conf',
		'a path without one'
	);
	like( System::InvAndConf::Locale::Inventory::Default->collect( os => 'freebsd', root => $other )->{error},
		qr/symlink/, 'default not read through it' );
}

# the host via locale -a
{
	local *System::InvAndConf::Util::run_command
		= sub { return "C\nen_US.utf8\nPOSIX\n" if "@_" eq 'locale -a'; return undef };
	is_deeply( $A->collect( os => 'linux' ), [ 'C', 'POSIX', 'en_US.UTF-8' ], 'Linux host' );
	is( $A->collect( os => 'linux', root => '/proc/1/root' ), undef, 'Linux roots are not done' );
	local *System::InvAndConf::Util::run_command = sub { return undef };
	is( $A->collect( os => 'linux' ), undef, 'without locale' );
}

done_testing;
