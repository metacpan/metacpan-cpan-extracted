#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use System::InvAndConf;
use Monitoring::Sneck::DangerNoodle::Agent::Inventory;

# How the inventory is collected is tested in System::InvAndConf. This
# checks its tree is laid out as the report the server takes.

my $I = 'Monitoring::Sneck::DangerNoodle::Agent::Inventory';

my $report = $I->can('report')->(
	{
		host => {
			system   => { os => 'freebsd', os_release => 'FreeBSD 14.3-RELEASE-p4', reboot_required => 0 },
			fru      => [ { fru_id => '2', name => 'PSU1', kind => 'psu', source => 'ipmi' } ],
			watchdog => {
				device   => 'watchdog0',
				driver   => 'iTCO_wdt',
				timeout  => 30,
				active   => 1,
				nowayout => 0,
				fed_by   => 'systemd'
			},
			slots => [ { designation => 'SLOT1', type => 'PCI Express 4 x16', in_use => 1 } ],
		},
		cpu => {
			packages        => [ { package_id => 0, cores => 6 } ],
			vulnerabilities => [ { name => 'meltdown', state => 'mitigated', status => 'active' } ],
			totals          => { packages => 1, cores => 6, threads => 12 },
			numa            => [ { node => 0, cpus => '0-11', cpu_count => 12 } ],
			power           => { governor   => 'performance', driver => 'intel_pstate', turbo => 1 },
			virtualization  => { extensions => 'vmx', iommu => 1, nested => 0, hypervisor => 'vmm' },
		},
		memory => {
			totals    => { memory => 17179869184, swap => 2147483648 },
			arrays    => [ { array_id => 0, error_correction => 'Multi-bit ECC', slots => 8, slots_used => 4 } ],
			hugepages => [],
		},
		pci => {
			devices => [ { address => '0000:00:1f.6' }, { address => '0000:41:00.0', driver => 'ppt' } ],
			slots   => [ { name => '12', address => '0000:3d:00', card_present => 1 } ],
		},
		usb     => { devices => [ { name => 'ugen0.2', port_path => undef }, { name => '1-2', port_path => '1-2' } ] },
		network => {
			interfaces  => [ { name => 'em0' } ],
			addresses   => undef,
			optics      => [ { interface => 'em0',       form_factor => 'SFP' } ],
			neighbors   => [ { interface => 'em0',       system_name => 'core-sw1' } ],
			arp         => [ { interface => 'em0',       family => 'inet', address => '192.0.2.1',   permanent => 0 } ],
			bridge_fdb  => [ { bridge    => 'bridge0',   port => 'tap0', mac => '00:00:5e:00:53:20', permanent => 0 } ],
			vpn         => [ { kind      => 'wireguard', name => 'wg0',  peer => 'x' } ],
			resolver    => {
				manager     => undef,
				search      => [ 'lab.example.com', 'example.com' ],
				nameservers => [ { address => '192.0.2.53' } ],
			},
			dhcp_server => {
				scopes       => [ { daemon => 'kea', subnet => '192.0.2.0/24' } ],
				reservations => [ { daemon => 'kea', mac    => '52:54:00:12:34:56', ip => '192.0.2.5' } ],
				leases       => [],
			},
		},
		storage => {
			block_devices => [ { name => 'da0' }, { name => 'da7' }, { name => 'nda0' } ],
			enclosures    => [
				{ enclosure => '500605b00ab12345', slot => 0, device => 'da0' },
				{ enclosure => '500605b00ab12345', slot => 1, device => undef },
				{ enclosure => '500605b00ab12345', slot => 7, device => 'da7' },
			],
			san => {
				iscsi => {
					sessions        => [ { target => 'iqn.2005-10.org.example:tank' } ],
					targets         => [ { target => 'iqn.2012-06.org.example:backup', kind => 'ctld' } ],
					luns            => [ { target => 'iqn.2012-06.org.example:backup', lun  => 0 } ],
					target_sessions => undef,
				},
				fc => { ports => undef },
			},
			pools   => [],
			volumes => [ { pool => 'lvm/vg0', name => 'root', type => 'linear' } ],
			raid    => {
				controllers => [ { controller => '0000:03:00.0', battery_status => 'OK' } ],
				volumes     => [ { controller => '0000:03:00.0', volume         => 0 } ],
				disks       => undef,
				unread        => ['0000:04:00.0'],
				unread_errors => { '0000:04:00.0' => 'storcli failed' },
			},
			swap      => { present => 1, encrypted => 0 },
			multipath => [ { name => 'mpatha', state => 'ok' } ],
		},
		virtualization => {
			oslvms           => [ { name => 'web', kind => 'lxc', pid => 1234 }, { name => 'www', kind => 'jail' } ],
			virtual_machines => [
				{
					name        => 'gpu',
					kind        => 'bhyve',
					pci_devices => '0000:41:00.0',
					raw         => { guest => 'linux' }
				}
			],
			vm_disks =>
				[ { vm => 'gpu', kind => 'bhyve', target => 'disk0', size => 8589934592, allocated => 1024 } ],
		},
		firmware => { devices => [ { kind => 'nic', device => 'em0', firmware => 'EEPROM V1.63-0' } ] },
		tls      => { certificates => [ { path => '/usr/local/etc/ssl/www.pem', sources => 'nginx', common_name => 'www.example.org' } ] },
		audit    => { daemon => 'auditd', running => 1 },
		services => {
			rows            => [ { name => 'sshd', pid => 812, stale => 1, stale_files => '/lib/libssl.so' } ],
			stale_processes => [ { pid => 812, command => 'sshd', username => 'root', files => '/lib/libssl.so', service => 'sshd', oslvm => undef } ],
		},
		packages => { running => [ { package => 'openssh-server', commands => ['sshd'], services => ['sshd'] } ] },
		bmc      => { present => 1, controllers => [ { device => '/dev/ipmi0', firmware_revision => '1.71' } ], lan => [], users => [] },
		boot     => { summary => { firmware => 'uefi', loader => 'loader' } },
		time     => { summary => { timezone => 'UTC', daemon => 'chrony', others => ['ntpd'] }, sync => { servers => [] } },
		locale   => { default => { lang => 'C.UTF-8', vars => { LANG => 'C.UTF-8' }, source => '/etc/login.conf' } },
		shares   => {
			all => {
				shares   => [ { protocol => 'nfs', name => '/srv', path => '/srv' } ],
				clients  => [ { protocol => 'nfs', name => '/srv', client => '192.0.2.0/24', options => ['ro'] } ],
				settings => [],
			}
		},
		warnings => { 'shares.all' => 'nfs: /etc/exports: line 3 does not start with a path' },
		kernel   => {
			modules     => [ { name => 'zfs', loaded => 1, taint => [ 'P', 'OE' ] } ],
			taint       => { number => 4097, flags => [ 'proprietary', 'out_of_tree' ], lockdown => 'integrity' },
			crash_dumps => { enabled => 1, requested => 'auto', reserved => 268435456, target => '/var/crash', coredump_storage => 'none' },
		},
		skipped  => [qw(memory.modules storage.controllers network.routes network.link_settings)],
		errors   => { 'storage.controllers' => 'camcontrol failed' },
	}
);

is( $report->{format_version}, 1, 'format version' );
is_deeply(
	[ @{ $report->{system} }{qw(os os_release reboot_required)} ],
	[ 'freebsd', 'FreeBSD 14.3-RELEASE-p4', 0 ],
	'host.system is the system section'
);
is_deeply(
	[ @{ $report->{system} }{qw(memory_total swap_total cpu_packages cpu_cores cpu_threads swap_encrypted)} ],
	[ 17179869184, 2147483648, 1, 6, 12, 0 ],
	'totals and swap encryption in system'
);
ok( defined( $report->{system}{hostname} ), 'basics kept' );
is_deeply(
	$report->{pci_devices},
	[ { address => '0000:00:1f.6' }, { address => '0000:41:00.0', driver => 'ppt', held_by => 'bhyve/gpu' } ],
	'pci.devices to pci_devices, the VM holding one passed through'
);
is_deeply(
	$report->{pci_slots},
	[ { name => '12', address => '0000:3d:00', card_present => 1 } ],
	'pci.slots to pci_slots'
);
is_deeply(
	$report->{system_slots},
	[ { designation => 'SLOT1', type => 'PCI Express 4 x16', in_use => 1 } ],
	'host.slots to system_slots'
);
is( $report->{memory_arrays}[0]{error_correction}, 'Multi-bit ECC', 'memory.arrays to memory_arrays' );
is_deeply(
	[
		map {
			join( ' ', map { $_ // '-' } @{$_}{qw(name enclosure slot)} )
		} @{ $report->{block_devices} }
	],
	[ 'da0 500605b00ab12345 0', 'da7 500605b00ab12345 7', 'nda0 - -' ],
	'disks with the enclosure slot they are in'
);
is( scalar( @{ $report->{enclosure_slots} } ),      3,     'enclosures to enclosure_slots, empty slots kept' );
is( $report->{optics}[0]{form_factor},              'SFP', 'optics from network' );
is( $report->{iscsi_sessions}[0]{target},           'iqn.2005-10.org.example:tank', 'iscsi_sessions from san' );
is( $report->{iscsi_targets}[0]{kind},              'ctld',                         'iscsi_targets from san' );
is( $report->{iscsi_luns}[0]{lun},                  0,                              'iscsi_luns from san' );
is( $report->{raid_controllers}[0]{battery_status}, 'OK',                           'raid_controllers from raid' );
is( $report->{raid_volumes}[0]{volume},             0,                              'raid_volumes from raid' );
is_deeply(
	$report->{partial},
	{
		raid_controllers => ['0000:04:00.0'],
		raid_volumes     => ['0000:04:00.0'],
		storage_pools    => [],
		storage_volumes  => [],
		oslvms           => [],
	},
	'RAID controllers not read, for the sections reported, none for pools, volumes, and OSLVMs'
);
is_deeply(
	[ grep { /:0000:04:00\.0\z/ } sort( keys( %{ $report->{system}{raw}{errors} } ) ) ],
	['raid_controllers:0000:04:00.0'],
	'why, once'
);
is( $report->{system}{raw}{errors}{'raid_controllers:0000:04:00.0'}, 'storcli failed', 'as the tree has it' );
is( $report->{cpu_vulnerabilities}[0]{name},        'meltdown',                     'cpu_vulnerabilities section' );
is_deeply( $report->{network_interfaces}, [ { name => 'em0' } ], 'network interfaces' );
is_deeply( $report->{ip_addresses},       [],                    'addresses that failed stay empty' );
is_deeply(
	$report->{arp},
	[ { interface => 'em0', family => 'inet', address => '192.0.2.1', permanent => 0 } ],
	'network.arp to arp'
);
is_deeply(
	$report->{bridge_fdb},
	[ { bridge => 'bridge0', port => 'tap0', mac => '00:00:5e:00:53:20', permanent => 0 } ],
	'network.bridge_fdb to bridge_fdb'
);
is_deeply( $report->{network_neighbors}, [ { interface => 'em0', system_name => 'core-sw1' } ], 'network_neighbors' );
is_deeply( $report->{fru}, [ { fru_id => '2', name => 'PSU1', kind => 'psu', source => 'ipmi' } ], 'host.fru to fru' );
is_deeply( $report->{audit}, [ { daemon => 'auditd', running => 1 } ], 'audit, a hash, to audit as its one row' );
is_deeply(
	[ @{ $report->{services}[0] }{qw(name stale stale_files)} ],
	[ 'sshd', 1, '/lib/libssl.so' ],
	'services.rows to services, as marked by what is stale'
);
is( $report->{stale_processes}[0]{command}, 'sshd', 'services.stale_processes to stale_processes' );
is_deeply(
	$report->{running_packages},
	[ { package => 'openssh-server', commands => ['sshd'], services => ['sshd'] } ],
	'packages.running to running_packages'
);
is_deeply( $report->{bmc}, [ { device => '/dev/ipmi0', firmware_revision => '1.71' } ], 'bmc.controllers to bmc' );
is_deeply( $report->{boot}, [ { firmware => 'uefi', loader => 'loader' } ], 'boot.summary to boot, its one row' );
is_deeply(
	$report->{time},
	[ { timezone => 'UTC', daemon => 'chrony', others => ['ntpd'] } ],
	'time.summary to time, its one row'
);
is( $report->{locale}[0]{lang}, 'C.UTF-8', 'locale.default to locale, its one row' );
is_deeply( $report->{shares}, [ { protocol => 'nfs', name => '/srv', path => '/srv' } ], 'shares.all.shares to shares' );
is( $report->{share_clients}[0]{client}, '192.0.2.0/24', 'shares.all.clients to share_clients' );
is_deeply( $report->{share_settings}, [], 'shares.all.settings to share_settings, empty' );
is(
	$report->{system}{raw}{errors}{share_clients},
	'nfs: /etc/exports: line 3 does not start with a path',
	'what a part says is wrong with what it read, under its first section, which is still reported'
);
is_deeply(
	$report->{resolver},
	[ { manager => undef, search => [ 'lab.example.com', 'example.com' ], nameservers => [ { address => '192.0.2.53' } ] } ],
	'network.resolver to resolver as its one row, search left a array for the server'
);
is_deeply( $report->{dns_servers}, [ { address => '192.0.2.53' } ], 'network.resolver.nameservers to dns_servers' );
is_deeply(
	$report->{kernel_modules},
	[ { name => 'zfs', loaded => 1, taint => [ 'P', 'OE' ] } ],
	'kernel.modules to kernel_modules, taint left a array'
);
is( $report->{numa_nodes}[0]{cpus}, '0-11', 'cpu.numa to numa_nodes' );
is_deeply( $report->{hugepages}, [], 'memory.hugepages to hugepages' );
is_deeply(
	[ @{ $report->{system} }{qw(cpu_governor cpu_freq_driver cpu_turbo cpu_epp)} ],
	[ 'performance', 'intel_pstate', 1, undef ],
	'cpu.power in system, driver as cpu_freq_driver'
);
is_deeply(
	[ @{ $report->{system} }{qw(virt_extensions virt_iommu virt_nested virt_hypervisor)} ],
	[ 'vmx', 1, 0, 'vmm' ],
	'cpu.virtualization in system'
);
is_deeply(
	[
		@{ $report->{system} }{qw(watchdog_device watchdog_driver watchdog_timeout watchdog_active watchdog_fed_by)}
	],
	[ 'watchdog0', 'iTCO_wdt', 30, 1, 'systemd' ],
	'host.watchdog in system'
);
is_deeply(
	[ @{ $report->{system} }{qw(kernel_taint kernel_taint_flags kernel_lockdown)} ],
	[ 4097, [ 'proprietary', 'out_of_tree' ], 'integrity' ],
	'kernel.taint in system, the flags left a array for the server'
);
is_deeply(
	[ @{ $report->{system} }{qw(crash_enabled crash_requested crash_reserved crash_target crash_device coredump_storage)} ],
	[ 1, 'auto', 268435456, '/var/crash', undef, 'none' ],
	'kernel.crash_dumps in system'
);
is( $report->{storage_volumes}[0]{name}, 'root',         'storage.volumes to storage_volumes' );
is( $report->{multipath}[0]{name},       'mpatha',       'storage.multipath to multipath' );
is( $report->{vpn_tunnels}[0]{name},     'wg0',          'network.vpn to vpn_tunnels' );
is( $report->{dhcp_scopes}[0]{subnet},   '192.0.2.0/24', 'network.dhcp_server.scopes to dhcp_scopes' );
is( $report->{dhcp_reservations}[0]{ip}, '192.0.2.5',    'network.dhcp_server.reservations to dhcp_reservations' );
is_deeply( $report->{dhcp_leases}, [], 'network.dhcp_server.leases to dhcp_leases' );
is_deeply(
	$report->{vm_disks},
	[ { vm => 'gpu', kind => 'bhyve', target => 'disk0', size => 8589934592, allocated => 1024 } ],
	'vm_disks as given, what is not a field being left to the server'
);
my %skipped = map { $_ => 1 } @{ $report->{skipped} };
is_deeply(
	[
		grep { !$skipped{$_} }
			qw(fc_ports ip_addresses iscsi_target_sessions link_settings memory_modules raid_disks routes storage_controllers)
	],
	[],
	'skipped by section when it could not be collected'
);
is_deeply( [ grep { !$skipped{$_} } qw(sysctls logging hosts_entries listening) ], [], 'and when it was not collected' );
is_deeply( [ grep { $skipped{$_} } qw(pci_devices dhcp_leases hugepages audit) ], [], 'not what is there, empty or not' );
is( $report->{system}{raw}{errors}{storage_controllers}, 'camcontrol failed', 'errors by section' );
is_deeply(
	[ sort( keys( %{ $report->{system}{raw}{errors} } ) ) ],
	[qw(raid_controllers:0000:04:00.0 share_clients storage_controllers)],
	'only for what failed or warned, or was not read'
);
is( $report->{usb_devices}[1]{port_path}, '1-2', 'usb.devices to usb_devices' );
is( $report->{oslvms}[0]{pid}, 1234, 'virtualization.oslvms to oslvms, as it is' );
is_deeply( $report->{memory_modules}, [], 'skipped section stays empty' );
is( $report->{firmware}[0]{firmware}, 'EEPROM V1.63-0', 'firmware' );
is( $report->{certificates}[0]{common_name}, 'www.example.org', 'tls.certificates to certificates' );

foreach my $section (qw(packages vulnerabilities)) {
	is_deeply( $report->{$section}, [], $section . ' there' );
}

# Every section not in the tree is skipped, so these look at only those
# whose path is in what failed, in the order they were skipped.
my $sections   = System::InvAndConf->sections;
my $skipped_in = sub {
	my ( $skipped_report, $path ) = @_;
	return [ grep { ( $sections->{$_}{path} // '' ) =~ /\A\Q$path\E(?:\.|\z)/ } @{ $skipped_report->{skipped} } ];
};

my $network_failed = $I->can('report')->( { skipped => ['network'], errors => { network => 'boom' } } );
is_deeply(
	$skipped_in->( $network_failed, 'network' ),
	[
		qw(network_interfaces ip_addresses routes link_settings optics listening arp bridge_fdb network_neighbors
			resolver hosts_entries dns_servers vpn_tunnels
			dhcp_leases dhcp_reservations dhcp_scopes wireless_interfaces wireless_radios wireless_seen wireless_stations)
	],
	'whole network skipped, by part then path'
);
is_deeply(
	$network_failed->{system}{raw}{errors},
	{ network_interfaces => 'boom' },
	'its error given once, under the first section'
);
is_deeply(
	$skipped_in->(
		$I->can('report')->( { storage => {}, skipped => ['storage.san'], errors => {} } ),
		'storage.san'
	),
	[qw(fc_ports iscsi_luns iscsi_sessions iscsi_target_sessions iscsi_targets)],
	'whole san skipped, by path'
);
is_deeply(
	$skipped_in->(
		$I->can('report')->( { storage => {}, skipped => ['storage.raid'], errors => {} } ),
		'storage.raid'
	),
	[qw(raid_controllers raid_disks raid_volumes)],
	'whole raid skipped, by path'
);
my $host_failed = $I->can('report')->( { skipped => ['host'], errors => {} } );
is_deeply(
	$skipped_in->( $host_failed, 'host' ),
	[ 'system', 'fru', 'system_slots' ],
	'host skipped, system, fru, and system_slots skipped'
);
is( ref( $host_failed->{system} ), 'HASH', 'system still a hash, the basics' );
is(
	$I->can('report')->( { storage => { swap => { present => 0, encrypted => undef } } } )
		->{system}{swap_encrypted},
	undef,
	'no swap, swap_encrypted undef'
);

# bytes to System::InvAndConf, text in the report
{
	no warnings qw(redefine once);
	my %asked;
	local *System::InvAndConf::collect = sub {
		my ( $class, %opts ) = @_;
		%asked = %opts;
		return { skipped => [], errors => {} };
	};
	local *Monitoring::Sneck::DangerNoodle::Agent::Inventory::report = sub {
		return {
			system => {
				comment            => "Jos\xC3\xA9",
				"caf\xC3\xA9"      => 'a key',
				ssid               => "caf\x{e9}",
				latin1             => "Jos\xE9",
				count              => 10,
				"\x{2713} checked" => "\x{2713}",
			}
		};
	};
	my $report = $I->can('collect')->(
		ssh_host_keys => 0,
		trust         => 0,
		areas         => 0,
		options       => { kernel => { sysctls => { globs => ["caf\x{e9}*"] } } },
	);
	is_deeply( $asked{kernel}, { sysctls => { globs => ["caf\xC3\xA9*"] } }, 'options handed over as UTF-8 bytes' );
	is_deeply(
		$report->{system},
		{
			comment            => "Jos\x{e9}",
			"caf\x{e9}"        => 'a key',
			ssid               => "caf\x{e9}",
			latin1             => "Jos\xE9",
			count              => 10,
			"\x{2713} checked" => "\x{2713}",
		},
		'UTF-8 decoded, keys too, text and what is not UTF-8 left be'
	);
	is( JSON->new->utf8->encode( [ $report->{system}{count} ] ), '[10]', 'a number still a number' );
}

# what is asked of System::InvAndConf, through collect
{
	no warnings qw(redefine once);
	my %asked;
	local *System::InvAndConf::collect = sub {
		my ( $class, %opts ) = @_;
		%asked = %opts;
		return { skipped => [], errors => {} };
	};
	my %quiet = ( ssh_host_keys => 0, trust => 0, areas => 0 );

	$I->can('collect')->(%quiet);
	ok( !exists( $asked{want} ), 'every area collected, none named' );
	is_deeply( $asked{skip},   [],                                      'nothing left out by default' );
	is_deeply( $asked{oslvms}, [qw(packages storage.mounts locale)], 'packages, fstabs, and locales inside OSLVMs by default' );
	is_deeply( $asked{oslvm},  {},                                      'no options for inside them' );
	is_deeply(
		{ map { $_ => $asked{$_} } qw(storage network services) },
		{
			storage  => { zfs      => { inherited => 1 } },
			network  => { wireless => { seen      => 1 } },
			services => { vars_config => undef },
		},
		'what the agent asks itself: inherited ZFS properties and the networks seen'
	);

	my $report = $I->can('collect')->(
		%quiet,
		skip    => [ 'host.fru', 'network.arp' ],
		oslvms  => ['users'],
		options => {
			storage => { zfs      => { ignore => ['zroot/iocage/**'] } },
			network => { wireless => { seen   => 0 }, bridge_fdb => { skip => ['docker*'] } },
			kernel  => { sysctls  => { globs  => ['vm.*'] } },
		},
		base_dir       => '/var/db/agent',
		trivy          => 'auto',
		trivy_interval => 60,
		trivy_os       => 1,
		vuln_unfixed   => 1,
	);
	is_deeply( $asked{skip},   [ 'host.fru', 'network.arp' ], 'the paths left out, as given' );
	is_deeply( $asked{oslvms}, ['users'],                     'the paths inside OSLVMs, as given' );
	is_deeply(
		$asked{storage},
		{ zfs => { inherited => 1, ignore => ['zroot/iocage/**'] } },
		'the options given laid over what the agent asks, a part added to'
	);
	is_deeply(
		$asked{network},
		{ wireless => { seen => 0 }, bridge_fdb => { skip => ['docker*'] } },
		'and going over it'
	);
	is_deeply( $asked{kernel}, { sysctls => { globs => ['vm.*'] } }, 'those of a area the agent asks nothing of' );
	is_deeply(
		$asked{packages},
		{
			state_dir  => '/var/db/agent',
			unfixed    => 1,
			scanner_os => 1,
			trivy      => { enabled => 'auto', interval => 60, timeout => undef, skip_dirs => undef, server => undef, db_repository => undef },
		},
		'the packages options, Trivy\'s without their prefix'
	);
	is_deeply(
		$asked{oslvm},
		{
			storage => { zfs      => { ignore => ['zroot/iocage/**'] } },
			network => { wireless => { seen   => 0 }, bridge_fdb => { skip => ['docker*'] } },
			kernel  => { sysctls  => { globs  => ['vm.*'] } },
		},
		'inside OSLVMs, only the options given, not the agent\'s own for the host'
	);
	my %skipped = map { $_ => 1 } @{ $report->{skipped} };
	ok( $skipped{fru} && $skipped{arp}, 'the sections of what was left out skipped' );

	is_deeply(
		$I->can('merge_options')->( { a => { b => 1, c => { d => 1 } }, e => 1 }, { a => { c => { f => 2 }, g => 3 }, e => { h => 4 } } ),
		{ a => { b => 1, c => { d => 1, f => 2 }, g => 3 }, e => { h => 4 } },
		'merge_options, hashes merged all the way down, the rest replaced'
	);
}

# a section left out is skipped even if the tree has it, as a area without
# parts is collected whole
{
	my $inventory = {
		users => { users => [ { name => 'jdoe' } ], groups => [ { name => 'ops' } ] },
		cpu   => { totals => { packages => 1, cores => 6, threads => 12 } },
		oslvm => { 'jail/www' => { users => { users => [ { name => 'www' } ], groups => [] }, skipped => [], errors => {} } },
		skipped => [],
		errors  => {}
	};
	my @skip    = ( 'users.groups', 'cpu.totals' );
	my $report  = $I->can('report')->( $inventory, \@skip );
	my %skipped = map { $_ => 1 } @{ $report->{skipped} };
	is_deeply( $report->{groups}, [], 'a path left out, its section empty' );
	ok( $skipped{groups}, 'and skipped' );
	is( $report->{users}[0]{name}, 'jdoe', 'the rest of its area still reported' );
	is( $report->{system}{cpu_cores}, undef, 'nor is what it adds to system taken' );
	$I->can('add_oslvms')->( $report, $inventory, ['users'], \@skip );
	ok( ( grep { $_ eq 'oslvm_groups' } @{ $report->{skipped} } ), 'left out inside OSLVMs too' );
	is( $report->{oslvm_users}[0]{name}, 'www', 'the rest there still reported' );
}

# what is reported as is, from the sections installed
{
	my $sections = System::InvAndConf->sections;
	my %as_is    = map { $_->[1] => $_->[0] } @{ $I->can('as_is_sections')->() };
	is_deeply(
		\%as_is,
		{
			map  { $_ => $sections->{$_}{path} }
			grep { !$sections->{$_}{under_areas} && defined( $sections->{$_}{path} ) } keys( %{$sections} )
		},
		'every section with a path reported as is'
	);
	is( $as_is{pci_slots}, 'pci.slots', 'such as pci_slots' );
	my $empty = $I->can('new_report')->();
	is_deeply(
		[ grep { ref( $empty->{$_} ) ne 'ARRAY' } keys(%as_is) ],
		['system'],
		'each empty in a new report, but system, the one row'
	);
}

# areas from other distros, reported by the sections their %SECTIONS gives
{

	package Fake::Builder;
	our %AREA     = ();
	our %SECTIONS = (
		builder_jails  => { path => 'builder.jails',  key => ['name'] },
		builder_status => { path => 'builder.status', key => ['host'] },
		builder_ports  => { path => 'builder.ports',  key => ['name'] },
	);
	sub collect { return {} }

	package Fake::Quiet;
	our %AREA = ();
	sub collect { return {} }

	package main;
}
$INC{$_} = __FILE__ foreach qw(Fake/Builder.pm Fake/Quiet.pm);
{
	local @System::InvAndConf::AREAS = @System::InvAndConf::AREAS;
	System::InvAndConf->register_area($_) foreach qw(Fake::Builder Fake::Quiet);
	my $report = $I->can('new_report')->();
	$I->can('add_areas')->(
		$report,
		{
			builder => { jails           => [ { name => 'www' } ], status => { host => 'build1', busy => 1 } },
			errors  => { 'builder.ports' => 'portsnap failed' },
		},
		[]
	);
	is_deeply(
		$report->{areas},
		{
			builder_jails  => { area => 'builder', key => ['name'], find => [], rows => [ { name => 'www' } ] },
			builder_status =>
				{ area => 'builder', key => ['host'], find => [], rows => [ { host => 'build1', busy => 1 } ] },
		},
		'a list as its rows, a hash as one row'
	);
	is_deeply( $report->{skipped}, ['builder_ports'], 'one not there skipped' );
	is( $report->{system}{raw}{errors}{builder_ports}, 'portsnap failed', 'with its error' );
	$report = $I->can('new_report')->();
	$I->can('add_areas')->( $report, {}, ['builder'] );
	ok( !exists( $report->{areas} ), 'a area skipped whole, none added' );
	is_deeply( $report->{skipped}, [], 'nor listed as skipped' );

	no warnings qw(redefine once);
	my %asked;
	local *System::InvAndConf::collect = sub {
		my ( $class, %opts ) = @_;
		%asked = %opts;
		return { builder => { jails => [], status => {}, ports => [] }, skipped => [], errors => {} };
	};
	my %off = ( ssh_host_keys => 0, trust => 0 );
	$report = $I->can('collect')->(%off);
	ok( !System::InvAndConf::Area::skipped( $asked{skip}, 'builder' ), 'a area of another distro collected' );
	ok( exists( $report->{areas}{builder_ports} ),                     'and reported' );
	ok( ( grep { $_->{unit} eq 'kernel' && $_->{job_type} eq 'kernel_config' } @{ $report->{config_units} } ),
		'config units reported' );
	$report = $I->can('collect')->( %off, skip => ['builder'] );
	ok( System::InvAndConf::Area::skipped( $asked{skip}, 'builder' ), 'one left out, as any path' );
	ok( !exists( $report->{areas} ),                                  'and not reported' );
	$report = $I->can('collect')->( %off, areas => 0 );
	ok( System::InvAndConf::Area::skipped( $asked{skip}, 'builder' ), 'all of them left out with areas off' );
	ok( !System::InvAndConf::Area::skipped( $asked{skip}, 'host' ),   'but not those here' );
	my $with_settings = $I->can('collect')->( ssh_host_keys => 0, areas => 0 );
	is_deeply( $with_settings->{agent_settings}[0]{versions},
		System::InvAndConf->versions, 'what made the report, sent with the settings' );
	ok( exists( $with_settings->{agent_settings}[0]{versions}{sections}{builder_ports} ),
		'the sections of other distros too' );
	ok( !exists( $report->{areas} ),                                  'and none reported' );
}

# the drift of a unit from another distro, from a dry run of its plan
{

	package Fake::Drifter::Config;

	sub check_config {
		my ( $class, $config ) = @_;
		return ('jails is not a hash') if ref( $config->{jails} ) ne 'HASH';
		return ();
	}
	sub facts { return { root => 1 } }

	sub plan {
		my ( $class, %opts ) = @_;
		die("dry runs only here\n") if !$opts{dry_run};
		my %plan = ( dry_run => 1, steps => [], not_run => [], skipped => [] );
		foreach my $jail ( sort( keys( %{ $opts{config}{jails} } ) ) ) {
			if ( $jail eq 'locked' ) {
				push( @{ $plan{skipped} }, { kind => 'jail', name => $jail, why => 'it is locked', fail => 1 } );
				next;
			}
			push( @{ $plan{not_run} }, { name => 'create', summary => 'create jail ' . $jail, command => ['true'] } );
		}
		push( @{ $plan{skipped} }, { kind => 'jail', name => 'old', why => 'already so', fail => 0 } );
		return \%plan;
	} ## end sub plan
	sub apply { return { ok => 1 } }

	package Fake::Drifter;
	our %AREA = ( configs => [ { key => 'drifter', module => 'Fake::Drifter::Config' } ] );
	sub collect { return {} }

	package main;
}
$INC{$_} = __FILE__ foreach qw(Fake/Drifter.pm Fake/Drifter/Config.pm);
{
	require File::Temp;
	require File::Slurp;
	require Digest::SHA;
	require JSON;
	local @System::InvAndConf::AREAS = @System::InvAndConf::AREAS;
	System::InvAndConf->register_area('Fake::Drifter');
	my $cmdb_dir = File::Temp::tempdir( CLEANUP => 1 );
	my $drifter  = { jails => { www => {}, locked => {} } };
	File::Slurp::write_file( "$cmdb_dir/cmdb.json", JSON->new->encode( { drifter => $drifter, kernel => {} } ) );
	my $config_units = sub {
		return [ map { { unit => $_->{unit}, job_type => $_->{job_type} } }
				@{ System::Tasks::UnitConfig::units() } ];
	};

	my $report = { config_units => $config_units->() };
	$I->can('add_unit_drift')->( $report, cmdb_dir => $cmdb_dir );
	is_deeply(
		$report->{unit_drift},
		[
			{ unit => 'drifter', item => 'create jail www' },
			{ unit => 'drifter', item => 'jail locked', why => 'it is locked' }
		],
		'what it would change and refuse, not what is already so'
	);
	my ($entry) = grep { $_->{unit} eq 'drifter' } @{ $report->{config_units} };
	is(
		$entry->{drift_sha256},
		Digest::SHA::sha256_hex( JSON->new->utf8->canonical(1)->encode($drifter) ),
		'the hash of the var it planned'
	);
	my ($kernel) = grep { $_->{unit} eq 'kernel' } @{ $report->{config_units} };
	ok( !exists( $kernel->{drift_sha256} ), 'a unit here left to the server' );

	File::Slurp::write_file( "$cmdb_dir/cmdb.json", JSON->new->encode( { drifter => { jails => [] } } ) );
	$report = { config_units => $config_units->() };
	$I->can('add_unit_drift')->( $report, cmdb_dir => $cmdb_dir );
	($entry) = grep { $_->{unit} eq 'drifter' } @{ $report->{config_units} };
	like( $entry->{drift_error}, qr/config is not valid, jails is not a hash/, 'a var not valid says why' );
	is_deeply( $report->{unit_drift}, [], 'with no drift rows' );

	# cmdb.json is UTF-8, as the server hands it out
	my $text_drifter = { jails => { "caf\x{e9}" => {} } };
	File::Slurp::write_file( "$cmdb_dir/cmdb.json", { binmode => ':raw' },
		JSON->new->utf8->encode( { drifter => $text_drifter } ) );
	$report = { config_units => $config_units->() };
	$I->can('add_unit_drift')->( $report, cmdb_dir => $cmdb_dir );
	($entry) = grep { $_->{unit} eq 'drifter' } @{ $report->{config_units} };
	is(
		$entry->{drift_sha256},
		Digest::SHA::sha256_hex( JSON->new->utf8->canonical(1)->encode($text_drifter) ),
		'a non-ASCII var hashed as the server hashes its text'
	);
	is_deeply(
		$report->{unit_drift},
		[ { unit => 'drifter', item => "create jail caf\xC3\xA9" } ],
		'and planned from its UTF-8 bytes'
	);

	$report = { config_units => $config_units->() };
	$I->can('add_unit_drift')->($report);
	is_deeply( $report->{unit_drift}, [], 'no cmdb_dir, no drift' );
}

# live collection on the OS running the tests
# Packages are left out, as checking for vulnerabilities can fetch from
# the network and take a while. t/packages.t covers adding them.
SKIP: {
	skip( 'inventory only supported on Linux and FreeBSD', 7 ) if $OSNAME ne 'linux' && $OSNAME ne 'freebsd';
	my $live = $I->can('collect')->( skip => ['packages'] );
	is( $live->{format_version}, 1,       'live report format_version' );
	is( $live->{system}{os},     $OSNAME, 'live report os' );
	ok( defined( $live->{system}{memory_total} ),               'live memory_total' );
	ok( ref( $live->{pci_devices} ) eq 'ARRAY',                 'live pci_devices' );
	ok( ref( $live->{filesystems} ) eq 'ARRAY',                 'live filesystems' );
	is( $I->can('identity')->()->{os}, $OSNAME, 'live identity' );
} ## end SKIP:

done_testing;
