#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use Test::More;
use Monitoring::Sneck::DangerNoodle::CMDB;
use Monitoring::Sneck::DangerNoodle::CMDB::Capture;

my $C = 'Monitoring::Sneck::DangerNoodle::CMDB::Capture';
my $D = 'Monitoring::Sneck::DangerNoodle::CMDB';

# The statuses of drift rows that are not ok or pending, as name: why.
my $not_ok = sub {
	my ($rows) = @_;
	return [
		map  { ( $_->{name} // $_->{service} // $_->{package} ) . ': ' . ( $_->{why} // $_->{status} ) }
		grep { $_->{status} ne 'ok' && $_->{status} ne 'pending' } @{$rows}
	];
};

my %inventory = (
	services => [
		{
			name            => 'nginx',
			enabled         => 1,
			default_enabled => 0,
			running         => 1,
			vars            => { nginx_enable => 'YES', nginx_flags => '-q' }
		},
		{
			name            => 'sshd',
			enabled         => 0,
			default_enabled => 1,
			running         => undef,
			vars            => { sshd_flags => '-4', sshd_password => 'x' },
			hidden_vars     => 'sshd_password'
		},
		{ name => 'cron',          enabled => 1,     default_enabled => 1,     running => 1 },
		{ name => 'redis',         enabled => 1,     default_enabled => undef, running => 0 },
		{ name => 'telnetd',       enabled => 0,     default_enabled => 0,     running => 1 },
		{ name => 'getty.service', enabled => undef, default_enabled => 1,     running => 1 },
		{ name => 'chronyd',       enabled => 1,     default_enabled => 0,     running => 1 },
		{ name => 'samba_server',  enabled => 1,     default_enabled => 1,     running => 1 },
	],
	packages => [
		{ name => 'sudo',    automatic => 0 },
		{ name => 'libffi',  automatic => 1 },
		{ name => 'openssl', automatic => 1 }
	],
	holds => ['openssl'],
	jails => {
		www => {
			packages => [ { name => 'nginx', automatic => 0 } ],
			holds    => [],
			fstab    => [
				{
					kind         => 'mount',
					mountpoint   => '/srv/data',
					device       => '/data/www',
					fstype       => 'nullfs',
					options      => 'rw',
					mounted      => 1,
					mounted_from => '/data/www'
				}
			],
		},
	},
	sysctls => [
		{ name => 'kern.ipc.somaxconn',   value => '4096', persisted => '4096' },
		{ name => 'vm.swappiness',        value => '60',   persisted => '10' },
		{ name => 'kernel.kptr_restrict', value => '1',    persisted => undef },
	],
	kernel_modules => [
		{ name => 'if_wg',       loaded => 1, builtin => 0, persisted => 1, blacklisted => 0 },
		{ name => 'usb_storage', loaded => 0, builtin => 0, persisted => 0, blacklisted => 1 },
		{ name => 'snd_hda',     loaded => 1, builtin => 0, persisted => 0, blacklisted => 0 },
	],
	fstab => [
		{
			kind         => 'mount',
			mountpoint   => '/srv/nfs',
			device       => 'nas:/export/srv',
			fstype       => 'nfs',
			options      => 'ro,soft',
			mounted      => 1,
			mounted_from => 'nas:/export/srv'
		},
		{
			kind       => 'mount',
			mountpoint => '/tmp',
			device     => 'tmpfs',
			fstype     => 'tmpfs',
			options    => 'rw',
			mounted    => 1
		},
		{
			kind       => 'mount',
			mountpoint => '/backup',
			device     => '/dev/da1p1',
			fstype     => 'ufs',
			options    => 'rw,noauto',
			mounted    => 0
		},
		{
			kind       => 'mount',
			mountpoint => '/broken',
			device     => '/dev/da2p1',
			fstype     => 'ufs',
			options    => 'rw',
			mounted    => 0
		},
		{ kind => 'swap', device => '/dev/ada0p3', fstype => 'swap', options => 'sw', mounted => 1 },
	],
	zfs_datasets => [
		{
			name => 'zroot/srv',
			type => 'filesystem',
			raw  => {
				properties => { compression => 'zstd',  atime => 'off',   mountpoint => '/srv' },
				sources    => { compression => 'local', atime => 'local', mountpoint => 'inherited from zroot' }
			}
		},
		{
			name => 'zroot/srv/child',
			type => 'filesystem',
			raw  =>
				{ properties => { compression => 'zstd' }, sources => { compression => 'inherited from zroot/srv' } }
		},
		{ name => 'zroot/srv@snap', type => 'snapshot', raw => {} },
	],
	time         => { timezone => 'America/Chicago', rtc_local => 0, daemon => 'chrony' },
	time_servers => [
		{ name => 'ntp1.example.com', kind => 'server', configured => 1 },
		{ name => 'pool.ntp.org',     kind => 'pool',   configured => 1 },
		{ name => '192.0.2.1',        kind => 'dhcp',   configured => 1 },
		{ name => 'ntp9.example.com', kind => 'server', configured => 0 },
	],
	boot          => { kernel_params => 'root=UUID=abc ro quiet mitigations=off' },
	boot_settings => [
		{ source => '/etc/default/grub', name => 'GRUB_CMDLINE_LINUX',         value => 'root=UUID=abc ro' },
		{ source => '/etc/default/grub', name => 'GRUB_CMDLINE_LINUX_DEFAULT', value => 'quiet mitigations=off' },
		{ source => '/etc/default/grub', name => 'GRUB_TIMEOUT',               value => '3' },
		{ source => '/etc/default/grub', name => 'GRUB_DISTRIBUTOR',           value => '`lsb_release -i -s`' },
	],
	shares => [
		{
			protocol => 'smb',
			name     => 'data',
			path     => '/srv/data',
			source   => 'testparm',
			raw      => { options => { path => '/srv/data', 'read only' => 'No', 'valid users' => '@staff' } }
		},
		{ protocol => 'smb', name => 'mine', path => '/home/jdoe/pub', source => 'usershare', raw => {} },
	],
	share_clients => [
		{
			protocol => 'nfs',
			name     => '/srv/data',
			client   => '10.0.0.0/24',
			options  => 'rw,sync',
			source   => '/etc/exports:3'
		},
		{ protocol => 'nfs', name => '/tank', client => '*', options => 'ro', source => 'zfs:tank' },
	],
	share_settings => [ { protocol => 'smb', name => 'workgroup', value => 'EXAMPLE' } ],
	bmc            => 1,
	bmc_lan        => [
		{
			channel   => 1,
			ip_source => 'static',
			ip        => '192.0.2.50',
			netmask   => '255.255.255.0',
			gateway   => '192.0.2.1',
			vlan_id   => undef,
			raw       => { cipher_suite_privileges => 'XaaaXXaaaXXaaXX' }
		},
		{ channel => 2, ip_source => 'bios', raw => {} },
	],
	bmc_users => [
		{ channel => 1, user_id => 1, name => undef, enabled => 0, privilege => 'no_access', ipmi_messaging => 0 },
		{ channel => 2, user_id => 1, name => undef, enabled => 0, privilege => 'no_access', ipmi_messaging => 0 },
		{
			channel        => 1,
			user_id        => 2,
			name           => 'ADMIN',
			enabled        => 0,
			privilege      => 'administrator',
			ipmi_messaging => 1
		},
		{
			channel        => 2,
			user_id        => 2,
			name           => 'ADMIN',
			enabled        => 0,
			privilege      => 'administrator',
			ipmi_messaging => 1
		},
		{ channel => 1, user_id => 3, name => 'ops', enabled => 1, privilege => 'operator', ipmi_messaging => 1 },
	],
);

my $captured = $C->can('capture')->( inventory => \%inventory );
my $vars     = $captured->{vars};
my %left_out = map { $_->{area} . ' ' . $_->{name} => $_->{why} } @{ $captured->{left_out} };

# services
is_deeply(
	$vars->{services}{state},
	{ nginx => 'enabled_started', sshd => 'disabled_stopped', redis => 'enabled' },
	'services not at their default, or with none known, the time daemon left to time'
);
ok( exists( $left_out{'services chronyd'} ), 'chronyd left out, as time sets the daemon' );
is_deeply(
	$vars->{services}{vars},
	{ nginx => { nginx_flags => '-q' }, sshd => { sshd_flags => '-4' } },
	'vars less the enable var and hidden ones'
);
is_deeply(
	$not_ok->(
		$D->can('service_drift')
			->( state => $vars->{services}{state}, services => $inventory{services}, known => 1 )
	),
	[],
	'service states round trip'
);
is_deeply(
	$not_ok->(
		$D->can('service_var_drift')
			->( vars => $vars->{services}{vars}, services => $inventory{services}, known => 1 )
	),
	[],
	'service vars round trip'
);

# FreeBSD: services sharing a rcvar, the real enable var, and enable values other than yes or no
my $freebsd = $C->can('services_capture')->(
	services => [
		{
			name            => 'zfs',
			enabled         => 1,
			default_enabled => 0,
			rcvar           => 'zfs_enable',
			vars            => { zfs_enable => 'YES' }
		},
		{ name => 'zpool', enabled => 1, default_enabled => 0, rcvar => 'zfs_enable', vars => {} },
		{ name => 'zvol',  enabled => 1, default_enabled => 0, rcvar => 'zfs_enable', vars => {} },
		{
			name            => 'mysql-server',
			enabled         => 1,
			default_enabled => 0,
			rcvar           => 'mysql_enable',
			running         => 1,
			vars            => { mysql_enable => 'YES', mysql_dbdir => '/db' }
		},
		{
			name            => 'sendmail',
			enabled         => 0,
			default_enabled => 0,
			rcvar           => 'sendmail_enable',
			vars            => { sendmail_enable => 'NONE' }
		},
		{
			name            => 'cleartmp',
			enabled         => 1,
			default_enabled => 1,
			rcvar           => '',
			vars            => { clear_tmp_enable => 'YES' }
		},
	]
);
is_deeply(
	$freebsd->{var}{state},
	{ zfs => 'enabled', 'mysql-server' => 'enabled_started' },
	'one state for those sharing zfs_enable, the one it is named after'
);
is_deeply(
	{ map { $_->{name} => $_->{why} } @{ $freebsd->{left_out} } },
	{
		zpool => 'shares zfs_enable with zfs, which has its state',
		zvol  => 'shares zfs_enable with zfs, which has its state'
	},
	'the others left out saying why'
);
is_deeply(
	$freebsd->{var}{vars},
	{
		'mysql-server' => { mysql_dbdir      => '/db' },
		sendmail       => { sendmail_enable  => 'NONE' },
		cleartmp       => { clear_tmp_enable => 'YES' },
	},
	'the rcvar left out by its real name, NONE kept, and a hidden rcvar kept as a var'
);
ok( !exists( $freebsd->{var}{any_var} ), 'no any_vars, no any_var' );

# vars the agent saw through any_var get it again, so they can be set
my $any = $C->can('services_capture')->(
	services => [
		{
			name            => 'mongod',
			enabled         => 1,
			default_enabled => 1,
			rcvar           => 'mongod_enable',
			vars            => { mongod_enable => 'YES', foo => 'bar' },
			any_vars        => 'foo',
		},
	]
);
is_deeply( $any->{var}{any_var}, { mongod => JSON::true() }, 'any_var for a service with any_vars' );
is_deeply( $any->{var}{vars},    { mongod => { foo => 'bar' } }, 'and its vars' );
is_deeply( $any->{left_out}, [], 'nothing left out, any_var being valid' );

# packages
is_deeply(
	$vars->{packages},
	{ state => { sudo => 'present', openssl => 'held' }, jails => { www => { state => { nginx => 'present' } } } },
	'packages, not dependencies unless held'
);
is_deeply(
	$not_ok->(
		$D->can('package_drift')->(
			state    => $vars->{packages}{state},
			packages => $inventory{packages},
			holds    => $inventory{holds},
			known    => 1
		)
	),
	[],
	'packages round trip'
);

# kernel
is_deeply(
	$vars->{kernel},
	{
		sysctl  => { set   => { 'kern.ipc.somaxconn' => '4096' } },
		modules => { if_wg => 'present', usb_storage => 'blacklisted' }
	},
	'kernel, kept sysctls and boot modules'
);
like( $left_out{'kernel vm.swappiness'}, qr/is 60 now, but kept for the next boot as 10/, 'differing sysctl left out' );
is_deeply(
	$not_ok->(
		$D->can('kernel_drift')->(
			kernel  => $vars->{kernel},
			sysctls => $inventory{sysctls},
			modules => $inventory{kernel_modules},
			known   => 1
		)
	),
	[],
	'kernel round trip'
);

# mounts
is_deeply(
	$vars->{mounts},
	{
		mounts => {
			'/srv/nfs' => { device => 'nas:/export/srv', fstype => 'nfs', options => 'ro,soft' },
			'/backup'  => { device => '/dev/da1p1', fstype => 'ufs', options => 'rw,noauto', state => 'unmounted' },
		},
		swap  => { '/dev/ada0p3' => {} },
		jails =>
			{ www => { mounts => { '/srv/data' => { device => '/data/www', fstype => 'nullfs', options => 'rw' } } } },
	},
	'mounts, less pseudo file systems'
);
is( $left_out{'mounts /broken'}, 'in fstab, but not mounted', 'not mounted without noauto left out' );
is_deeply(
	$not_ok->(
		$D->can('mount_drift')->(
			mounts => $vars->{mounts}{mounts},
			swap   => $vars->{mounts}{swap},
			have   => $inventory{fstab},
			known  => 1
		)
	),
	[],
	'mounts round trip'
);

# zfs
is_deeply(
	$vars->{zfs},
	{ datasets => { 'zroot/srv' => { properties => { compression => 'zstd', atime => 'off' } } } },
	'zfs, local properties only'
);
is_deeply(
	$not_ok->(
		$D->can('zfs_drift')->( datasets => $vars->{zfs}{datasets}, have => $inventory{zfs_datasets}, known => 1 )
	),
	[],
	'zfs round trip'
);

# time
is_deeply(
	$vars->{time},
	{
		timezone  => 'America/Chicago',
		rtc_local => 0,
		daemon    => 'chrony',
		servers   => ['ntp1.example.com'],
		pools     => ['pool.ntp.org']
	},
	'time'
);
is_deeply(
	$not_ok->(
		$D->can('time_drift')
			->( time => $vars->{time}, have => $inventory{time}, servers => $inventory{time_servers} )
	),
	[],
	'time round trip'
);
my $peered = $C->can('time_capture')->(
	have    => { daemon => 'ntpd' },
	servers =>
		[ { name => 'a', kind => 'server', configured => 1 }, { name => 'b', kind => 'peer', configured => 1 } ]
);
ok( !exists( $peered->{var}{servers} ), 'no servers given with a peer' );

# boot
is_deeply(
	$vars->{boot},
	{
		kernel_params => { flags        => [ 'quiet', 'ro' ], set => { mitigations => 'off' } },
		grub          => { GRUB_TIMEOUT => '3' }
	},
	'boot, less the host\'s own params and settings not valid'
);
ok( exists( $left_out{'boot GRUB_DISTRIBUTOR'} ), 'backticks left out' );
is_deeply(
	$not_ok->(
		$D->can('boot_drift')->(
			boot          => $vars->{boot},
			settings      => $inventory{boot_settings},
			kernel_params => $inventory{boot}{kernel_params},
			known         => 1
		)
	),
	[],
	'boot round trip'
);
my $loader = $C->can('boot_capture')->(
	known    => 1,
	settings => [
		{ source => '/boot/loader.conf',       name => 'autoboot_delay', value => '3' },
		{ source => '/boot/loader.conf.local', name => 'autoboot_delay', value => '5' },
	]
);
is_deeply( $loader->{var}, { loader => { set => { autoboot_delay => '5' } } }, 'loader.conf.local wins' );

# shares
is_deeply(
	$vars->{shares},
	{
		nfs => { '/srv/data' => { clients => { '10.0.0.0/24' => [ 'rw', 'sync' ] } } },
		smb => { data => { path => '/srv/data', options => { 'read only' => 'No', 'valid users' => '@staff' } } },
		smb_global => { workgroup => 'EXAMPLE' },
	},
	'shares, from exports and testparm only'
);
is_deeply(
	$not_ok->(
		$D->can('shares_drift')->(
			shares   => $vars->{shares},
			items    => $inventory{shares},
			clients  => $inventory{share_clients},
			settings => $inventory{share_settings},
			known    => 1
		)
	),
	[],
	'shares round trip'
);
my $no_samba = $C->can('shares_capture')->(
	items    => $inventory{shares},
	clients  => $inventory{share_clients},
	settings => $inventory{share_settings},
	services => [ { name => 'smbd.service', enabled => 0, running => 0 }, { name => 'cron', enabled => 1 } ],
);
is_deeply( [ sort( keys( %{ $no_samba->{var} } ) ) ], ['nfs'], 'Samba left out when not enabled or running' );
is_deeply(
	$no_samba->{left_out},
	[ { area => 'shares', name => 'smb', why => 'Samba is not enabled or running' } ],
	'and said so'
);
my $smbd_on = $C->can('shares_capture')->(
	items    => $inventory{shares},
	settings => $inventory{share_settings},
	services => [ { name => 'smbd.service', enabled => 0, running => 1 } ],
);
ok( exists( $smbd_on->{var}{smb} ), 'running is enough' );
ok( exists( $C->can('shares_capture')->( items => $inventory{shares}, services => [] )->{var}{smb} ),
	'no services known, Samba kept' );

# bmc
is_deeply(
	$vars->{bmc},
	{
		users => {
			ADMIN => { state     => 'disabled', privilege => 'administrator' },
			ops   => { privilege => 'operator', channels  => [1] },
		},
		anonymous               => 'disabled',
		cipher_suite_privileges => { 1 => 'XaaaXXaaaXXaaXX' },
		lan                     => {
			1 => {
				ip_source => 'static',
				ip        => '192.0.2.50',
				netmask   => '255.255.255.0',
				gateway   => '192.0.2.1',
				vlan_id   => undef
			}
		},
	},
	'bmc'
);
is( $left_out{'bmc channel 2'}, 'its IP source is bios', 'bios IP source left out' );
is_deeply(
	$not_ok->(
		$D->can('bmc_drift')
			->( bmc => $vars->{bmc}, lan => $inventory{bmc_lan}, users => $inventory{bmc_users}, known => 1 )
	),
	[],
	'bmc round trip'
);

# every area is valid as a whole
foreach my $area ( sort( keys( %{$vars} ) ) ) {
	is_deeply( [ $D->can( 'validate_' . $area )->( $vars->{$area} ) ], [], $area . ' is valid' );
}

# areas and skipped
$captured
	= $C->can('capture')->( inventory => { %inventory, skipped => { fstab => 1 } }, areas => [ 'mounts', 'zfs' ] );
is_deeply( [ sort( keys( %{ $captured->{vars} } ) ) ], ['zfs'], 'only the areas asked for' );
is_deeply(
	$captured->{left_out},
	[ { area => 'mounts', name => '', why => 'the last inventory skipped fstab' } ],
	'a skipped area is left out'
);
ok( !eval { $C->can('capture')->( inventory => {}, areas => ['nope'] ); 1 }, 'unknown area dies' );

# intersect
my $common = $C->can('intersect')->(
	[
		{
			name => 'foo:web0',
			vars => {
				time   => { timezone => 'UTC', servers => [ 'ntp1', 'ntp2' ] },
				kernel => { sysctl   => { set    => { a => '1', b => '2' } } },
				mounts => { mounts   => { '/srv' => { device => 'nas:/srv', fstype => 'nfs', options => 'ro' } } },
			}
		},
		{
			name => 'foo:web1',
			vars => {
				time   => { timezone => 'UTC', servers => [ 'ntp2', 'ntp3' ] },
				kernel => { sysctl   => { set    => { a => '1', b => '3' } } },
				mounts => { mounts   => { '/srv' => { device => 'nas:/srv', fstype => 'nfs', options => 'rw' } } },
			}
		},
	]
);
is_deeply(
	$common->{vars},
	{ time => { timezone => 'UTC', servers => ['ntp2'] }, kernel => { sysctl => { set => { a => '1' } } } },
	'what both have, set arrays by item, a mount as a whole'
);
is_deeply(
	[ map { join( ' ', @{ $_->{path} } ) } @{ $common->{disagree} } ],
	[ 'kernel sysctl set b', 'mounts mounts /srv', 'time servers [] ntp1', 'time servers [] ntp3' ],
	'what differs'
);
is_deeply( $common->{disagree}[0]{values}, { 'foo:web0' => '2', 'foo:web1' => '3' },   'with each value' );
is_deeply( $common->{disagree}[2]{values}, { 'foo:web0' => 1,   'foo:web1' => undef }, 'undef where it has none' );

done_testing();
