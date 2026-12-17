#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use System::InvAndConf::Util;
use System::InvAndConf::Kernel::Inventory::Modules;
use System::InvAndConf::Kernel::Inventory::Sysctl;
use System::InvAndConf::Kernel::Inventory::Sysctl::backends::Linux;
use System::InvAndConf::Logging::Config;
use System::InvAndConf::Network::Config;
use System::InvAndConf::Network::Config::DHCPServer::Dnsmasq;
use System::InvAndConf::Network::Config::DHCPServer::Kea;
use System::InvAndConf::Network::Config::link;
use System::InvAndConf::Network::Config::lldp;
use System::InvAndConf::Network::Config::priv_flags;
use System::InvAndConf::Packages::Config::Repos::backends::FreeBSD;
use System::InvAndConf::Packages::Config::Repos::backends::Linux::Alpine;
use System::InvAndConf::Packages::Config::Repos::backends::Linux::Debian;
use System::InvAndConf::Packages::Config::Repos::backends::Linux::RHEL;
use System::InvAndConf::Packages::Inventory::Repos::backends::Linux::Alpine;
use System::InvAndConf::Packages::Inventory::Repos::backends::Linux::Debian;
use System::InvAndConf::Services::Vars;
use System::InvAndConf::Shares::Config;
use System::InvAndConf::Time::Config;

my $U = 'System::InvAndConf::Util';

# defaults
is( $U->can('tool_name')->(),         'dangernoodle', 'default name' );
is( $U->can('tool_display_name')->(), 'DangerNoodle', 'default display name' );
is(
	$U->can('managed_header')->('//'),
	'// Managed by DangerNoodle, changes here are overwritten.',
	'default header, with the comment given'
);
is_deeply(
	[ $U->can('block_marks')->('exports') ],
	[ '# BEGIN DangerNoodle exports, changes here are overwritten', '# END DangerNoodle exports' ],
	'default block marks'
);

# what is refused
# each a label, as some can not be printed as they are, and the value
my @bad_names = (
	[ 'undef',             undef ],
	[ 'empty',             '' ],
	[ 'upper case',        'MyTool' ],
	[ 'starting a digit',  '1tool' ],
	[ 'a -',               'my-tool' ],
	[ 'a /',               'my/tool' ],
	[ 'a space',           'my tool' ],
	[ 'a trailing newline', "mytool\n" ],
);
foreach my $bad (@bad_names) {
	local $System::InvAndConf::Util::TOOL_NAME = $bad->[1];
	ok( !eval { $U->can('tool_name')->(); 1 }, 'name refused, ' . $bad->[0] );
}
foreach my $good (qw(mytool my_tool t2)) {
	local $System::InvAndConf::Util::TOOL_NAME = $good;
	is( $U->can('tool_name')->(), $good, 'name taken: ' . $good );
}
my @bad_display_names = (
	[ 'undef',            undef ],
	[ 'empty',            '' ],
	[ 'a leading space',  ' My Tool' ],
	[ 'a trailing space', 'My Tool ' ],
	[ 'a newline',        "My\nTool" ],
	[ 'a /',              'My/Tool' ],
	[ 'a #',              'My#Tool' ],
);
foreach my $bad (@bad_display_names) {
	local $System::InvAndConf::Util::TOOL_DISPLAY_NAME = $bad->[1];
	ok( !eval { $U->can('tool_display_name')->(); 1 }, 'display name refused, ' . $bad->[0] );
}
foreach my $good ( 'My Tool', 'my-tool.2', 'X' ) {
	local $System::InvAndConf::Util::TOOL_DISPLAY_NAME = $good;
	is( $U->can('tool_display_name')->(), $good, 'display name taken: ' . $good );
}

# everything follows the names once set, as they are read when used
local $System::InvAndConf::Util::TOOL_NAME         = 'mytool';
local $System::InvAndConf::Util::TOOL_DISPLAY_NAME = 'My Tool';
my $header = "# Managed by My Tool, changes here are overwritten.\n";

# shares
my $S       = 'System::InvAndConf::Shares::Config';
my $exports = $S->can('exports_block')->( ['/b h'] );
is(
	$exports,
	"# BEGIN My Tool exports, changes here are overwritten\n/b h\n# END My Tool exports\n",
	'exports block marked with the display name'
);
is_deeply(
	[ $S->can('split_block')->( "/a h\n" . $exports . "/c h\n" ) ],
	[ "/a h\n", $exports, "/c h\n" ],
	'and found again'
);
is_deeply(
	[ $S->can('split_block')->("# BEGIN DangerNoodle exports, changes here are overwritten\n/b h\n# END DangerNoodle exports\n") ],
	[ "# BEGIN DangerNoodle exports, changes here are overwritten\n/b h\n# END DangerNoodle exports\n", undef, '' ],
	'a block under the old name is not'
);
like( $S->can('smb_include')->( { data => { path => '/srv/data' } } ), qr/\A\Q$header\E/, 'Samba shares header' );

# time
my $T     = 'System::InvAndConf::Time::Config';
my $block = $T->can('sources_block')->( 'chrony', ['ntp1.example.com'], [] );
is(
	$block,
	"# BEGIN My Tool time servers, changes here are overwritten\nserver ntp1.example.com iburst\n# END My Tool time servers\n",
	'time servers block'
);
is(
	$T->can('replace_sources')->( "driftfile /x\n" . $block, $block ),
	"driftfile /x\n" . $block,
	'its own block replaced'
);
{
	local $System::InvAndConf::Util::ROOT = tempdir( CLEANUP => 1 );
	local *System::InvAndConf::Time::Inventory::Sync::daemon_states = sub { return {} };
	local *System::InvAndConf::Util::run_command_status             = sub { return ( undef, -1 ) };
	is(
		$T->facts( os => 'linux' )->{configs}{timesyncd}{path},
		'/etc/systemd/timesyncd.conf.d/mytool.conf',
		'timesyncd drop-in'
	);
}

# services
like(
	System::InvAndConf::Services::Vars::dropin_content( { A => 1 } ),
	qr/\A\Q$header\E\[Service\]\n/,
	'systemd vars drop-in header'
);

# logging
my $L    = 'System::InvAndConf::Logging::Config';
my $path = $L->can('_path');
is( $path->( 'rsyslog',   'dropin', 'linux' ),   '/etc/rsyslog.d/50-mytool.conf',          'rsyslog drop-in' );
is( $path->( 'syslog_ng', 'dropin', 'freebsd' ), '/usr/local/etc/syslog-ng.d/mytool.conf', 'syslog-ng drop-in on FreeBSD' );
is( $path->( 'logrotate', 'dropin', 'linux' ),   '/etc/logrotate.d/mytool',                'logrotate drop-in' );
is( $path->( 'syslogd',   'main',   'linux' ),   '/etc/syslog.conf',                       'main configs untouched' );
is( $path->( 'nope',      'dropin', 'linux' ),   undef,                                    'undef for an unknown part' );
my $remote = [ { host => 'log1', port => 514, protocol => 'udp', select => '*.*' } ];
my $dropin = $L->can('remote_dropin')->( 'syslogd', $remote );
like( $dropin, qr/\A# mytool: \[.*\]\n\Q$header\E/, 'drop-in starts with the config, then the header' );
is_deeply( $L->can('managed')->( 'syslogd', $dropin ), { config => $remote, intact => 1 }, 'and is read back' );
{
	local $System::InvAndConf::Util::TOOL_NAME = 'dangernoodle';
	is( $L->can('managed')->( 'syslogd', $dropin ), undef, 'but not under another name' );
}
like(
	$L->can('remote_dropin')->( 'syslog_ng', $remote, 's_src' ),
	qr/^destination d_mytool_1 /m,
	'syslog-ng destination named with it'
);

# network
like( System::InvAndConf::Network::Config::lldp::conf_content( { interfaces => [] } ), qr/\A\Q$header\E/, 'lldpd conf header' );
like( System::InvAndConf::Network::Config::lldp::networkd_dropin(1), qr/\A\Q$header\E/, 'LLDP networkd drop-in header' );
like(
	System::InvAndConf::Network::Config::link::dispatcher_script( { eth1 => 0 } ),
	qr/\A#!\/bin\/sh\n\Q$header\E/,
	'dispatcher script header'
);
like(
	System::InvAndConf::Network::Config::priv_flags::rules_file( 'eth0', { x => 'on' }, '/usr/sbin/ethtool' ),
	qr/\A\Q$header\E/,
	'udev rule header'
);
like(
	System::InvAndConf::Network::Config::DHCPServer::Dnsmasq::conf_text( {}, '/etc/dnsmasq-mytool.hosts' ),
	qr/\A\Q$header\E/,
	'dnsmasq conf header'
);
{
	local $System::InvAndConf::Util::ROOT = tempdir( CLEANUP => 1 );
	my $dnsmasq = System::InvAndConf::Network::Config::DHCPServer::Dnsmasq->facts( os => 'linux' );
	is( $dnsmasq->{ours_path},  '/etc/dnsmasq-mytool.conf',  'dnsmasq conf' );
	is( $dnsmasq->{hosts_path}, '/etc/dnsmasq-mytool.hosts', 'dnsmasq reservations' );
	my $kea = System::InvAndConf::Network::Config::DHCPServer::Kea->facts;
	like( $kea->{families}{inet}{ours_path},  qr{/mytool-subnet4\.json\z}, 'Kea subnet4 file' );
	like( $kea->{families}{inet6}{ours_path}, qr{/mytool-subnet6\.json\z}, 'Kea subnet6 file' );
}
{
	# a connection under the old name is only another profile on eth0
	no warnings 'redefine';
	local *System::InvAndConf::Util::run_command = sub {
		my ( $command, @args ) = @_;
		return undef if $command ne 'nmcli';
		if ( $args[0] eq '-t' ) {
			return
				"dangernoodle-eth0:aaaa:802-3-ethernet:eth0:/etc/NetworkManager/system-connections/dangernoodle-eth0.nmconnection\n";
		}
		return "eth0\nyes\n" if $args[0] eq '-g';
		return '';
	};
	my $plan = System::InvAndConf::Network::Config->plan(
		config => { interfaces => { eth0 => { addresses => ['10.0.0.5/24'] } } },
		facts  => {
			os      => 'linux',
			root    => 1,
			backend => 'NetworkManager',
			network => { interfaces => [ { name => 'eth0' } ], addresses => [], routes => [] },
		}
	);
	my @commands = map { join( ' ', @{ $_->{command} } ) } grep { defined( $_->{command} ) } @{ $plan->{steps} };
	ok( ( grep { /\Anmcli connection add type ethernet con-name mytool-eth0 ifname eth0 / } @commands ),
		'NetworkManager connection named with it' );
	ok( ( grep { $_ eq 'nmcli connection modify aaaa connection.autoconnect no' } @commands ),
		'one under the old name kept from coming up, not taken as its own' );
}

# packages
my $IA = 'System::InvAndConf::Packages::Inventory::Repos::backends::Linux::Alpine';
my $CA = 'System::InvAndConf::Packages::Config::Repos::backends::Linux::Alpine';
my %alpine
	= map { $_->{name} => $_ }
	@{ $IA->can('parse_repositories')
		->("# mytool local key=k.rsa.pub\nhttps://x/main\n# dangernoodle old\nhttps://y/main\n") };
is( $alpine{local}{managed}, 1,                       'Alpine, its marker' );
is( $alpine{local}{key},     '/etc/apk/keys/k.rsa.pub', 'and its key' );
ok( !defined( $alpine{old} ), 'not a marker of another name' );
is(
	$CA->can('remove_block')->( "# mytool local\nhttps://x/main\n# dangernoodle old\nhttps://y/main\n", 'local' ),
	"# dangernoodle old\nhttps://y/main\n",
	'Alpine, only its block removed'
);
my $ID = 'System::InvAndConf::Packages::Inventory::Repos::backends::Linux::Debian';
is( $ID->can('disabled_marker')->(), '#mytool-disabled# ', 'Debian disabled marker' );
my $disabled = System::InvAndConf::Packages::Config::Repos::backends::Linux::Debian::set_enabled( "deb https://x trixie main\n", 0, 0 );
is( $disabled, "#mytool-disabled# deb https://x trixie main\n", 'Debian, disabled with it' );
is( $ID->can('parse_list')->($disabled)->[0]{enabled}, 0, 'and read back as disabled' );
is(
	System::InvAndConf::Packages::Config::Repos::backends::Linux::RHEL->key_file('vendor'),
	'/etc/pki/rpm-gpg/RPM-GPG-KEY-mytool-vendor',
	'RHEL key'
);
{
	my $root = tempdir( CLEANUP => 1 );
	my @add  = System::InvAndConf::Packages::Config::Repos::backends::FreeBSD->add_steps(
		fs_root => $root,
		facts   => {},
		name    => 'mine',
		url     => 'https://x'
	);
	is( $add[0]{path}, $root . '/usr/local/etc/pkg/repos/mytool-mine.conf', 'FreeBSD repo file' );
	like( $add[0]{content}, qr/\A\Q$header\E/, 'and its header' );
}

# kernel
is(
	System::InvAndConf::Kernel::Inventory::Sysctl::backends::Linux->conf_path,
	'/etc/sysctl.d/zz-mytool.conf',
	'sysctl file'
);
like( System::InvAndConf::Kernel::Inventory::Sysctl::owned_conf( { 'vm.swappiness' => 10 } ), qr/\A\Q$header\E/, 'sysctl header' );
like( System::InvAndConf::Kernel::Inventory::Modules::owned_list( ['wireguard'] ), qr/\A\Q$header\E/, 'modules header' );

done_testing();
