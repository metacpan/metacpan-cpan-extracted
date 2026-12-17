#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp               qw(tempdir);
use File::Path               qw(make_path);
use System::InvAndConf::Test qw(fake_commands);
use System::InvAndConf::Util;
use System::InvAndConf::Packages::Inventory::Holds;
use System::InvAndConf::Packages::Inventory::Holds::backends::FreeBSD;
use System::InvAndConf::Packages::Inventory::Holds::backends::Linux;
use System::InvAndConf::Packages::Inventory::Holds::backends::Linux::Debian;
use System::InvAndConf::Packages::Inventory::Holds::backends::Linux::RHEL;
use System::InvAndConf::Packages::Inventory::Holds::backends::Linux::SUSE;
use System::InvAndConf::Packages::Inventory::Holds::backends::Linux::Arch;

# writes files under a root, relative path to content
my $root  = tempdir( CLEANUP => 1 );
my $write = sub {
	my ( $path, $content ) = @_;
	( my $dir = $root . $path ) =~ s{/[^/]+\z}{};
	make_path($dir);
	open( my $fh, '>', $root . $path ) or die($OS_ERROR);
	print $fh $content;
	close($fh);
};

# Debian
is_deeply(
	System::InvAndConf::Packages::Inventory::Holds::backends::Linux::Debian->can('parse_dpkg_status')->(
			  "Package: curl\nStatus: hold ok installed\nVersion: 8.5-1\n\n"
			. "Package: zsh\nStatus: install ok installed\n\nPackage: linux-image-amd64\nStatus: hold ok installed\n"
	),
	[ 'curl', 'linux-image-amd64' ],
	'dpkg status holds'
);
$write->( '/var/lib/dpkg/status', "Package: curl\nStatus: hold ok installed\n" );
is_deeply(
	System::InvAndConf::Packages::Inventory::Holds::backends::Linux::Debian->collect(
		target => { root => $root }
	),
	['curl'],
	'Debian root'
);
{
	no warnings 'redefine';
	local *System::InvAndConf::Util::run_command_status = fake_commands( { 'apt-mark showhold' => "nginx\n" } );

	is_deeply( System::InvAndConf::Packages::Inventory::Holds::backends::Linux::Debian->collect,
		['nginx'], 'Debian host via apt-mark' );
}
is(
	System::InvAndConf::Packages::Inventory::Holds::backends::Linux::Debian->collect(
		target => { root => "$root/nope" }
	),
	undef,
	'no status file'
);

# RHEL
my $R = 'System::InvAndConf::Packages::Inventory::Holds::backends::Linux::RHEL';
is_deeply(
	$R->can('parse_list')->(
		"# Added locks on Mon Jan  1\ncurl-0:7.76.1-26.el9.*\n!kernel-0:5.14.0-1.el9.*\n\n0:bash-4.2.46-34.el7.*\nnoversion\n"
	),
	[ 'curl', 'bash' ],
	'versionlock list'
);
is_deeply(
	$R->can('parse_toml')->(
			  qq{version = "1.0"\n\n[[packages]]\nname = "curl"\ncomment = "x"\n\n[[packages.conditions]]\n}
			. qq{key = "evr"\nvalue = "0:7.76.1-26.el9"\n\n[[packages]]\nname = "kernel"\n}
	),
	[ 'curl', 'kernel' ],
	'dnf5 versionlock.toml'
);
is_deeply( $R->collect( target => { root => $root } ), [], 'no versionlock files is none' );
$write->( '/etc/dnf/plugins/versionlock.list', "openssl-1:3.0.7-27.el9.*\n" );
$write->( '/etc/dnf/versionlock.toml',         qq{[[packages]]\nname = "curl"\n} );
is_deeply( $R->collect( target => { root => $root } ), [ 'curl', 'openssl' ], 'RHEL root, both files' );

# SUSE
my $S = 'System::InvAndConf::Packages::Inventory::Holds::backends::Linux::SUSE';
is_deeply(
	$S->can('parse_locks')->(
			  "type: package\nmatch_type: glob\ncase_sensitive: on\nsolvable_name: curl\n\n"
			. "type: pattern\nsolvable_name: x11\n\nsolvable_name: kernel-default\n"
	),
	[ 'curl', 'kernel-default' ],
	'zypper locks'
);
is_deeply( $S->collect( target => { root => $root } ), [], 'no locks file is none' );
$write->( '/etc/zypp/locks', "type: package\nsolvable_name: openssl\n" );
is_deeply( $S->collect( target => { root => $root } ), ['openssl'], 'SUSE root' );

# Arch
my $A = 'System::InvAndConf::Packages::Inventory::Holds::backends::Linux::Arch';
is_deeply(
	$A->can('parse_pacman_conf')->(
			  "[options]\nHoldPkg = pacman glibc\nIgnorePkg = linux linux-headers # kernel\n#IgnorePkg = zsh\n"
			. "IgnorePkg=nvidia\n\n[core]\nIgnorePkg = notreal\n"
	),
	[ 'linux', 'linux-headers', 'nvidia' ],
	'pacman.conf IgnorePkg'
);
is( $A->collect( target => { root => "$root/nope" } ), undef, 'no pacman.conf' );

# others
is( System::InvAndConf::Packages::Inventory::Holds::backends::Linux->collect, undef, 'unknown family' );
{
	no warnings 'redefine';
	my @ran;
	local *System::InvAndConf::Util::run_command = sub { push( @ran, join( ' ', @_ ) ); return "nginx\n" };
	is_deeply(
		System::InvAndConf::Packages::Inventory::Holds::backends::FreeBSD->collect(
			target => { jail => 'www' }
		),
		['nginx'],
		'FreeBSD jail'
	);
	is( $ran[0], 'pkg -j www query -e %k == 1 %n', 'via pkg -j' );
}

done_testing;
