#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use Monitoring::Sneck::DangerNoodle::Inventory;

my $inventory = Monitoring::Sneck::DangerNoodle::Inventory->new( schema => {} );

ok( !eval { $inventory->normalize('nope'); 1 }, 'not a hash' );
ok( !eval { $inventory->normalize( { format_version => 2 } );  1 }, 'unsupported format_version' );
ok( !eval { $inventory->normalize( { cpus           => {} } ); 1 }, 'section not a array' );

my $clean = $inventory->normalize(
	{
		format_version => 1,
		system         => {
			os                  => 'freebsd',
			distro              => 'freebsd',
			distro_version      => '14.3-RELEASE-p4',
			system_serial       => 'To be filled by O.E.M.',
			system_uuid         => '00000000-0000-0000-0000-000000000000',
			board_serial        => ' ABC123 ',
			chassis_type        => 'Default string',
			bios_version        => '0',
			memory_total        => '17179869184',
			cpu_cores           => 'eight',
			reboot_required     => 'yes',
			virtualization_type => 'none',
			virtualization      => 'none',
			boot_time           => '1761300000',
			machine_id          => '00000000000000000000000000000000',
			swap_total          => '0',
			not_a_field         => 'dropped',
			raw                 => { foo => 'bar' },
		},
		cpus        => [ { package_id => 0, stepping => '0', model => 'Some CPU' } ],
		pci_devices =>
			[ { address => '0000:00:19.0', vendor_id => '0x8086', device_id => '153A', class_code => '0x020000' }, ],
		usb_devices => [
			{ name      => 'ugen0.2', vendor_id => '046d',  product_id => 'c52b' },
			{ name      => 'ugen0.3', vendor_id => '0781',  product_id => '5583', serial     => 'XYZ' },
			{ port_path => '1-1.2',   name      => '1-1.2', vendor_id  => '1050', product_id => '0407' },
		],
		block_devices => [
			{ name => 'ada0', serial => 'S1', wwn => '5002538e4095f1fc', rotational => JSON::false() },
			{ name => 'ada1', serial => 'S2' },
			{ name => 'da0',  serial => 'Not Specified', rotational => 1 },
		],
		network_interfaces => [
			{ name => 'em0', mac => '00-1B-21-AA-BB-CC', speed => '1000' },
			{ name => 'em1', mac => '00:00:00:00:00:00' },
		],
		ip_addresses => [
			{ interface => 'em0', address => '192.0.2.10',  prefix_length => 24, family => 'inet' },
			{ interface => 'em0', address => 'FE80::1%em0', family => 'inet6' },
			{ interface => 'lo0', address => 'not an address' },
		],
		partitions => [
			{
				name  => 'ada0p1',
				disk  => 'ada0',
				uuid  => '1A2B3C4D-0000-0000-0000-000000000001',
				label => 'default'
			},
			{ name => 'ada0p2', disk => 'ada0', uuid => '00000000-0000-0000-0000-000000000000' },
		],
		filesystems   => [ { mountpoint => '/', source => 'zroot/ROOT/default', fstype => 'zfs', read_only => 0 } ],
		storage_pools =>
			[ { name => 'default', kind => 'zfs', level => 'mirror', members => 'ada0p3,ada1p3', uuid => '1234' }, ],
		oslvms => [
			{
				name         => 'web',
				kind         => 'docker',
				image_digest => 'SHA256:' . ( 'A' x 64 ),
				ip_addresses => '172.17.0.3, 172.17.0.2,172.17.0.2',
				running      => JSON::true(),
			},
			{ name => 'default', kind => 'jail', image_digest => 'latest', ip_addresses => '' },
		],
		virtual_machines =>
			[ { name => 'db1', kind => 'libvirt', mac_addresses => '52:54:00:AA:BB:CC', memory => '2147483648' } ],
		storage_controllers => [
			{
				name        => 'host2',
				pci_address => '0000:03:00.0',
				kind        => 'fc',
				wwpn        => '0x21000024FF123456',
				wwnn        => '20:00:00:24:ff:12:34:56',
				sas_address => '0000000000000000',
			},
			{ name => 'mpr0', wwpn => 'not a wwn' },
		],
		memory_modules => [
			{ bank_locator => 'BANK 0', locator => 'DIMM A1', size => 17179869184, serial => '00000000' },
			{ locator      => 'DIMM A1' },
			{ locator      => 'DIMM A1' },
		],
		skipped => ['memory_modules'],
	}
);

is( $clean->{system}{os},              'freebsd',         'system string' );
is( $clean->{system}{distro},          'freebsd',         'distro kept' );
is( $clean->{system}{distro_version},  '14.3-RELEASE-p4', 'distro_version kept' );
is( $clean->{system}{system_serial},   undef,             'placeholder serial' );
is( $clean->{system}{system_uuid},     undef,             'zero UUID' );
is( $clean->{system}{board_serial},    'ABC123',          'trimmed' );
is( $clean->{system}{chassis_type},    undef,             'default string' );
is( $clean->{system}{bios_version},    '0',               'zero kept for non-identifier' );
is( $clean->{system}{reboot_required}, 1,                 'reboot_required bool' );
is( $clean->{system}{memory_total},    17179869184,       'int' );
is( $clean->{system}{cpu_cores},       undef,             'bad int' );
ok( !exists( $clean->{system}{not_a_field} ), 'unknown field dropped' );
is_deeply( $clean->{system}{raw}, { foo => 'bar' }, 'raw kept' );

is( $clean->{cpus}[0]{key},      'cpus|0', 'cpu key' );
is( $clean->{cpus}[0]{stepping}, '0',      'stepping 0 kept' );

is( $clean->{pci_devices}[0]{key},        'pci_devices|0000:00:19.0', 'pci key' );
is( $clean->{pci_devices}[0]{vendor_id},  '8086',                     'hex lowered and 0x removed' );
is( $clean->{pci_devices}[0]{device_id},  '153a',                     'hex lowered' );
is( $clean->{pci_devices}[0]{class_code}, '020000',                   'class code' );

is( $clean->{usb_devices}[0]{key}, 'usb_devices|ugen0.2',       'usb key falls back to name' );
is( $clean->{usb_devices}[1]{key}, 'usb_devices|0781:5583:XYZ', 'usb key uses serial' );
is( $clean->{usb_devices}[2]{key}, 'usb_devices|1-1.2',         'usb key uses port path' );

is( $clean->{block_devices}[0]{key},        'block_devices|5002538e4095f1fc', 'block key uses wwn' );
is( $clean->{block_devices}[0]{rotational}, 0,                                'JSON false' );
is( $clean->{block_devices}[1]{key},        'block_devices|S2',               'block key uses serial' );
{
	my $W = \&Monitoring::Sneck::DangerNoodle::Inventory::clean_wwn;
	is( $W->('naa.5000C50070AE94FC'),                  '5000c50070ae94fc',                 'WWN from sysfs naa form' );
	is( $W->('0x6C81F660D4C180001D3A1F2B0C7D9E11'),    '6c81f660d4c180001d3a1f2b0c7d9e11', 'NAA 6 WWN from lsblk' );
	is( $W->('eui.0025388b91c0e8a1'),                  '0025388b91c0e8a1',                 'NVMe EUI-64' );
	is( $W->('21:00:00:24:FF:12:34:56'),               '21000024ff123456',                 'FC WWN with colons' );
	is( $W->('t10.ATA     Samsung SSD 860 EVO 500GB'), undef,                              'T10 vendor ID is no WWN' );
	is( $W->('0x5000c50070ae94'),                      undef,                              'too short' );
	is( $W->('0000000000000000'),                      undef,                              'all zeros' );
}
{
	my $M = \&Monitoring::Sneck::DangerNoodle::Inventory::clean_mac;
	is( $M->('00:00:5E:00:53:01'),       '00:00:5e:00:53:01', 'MAC with colons' );
	is( $M->('00-00-5e-00-53-01'),       '00:00:5e:00:53:01', 'MAC with dashes' );
	is( $M->('0000.5E00.5301'),          '00:00:5e:00:53:01', 'Cisco MAC' );
	is( $M->('00005e005301'),            '00:00:5e:00:53:01', 'bare MAC' );
	is( $M->('0:0:5e:0:53:1'),           '00:00:5e:00:53:01', 'single digit pairs' );
	is( $M->('00:00:00:00:00:00'),       undef,               'all zeros' );
	is( $M->('21:00:00:24:ff:12:34:56'), undef,               'a WWN is no MAC' );
	is( $M->('192.0.2.1'),               undef,               'a IP is no MAC' );
	my $naa = $inventory->normalize(
		{
			format_version => 1,
			system         => { os => 'linux', hostname => 'web-01' },
			block_devices  => [ { name => 'sdb', wwn => '0x6C81F660D4C180001D3A1F2B0C7D9E11' } ],
		}
	);
	is(
		$naa->{block_devices}[0]{key},
		'block_devices|6c81f660d4c180001d3a1f2b0c7d9e11',
		'block key from a lsblk NAA 6 WWN, bare'
	);
	my $heard = $inventory->normalize(
		{
			format_version    => 1,
			system            => { os => 'linux', hostname => 'web-01' },
			network_neighbors => [
				{
					interface            => 'eth0',
					chassis_id           => '00:1c:73:aa:bb:01',
					port_id              => 'Ethernet12',
					management_addresses => '2001:db8::2, 192.0.2.2',
					capabilities         => 'router,bridge',
					vlan_id              => '100',
				}
			],
		}
	)->{network_neighbors}[0];
	is_deeply(
		[ @{$heard}{qw(key management_addresses capabilities vlan_id)} ],
		[ 'network_neighbors|eth0|00:1c:73:aa:bb:01|Ethernet12', '192.0.2.2,2001:db8::2', 'bridge,router', 100 ],
		'neighbor key, lists sorted'
	);
}
is( $clean->{block_devices}[2]{key},    'block_devices|da0', 'block key falls back to name' );
is( $clean->{block_devices}[2]{serial}, undef,               'placeholder disk serial' );

is( $clean->{network_interfaces}[0]{mac},   '00:1b:21:aa:bb:cc', 'mac normalized' );
is( $clean->{network_interfaces}[0]{speed}, 1000,                'speed' );
is( $clean->{network_interfaces}[1]{mac},   undef,               'zero mac' );

is( $clean->{memory_modules}[0]{key},    'memory_modules|BANK 0|DIMM A1', 'memory key' );
is( $clean->{memory_modules}[0]{serial}, undef,                           'zero serial' );
is( $clean->{memory_modules}[1]{key},    'memory_modules||DIMM A1',       'memory key without bank' );
is( $clean->{memory_modules}[2]{key},    'memory_modules||DIMM A1#2',     'duplicate key numbered' );

is( $clean->{system}{virtualization},      'none',     'none is not a placeholder for virtualization' );
is( $clean->{system}{virtualization_type}, 'none',     'virtualization_type' );
is( $clean->{system}{boot_time},           1761300000, 'boot_time' );
is( $clean->{system}{machine_id},          undef,      'zero machine_id' );
is( $clean->{system}{swap_total},          0,          'no swap' );

is( $clean->{ip_addresses}[0]{key},     'ip_addresses|192.0.2.10', 'ip key' );
is( $clean->{ip_addresses}[1]{address}, 'fe80::1',                 'ip lowered without zone' );
is( $clean->{ip_addresses}[2]{address}, undef,                     'bad ip' );

is( $clean->{partitions}[0]{key},   'partitions|1A2B3C4D-0000-0000-0000-000000000001', 'partition key uses uuid' );
is( $clean->{partitions}[0]{label}, 'default',                                         'label is never a placeholder' );
is( $clean->{partitions}[1]{key},   'partitions|ada0p2', 'partition key falls back to name' );

is( $clean->{filesystems}[0]{key},       'filesystems|/', 'filesystem key' );
is( $clean->{filesystems}[0]{read_only}, 0,               'read_only' );

is( $clean->{storage_pools}[0]{key},  'storage_pools|zfs|default', 'pool key' );
is( $clean->{storage_pools}[0]{name}, 'default',                   'pool name is never a placeholder' );

is( $clean->{storage_controllers}[0]{key},  'storage_controllers|0000:03:00.0', 'controller key uses pci address' );
is( $clean->{storage_controllers}[0]{wwpn}, '21000024ff123456',                 'wwpn without 0x' );
is( $clean->{storage_controllers}[0]{wwnn}, '20000024ff123456',                 'wwnn without colons' );
is( $clean->{storage_controllers}[0]{sas_address}, undef,                       'zero sas address' );
is( $clean->{storage_controllers}[1]{key},         'storage_controllers|mpr0',  'controller key falls back to name' );
is( $clean->{storage_controllers}[1]{wwpn},        undef,                       'bad wwn' );

is( $clean->{oslvms}[0]{key},                     'oslvms|docker|web',            'oslvm key' );
is( $clean->{oslvms}[0]{image_digest},            'sha256:' . ( 'a' x 64 ),       'image digest lowered' );
is( $clean->{oslvms}[0]{ip_addresses},            '172.17.0.2,172.17.0.3',        'list sorted and deduplicated' );
is( $clean->{oslvms}[0]{running},                 1,                              'running' );
is( $clean->{oslvms}[1]{name},                    'default',                      'oslvm name is never a placeholder' );
is( $clean->{oslvms}[1]{image_digest},            undef,                          'not a digest' );
is( $clean->{oslvms}[1]{ip_addresses},            undef,                          'empty list' );
is( $clean->{virtual_machines}[0]{key},           'virtual_machines|libvirt|db1', 'vm key' );
is( $clean->{virtual_machines}[0]{mac_addresses}, '52:54:00:aa:bb:cc',            'vm macs lowered' );
is( $clean->{virtual_machines}[0]{memory},        2147483648,                     'vm memory' );

my $oslvm_clean = $inventory->normalize(
	{
		oslvm_packages => [
			{ oslvm => 'jail/www', name => 'nginx', arch => 'FreeBSD:14:amd64', version => '1.26.1' },
			{ oslvm => 'jail/db',  name => 'nginx', arch => 'FreeBSD:14:amd64', version => '1.26.1' },
			{ name  => 'nowhere' },
		],
		skipped_oslvms => ['jail/db'],
	}
);
is_deeply(
	[ map { $_->{key} } @{ $oslvm_clean->{oslvm_packages} } ],
	['jail/www|packages|nginx|FreeBSD:14:amd64'],
	'oslvm package keys, skipped OSLVMs and items without one dropped'
);
ok( $oslvm_clean->{skipped_oslvms}{'jail/db'}, 'skipped_oslvms' );
my $partial_clean = $inventory->normalize(
	{
		partial => {
			raid_disks       => [ '0000:04:00.0', undef, ['x'] ],
			raid_controllers => '0000:04:00.0',
			packages         => ['openssl'],
		}
	}
);
is_deeply(
	$partial_clean->{partial},
	{ raid_disks => { '0000:04:00.0' => 1 } },
	'partial, only lists, for types read from several places'
);
is( $Monitoring::Sneck::DangerNoodle::Inventory::TYPES{raid_disks}{partial_by},
	'controller', 'RAID rows by controller' );
is( $Monitoring::Sneck::DangerNoodle::Inventory::TYPES{packages}{partial_by}, undef, 'packages not' );
is_deeply( Monitoring::Sneck::DangerNoodle::Inventory::scope('packages'), { oslvm => undef }, 'host scope' );
is_deeply(
	Monitoring::Sneck::DangerNoodle::Inventory::scope('oslvm_packages'),
	{ oslvm => { '!=' => undef } },
	'oslvm scope'
);
is_deeply( Monitoring::Sneck::DangerNoodle::Inventory::scope('cpus'), {}, 'no scope' );

# services, with their own list of skipped OSLVMs
my $service_clean = $inventory->normalize(
	{
		services => [
			{
				name        => 'ssh.service',
				enabled     => JSON::true(),
				running     => JSON::true(),
				description => 'OpenBSD Secure Shell server'
			},
			{ name => 'nginx', enabled => undef, running => 1 }
		],
		oslvm_services => [
			{ oslvm => 'jail/www', name => 'nginx',      enabled => 1, running => 1 },
			{ oslvm => 'jail/db',  name => 'postgresql', enabled => 1, running => 0 },
		],
		oslvm_packages         => [ { oslvm => 'jail/db', name => 'postgresql16-server' } ],
		skipped_oslvm_services => ['jail/db'],
	}
);
is_deeply(
	[ map { $_->{key} } @{ $service_clean->{services} } ],
	[ 'services|ssh.service', 'services|nginx' ],
	'service keys'
);
is( $service_clean->{services}[0]{running}, 1,     'running' );
is( $service_clean->{services}[1]{enabled}, undef, 'not known stays null' );
is_deeply(
	[ map { $_->{key} } @{ $service_clean->{oslvm_services} } ],
	['jail/www|services|nginx'],
	'skipped OSLVM services dropped'
);
is( scalar( @{ $service_clean->{oslvm_packages} } ), 1, 'its packages are not' );
is_deeply( Monitoring::Sneck::DangerNoodle::Inventory::scope('services'), { oslvm => undef }, 'services host scope' );

# holds, with their own list of skipped OSLVMs
my $hold_clean = $inventory->normalize(
	{
		holds       => [ { name => 'linux-image-amd64' }, { name => 'curl' } ],
		oslvm_holds =>
			[ { oslvm => 'jail/www', name => 'nginx' }, { oslvm => 'jail/db', name => 'postgresql17-server' } ],
		skipped_oslvm_holds => ['jail/db'],
	}
);
is_deeply( [ map { $_->{key} } @{ $hold_clean->{holds} } ], [ 'holds|linux-image-amd64', 'holds|curl' ], 'hold keys' );
is_deeply( [ map { $_->{key} } @{ $hold_clean->{oslvm_holds} } ],
	['jail/www|holds|nginx'], 'skipped OSLVM holds dropped' );
is_deeply( Monitoring::Sneck::DangerNoodle::Inventory::scope('holds'), { oslvm => undef }, 'holds host scope' );

# repos, with their own list of skipped OSLVMs
my $repo_clean = $inventory->normalize(
	{
		repos => [
			{
				name        => 'epel',
				url         => 'https://mirrors.example.com/metalink?repo=epel-$releasever',
				enabled     => JSON::true(),
				signed      => JSON::false(),
				signing_key => 'file:///etc/pki/rpm-gpg/RPM-GPG-KEY-EPEL-9',
				priority    => '99',
				file        => '/etc/yum.repos.d/epel.repo',
				managed     => JSON::false(),
				raw         => { url_type => 'metalink' },
			}
		],
		oslvm_repos => [ { oslvm => 'jail/www', name => 'FreeBSD' }, { oslvm => 'jail/db', name => 'FreeBSD' } ],
		skipped_oslvm_repos => ['jail/db'],
	}
);
is_deeply(
	$repo_clean->{repos}[0],
	{
		key         => 'repos|epel',
		name        => 'epel',
		url         => 'https://mirrors.example.com/metalink?repo=epel-$releasever',
		enabled     => 1,
		signed      => 0,
		signing_key => 'file:///etc/pki/rpm-gpg/RPM-GPG-KEY-EPEL-9',
		priority    => 99,
		file        => '/etc/yum.repos.d/epel.repo',
		managed     => 0,
		raw         => { url_type => 'metalink' },
	},
	'repo cleaned'
);
is_deeply(
	[ map { $_->{key} } @{ $repo_clean->{oslvm_repos} } ],
	['jail/www|repos|FreeBSD'],
	'skipped OSLVM repos dropped'
);
ok( ( grep { $_ eq 'url' } @{ $Monitoring::Sneck::DangerNoodle::Inventory::TYPES{repos}{find} } ),
	'repo URLs can be found' );

# pending updates, '' for none kept apart from undef for not known
my $updates_clean = $inventory->normalize(
	{
		packages => [
			{ name => 'curl',    version => '8.9.0', update_version => '8.9.1' },
			{ name => 'openssl', version => '3.5.1', update_version => '' },
			{ name => 'zsh',     version => '5.9' },
		],
	}
);
is_deeply(
	[ map { $_->{update_version} } @{ $updates_clean->{packages} } ],
	[ '8.9.1', '', undef ],
	'update_version, empty for none pending, undef for not known'
);

# listening, keyed by protocol, address, and port
my $listening_clean = $inventory->normalize(
	{
		listening => [
			{ protocol => 'tcp', address => '*',  port => 22,    commands => 'sshd', users => 'root' },
			{ protocol => 'udp', address => '::', port => '123', commands => undef,  users => undef },
		],
		oslvm_listening => [
			{ oslvm => 'jail/www', protocol => 'tcp', address => '192.0.2.80', port => 80, commands => 'nginx' },
			{ oslvm => 'jail/db',  protocol => 'tcp', address => '192.0.2.81', port => 5432 },
		],
		skipped_oslvm_listening => ['jail/db'],
	}
);
is_deeply(
	[ map { $_->{key} } @{ $listening_clean->{listening} } ],
	[ 'listening|tcp|*|22', 'listening|udp|::|123' ],
	'listening keys'
);
is( $listening_clean->{listening}[1]{port},     123,   'port is a number' );
is( $listening_clean->{listening}[1]{commands}, undef, 'no commands stays null' );
is_deeply(
	[ map { $_->{key} } @{ $listening_clean->{oslvm_listening} } ],
	['jail/www|listening|tcp|192.0.2.80|80'],
	'skipped OSLVM listening dropped'
);
is_deeply( Monitoring::Sneck::DangerNoodle::Inventory::scope('listening'), { oslvm => undef }, 'listening host scope' );

# managed files, keyed by path
my $managed_clean = $inventory->normalize(
	{
		managed_files => [
			{
				path        => '/etc/motd',
				sha256      => 'ab' x 32,
				size        => '8',
				mode        => '0644',
				owner       => 'root',
				owner_group => 'wheel'
			},
		],
	}
);
is( $managed_clean->{managed_files}[0]{key},  'managed_files|/etc/motd', 'managed file key' );
is( $managed_clean->{managed_files}[0]{size}, 8,                         'size is a number' );
is( $managed_clean->{managed_files}[0]{mode}, '0644',                    'mode stays a string' );

ok( $clean->{skipped}{memory_modules}, 'skipped' );
is_deeply( $clean->{cpus}[0]{raw},                     undef, 'no raw' );
is_deeply( $inventory->normalize( {} )->{usb_devices}, [],    'missing section is empty' );

# --where filters
my $W    = 'Monitoring::Sneck::DangerNoodle::Inventory';
my $cond = sub { return ${ $W->can('where_condition')->(@_) } };
is_deeply(
	$W->can('parse_where')->('options=/maproot=0/'),
	{ field => 'options', op => '=', value => '/maproot=0/' },
	'parse, the first operator'
);
is_deeply( $W->can('parse_where')->('shell!!=x'), { field => 'shell', op => '!!=', value => 'x' },  'parse !!=' );
is_deeply( $W->can('parse_where')->('size>=10'),  { field => 'size',  op => '>=',  value => '10' }, 'parse >=' );
ok( !eval { $W->can('parse_where')->('Name=x'); 1 }, 'parse, field not lower case' );
is_deeply( $cond->( 'users', 'shell=/bin/sh' ), [ 'lower(shell) = lower(?)', '/bin/sh' ], 'plain' );
is_deeply(
	$cond->( 'users', 'shell!=/bin/sh' ),
	[ '( shell IS NULL OR NOT ( lower(shell) = lower(?) ) )', '/bin/sh' ],
	'!= includes unset'
);
is_deeply(
	$cond->( 'users', 'shell!!=/bin/sh' ),
	[ '( shell IS NOT NULL AND NOT ( lower(shell) = lower(?) ) )', '/bin/sh' ],
	'!!= excludes unset'
);
is_deeply( $cond->( 'users', 'shell=/nologin/' ), [ 'shell ~* ?', 'nologin' ],                'regex' );
is_deeply( $cond->( 'users', 'shell=*_sh?%' ),    [ 'shell ILIKE ?', '%\_sh_\%' ],            'glob, % and _ escaped' );
is_deeply( $cond->( 'users', 'shell=' ),          [q{( shell IS NULL OR shell = '' )}],       'empty, unset or empty' );
is_deeply( $cond->( 'users', 'shell!!=' ),        [q{( shell IS NOT NULL AND shell <> '' )}], 'empty, set' );
is_deeply( $cond->( 'listening', 'port>=1024' ), [ 'port >= ?', '1024' ],                          'number compared' );
is_deeply( $cond->( 'listening', 'port!=22' ),   [ '( port IS NULL OR NOT ( port = ? ) )', '22' ], 'number !=' );
is_deeply( $cond->( 'services',  'running=no' ), [ 'running = ?',                          0 ],    'boolean' );
is_deeply( $cond->( 'services',  'last_seen<2026-10-01' ), [ 'last_seen < ?::timestamptz', '2026-10-01' ], 'time' );
is_deeply( $cond->( 'oslvm_services', 'oslvm=jail/*' ),    [ 'oslvm ILIKE ?',     'jail/%' ], 'oslvm field' );
is_deeply( $cond->( 'system',         'memory_total>=1' ), [ 'memory_total >= ?', '1' ],      'system fields' );
is_deeply( $cond->( 'users',          'name>m' ),          [ 'name > ?',          'm' ],      'text compared' );

# IP addresses, networks, and MACs
is_deeply(
	$W->can('parse_where')->('address<<=192.0.2.0/24'),
	{ field => 'address', op => '<<=', value => '192.0.2.0/24' },
	'parse <<='
);
is_deeply(
	$cond->( 'ip_addresses', 'address<<=192.0.2.0/24' ),
	[ 'address <<= ?::cidr', '192.0.2.0/24' ],
	'in a network'
);
is_deeply( $cond->( 'ip_addresses', 'address>10.0.0.9' ),  [ 'address > ?::inet', '10.0.0.9' ], 'address compared' );
is_deeply( $cond->( 'ip_addresses', 'address=192.0.2.*' ), [ 'host(address) ILIKE ?', '192.0.2.%' ], 'address glob' );
is_deeply( $cond->( 'ip_addresses', 'address=' ), ['address IS NULL'], 'address unset' );
is_deeply(
	$cond->( 'arp', 'mac=0000.5E00.5301' ),
	[ '( mac::text ) = lower(?)', '00:00:5e:00:53:01' ],
	'MAC matched as stored'
);
is_deeply(
	$cond->( 'dhcp_scopes', 'subnet=10.0.0.0/8' ),
	[ 'text(subnet) = lower(?)', '10.0.0.0/8' ],
	'network matched'
);

foreach my $bad (
	[ 'users',        'shell<<=192.0.2.0/24',   qr/shell is not a IP address or network/ ],
	[ 'ip_addresses', 'address<<=192.0.2.1/24', qr/not a network/ ],
	[ 'ip_addresses', 'address>1.2.3',          qr/address is a inet, so the value must be one/ ],
	)
{
	ok( !eval { $W->can('where_condition')->( $bad->[0], $bad->[1] ); 1 }, 'refused: ' . $bad->[1] );
	like( $EVAL_ERROR, $bad->[2], 'saying why: ' . $bad->[1] );
}
my $C = $W->can('_clean_value');
is( $C->( '2001:0DB8:0000::0001',    'inet' ),    '2001:db8::1',       'IPv6 as PostgreSQL prints it' );
is( $C->( '10.0.0.1/24',             'inet' ),    '10.0.0.1',          'prefix length left out' );
is( $C->( '1.2.3',                   'inet' ),    undef,               'not a address' );
is( $C->( '::::',                    'inet' ),    undef,               'not a IPv6 address' );
is( $C->( '192.0.2.5',               'cidr' ),    '192.0.2.5/32',      'cidr without a prefix length' );
is( $C->( '192.0.2.1/24',            'cidr' ),    undef,               'cidr with host bits' );
is( $C->( '0000.5E00.5301',          'macaddr' ), '00:00:5e:00:53:01', 'MAC as clean_mac gives it' );
is( $C->( '00:00:5e:00:53:01:02:03', 'macaddr' ), undef,               'only 48 bit MACs' );
is( $C->( [ 'P', 'OE', undef, {} ],  'list' ),    'oe,p',              'a list given as a array, sorted' );
is( $C->( [ 'lab.example.com', 'example.com' ], 'text' ),
	'lab.example.com,example.com', 'text as a array, in its order' );
is( $C->( [], 'list' ), undef, 'a empty array, no list' );
is_deeply( $C->( [ 1, 2 ], 'json' ), [ 1, 2 ], 'json still kept as a array' );

foreach my $bad (
	[ 'users',     'nope=x',               qr/where field "nope" is not one of users's, which are .*shell/ ],
	[ 'listening', 'port=http',            qr/port is a number, so the value must be a whole number/ ],
	[ 'listening', 'port=2*',              qr/port is a number/ ],
	[ 'services',  'running>1',            qr/running is true or false, so can not be compared/ ],
	[ 'services',  'running=maybe',        qr/must be 1, 0, true, false, yes, or no/ ],
	[ 'services',  'last_seen=2026-10-01', qr/last_seen is a time, so can only be compared/ ],
	[ 'services',  'last_seen>soon',       qr/not a time/ ],
	[ 'users',     'shell>/sh/',           qr/a regex can only be used with =, !=, or !!=/ ],
	[ 'users',     'shell<=a*',            qr/a glob can only be used with =, !=, or !!=/ ],
	[ 'users',     'shell>',               qr/a empty value can only be used with =, !=, or !!=/ ],
	[ 'users',     'oslvm=x',              qr/where field "oslvm" is not one of users's/ ],
	)
{
	ok( !eval { $W->can('where_condition')->( $bad->[0], $bad->[1] ); 1 }, 'refused: ' . $bad->[1] );
	like( $EVAL_ERROR, $bad->[2], 'saying why: ' . $bad->[1] );
} ## end foreach my $bad ( [ 'users', 'nope=x', qr/where field "nope" is not one of users's, which are .*shell/...])

# package provenance, service vars, interface kinds, encryption, and the
# kernel's security posture
my $posture = $inventory->normalize(
	{
		system => {
			os                 => 'linux',
			mac                => 'apparmor',
			mac_mode           => 'enforcing',
			mac_profiles       => '12',
			swap_encrypted     => JSON::false(),
			kernel_taint       => '12289',
			kernel_taint_flags => 'unsigned,proprietary,out_of_tree',
			kernel_lockdown    => 'none',
		},
		cpus                => [ { package_id => 0, microcode => '0xF4' } ],
		cpu_vulnerabilities => [
			{ name => 'meltdown',   state => 'mitigated',  status => 'Mitigation: PTI' },
			{ name => 'spectre_v2', state => 'vulnerable', status => 'Vulnerable' },
		],
		network_interfaces => [
			{ name => 'eth0',  kind => 'physical', mac     => '00:1b:21:aa:bb:cc' },
			{ name => 'bond0', kind => 'bond',     members => 'eth0,eth1' },
			{ name => 'vlan7', kind => 'vlan',     parent  => 'bond0', vlan_id => 7 },
		],
		kernel_modules => [
			{ name => 'zfs', loaded => 1, taint => 'proprietary,out_of_tree' },
			{ name => 'xfs', loaded => 1, taint => '' }
		],
		block_devices => [ { name => 'sda', encrypted => JSON::true(), encryption => 'luks2' } ],
		filesystems   =>
			[ { mountpoint => '/', source => '/dev/mapper/root', encrypted => 1, encryption => 'luks2' } ],
		packages => [
			{
				name      => 'curl',
				arch      => 'amd64',
				repo      => 'deb.debian.org/debian trixie/main',
				automatic => JSON::false()
			},
			{ name => 'nginx', arch => 'amd64', repo => undef, automatic => 1 },
		],
		services => [
			{
				name        => 'nginx',
				enabled     => 1,
				running     => 1,
				vars        => { nginx_flags => '-q', nginx_enable => JSON::true(), nope => [ 1, 2 ], gone => undef },
				hidden_vars => 'nginx_password'
			},
			{ name => 'sshd', enabled => 1, running => 1, vars => 'not a hash' },
			{ name => 'cron', enabled => 1, running => 1 },
		],
	}
);
is( $posture->{system}{mac},                'apparmor',                         'mac' );
is( $posture->{system}{mac_profiles},       12,                                 'mac_profiles int' );
is( $posture->{system}{swap_encrypted},     0,                                  'swap_encrypted JSON false' );
is( $posture->{system}{kernel_taint},       12289,                              'kernel_taint int' );
is( $posture->{system}{kernel_taint_flags}, 'out_of_tree,proprietary,unsigned', 'kernel_taint_flags sorted' );
is( $posture->{system}{kernel_lockdown},    'none',                             'kernel_lockdown, none kept' );
is( $posture->{kernel_modules}[0]{taint},   'out_of_tree,proprietary',          'module taint' );
is( $posture->{kernel_modules}[1]{taint},   undef,                              'no taint is null' );
is( $posture->{cpus}[0]{microcode},         'f4',                               'microcode as hex' );
is_deeply(
	[ map { $_->{key} } @{ $posture->{cpu_vulnerabilities} } ],
	[ 'cpu_vulnerabilities|meltdown', 'cpu_vulnerabilities|spectre_v2' ],
	'cpu vuln keys'
);
is( $posture->{cpu_vulnerabilities}[0]{state},  'mitigated',                'cpu vuln state' );
is( $posture->{network_interfaces}[1]{kind},    'bond',                     'interface kind' );
is( $posture->{network_interfaces}[1]{members}, 'eth0,eth1',                'bond members' );
is( $posture->{network_interfaces}[2]{parent},  'bond0',                    'vlan parent' );
is( $posture->{network_interfaces}[2]{vlan_id}, 7,                          'vlan id' );
is( $posture->{network_interfaces}[1]{key},     'network_interfaces|bond0', 'virtual interface keyed by name' );
is( $posture->{block_devices}[0]{encrypted},    1,                          'disk encrypted' );
is( $posture->{block_devices}[0]{encryption},   'luks2',                    'disk encryption' );
is( $posture->{filesystems}[0]{encrypted},      1,                          'filesystem encrypted' );
is( $posture->{packages}[0]{repo},              'deb.debian.org/debian trixie/main', 'package repo' );
is( $posture->{packages}[0]{automatic},         0,                                   'automatic false' );
is( $posture->{packages}[1]{repo},              undef,                               'repo not known' );
is( $posture->{packages}[1]{automatic},         1,                                   'automatic true' );
is_deeply(
	$posture->{services}[0]{vars},
	{ nginx_flags => '-q', nginx_enable => '1' },
	'vars kept as strings, non scalar and null values dropped'
);
is( $posture->{services}[0]{hidden_vars}, 'nginx_password', 'hidden_vars' );
is( $posture->{services}[1]{vars},        undef,            'vars not a hash is null' );
is( $posture->{services}[2]{vars},        undef,            'vars left out is null' );
is_deeply( Monitoring::Sneck::DangerNoodle::Inventory::scope('cpu_vulnerabilities'), {}, 'cpu vulns have no scope' );
ok( !exists( $W->can('where_fields')->('services')->{vars} ), 'vars not a where field' );
is( $W->can('where_fields')->('services')->{hidden_vars},    'text',    'hidden_vars is' );
is( $W->can('where_fields')->('filesystems')->{encrypted},   'boolean', 'encrypted is a boolean field' );
is( $W->can('where_fields')->('network_interfaces')->{kind}, 'text',    'kind is a where field' );
is_deeply( $cond->( 'filesystems', 'encrypted=0' ), [ 'encrypted = ?', 0 ], 'encrypted=0' );
is_deeply(
	$cond->( 'cpu_vulnerabilities', 'state=vulnerable' ),
	[ 'lower(state) = lower(?)', 'vulnerable' ],
	'cpu vuln state filter'
);

# where things run, host_claims deciding which hosts an instance is a guest of
{
	my $claims = Monitoring::Sneck::DangerNoodle::Inventory->can('host_claims');
	my @vms    = (
		{
			instance_id   => 4,
			kind          => 'libvirt',
			name          => 'db1',
			uuid          => '6F1C2B3A-4D5E-4F60-8A9B-0C1D2E3F4A5C',
			mac_addresses => '52:54:00:aa:bb:cc,52:54:00:aa:bb:cd'
		},
		{
			instance_id   => 5,
			kind          => 'bhyve',
			name          => 'other',
			uuid          => 'aaaaaaaa-0000-4000-8000-000000000000',
			mac_addresses => undef
		},
	);
	my @oslvms = (
		{
			instance_id  => 6,
			kind         => 'jail',
			name         => 'www',
			hostname     => 'www.example.org',
			ip_addresses => '192.0.2.20,2001:db8::20'
		},
		{ instance_id => 7, kind => 'docker', name => 'cache', hostname => 'cache', ip_addresses => undef },
	);
	is_deeply(
		$claims->( { system_uuid => '6f1c2b3a-4d5e-4f60-8a9b-0c1d2e3f4a5c' }, \@vms, \@oslvms ),
		{ 4 => { kind => 'libvirt', name => 'db1' } },
		'VM by UUID, case apart'
	);
	is_deeply(
		$claims->( { macs => ['52:54:00:AA:BB:CD'] }, \@vms, \@oslvms ),
		{ 4 => { kind => 'libvirt', name => 'db1' } },
		'VM by one of its MACs'
	);
	is_deeply( $claims->( { system_uuid => 'nope', macs => ['00:11:22:33:44:55'] }, \@vms, \@oslvms ),
		{}, 'no VM matches' );
	is_deeply(
		$claims->( { hostnames => [ 'WWW.example.org', undef ], ips => ['2001:DB8::20'] }, \@vms, \@oslvms ),
		{ 6 => { kind => 'jail', name => 'www' } },
		'OSLVM by hostname and a shared IP'
	);
	is_deeply( $claims->( { hostnames => ['www.example.org'], ips => ['192.0.2.99'] }, \@vms, \@oslvms ),
		{}, 'OSLVM hostname alone is not enough when it has addresses' );
	is_deeply(
		$claims->( { hostnames => ['cache'], ips => [] }, \@vms, \@oslvms ),
		{ 7 => { kind => 'docker', name => 'cache' } },
		'OSLVM without addresses goes by hostname'
	);
	is_deeply(
		$claims->(
			{ system_uuid => 'aaaaaaaa-0000-4000-8000-000000000000', hostnames => ['cache'] },
			\@vms, \@oslvms
		),
		{ 5 => { kind => 'bhyve', name => 'other' }, 7 => { kind => 'docker', name => 'cache' } },
		'every host claiming it is returned'
	);
	is_deeply( $claims->( {}, [], [] ), {}, 'nothing to go on' );
}

# blast radius helpers
{
	my $host = Monitoring::Sneck::DangerNoodle::Inventory->can('source_host');
	is( $host->('nas.example.org:/export/srv'), 'nas.example.org', 'nfs source host' );
	is( $host->('//NAS/share'),                 'nas',             'smb source host, lower cased' );
	is( $host->('[fd00::1]:/export'),           'fd00::1',         'bracketed IPv6 source host' );
	is( $host->('nas.:/export'),                'nas',             'trailing dot dropped' );
	is( $host->('/dev/sda1'),                   undef,             'a device has no host' );
	is( $host->('zroot/usr/home'),              undef,             'a dataset has no host' );
	is( $host->('tmpfs'),                       undef,             'tmpfs has no host' );
	is( $host->(undef),                         undef,             'undef source' );
	my $in = Monitoring::Sneck::DangerNoodle::Inventory->can('in_network');
	is( $in->( '192.0.2.10',   '192.0.2.0/24' ),  1, 'IPv4 in network' );
	is( $in->( '198.51.100.1', '192.0.2.0/24' ),  0, 'IPv4 outside' );
	is( $in->( '192.0.2.10',   '192.0.2.10' ),    1, 'a bare address is itself' );
	is( $in->( '2001:db8::10', '2001:db8::/32' ), 1, 'IPv6 in network' );
	is( $in->( '2001:db9::10', '2001:db8::/32' ), 0, 'IPv6 outside' );
	is( $in->( '192.0.2.10',   '2001:db8::/32' ), 0, 'other family' );
	is( $in->( 'nope',         '192.0.2.0/24' ),  0, 'not an address' );
	is( $in->( '192.0.2.10',   '192.0.2.0/33' ),  0, 'bad prefix' );
}

# resource limits
{
	my $inventory = Monitoring::Sneck::DangerNoodle::Inventory->new( schema => bless( {}, 'FakeSchemaForNormalize' ) );
	my $clean     = $inventory->normalize(
		{
			format_version  => 1,
			system          => { os => 'linux' },
			resource_limits => [
				{
					subject_kind => 'service',
					subject      => 'nginx',
					resource     => 'memory',
					action       => 'limit',
					amount       => '2147483648',
					per          => undef,
					source       => 'systemd'
				},
				{
					subject_kind => 'user',
					subject      => 'deploy',
					resource     => 'maxproc',
					action       => 'deny',
					amount       => 100,
					per          => 'user',
					source       => 'rctl'
				},
			],
		}
	);
	is_deeply(
		[ map { $_->{key} } @{ $clean->{resource_limits} } ],
		[ 'resource_limits|service|nginx|memory|limit|', 'resource_limits|user|deploy|maxproc|deny|user' ],
		'resource limit keys'
	);
	is( $clean->{resource_limits}[0]{amount}, 2147483648, 'amount an int' );
	is( $clean->{resource_limits}[1]{per},    'user',     'per kept' );
}

# routes and the new interface and address fields
{
	my $inventory = Monitoring::Sneck::DangerNoodle::Inventory->new( schema => bless( {}, 'FakeSchemaForNormalize' ) );
	my $clean     = $inventory->normalize(
		{
			format_version     => 1,
			system             => { os => 'linux' },
			network_interfaces => [
				{
					name         => 'bond0',
					kind         => 'bond',
					mode         => '802.3ad',
					members      => 'eth0,eth1',
					members_down => 'eth1',
					stp          => undef
				}
			],
			ip_addresses => [
				{
					interface     => 'lagg0',
					address       => '192.0.2.21',
					prefix_length => 24,
					family        => 'inet',
					vhid          => 5,
					carp_state    => 'MASTER'
				}
			],
			routes => [
				{
					destination => 'default',
					gateway     => '192.0.2.1',
					interface   => 'bond0',
					family      => 'inet',
					metric      => 100,
					kind        => 'default',
					source      => 'static'
				},
				{
					destination => '2001:db8::/64',
					gateway     => undef,
					interface   => 'bond0',
					family      => 'inet6',
					metric      => undef,
					kind        => 'connected',
					source      => 'kernel'
				},
			],
		}
	);
	is_deeply(
		[ @{ $clean->{network_interfaces}[0] }{qw(mode members_down stp)} ],
		[ '802.3ad', 'eth1', undef ],
		'interface mode and ports down'
	);
	is_deeply( [ @{ $clean->{ip_addresses}[0] }{qw(vhid carp_state)} ], [ 5, 'MASTER' ], 'CARP on an address' );
	is_deeply(
		[ map { $_->{key} } @{ $clean->{routes} } ],
		[ 'routes|inet|default|192.0.2.1|bond0', 'routes|inet6|2001:db8::/64||bond0' ],
		'route keys'
	);
	is( $clean->{routes}[0]{metric}, 100, 'metric an int' );
}

# link settings, and the description and arp of an interface
{
	my $inventory = Monitoring::Sneck::DangerNoodle::Inventory->new( schema => bless( {}, 'FakeSchemaForNormalize' ) );
	my $clean     = $inventory->normalize(
		{
			format_version     => 1,
			system             => { os => 'linux' },
			network_interfaces =>
				[ { name => 'eth0', kind => 'physical', description => 'uplink', arp => JSON::false() } ],
			link_settings => [
				{ interface => 'eth0', group => 'link', name => 'speed', value => '1000', fixed => 0 },
				{
					interface => 'eth0',
					group     => 'feature',
					name      => 'large-receive-offload',
					value     => 'off',
					fixed     => 1
				},
			],
		}
	);
	is_deeply( [ @{ $clean->{network_interfaces}[0] }{qw(description arp)} ], [ 'uplink', 0 ], 'description and arp' );
	is_deeply(
		[ map { $_->{key} } @{ $clean->{link_settings} } ],
		[ 'link_settings|eth0|link|speed', 'link_settings|eth0|feature|large-receive-offload' ],
		'link setting keys'
	);
	is( $clean->{link_settings}[1]{fixed}, 1, 'fixed a bool' );
}

# enclosure slots, SAN, optics, and PCI passthrough
{
	my $inventory = Monitoring::Sneck::DangerNoodle::Inventory->new( schema => bless( {}, 'FakeSchemaForNormalize' ) );
	my $clean     = $inventory->normalize(
		{
			format_version => 1,
			system         => { os => 'linux' },
			pci_devices    => [
				{
					address       => '0000:41:00.0',
					driver        => 'vfio-pci',
					iommu_group   => 27,
					physical_slot => '12',
					held_by       => 'libvirt/gpu'
				}
			],
			block_devices =>
				[ { name => 'sdc', serial => 'ZA1234', enclosure => '500605b00ab12345', slot => '7' } ],
			enclosure_slots => [
				{
					enclosure => '500605b00ab12345',
					slot      => 7,
					device    => 'sdc',
					status    => 'ok',
					fault     => 0,
					locate    => 1
				},
				{ enclosure => '500605b00ab12345', slot => 8, device => undef, status => 'not installed' },
			],
			iscsi_sessions =>
				[ { target => 'iqn.2005-10.org.example:tank', portal => '192.0.2.20:3260', devices => 'sdd,SDB' } ],
			fc_ports => [
				{ kind => 'remote', host => 'host3', wwpn => '0x500507680B21AC2B',      roles => 'FCP Target' },
				{ kind => 'local',  host => 'host3', wwpn => '21:00:00:24:ff:12:34:56', speed => '16 Gbit' },
			],
			optics => [ { interface => 'eth0', form_factor => 'SFP', serial => 'AQA0X1Y', wavelength => '850' } ],
			virtual_machines =>
				[ { name => 'gpu', kind => 'libvirt', pci_devices => '0000:41:00.1,0000:41:00.0' } ],
		}
	);
	is_deeply(
		[ @{ $clean->{pci_devices}[0] }{qw(iommu_group physical_slot held_by)} ],
		[ 27, '12', 'libvirt/gpu' ],
		'PCI IOMMU group, slot, and the VM holding it'
	);
	is_deeply(
		[ @{ $clean->{block_devices}[0] }{qw(enclosure slot)} ],
		[ '500605b00ab12345', 7 ],
		'disk enclosure slot'
	);
	is_deeply(
		[ map { $_->{key} } @{ $clean->{enclosure_slots} } ],
		[ 'enclosure_slots|500605b00ab12345|7', 'enclosure_slots|500605b00ab12345|8' ],
		'enclosure slot keys'
	);
	is( $clean->{enclosure_slots}[0]{locate}, 1, 'locate a bool' );
	is(
		$clean->{iscsi_sessions}[0]{key},
		'iscsi_sessions|iqn.2005-10.org.example:tank|192.0.2.20:3260',
		'iSCSI session key'
	);
	is( $clean->{iscsi_sessions}[0]{devices}, 'sdb,sdd', 'iSCSI devices a sorted list' );
	is_deeply(
		[ map { $_->{key} } @{ $clean->{fc_ports} } ],
		[ 'fc_ports|remote|host3|500507680b21ac2b', 'fc_ports|local|host3|21000024ff123456' ],
		'FC port keys, from the cleaned WWPN'
	);
	is_deeply(
		[ map { $_->{wwpn} } @{ $clean->{fc_ports} } ],
		[ '500507680b21ac2b', '21000024ff123456' ],
		'FC WWPNs cleaned'
	);
	is( $clean->{fc_ports}[0]{roles}, 'fcp target', 'FC roles a list' );
	is_deeply( [ @{ $clean->{optics}[0] }{qw(key wavelength)} ], [ 'optics|eth0', 850 ], 'optic key and wavelength' );
	is( $clean->{virtual_machines}[0]{pci_devices}, '0000:41:00.0,0000:41:00.1', 'VM PCI devices sorted' );
}

# iSCSI targets served
{
	my $inventory = Monitoring::Sneck::DangerNoodle::Inventory->new( schema => bless( {}, 'FakeSchemaForNormalize' ) );
	my $clean     = $inventory->normalize(
		{
			format_version => 1,
			system         => { os => 'freebsd' },
			iscsi_targets  => [
				{
					target     => 'iqn.2012-06.org.example:tank',
					kind       => 'ctld',
					portals    => '[::]:3260,0.0.0.0:3260',
					auth       => 'chap',
					initiators => 'iqn.1994-09.org.freebsd:db1,192.0.2.0/24',
					enabled    => 1,
					persisted  => 0,
				}
			],
			iscsi_luns => [
				{
					target => 'iqn.2012-06.org.example:tank',
					lun    => '1',
					size   => '10737418240',
					serial => 'MYSERIAL0000'
				}
			],
			iscsi_target_sessions => [
				{
					target    => 'iqn.2012-06.org.example:tank',
					initiator => 'iqn.1994-09.org.freebsd:db1',
					address   => '192.0.2.30'
				}
			],
		}
	);
	is( $clean->{iscsi_targets}[0]{key}, 'iscsi_targets|iqn.2012-06.org.example:tank', 'target key' );
	is_deeply(
		[ @{ $clean->{iscsi_targets}[0] }{qw(portals initiators enabled persisted)} ],
		[ '0.0.0.0:3260,[::]:3260', '192.0.2.0/24,iqn.1994-09.org.freebsd:db1', 1, 0 ],
		'target lists sorted, bools'
	);
	is_deeply(
		[ @{ $clean->{iscsi_luns}[0] }{qw(key lun size)} ],
		[ 'iscsi_luns|iqn.2012-06.org.example:tank|1', 1, 10737418240 ],
		'LUN key and ints'
	);
	is(
		$clean->{iscsi_target_sessions}[0]{key},
		'iscsi_target_sessions|iqn.2012-06.org.example:tank|iqn.1994-09.org.freebsd:db1|192.0.2.30',
		'target session key'
	);
}

# hardware RAID
{
	my $inventory = Monitoring::Sneck::DangerNoodle::Inventory->new( schema => bless( {}, 'FakeSchemaForNormalize' ) );
	my $clean     = $inventory->normalize(
		{
			format_version   => 1,
			system           => { os => 'linux' },
			raid_controllers => [
				{
					controller     => '0000:03:00.0',
					name           => 'host2',
					driver         => 'hpsa',
					tool           => 'cciss_vol_status',
					model          => 'Smart Array P420i',
					cache_size     => '1073741824',
					battery_status => 'OK',
				}
			],
			raid_volumes => [
				{
					controller => '0000:03:00.0',
					volume     => '1',
					level      => '5',
					state      => 'degraded',
					spare      => 'designated'
				}
			],
			raid_disks => [
				{
					controller => '0000:03:00.0',
					slot       => '2I:1:6',
					serial     => 'Z1X20006',
					state      => 'failed',
					volumes    => '1,0'
				}
			],
		}
	);
	is( $clean->{raid_controllers}[0]{key},        'raid_controllers|0000:03:00.0', 'controller key' );
	is( $clean->{raid_controllers}[0]{cache_size}, 1073741824,                      'cache size an int' );
	is_deeply( [ @{ $clean->{raid_volumes}[0] }{qw(key volume)} ], [ 'raid_volumes|0000:03:00.0|1', 1 ], 'volume key' );
	is_deeply(
		[ @{ $clean->{raid_disks}[0] }{qw(key volumes)} ],
		[ 'raid_disks|0000:03:00.0|2I:1:6', '0,1' ],
		'disk key, volumes sorted'
	);
}

# Wi-Fi, signals negative and bitrates with a fraction
{
	my $wifi = $inventory->normalize(
		{
			format_version      => 1,
			system              => { os => 'linux' },
			wireless_interfaces => [
				{
					name       => 'wlan0',
					mode       => 'station',
					ssid       => '  Home ',
					signal     => -61,
					tx_bitrate => '144.4',
					txpower    => '22.00'
				},
			],
			wireless_stations =>
				[ { interface => 'wlan0', mac => '00-00-5E-00-53-C1', signal => '-48.5', rx_bitrate => 'fast' }, ],
			wireless_seen => [ { bssid => '00:00:5E:00:53:B1', auth => 'sae,psk', wpa => '3,2' } ],
		}
	);
	is_deeply(
		[ @{ $wifi->{wireless_interfaces}[0] }{qw(key ssid signal tx_bitrate txpower)} ],
		[ 'wireless_interfaces|wlan0', 'Home', -61, 144.4, 22 ],
		'num, negative and with a fraction'
	);
	is_deeply(
		[ @{ $wifi->{wireless_stations}[0] }{qw(key mac signal rx_bitrate)} ],
		[ 'wireless_stations|wlan0|00:00:5e:00:53:c1', '00:00:5e:00:53:c1', -48.5, undef ],
		'a client keyed by interface and MAC, a bad number dropped'
	);
	is_deeply(
		[ @{ $wifi->{wireless_seen}[0] }{qw(key auth wpa)} ],
		[ 'wireless_seen|00:00:5e:00:53:b1', 'psk,sae', '2,3' ],
		'seen keyed by BSSID, lists sorted'
	);
}

# [inventory_history] in the config
{
	my $parse  = $W->can('parse_history_config');
	my $parsed = $parse->( { arp => 'keep:30 presence', foo_neighbors => 'ignore:signal,rate keep:90' } );
	is_deeply(
		$parsed->{settings},
		{
			arp           => { keep_days => 30,                   mode      => 'presence' },
			foo_neighbors => { ignore    => [ 'signal', 'rate' ], keep_days => 90 }
		},
		'history settings parsed'
	);
	is_deeply(
		$parsed->{warnings},
		['inventory_history for foo_neighbors applies once it has a typed table'],
		'a area section warned of'
	);
	foreach my $bad (
		[ { nope              => 'full' },                     qr/is not a inventory type or area section/ ],
		[ { oslvm_packages    => 'full' },                     qr/is a oslvm_ type/ ],
		[ { arp               => 'often' },                    qr/has "often", not full/ ],
		[ { arp               => 'ignore:mac track:address' }, qr/gives ignore or track twice/ ],
		[ { arp               => 'keep:0' },                   qr/keep:0, not a whole number of days/ ],
		[ { arp               => 'full none' },                qr/gives the mode twice/ ],
		[ { arp               => 'ignore:nope' },              qr/names "nope", not one of its fields/ ],
		[ { wireless_stations => 'track:signal' },             qr/tracks "signal", which changes on its own/ ],
		)
	{
		ok( !eval { $parse->( $bad->[0] ); 1 }, 'history config refused: ' . join( ' ', %{ $bad->[0] } ) );
		like( $EVAL_ERROR, $bad->[1], 'saying why' );
	} ## end foreach my $bad ( [ { nope => 'full' }, qr/is not a inventory type or area section/...])
	is_deeply(
		$W->can('history_settings')->( 'arp', { arp => { mode => 'presence' } } ),
		{ keep_days => 30, mode => 'presence' },
		'config laid over the type'
	);
	is_deeply(
		$W->can('history_settings')->( 'oslvm_packages', { packages => { keep_days => 7 } } ),
		{ keep_days => 7 },
		'a oslvm_ type has its base type\'s'
	);
}

# a agent whose sections are not those here is warned of
{
	my $versions = System::InvAndConf->versions;
	my $settings = sub {
		return { system => { os => 'linux', hostname => 'web-01' }, agent_settings => [ { versions => $_[0] } ] };
	};
	my $same = $inventory->normalize( $settings->($versions) );
	is_deeply( $same->{warnings},                    [],        'no warning when its sections are those here' );
	is_deeply( $same->{agent_settings}[0]{versions}, $versions, 'what made the report kept' );

	my %differing = ( %{ $versions->{sections} }, cpus => '0' x 16, services => '1' x 16, not_a_section => '2' x 16 );
	delete( $differing{packages} );
	my $differs = $inventory->normalize( $settings->( { %{$versions}, library => '0.0.9', sections => \%differing } ) );
	is_deeply(
		$differs->{warnings},
		[
				  'the agent and this differ on what the rows of some sections are made of, so'
				. ' fields of them are dropped or left empty: cpus, services, its System::InvAndConf being 0.0.9'
				. ' and the one here '
				. System::InvAndConf->VERSION
		],
		'those differing named, ones only one side has left out'
	);
	my %all_differ = map { $_ => 'f' x 16 } keys( %{ $versions->{sections} } );
	like(
		$inventory->normalize( $settings->( { sections => \%all_differ } ) )->{warnings}[0],
		qr/left empty: (?:[a-z0-9_]+, ){10}and [0-9]+ more, its System::InvAndConf being unknown /,
		'only the first ten named, a version not sent unknown'
	);
	is_deeply( $inventory->normalize( $settings->('0.0.1') )->{warnings}, [], 'versions that are not a hash ignored' );
	is_deeply( $inventory->normalize( { system => { os => 'linux', hostname => 'web-01' } } )->{warnings},
		[], 'as is a report without settings' );
}

done_testing;
