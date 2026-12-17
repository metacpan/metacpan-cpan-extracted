#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use System::InvAndConf::Util;
use System::InvAndConf::Packages::Inventory::AutoUpdates;
use System::InvAndConf::Packages::Inventory::AutoUpdates::backends::FreeBSD;
use System::InvAndConf::Packages::Inventory::AutoUpdates::backends::Linux;
use System::InvAndConf::Packages::Inventory::AutoUpdates::backends::Linux::Debian;
use System::InvAndConf::Packages::Inventory::AutoUpdates::backends::Linux::RHEL;

my $A      = 'System::InvAndConf::Packages::Inventory::AutoUpdates';
my $Debian = $A . '::backends::Linux::Debian';
my $RHEL   = $A . '::backends::Linux::RHEL';

my $root  = tempdir( CLEANUP => 1 );
my $write = sub {
	my ( $path, $content ) = @_;
	( my $dir = $root . $path ) =~ s{/[^/]+\z}{};
	make_path($dir);
	open( my $fh, '>', $root . $path ) or die($OS_ERROR);
	print $fh $content;
	close($fh);
};
local $System::InvAndConf::Util::ROOT = $root;

# the host only, and nothing said where no tool is known of
is( $A->collect( target => { jail => 'www' }, os => 'freebsd' ), undef, 'not for a jail' );
is_deeply(
	$A->collect( os => 'freebsd' ),
	{ tool => undef, enabled => undef, policy => undef, apply => undef, reboot => undef, raw => {} },
	'FreeBSD says nothing'
);
is( $A->collect( os => 'linux', family => 'suse' )->{tool}, undef, 'nor do other families' );
is( $A->can('is_true')->('Yes'),                            1,     'yes' );
is( $A->can('is_true')->('0'),                              0,     'zero' );
is( $A->can('is_true')->('7'),                              1,     'an interval' );

# Debian
my $dump = <<'END';
APT::Periodic "";
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
Unattended-Upgrade "";
Unattended-Upgrade::Origins-Pattern "";
Unattended-Upgrade::Origins-Pattern:: "origin=Debian,codename=${distro_codename},label=Debian-Security";
Unattended-Upgrade::Origins-Pattern:: "origin=Debian,codename=${distro_codename}-security,label=Debian-Security";
Unattended-Upgrade::Automatic-Reboot "true";
END
is_deeply(
	$Debian->can('parse_apt_config')->($dump)->{'Unattended-Upgrade::Origins-Pattern'},
	[
		'origin=Debian,codename=${distro_codename},label=Debian-Security',
		'origin=Debian,codename=${distro_codename}-security,label=Debian-Security'
	],
	'lists parsed'
);
my $auto = $Debian->collect( apt_config => $dump, units => { 'apt-daily-upgrade.timer' => 1 } );
is_deeply(
	[ @{$auto}{qw(tool enabled policy apply reboot)} ],
	[ 'unattended-upgrades', 1, 'security', 'install', 'when_needed' ],
	'security only, rebooting'
);
$auto = $Debian->collect(
	apt_config => $dump
		. qq{Unattended-Upgrade::Origins-Pattern:: "origin=Debian,codename=\${distro_codename}-updates";\n},
	units => { 'apt-daily-upgrade.timer' => 0 }
);
is_deeply( [ @{$auto}{qw(enabled policy)} ], [ 0, 'all' ], 'point updates too, timer off' );
is( $Debian->collect( apt_config => $dump, units => {} )->{enabled},    1,     'no timer, cron runs it' );
is( $Debian->collect( apt_config => $dump, units => undef )->{enabled}, undef, 'can not tell' );
$auto = $Debian->collect( apt_config => qq{APT::Periodic::Download-Upgradeable-Packages "1";\n}, units => {} );
is_deeply( [ @{$auto}{qw(enabled policy apply reboot)} ], [ 1, undef, 'download', 'never' ], 'download only' );
is( $Debian->collect( apt_config => qq{APT::Periodic::Enable "0";\n$dump}, units => {} )->{enabled}, 0,
	'periodic off' );
is_deeply(
	[
		map { $Debian->can('from_config')->( { 'Unattended-Upgrade::Allowed-Origins' => $_ }, {}, 1 )->{policy} } (
			[ '${distro_id}:${distro_codename}', '${distro_id}:${distro_codename}-security' ],
			[ '${distro_id}:${distro_codename}', '${distro_id}:${distro_codename}-updates' ]
		)
	],
	[ 'security', 'all' ],
	'the Ubuntu release pocket does not count'
);
is_deeply( $Debian->collect, $A->can('result')->( enabled => 0 ), 'not installed' );

# RHEL
is_deeply( $RHEL->collect( units => {} ), $A->can('result')->( enabled => 0 ), 'none installed' );
$write->(
	'/etc/dnf/automatic.conf',
	"[commands]\n# upgrade_type = security\nupgrade_type = default\napply_updates = no\nreboot = when-needed\n"
);
$auto = $RHEL->collect( units => { 'dnf-automatic.timer' => 1, 'dnf-automatic-install.timer' => 0 } );
is_deeply(
	[ @{$auto}{qw(tool enabled policy apply reboot)} ],
	[ 'dnf-automatic', 1, 'all', 'notify', 'when_needed' ],
	'dnf-automatic, the config saying notify'
);
$auto = $RHEL->collect( units => { 'dnf-automatic.timer' => 1, 'dnf-automatic-install.timer' => 1 } );
is( $auto->{apply},                                                       'install', 'the install timer wins' );
is( $RHEL->collect( units => { 'dnf-automatic.timer' => 0 } )->{enabled}, 0,         'off' );
$write->( '/usr/share/dnf5/dnf5-plugins/automatic.conf', "[commands]\nupgrade_type = default\napply_updates = no\n" );
$write->( '/etc/dnf/dnf5-plugins/automatic.conf',        "[commands]\nupgrade_type = security\napply_updates = yes\n" );
$auto = $RHEL->collect( units => { 'dnf5-automatic.timer' => 1 } );
is_deeply(
	[ @{$auto}{qw(tool enabled policy apply reboot)} ],
	[ 'dnf5-automatic', 1, 'security', 'install', 'never' ],
	'dnf5, /etc over the defaults'
);
is_deeply(
	$RHEL->can('from_config')->(
		$System::InvAndConf::Packages::Inventory::AutoUpdates::backends::Linux::RHEL::TOOLS[2],
		{ update_cmd => 'security', download_updates => 'yes', reboot => 'when-needed' },
		undef
	),
	{
		tool    => 'yum-cron',
		enabled => undef,
		policy  => 'security',
		apply   => 'download',
		reboot  => 'never',
		raw     => {
			settings => { update_cmd => 'security', download_updates => 'yes', reboot => 'when-needed' },
			units    => {}
		}
	},
	'yum-cron'
);

done_testing;
