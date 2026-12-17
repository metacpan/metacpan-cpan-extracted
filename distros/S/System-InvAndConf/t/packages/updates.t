#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use System::InvAndConf::Packages::Inventory::Updates;
use System::InvAndConf::Packages::Inventory::Holds;
use System::InvAndConf::Packages::Inventory::Updates::backends::FreeBSD;
use System::InvAndConf::Packages::Inventory::Updates::backends::Linux::Debian;
use System::InvAndConf::Packages::Inventory::Updates::backends::Linux::RHEL;
use System::InvAndConf::Packages::Inventory::Updates::backends::Linux::SUSE;
use System::InvAndConf::Packages::Inventory::Updates::backends::Linux::Arch;
use System::InvAndConf::Packages::Inventory::Updates::backends::Linux::Alpine;

my $B = 'System::InvAndConf::Packages::Inventory::Updates::backends';

is_deeply(
	"${B}::FreeBSD"->can('parse_pkg_version')->(
			  "curl-8.9.0                         <   needs updating (remote has 8.10.1)\n"
			. "py311-urllib3-1.26.18,1            <   needs updating (index has 1.26.19,1)\n"
			. "local-thing-1.0                    ?   orphaned: local/thing\n"
			. "newer-2.0                          >   succeeds remote (remote has 1.9)\n"
	),
	[
		{ name => 'curl',          version => '8.9.0',     new_version => '8.10.1' },
		{ name => 'py311-urllib3', version => '1.26.18,1', new_version => '1.26.19,1' },
	],
	'pkg version, only those needing updating'
);
is_deeply(
	"${B}::Linux::Debian"->can('parse_apt_simulate')->(
		"Reading package lists...\nInst openssl [3.0.13-1] (3.0.15-1 Debian:13.1/stable [amd64])\nConf openssl (3.0.15-1 Debian:13.1/stable [amd64])\n"
	),
	[ { name => 'openssl', version => '3.0.13-1', new_version => '3.0.15-1' } ],
	'apt-get -s upgrade'
);
is_deeply(
	"${B}::Linux::RHEL"->can('parse_check_update')->(
		"\nopenssl.x86_64   1:3.0.7-27.el9   baseos\ncurl.x86_64   7.76.1-29.el9   baseos\nObsoleting Packages\nfoo.x86_64  1-1  baseos\n"
	),
	[
		{ name => 'openssl', version => undef, new_version => '1:3.0.7-27.el9' },
		{ name => 'curl',    version => undef, new_version => '7.76.1-29.el9' },
	],
	'dnf check-update, obsoletes left out'
);
is_deeply(
	"${B}::Linux::RHEL"->can('parse_check_update')->(
		"NetworkManager-libnm-long-name.x86_64\n                    1:1.46.0-1.el9   baseos\ncurl.x86_64   7.76.1-29.el9   baseos\n"
	),
	[
		{ name => 'NetworkManager-libnm-long-name', version => undef, new_version => '1:1.46.0-1.el9' },
		{ name => 'curl',                           version => undef, new_version => '7.76.1-29.el9' },
	],
	'dnf check-update, a long name wrapped'
);
is_deeply(
	"${B}::Linux::SUSE"->can('parse_list_updates')->(
		'<stream><update-status><update-list><update kind="package" name="curl" edition="8.9.1-1.1" edition-old="8.9.0-1.1" arch="x86_64"/><update kind="patch" name="x"/></update-list></update-status></stream>'
	),
	[ { name => 'curl', version => '8.9.0-1.1', new_version => '8.9.1-1.1' } ],
	'zypper list-updates'
);
is_deeply(
	"${B}::Linux::Arch"->can('parse_checkupdates')->("curl 8.9.0-1 -> 8.9.1-1\n"),
	[ { name => 'curl', version => '8.9.0-1', new_version => '8.9.1-1' } ],
	'checkupdates'
);
is_deeply(
	"${B}::Linux::Alpine"->can('parse_apk_version')->(
		"Installed:                                Available:\nmusl-1.2.5-r0                           < 1.2.5-r1\n"),
	[ { name => 'musl', version => '1.2.5-r0', new_version => '1.2.5-r1' } ],
	'apk version'
);
is( System::InvAndConf::Packages::Inventory::Updates->collect( target => { root => '/proc/1/root' } ),
	undef, 'not a root' );
{
	my @ran;
	no warnings 'redefine';
	local *System::InvAndConf::Util::run_command = sub {
		push( @ran, join( ' ', @_ ) );
		return "nginx-1.26.1     <   needs updating (remote has 1.26.2)\n";
	};
	is_deeply(
		System::InvAndConf::Packages::Inventory::Updates->collect( target => { jail => 'www' }, os => 'freebsd' ),
		[ { name => 'nginx', version => '1.26.1', new_version => '1.26.2' } ],
		'a FreeBSD jail'
	);
	is_deeply( \@ran, ['pkg -j www version -UvRL='], 'via pkg -j, not refreshing' );
	is( System::InvAndConf::Packages::Inventory::Updates->collect( target => { jail => 'www' }, os => 'linux' ),
		undef, 'no jails off FreeBSD' );
}

{
	my @ran;
	no warnings 'redefine';
	local *System::InvAndConf::Util::run_command = sub {
		push( @ran, join( ' ', @_ ) );
		return "Inst curl [8.9.0-1] (8.9.1-1 Ubuntu:24.04/noble-updates [amd64])\n";
	};
	is( scalar( @{ "${B}::Linux::Debian"->collect } ), 1, 'apt pending' );
	like( $ran[0], qr/-o APT::Get::Always-Include-Phased-Updates=true upgrade\z/, 'phased updates counted' );
}

is_deeply(
	System::InvAndConf::Packages::Inventory::Holds->parse_names("curl\n\n openssl \n"),
	[ 'curl', 'openssl' ],
	'hold names'
);
is( System::InvAndConf::Packages::Inventory::Holds->parse_names(undef), undef, 'no hold output' );

done_testing;
