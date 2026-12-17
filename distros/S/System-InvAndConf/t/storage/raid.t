#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Path     qw(make_path);
use File::Temp     qw(tempdir);
use File::Basename qw(basename);
use System::InvAndConf::Storage::Inventory::RAID;
use System::InvAndConf::Storage::Inventory::RAID::SmartArray;
use System::InvAndConf::Storage::Inventory::RAID::MegaCli;
use System::InvAndConf::Storage::Inventory::RAID::StorCLI;
use System::InvAndConf::Storage::Inventory::RAID::MFI;
use System::InvAndConf::Storage::Inventory::RAID::Arcconf;
use System::InvAndConf::Storage::Inventory::RAID::SSACLI;
use System::InvAndConf::Storage::Inventory::RAID::SASIRCU;
use System::InvAndConf::Storage::Inventory::RAID::StorCLI2;
use System::InvAndConf::Storage::Inventory::RAID::Areca;
use System::InvAndConf::Storage::Inventory::RAID::TWCLI;
use System::InvAndConf::PCIIDs;
use System::InvAndConf::Storage::Inventory::CAM;
use JSON;

my $R = 'System::InvAndConf::Storage::Inventory::RAID';
# The unread controllers of a collect, space separated, or undef if it gave
# nothing.
my $unread_of = sub {
	my ($raid) = @_;
	return ref($raid) eq 'HASH' ? join( ' ', @{ $raid->{unread} } ) : undef;
};
my $S = 'System::InvAndConf::Storage::Inventory::RAID::SmartArray';

my $slurp = sub {
	my ($path) = @_;
	open( my $fh, '<', $path ) or die($OS_ERROR);
	local $INPUT_RECORD_SEPARATOR;
	my $text = <$fh>;
	close($fh);
	return $text;
};

is( $R->can('volume_state')->('OK'),                               'optimal',            'volume ok' );
is( $R->can('volume_state')->('Interim Recovery Mode'),            'degraded',           'volume degraded' );
is( $R->can('volume_state')->('Ready for Recovery Operation'),     'rebuilding',         'volume rebuilding' );
is( $R->can('volume_state')->('FAILED'),                           'failed',             'volume failed' );
is( $R->can('volume_state')->('Expanding'),                        'other',              'volume other' );
is( $R->can('disk_state')->('Predictive Failure'),                 'predictive_failure', 'disk predictive failure' );
is( $R->can('disk_state')->('Online'),                             'ok',                 'disk online' );
is( $R->can('disk_state')->('Unconfigured(good)'),                 'unconfigured',       'disk unconfigured' );
is( $R->can('disk_state')->('Unconfigured(bad)'),                  'failed',             'disk unconfigured bad' );
is( $R->can('disk_state')->('Ready'),                              'unconfigured',       'disk ready' );
is( $R->can('disk_state')->('Raw (Pass Through)'),                 'jbod',               'disk pass through' );
is( $R->can('disk_state')->('Copyback'),                           'rebuilding',         'disk copyback' );
is( $R->can('disk_state')->('Global Hot Spare'),                   'spare',              'disk hot spare' );
is( $R->can('battery_state')->('Learning'),                        'ok',                 'battery learning' );
is( $R->can('battery_state')->('Degraded(Charging)'),              'ok',       'battery degraded while charging' );
is( $R->can('battery_state')->('WeakBat'),                         'degraded', 'battery weak' );
is( $R->can('battery_state')->('Failed (Replace Batteries)'),      'failed',   'battery failed' );
is( $R->can('battery_state')->('-'),                               'absent',   'no battery' );
is( $R->can('battery_state')->('learn cycle active, voltage low'), 'degraded', 'battery flags, the worst taken' );
is( $R->can('battery_state')->('whatever'),                        'other',    'battery unknown' );
is( $R->can('battery_state')->(undef),                             undef,      'battery not said' );
is( $R->can('cache_state')->('Temporarily Disabled'),              'ok',       'cache off while charging' );
is( $R->can('cache_state')->('Permanently Disabled'),              'disabled', 'cache disabled' );
is( $R->can('cache_state')->('Not Configured'),                    'disabled', 'cache not configured' );
is( $R->can('cache_state')->('Failed'),                            'failed',   'cache failed' );
is( $R->can('cache_state')->('Not Present'),                       'absent',   'no cache' );
is( $R->can('cache_state')->('OK'),                                'ok',       'cache OK' );
is( $R->can('raid_level')->('RAID10'),                             '1+0',      'RAID10' );
is( $R->can('raid_level')->('RAID-50'),                            '50',       'RAID-50' );
is( $R->can('wwn')->('0x5000C50070AE94FC'),                        '5000c50070ae94fc', 'wwn' );
is( $R->can('wwn')->('0000000000000000'),                          undef,              'zero wwn' );
is(
	$R->can('pick_controller')
		->( { 0 => { pci_address => '0000:03:00.0' }, 1 => { pci_address => '0000:82:00.0' } }, '0000:82:00.0' ),
	1,
	'controller picked by PCI address'
);
is( $R->can('pick_controller')->( { 0 => { pci_address => undef } }, '0000:82:00.0' ),
	0, 'the only controller, with no PCI address' );
is( $R->can('pick_controller')->( { 0 => { pci_address => '0000:03:00.0' } }, '0000:82:00.0' ), undef, 'not seen' );
{
	my @volumes = ( { volume => 0 }, { volume => 1 }, { volume => 2, spare => 'none' } );
	$R->can('fill_spares')
		->( \@volumes, [ { state => 'rebuilding', volumes => '1' }, { state => 'spare', volumes => '' } ] );
	is_deeply( [ map { $_->{spare} } @volumes ], [ 'designated', 'active', 'none' ], 'spares filled in, not over' );
}

my $found = $S->can('parse_cciss_vol_status')->( $slurp->('t/data/raid-cciss_vol_status.txt'), '/dev/sg2' );
is_deeply(
	$found->{controller},
	{
		tool           => 'cciss_vol_status',
		model          => 'Smart Array P420i',
		firmware       => '8.32',
		status         => 'OK',
		cache_status   => 'OK',
		cache_size     => 1024**3,
		battery_status => 'OK',
		raw            => {
			board_id                => '0x3354103c',
			logical_drives          => '2',
			rom_firmware            => '8.32',
			battery_capacitor_count => '1',
		},
	},
	'controller, with cache and battery'
);
is_deeply(
	$found->{volumes},
	[
		{ volume => 0, device => 'sda', level => '1', state => 'optimal', status => 'OK', spare => 'none' },
		{
			volume => 1,
			device => 'sdb',
			level  => '5',
			state  => 'degraded',
			status => 'Interim Recovery Mode',
			spare  => 'designated'
		},
	],
	'volumes'
);
is_deeply(
	[
		map {
			join( ' ', map { $_ // '-' } @{$_}{qw(slot vendor model serial firmware status state volumes)} )
		} @{ $found->{disks} }
	],
	[
		'1I:1:1 HP EG0300FBDBR KFX10001 HPD9 OK ok 0',
		'1I:1:2 HP EG0300FBDBR KFX10002 HPD9 OK ok 0',
		'2I:1:5 HP MB2000GCWDA Z1X20005 HPGD OK ok 1',
		'2I:1:6 HP MB2000GCWDA Z1X20006 HPGD Failed failed 1',
		'2I:1:7 ATA Samsung SSD 860 S3Z1NB0K7 RVT0 Predictive Failure predictive_failure 1',
		'2I:1:8 HP MB2000GCWDA Z1X20008 HPGD Spare spare 1',
	],
	'disks, a model with spaces, a two word status, the replacement in a slot left out'
);
is_deeply( $found->{disks}[0]{raw}, { connector => '1I', box => 1, bay => 1 }, 'slot parts' );
is(
	$S->can('parse_cciss_vol_status')
		->( "/dev/ciss0: (Smart Array P400) RAID 1(1+0) Volume 0 status: OK. \n", '/dev/ciss0' )->{volumes}[0]{device},
	undef,
	'a volume shown as the controller has no OS disk'
);

# MegaCli, from a real PERC H710 Mini, with -PDList and -AdpGetPciInfo made up
my $M        = 'System::InvAndConf::Storage::Inventory::RAID::MegaCli';
my $adapters = $M->can('parse_all')->(
	adapters => $slurp->('t/data/raid-megacli-adpallinfo.txt'),
	volumes  => $slurp->('t/data/raid-megacli-ldpdinfo.txt'),
	disks    => $slurp->('t/data/raid-megacli-pdlist.txt'),
	pci      => $slurp->('t/data/raid-megacli-pci.txt'),
	battery  => $slurp->('t/data/raid-megacli-bbu.txt'),
);
is_deeply( [ keys( %{$adapters} ) ], [0], 'MegaCli, one adapter' );
is( $adapters->{0}{pci_address}, '0000:03:00.0', 'MegaCli PCI address' );
is_deeply(
	$adapters->{0}{controller},
	{
		model          => 'PERC H710 Mini',
		serial         => '3AL03PM',
		firmware       => '21.3.4-0001',
		cache_size     => 512 * 1024**2,
		battery_status => 'Optimal',
		raw            => {
			fw_version   => '3.131.05-8147',
			bios_version => '5.42.00.1_4.12.05.00_0x05290003',
			bbu          => 'present'
		},
	},
	'MegaCli controller'
);
is_deeply(
	$adapters->{0}{volumes},
	[
		{
			volume       => 0,
			name         => undef,
			level        => '1',
			size         => int( 278.875 * 1024**3 ),
			state        => 'optimal',
			status       => 'Optimal',
			cache_policy => 'write_back',
			raw          => {
				target_id               => 0,
				strip_size              => '64 KB',
				default_cache_policy    => 'WriteBack, ReadAhead, Direct, No Write Cache if Bad BBU',
				configured_cache_policy => 'write_back',
			},
		}
	],
	'MegaCli volume'
);
is_deeply(
	[
		map {
			join( ' ',
				map { $_ // '-' }
					@{$_}{qw(slot vendor model serial firmware interface media wwn status state volumes)} )
		} @{ $adapters->{0}{disks} }
	],
	[
		'32:0 SEAGATE ST9300653SS 6XN59NNF 0004 sas hdd 5000c50070ae94fc Online ok 0',
		'32:1 SEAGATE ST300MP0005 S7K0D5V1 VT33 sas hdd 5000c5008e3e06a8 Online ok 0',
		'32:2 SEAGATE ST9300653SS 6XN5ABCD 0004 sas hdd 5000c50070ae5fd4 Hotspare spare ',
		'32:3 - WDC WD40EFRX-68N32N0 WD-WCC4N1234567 82.00A82 sata hdd 50014ee2b5a1c3d7 Unconfigured(good) unconfigured ',
	],
	'MegaCli disks, the firmware taken off the SAS serials, SATA inquiry, spin state left out'
);
is_deeply( $adapters->{0}{disks}[0]{raw}, { enclosure => 32, slot => 0, device_id => 0 }, 'MegaCli slot parts' );
is_deeply(
	$M->can('inquiry_fields')->( 'HITACHI HUC109090CSS600 A440KXG1ABCD', 'sas', 'A440' ),
	{ vendor => 'HITACHI', model => 'HUC109090CSS600', serial => 'KXG1ABCD' },
	'MegaCli short inquiry split on spaces'
);
is( $M->can('megacli_level')->( 'Primary-1, Secondary-0, RAID Level Qualifier-0', 2 ), '1+0', 'MegaCli RAID 10' );
is( $M->can('megacli_level')->( 'Primary-1, Secondary-3, RAID Level Qualifier-0', 1 ), '1+0',
	'MegaCli RAID 10, older' );
is( $M->can('megacli_level')->( 'Primary-5, Secondary-0, RAID Level Qualifier-3', 2 ), '50', 'MegaCli RAID 50' );
is( $M->can('megacli_level')->( 'Primary-6, Secondary-0, RAID Level Qualifier-3', 1 ), '6',  'MegaCli RAID 6' );
is( $M->can('cache_policy')->('WriteThrough, ReadAheadNone, Direct'), 'write_through', 'MegaCli write through' );
is_deeply(
	$M->can('parse_all')->(
		adapters => "Adapter #0\n",
		volumes  => "Adapter 0: No Virtual Drive Configured.\n",
		disks    => "Adapter #0\n"
	)->{0}{volumes},
	[],
	'MegaCli, no volumes'
);

# storcli
my $L      = 'System::InvAndConf::Storage::Inventory::RAID::StorCLI';
my $json   = JSON->new;
my $stored = $L->can('parse_all')
	->( map { $json->decode( $slurp->( 't/data/raid-storcli-' . $_ . '.json' ) ) } qw(show vall sall) );
is_deeply( [ sort( keys( %{$stored} ) ) ],              [ 0, 1 ], 'storcli, the failed controller left out' );
is_deeply( [ map { $stored->{$_}{pci_address} } 0, 1 ], [ '0000:03:00.0', '0000:82:00.0' ], 'storcli PCI addresses' );
is_deeply(
	$stored->{0}{controller},
	{
		model          => 'PERC H710 Mini',
		serial         => '3AL03PM',
		firmware       => '21.3.4-0001',
		status         => 'Optimal',
		cache_size     => 512 * 1024**2,
		battery_status => 'Optimal',
		raw            => {
			fw_version    => '3.131.05-8147',
			bios_version  => '5.42.00.1_4.12.05.00_0x05290003',
			battery_type  => 'bbu',
			battery_model => 'BBU',
		},
	},
	'storcli controller'
);
is_deeply(
	[ @{ $stored->{1}{controller} }{qw(status battery_status)}, $stored->{1}{controller}{raw}{battery_type} ],
	[ 'Needs Attention', 'Optimal', 'cachevault' ],
	'storcli CacheVault'
);
is_deeply(
	[
		map {
			join( ' ', map { $_ // '-' } @{$_}{qw(volume device name level size state status cache_policy)} )
		} map { @{ $stored->{$_}{volumes} } } 0,
		1
	],
	[
		'0 sda - 1 ' . int( 278.875 * 1024**3 ) . ' optimal Optimal write_back',
		'0 - data 1+0 ' . int( 1.089 * 1024**4 ) . ' degraded Degraded write_through',
		'1 - logs 1+0 ' . 100 * 1024**3 . ' degraded Degraded write_through',
	],
	'storcli volumes'
);
is_deeply(
	[
		map {
			join( ' ',
				map { $_ // '-' }
					@{$_}{qw(slot vendor model serial firmware interface media wwn status state volumes)} )
		} map { @{ $stored->{$_}{disks} } } 0,
		1
	],
	[
		'32:0 SEAGATE ST9300653SS 6XN59NNF 0004 sas hdd 5000c50070ae94fc Online ok 0',
		'32:1 SEAGATE ST300MP0005 S7K0D5V1 VT33 sas hdd 5000c5008e3e06a8 Online predictive_failure 0',
		'32:2 - ST9300653SS - - sas hdd - Global Hot Spare spare ',
		'32:3 - Samsung SSD 860 EVO 4TB - - sata ssd - Unconfigured Good unconfigured ',
		'64:0 - AL14SEB060N - - sas hdd - Online ok 0,1',
		'64:1 - AL14SEB060N - - sas hdd - Rebuild rebuilding 0,1',
		'64:2 - AL14SEB060N - - sas hdd - Online ok 0,1',
		'64:3 - AL14SEB060N - - sas hdd - Online ok 0,1',
		'64:4 - AL14SEB060N - - sas hdd - Unconfigured Bad failed ',
	],
	'storcli disks, details where there, a disk group in two volumes'
);
is( $L->can('disk_item')->( { 'EID:Slt' => ' :4', State => 'JBOD' }, undef )->{slot},
	'4', 'storcli slot without enclosure' );

# mfiutil
my $F   = 'System::InvAndConf::Storage::Inventory::RAID::MFI';
my $mfi = $F->can('parse_all')
	->( map { $_ => $slurp->( 't/data/raid-mfiutil-' . $_ . '.txt' ) } qw(adapter battery volumes drives config) );
is_deeply(
	$mfi->{controller},
	{
		model          => 'PERC H710 Mini',
		serial         => '3AL03PM',
		firmware       => '21.3.4-0001',
		cache_size     => 512 * 1024**2,
		battery_status => 'normal',
		raw            => { battery_backup => 'present' },
	},
	'mfiutil controller'
);
is_deeply(
	[
		map {
			join( ' ', map { $_ // '-' } @{$_}{qw(volume device name level state status cache_policy)} )
		} @{ $mfi->{volumes} }
	],
	[ '0 mfid0 - 1 optimal OPTIMAL write_back', '1 mfid1 data 1+0 degraded PARTIALLY DEGRADED write_through' ],
	'mfiutil volumes'
);
is_deeply(
	[
		map {
			join( ' ',
				map { $_ // '-' } @{$_}{qw(slot vendor model serial firmware interface status state volumes)} )
		} @{ $mfi->{disks} }
	],
	[
		'E1:S0 SEAGATE ST9300653SS 6XN59NNF 0004 sas ONLINE ok 0',
		'E1:S1 SEAGATE ST300MP0005 S7K0D5V1 VT33 sas ONLINE ok 0',
		'E1:S2 TOSHIBA AL14SEB060N Y8T0A0X1FAKE 1702 sas ONLINE ok 1',
		'E1:S3 TOSHIBA AL14SEB060N Y8T0A0X2FAKE 1702 sas FAILED failed 1',
		'E1:S4 TOSHIBA AL14SEB060N Y8T0A0X3FAKE 1702 sas ONLINE ok 1',
		'E1:S5 TOSHIBA AL14SEB060N Y8T0A0X4FAKE 1702 sas ONLINE ok 1',
		'E1:S6 - WDC WD40EFRX-68N32N0 WD-WCC4N1234567 82.00A82 sata HOT SPARE spare ',
		'E1:S7 - Samsung SSD 860 EVO 250GB S3Z1NB0K712345 RVT02B6Q sata UNCONFIGURED GOOD unconfigured ',
	],
	'mfiutil disks, SATA with no vendor, volumes from the config'
);
is( $F->can('parse_battery')->("mfi0: No battery present\n"), undef, 'mfiutil, no battery' );
is(
	$F->can('parse_drives')
		->(" 3 (  558G) ONLINE <TOSHIBA AL14SEB060N 1702 serial=Y8T0> SAS enclosure 1, slot 3\n")->[0]{slot},
	'E1:S3', 'mfiutil older location'
);

# arcconf
my $A       = 'System::InvAndConf::Storage::Inventory::RAID::Arcconf';
my $arcconf = $A->can('parse_controller')->( $slurp->('t/data/raid-arcconf-getconfig.txt') );
is( $arcconf->{pci_address}, '0000:05:00.0', 'arcconf PCI address' );
is_deeply(
	$arcconf->{controller},
	{
		model          => 'Adaptec ASR8805',
		serial         => '7A451234ABC',
		firmware       => '7.5-0 (32033)',
		status         => 'Optimal',
		cache_size     => 1024**3,
		battery_status => 'Ready',
		raw            => { bios_version => '7.5-0 (32033)', mode => 'RAID (Expose RAW)' },
	},
	'arcconf controller'
);
is_deeply(
	[
		map {
			join( ' ', map { $_ // '-' } @{$_}{qw(volume device name level size state status cache_policy)} )
		} @{ $arcconf->{volumes} }
	],
	[
		'0 sda root 1 ' . 285686 * 1024**2 . ' optimal Optimal write_back',
		'1 sdb data 5 ' . 1143488 * 1024**2 . ' degraded Degraded write_through',
	],
	'arcconf volumes, write cache by its status'
);
is_deeply(
	[
		map {
			join( ' ',
				map { $_ // '-' }
					@{$_}{qw(slot vendor model serial firmware interface media wwn status state volumes)} )
		} @{ $arcconf->{disks} }
	],
	[
		'0:0 SEAGATE ST300MM0008 S0N1ABCD TT31 sas hdd 5000c500aaaa0001 Online ok 0',
		'0:1 SEAGATE ST300MM0008 S0N1ABCE TT31 sas hdd 5000c500aaaa0002 Online predictive_failure 0',
		'0:2 SEAGATE ST600MM0008 S0N1ABCF TT31 sas hdd 5000c500aaaa0003 Online ok 1',
		'0:4 SEAGATE ST600MM0008 S0N1ABCH TT31 sas hdd 5000c500aaaa0005 Rebuilding rebuilding 1',
		'0:5 ATA Samsung SSD 860 S3Z1NB0K712345 RVT0 sata ssd 5002538e40000001 Ready unconfigured ',
	],
	'arcconf disks, the enclosure left out'
);
is_deeply(
	$A->can('_field')->('   Reported Channel,Device(T:L)       : 0,3(3:0)'),
	[ 'Reported Channel,Device(T:L)', '0,3(3:0)' ],
	'arcconf label with its own colon'
);

# ssacli
my $H      = 'System::InvAndConf::Storage::Inventory::RAID::SSACLI';
my $ssacli = $H->can('parse_config')->( $slurp->('t/data/raid-ssacli-config-detail.txt') );
is_deeply( [ map { $ssacli->{$_}{pci_address} } 0, 1 ], [ '0000:5c:00.0', '0000:88:00.0' ], 'ssacli PCI addresses' );
is_deeply(
	$ssacli->{0}{controller},
	{
		model          => 'Smart Array P408i-a SR Gen10',
		serial         => 'PEYHB0ARH1A2B3',
		firmware       => '2.65-0',
		status         => 'OK',
		cache_status   => 'OK',
		cache_size     => 2 * 1024**3,
		battery_status => 'OK',
		raw            => { mode => 'Mixed', cache_serial => 'PEYHB0ARH4C5D6', hardware => 'B' },
	},
	'ssacli controller, cache size in GB without a unit'
);
is_deeply(
	[
		map {
			join( ' ', map { $_ // '-' } @{$_}{qw(volume device level state status cache_policy)} )
		} @{ $ssacli->{0}{volumes} }
	],
	[
		'0 sda 1 optimal OK write_back',
		'1 sdb 5 degraded Interim Recovery Mode write_back',
		'2 sdc 1+0 rebuilding Recovering write_through',
	],
	'ssacli volumes, numbered from 0, the percentage left off'
);
is_deeply(
	$ssacli->{0}{volumes}[0]{raw},
	{
		logical_drive           => 1,
		array                   => 'A',
		wwn                     => '600508B1001C9A1B2C3D4E5F60718293',
		configured_cache_policy => 'write_back'
	},
	'ssacli logical drive number kept'
);
is_deeply(
	[
		map {
			join( ' ',
				map { $_ // '-' }
					@{$_}{qw(slot vendor model serial firmware size interface media status state volumes)} )
		} @{ $ssacli->{0}{disks} },
		@{ $ssacli->{1}{disks} }
	],
	[
		'1I:1:1 HP EG0300FBDBR KFX10001 HPD9 300000000000 sas hdd OK ok 0',
		'1I:1:2 HP EG0300FBDBR KFX10002 HPD9 300000000000 sas hdd OK ok 0',
		'2I:1:5 HP MB2000JFEPA Z1X20005 HPD4 2000000000000 sas hdd OK ok 1,2',
		'2I:1:6 HP MB2000JFEPA Z1X20006 HPD4 2000000000000 sas hdd Failed failed 1,2',
		'2I:1:7 ATA VK001920GWSXK S3Z1NB0K700007 HPG1 1900000000000 sata ssd Predictive Failure predictive_failure 1,2',
		'2I:1:8 HP MB2000JFEPA Z1X20008 HPD4 2000000000000 sas hdd OK spare ',
		'2I:1:4 HP MB2000JFEPA Z1X20004 HPD4 2000000000000 sas hdd OK unconfigured ',
		'3I:0:1 ATA MK000480GWJPN BTYS80000001 HPG3 480000000000 sata ssd OK jbod ',
	],
	'ssacli disks, in every logical drive of their array, spares and unassigned in none'
);
is_deeply(
	$ssacli->{0}{disks}[0]{raw},
	{ connector => '1I', box => 1, bay => 1 },
	'ssacli slot parts, as cciss_vol_status'
);

# sas3ircu
my $I = 'System::InvAndConf::Storage::Inventory::RAID::SASIRCU';
is_deeply(
	$I->can('parse_list')->( $slurp->('t/data/raid-sas3ircu-list.txt') ),
	[
		{ index => 0, type => 'SAS3008', pci_address => '0000:03:00.0' },
		{ index => 1, type => 'SAS3008', pci_address => '0000:81:00.0' },
	],
	'sas3ircu LIST'
);
my $ircu = $I->can('parse_display')->( $slurp->('t/data/raid-sas3ircu-display.txt') );
is_deeply(
	$ircu->{controller},
	{ model => 'SAS3008', firmware => '16.00.10.00', raw => { bios_version => '8.37.00.00' } },
	'sas3ircu controller'
);
is_deeply(
	[
		map {
			join( ' ', map { $_ // '-' } @{$_}{qw(volume name level size state status)}, $_->{raw}{volume_id} )
		} @{ $ircu->{volumes} }
	],
	[
		'0 root 1 ' . 285148 * 1024**2 . ' optimal Okay 323',
		'1 - 1+0 ' . 1143488 * 1024**2 . ' degraded Degraded 322'
	],
	'sas3ircu volumes'
);
is_deeply(
	[
		map {
			join( ' ',
				map { $_ // '-' }
					@{$_}{qw(slot vendor model serial firmware interface media wwn status state volumes)} )
		} @{ $ircu->{disks} }
	],
	[
		'1:0 SEAGATE ST300MM0008 S0N1ABCD TT31 sas hdd 5000c500aaaa0011 Optimal ok 0',
		'1:1 SEAGATE ST300MM0008 S0N1ABCE TT31 sas hdd 5000c500aaaa0012 Optimal ok 0',
		'1:2 ATA Samsung SSD 860 S3Z1NB0K700002 RVT0 sata ssd - Optimal ok 1',
		'1:3 ATA Samsung SSD 860 S3Z1NB0K700003 RVT0 sata ssd - Rebuilding rebuilding 1',
		'1:6 ATA Samsung SSD 860 S3Z1NB0K700006 RVT0 sata ssd - Hot Spare spare ',
	],
	'sas3ircu disks, only those in a volume and spares'
);

# finding the device
{
	my $root = tempdir( CLEANUP => 1 );
	my $put  = sub {
		my ( $path, $content ) = @_;
		( my $dir = $root . $path ) =~ s{/[^/]+\z}{};
		make_path($dir);
		open( my $fh, '>', $root . $path ) or die($OS_ERROR);
		print $fh $content;
		close($fh);
	};
	my $host = '/sys/devices/pci0000:00/0000:00:02.0/0000:03:00.0/host2';
	$put->( $host . '/target2:0:0/2:0:0:0/type', "0\n" );
	make_path( $root . $host . '/target2:0:0/2:0:0:0/scsi_generic/sg1' );
	$put->( $host . '/target2:3:0/2:3:0:0/type', "12\n" );
	make_path( $root . $host . '/target2:3:0/2:3:0:0/scsi_generic/sg2' );
	make_path( $root . '/sys/class/scsi_host/host2' );
	symlink( $root . $host, $root . '/sys/class/scsi_host/host2/device' ) or die($OS_ERROR);
	$put->( '/dev/ciss0', '' );

	local $System::InvAndConf::Util::ROOT = $root;
	is( $S->can('device')->( { name => 'host2', raw => { hosts => ['host2'] } }, 'linux' ),
		'/dev/sg2', 'Linux, the RAID type device' );
	is( $S->can('device')->( { name => 'host9' }, 'linux' ),   undef,        'Linux, none' );
	is( $S->can('device')->( { name => 'ciss0' }, 'freebsd' ), '/dev/ciss0', 'FreeBSD' );
	is( $S->can('device')->( { name => 'ciss1' }, 'freebsd' ), undef,        'FreeBSD, none' );

	my @controllers = (
		{ name => 'host0', driver => 'ahci', pci_address => '0000:00:17.0', raw => { hosts => ['host0'] } },
		{ name => 'host2', driver => 'hpsa', pci_address => '0000:03:00.0', raw => { hosts => ['host2'] } },
	);
	my @ran;
	no warnings 'redefine';
	local *System::InvAndConf::Util::find_in_path
		= sub { return $_[0] eq 'cciss_vol_status' ? '/usr/sbin/cciss_vol_status' : undef };
	local *System::InvAndConf::Util::run_command_status = sub {
		push( @ran, join( ' ', @_ ) );
		return ( $slurp->('t/data/raid-cciss_vol_status.txt'), 1 );
	};
	my $raid = $R->collect( os => 'linux', collected => { storage => { controllers => \@controllers } } );
	is_deeply( \@ran, ['cciss_vol_status -V -u /dev/sg2'], 'only the Smart Array read, with -u, non-zero exit taken' );
	is_deeply(
		[ @{ $raid->{controllers}[0] }{qw(controller name driver tool model battery_status)} ],
		[ '0000:03:00.0', 'host2', 'hpsa', 'cciss_vol_status', 'Smart Array P420i', 'ok' ],
		'controller item'
	);
	is( scalar( @{ $raid->{volumes} } ), 2,              'volumes' );
	is( $raid->{disks}[0]{controller},   '0000:03:00.0', 'disks have the controller' );
	is( scalar( @{ $raid->{disks} } ),   6,              'disks' );
	is_deeply(
		$R->collect( os => 'linux', collected => { storage => { controllers => [ $controllers[0] ] } } ),
		{ controllers => [], volumes => [], disks => [], unread => [], unread_errors => {} },
		'no RAID controller, nothing'
	);
	local *System::InvAndConf::Util::find_in_path = sub { return undef };
	is( $unread_of->( $R->collect( os => 'linux', collected => { storage => { controllers => \@controllers } } ) ),
		'0000:03:00.0', 'tool missing is not knowing' );
	local *System::InvAndConf::Util::find_in_path       = sub { return '/usr/sbin/cciss_vol_status' };
	local *System::InvAndConf::Util::run_command_status = sub { return ( '', 1 ) };
	my $failed = $R->collect( os => 'linux', collected => { storage => { controllers => \@controllers } } );
	is( $unread_of->($failed), '0000:03:00.0', 'tool giving nothing, unread' );
	like( $failed->{unread_errors}{'0000:03:00.0'}, qr/\S/, 'with why' );
}

# falling back from storcli to MegaCli, each read once for every controller
{
	my $root = tempdir( CLEANUP => 1 );
	make_path( $root . '/sys/class/scsi_host/host0/device/target0:2:0/0:2:0:0/block/sda' );
	local $System::InvAndConf::Util::ROOT = $root;
	my @controllers = (
		{ name => 'host0', driver => 'megaraid_sas', pci_address => '0000:03:00.0', raw => { hosts => ['host0'] } },
		{ name => 'host1', driver => 'megaraid_sas', pci_address => '0000:04:00.0', raw => { hosts => ['host1'] } },
	);
	my %output = (
		'-AdpAllInfo'    => 'adpallinfo',
		'-LDPDInfo'      => 'ldpdinfo',
		'-PDList'        => 'pdlist',
		'-AdpGetPciInfo' => 'pci',
		'-AdpBbuCmd'     => 'bbu',
	);
	my @ran;
	no warnings 'redefine';
	local *System::InvAndConf::Util::find_in_path = sub { return $_[0] eq 'MegaCli64' ? '/usr/sbin/MegaCli64' : undef };
	local *System::InvAndConf::Util::run_command_status = sub {
		my ( $command, $first ) = @_;
		push( @ran, $first );
		my $text = $slurp->( 't/data/raid-megacli-' . $output{$first} . '.txt' );
		# a second adapter, at 0000:04:00.0
		if ( $first eq '-AdpGetPciInfo' ) {
			$text .= "PCI information for Controller 1\nBus Number : 4\nDevice Number : 0\nFunction Number : 0\n";
		} elsif ( $first ne '-AdpBbuCmd' ) {
			$text .= "\nAdapter #1\n\nProduct Name    : PERC H310 Mini\n";
		}
		return ( $text, 0 );
	}; ## end *System::InvAndConf::Util::run_command_status = sub
	my $raid = $R->collect( os => 'linux', collected => { storage => { controllers => \@controllers } } );
	is_deeply( [ sort(@ran) ], [ sort( keys(%output) ) ], 'MegaCli run once for both controllers' );
	is_deeply(
		[ map { join( ' ', @{$_}{qw(controller name tool model)} ) } @{ $raid->{controllers} } ],
		[ '0000:03:00.0 host0 MegaCli64 PERC H710 Mini', '0000:04:00.0 host1 MegaCli64 PERC H310 Mini' ],
		'MegaCli controllers'
	);
	is_deeply(
		[
			map {
				join( ' ', map { $_ // '-' } @{$_}{qw(controller volume device spare)} )
			} @{ $raid->{volumes} }
		],
		['0000:03:00.0 0 sda designated'],
		'MegaCli volume, its OS disk on channel 2, the spare filled in'
	);
	is( scalar( @{ $raid->{disks} } ), 4, 'MegaCli disks' );
	is_deeply(
		[ sort( keys( %{ $raid->{disks}[0] } ) ) ],
		[ sort( 'controller', 'raw', @System::InvAndConf::Storage::Inventory::RAID::DISK_FIELDS ) ],
		'disks have every field'
	);
	local *System::InvAndConf::Util::find_in_path = sub { return undef };
	is(
		$unread_of->( $R->collect( os => 'linux', collected => { storage => { controllers => \@controllers } } ) ),
		'0000:03:00.0 0000:04:00.0',
		'neither installed is not knowing'
	);
}

# mfiutil on FreeBSD, mrsas volumes having no mfid disk
{
	my @ran;
	no warnings 'redefine';
	local *System::InvAndConf::Util::find_in_path       = sub { return '/usr/sbin/' . $_[0] };
	local *System::InvAndConf::Util::run_command_status = sub {
		my ( $command, @args ) = @_;
		push( @ran, join( ' ', $command, @args ) );
		return ( $slurp->( 't/data/raid-mfiutil-' . $args[-1] . '.txt' ), 0 );
	};
	my $mfi_found = $F->query( controller => { name => 'mfi1', driver => 'mfi' }, os => 'freebsd' );
	is_deeply(
		\@ran,
		[ map { '/usr/sbin/mfiutil -u 1 show ' . $_ } qw(adapter volumes drives battery config) ],
		'mfiutil run for the unit'
	);
	is( $mfi_found->{controller}{tool},   'mfiutil', 'mfiutil tool' );
	is( $mfi_found->{volumes}[0]{device}, 'mfid0',   'mfi volume disk' );
	my $mrsas_found = $F->query( controller => { name => 'mrsas0', driver => 'mrsas' }, os => 'freebsd' );
	is_deeply(
		[ $mrsas_found->{controller}{tool}, $mrsas_found->{volumes}[0]{device} ],
		[ 'mrsasutil',                      undef ],
		'mrsasutil, no mfid disk'
	);
	is( $F->query( controller => { name => 'mfi0', driver => 'mfi' }, os => 'linux' ),
		undef, 'mfiutil only on FreeBSD' );
}

# ssacli before cciss_vol_status, an HBA mode controller left out
{
	my @ran;
	no warnings 'redefine';
	local *System::InvAndConf::Util::find_in_path       = sub { return '/usr/sbin/' . $_[0] };
	local *System::InvAndConf::Util::run_command_status = sub {
		my ( $command, @args ) = @_;
		push( @ran, join( ' ', basename($command), @args ) );
		return ( $slurp->('t/data/raid-ssacli-config-detail.txt'), 0 );
	};
	my $raid = $R->collect(
		os        => 'linux',
		collected => {
			storage => {
				controllers => [
					{ name => 'host0', driver => 'smartpqi', pci_address => '0000:5c:00.0' },
					{ name => 'host3', driver => 'hpsa',     pci_address => '0000:88:00.0' },
				]
			}
		}
	);
	is_deeply(
		\@ran,
		[ 'arcconf GETCONFIG 1 AL', 'ssacli ctrl all show config detail' ],
		'arcconf tried first for smartpqi, ssacli run once'
	);
	is_deeply( [ map { join( ' ', @{$_}{qw(name tool)} ) } @{ $raid->{controllers} } ],
		['host0 ssacli'], 'ssacli controller, the HBA mode one left out' );
	is( scalar( @{ $raid->{volumes} } ), 3, 'ssacli volumes' );
}

# sas3ircu only run for a controller with an IR volume
{
	my $root = tempdir( CLEANUP => 1 );
	make_path( $root . '/sys/class/scsi_host/host4/device/target4:1:0/4:1:0:0/block/sdb' );
	make_path( $root . '/sys/class/scsi_host/host4/device/target4:1:1/4:1:1:0/block/sdc' );
	make_path( $root . '/sys/class/scsi_host/host5/device/target5:0:0/5:0:0:0/block/sdd' );
	local $System::InvAndConf::Util::ROOT = $root;
	my @ran;
	my $installed = 1;
	no warnings 'redefine';
	local *System::InvAndConf::Util::find_in_path
		= sub { return $installed && $_[0] eq 'sas3ircu' ? '/usr/sbin/sas3ircu' : undef };
	local *System::InvAndConf::Util::run_command_status = sub {
		my ( $command, @args ) = @_;
		push( @ran, join( ' ', @args ) );
		return ( $slurp->( 't/data/raid-sas3ircu-' . ( $args[0] eq 'LIST' ? 'list' : 'display' ) . '.txt' ), 0 );
	};
	my @controllers = (
		{ name => 'host4', driver => 'mpt3sas', pci_address => '0000:03:00.0', raw => { hosts => ['host4'] } },
		{ name => 'host5', driver => 'mpt3sas', pci_address => '0000:81:00.0', raw => { hosts => ['host5'] } },
	);
	my $raid = $R->collect( os => 'linux', collected => { storage => { controllers => \@controllers } } );
	is_deeply( \@ran, [ 'LIST', '0 DISPLAY', '1 DISPLAY' ],                 'sas3ircu run once' );
	is_deeply( [ map { $_->{name} } @{ $raid->{controllers} } ], ['host4'], 'the IT mode HBA left out' );
	is_deeply(
		[ map { join( ' ', $_->{volume}, $_->{device} // '-' ) } @{ $raid->{volumes} } ],
		[ '0 sdc', '1 sdb' ],
		'sas3ircu volume disks matched in volume ID order'
	);
	@ran       = ();
	$installed = 0;
	is_deeply(
		$R->collect( os => 'linux', collected => { storage => { controllers => [ $controllers[1] ] } } ),
		{ controllers => [], volumes => [], disks => [], unread => [], unread_errors => {} },
		'an IT mode HBA, no tool needed'
	);
	is_deeply( \@ran, [], 'nothing run for it' );
	is( $unread_of->( $R->collect( os => 'linux', collected => { storage => { controllers => \@controllers } } ) ),
		'0000:03:00.0', 'an IR volume and no tool is not knowing' );

	local *System::InvAndConf::Storage::Inventory::CAM::devlist = sub {
		return [
			{
				bus       => 'scbus0',
				sim       => 'mpr0',
				devices   => [ 'da0', 'da1' ],
				inquiries => { da0 => 'LSI Logical Volume 3000', da1 => 'ATA ST4000NM0035 TN03' }
			},
			{ bus => 'scbus1', sim => 'mpr1', devices => ['da2'], inquiries => { da2 => 'ATA ST4000NM0035 TN03' } },
		];
	}; ## end *System::InvAndConf::Storage::Inventory::CAM::devlist = sub
	is_deeply( $I->can('volume_disks')->( { raw => { buses => ['scbus0'] } }, 'freebsd', {} ),
		['da0'], 'FreeBSD IR volume disk' );
	is_deeply( $I->can('volume_disks')->( { raw => { buses => ['scbus1'] } }, 'freebsd', {} ), [], 'FreeBSD IT mode' );
}

# storcli2, an eHBA on the same driver left out without it
{
	my $M2 = 'System::InvAndConf::Storage::Inventory::RAID::StorCLI2';
	is( $M2->can('name_kind')->('MegaRAID 9660-16i Tri-Mode Storage Adapter'), 'raid', 'MegaRAID card' );
	is( $M2->can('name_kind')->('PERC H965i Adapter'),                         'raid', 'PERC card' );
	is( $M2->can('name_kind')->('eHBA 9600-16i Tri-Mode Storage Adapter'),     'hba',  'eHBA card' );
	is( $M2->can('name_kind')->('HBA465i Adapter'),                            'hba',  'Dell HBA card' );
	is( $M2->can('name_kind')->('AOC-S4016L-L16IT Storage Adapter'),           'hba',  'IT firmware card' );
	is( $M2->can('name_kind')->('AOC-S4016L-L16IR Storage Adapter'),           'raid', 'IR firmware card' );
	is( $M2->can('name_kind')->('Fusion-MPT 24GSAS/PCIe SAS40xx/41xx'),        undef,  'no card name' );
	is_deeply(
		System::InvAndConf::Storage::Inventory::RAID::StorCLI::rename_keys(
			{
				Controllers => [
					{ 'Ctrl Status' => 'Optimal', Health              => 'Good' },
					{ 'Ctrl Status' => 'Optimal', 'Controller Status' => 'Kept' }
				]
			},
			{ 'Ctrl Status' => 'Controller Status', Health => 'Controller Health' }
		),
		{
			Controllers => [
				{ 'Controller Status' => 'Optimal', 'Controller Health' => 'Good' },
				{ 'Ctrl Status'       => 'Optimal', 'Controller Status' => 'Kept' }
			]
		},
		'keys renamed throughout, not over ones there'
	);

	my $ids
		= System::InvAndConf::PCIIDs::parse( "1000  Broadcom / LSI\n\t00a5  Fusion-MPT 24GSAS/PCIe SAS40xx/41xx\n"
			. "\t\t1000 4620  MegaRAID 9660-16i Tri-Mode Storage Adapter\n"
			. "\t\t1000 4670  eHBA 9600-16i Tri-Mode Storage Adapter\n" );
	my %collected = (
		pci => {
			devices => [
				{
					address      => '0000:03:00.0',
					vendor_id    => '1000',
					device_id    => '00a5',
					subvendor_id => '1000',
					subdevice_id => '4620'
				},
				{
					address      => '0000:82:00.0',
					vendor_id    => '1000',
					device_id    => '00a5',
					subvendor_id => '1000',
					subdevice_id => '4670'
				},
				{
					address      => '0000:83:00.0',
					vendor_id    => '1000',
					device_id    => '00a5',
					subvendor_id => '1000',
					subdevice_id => '9999'
				},
			]
		},
		storage => {
			controllers => [
				{ name => 'host0', driver => 'mpi3mr', pci_address => '0000:03:00.0' },
				{ name => 'host1', driver => 'mpi3mr', pci_address => '0000:82:00.0' },
			]
		},
	);
	my @ran;
	my $installed = 1;
	no warnings 'redefine';
	local *System::InvAndConf::PCIIDs::load = sub { return $ids };
	local *System::InvAndConf::Util::find_in_path
		= sub { return $installed && $_[0] eq 'storcli2' ? '/usr/sbin/storcli2' : undef };
	local *System::InvAndConf::Util::run_command_status = sub {
		my ( $command, $path ) = @_;
		push( @ran, $path );
		my %files = ( '/call' => 'show', '/call/vall' => 'vall', '/call/eall/sall' => 'sall' );
		return ( $slurp->( 't/data/raid-storcli-' . $files{$path} . '.json' ), 0 );
	};
	is( $M2->can('card_kind')->( { pci_address => '0000:83:00.0' }, 'linux', \%collected, {} ),
		undef, 'card not in pci.ids' );
	my $raid = $R->collect( os => 'linux', collected => \%collected );
	is_deeply( \@ran, [ '/call', '/call/vall', '/call/eall/sall' ], 'storcli2 run once' );
	is_deeply(
		[ map { join( ' ', @{$_}{qw(name tool model)} ) } @{ $raid->{controllers} } ],
		['host0 storcli2 PERC H710 Mini'],
		'storcli2 for the MegaRAID card, the eHBA left out'
	);
	is( $raid->{volumes}[0]{device}, 'sda', 'storcli2 volume disk from OS Drive Name' );

	@ran       = ();
	$installed = 0;
	is_deeply(
		$R->collect(
			os        => 'linux',
			collected => { %collected, storage => { controllers => [ $collected{storage}{controllers}[1] ] } }
		),
		{ controllers => [], volumes => [], disks => [], unread => [], unread_errors => {} },
		'an eHBA, no storcli2 needed'
	);
	is_deeply( \@ran, [], 'nothing run for it' );
	is( $unread_of->( $R->collect( os => 'linux', collected => \%collected ) ),
		'0000:03:00.0', 'a MegaRAID card and no storcli2 is not knowing' );
	is(
		$unread_of->(
			$R->collect(
				os        => 'linux',
				collected => {
					%collected,
					storage =>
						{ controllers => [ { name => 'host2', driver => 'mpi3mr', pci_address => '0000:83:00.0' } ] }
				}
			)
		),
		'0000:83:00.0',
		'a card not known, no storcli2, is not knowing'
	);
}

# Areca and tw_cli, neither giving a PCI address
{
	my @family = (
		{ name => 'host0', driver => 'arcmsr',  pci_address => '0000:03:00.0' },
		{ name => 'host1', driver => '3w-9xxx', pci_address => '0000:05:00.0' },
		{ name => 'host2', driver => '3w-9xxx', pci_address => '0000:04:00.0' },
	);
	is_deeply(
		[
			$R->can('family_position')->( $family[1], { storage => { controllers => \@family } }, '3w-9xxx', 'twa' )
		],
		[ 1, 2 ],
		'position among a family, by PCI address'
	);
	is_deeply( [ $R->can('family_position')->( $family[0], undef, 'arcmsr' ) ], [ 0, 1 ], 'only one with no report' );

	my $C = 'System::InvAndConf::Storage::Inventory::RAID::Areca';
	is_deeply(
		$C->can('parse_raid_sets')->( $slurp->('t/data/raid-areca-rsf-info.txt') ),
		[
			{ number => 1, name => 'Raid Set # 000', state => 'Normal' },
			{ number => 2, name => 'Raid Set # 001', state => 'Rebuilding' }
		],
		'Areca raid sets'
	);
	is_deeply(
		[
			map {
				join( ' ',
					map { $_ // '-' } @{$_}{qw(volume name level size state status)},
					@{ $_->{raw} }{qw(raid_set channel id lun)} )
			} @{ $C->can('parse_volume_sets')->( $slurp->('t/data/raid-areca-vsf-info.txt') ) }
		],
		[
			'0 ARC-1883-VOL#000 6 4000000000000 optimal Normal Raid Set # 000 0 0 0',
			'1 data store 1 2000000000000 rebuilding Rebuilding Raid Set # 001 0 0 1',
			'2 scratch 0 100000000000 optimal Normal Raid Set # 001 0 1 0',
		],
		'Areca volumes, a name with a space, the percentage left off'
	);
	is_deeply(
		[
			map {
				join( ' ', map { $_ // '-' } @{$_}{qw(slot model size state status volumes)} )
			} @{
				$C->can('parse_disks')->(
					$slurp->('t/data/raid-areca-disk-info.txt'),
					{ 'Raid Set # 000' => [0], 'Raid Set # 001' => [ 1, 2 ] }
				)
			}
		],
		[
			'2:1 WDC WD2003FYYS-02W0B0 2000400000000 ok Raid Set # 000 0',
			'2:2 WDC WD2003FYYS-02W0B0 2000400000000 ok Raid Set # 000 0',
			'2:3 WDC WD2003FYYS-02W0B0 2000400000000 ok Raid Set # 000 0',
			'2:4 WDC WD2003FYYS-02W0B0 2000400000000 ok Raid Set # 000 0',
			'2:5 ST2000NM0033-9ZM175 2000400000000 ok Raid Set # 001 1,2',
			'2:6 ST2000NM0033-9ZM175 2000400000000 ok Raid Set # 001 1,2',
			'2:7 ST2000NM0033-9ZM175 2000400000000 spare HotSpare[Global] ',
			'2:8 ST2000NM0033-9ZM175 2000400000000 unconfigured Free ',
			'2:9 ST2000NM0033-9ZM175 2000400000000 failed Failed ',
		],
		'Areca disks, by their raid set, the empty slot left out'
	);
	is_deeply(
		[
			map { $_->{slot} }
				@{ $C->can('parse_disks')->( "  1  1   ST2000NM0033-9ZM175              2000.4GB  Free\n", {} ) }
		],
		['1'],
		'Areca disks on a card without enclosures'
	);

	my $T = 'System::InvAndConf::Storage::Inventory::RAID::TWCLI';
	is_deeply(
		$T->can('parse_list')->( $slurp->('t/data/raid-twcli-show.txt') ),
		[
			{ name => 'c0', model => '9650SE-2LP', bbu => '-' },
			{ name => 'c2', model => '9690SA-8I',  bbu => 'Charging' }
		],
		'tw_cli controllers, in order'
	);
	my $twcli = $T->can('parse_show_all')->( $slurp->('t/data/raid-twcli-c2-show-all.txt'), 'c2' );
	is_deeply(
		$twcli->{controller},
		{
			model      => '9690SA-8I',
			serial     => 'L340501A8270123',
			firmware   => 'FH9X 4.10.00.027',
			cache_size => 448 * 1024**2,
			raw        => { bios_version => 'BE9X 4.08.00.004' }
		},
		'tw_cli controller'
	);
	is_deeply(
		[
			map {
				join( ' ', map { $_ // '-' } @{$_}{qw(volume level state status cache_policy)} )
			} @{ $twcli->{volumes} }
		],
		[ '0 1 optimal OK write_back', '1 5 degraded DEGRADED write_through' ],
		'tw_cli units, the spare unit not a volume'
	);
	is_deeply(
		[
			map {
				join( ' ', map { $_ // '-' } @{$_}{qw(slot model interface state status volumes)} )
			} @{ $twcli->{disks} }
		],
		[
			'p0 ST3320613AS sata ok OK 0',
			'p1 ST3320613AS sata ok OK 0',
			'p2 Hitachi HDS721010CL sata ok OK 1',
			'p3 Hitachi HDS721010CL sata failed DEGRADED 1',
			'p4 Hitachi HDS721010CL sata ok OK 1',
			'p5 Hitachi HDS721010CL sata ok OK 1',
			'p6 Hitachi HDS721010CL sata spare OK ',
		],
		'tw_cli ports, the spare unit\'s port a spare, the empty port left out'
	);
	my $old = $T->can('parse_show_all')->(
		"Unit  UnitType  Status         %Cmpl  Stripe  Size(GB)  Cache  AVerify  IgnECC\n"
			. "u0    RAID-5    REBUILDING     40     64K     1396.95   ON     OFF      OFF\n\n"
			. "Port   Status           Unit   Size        Blocks        Serial\n"
			. "p0     OK               u0     465.76 GB   976773168     WD-WCAS81234567\n",
		'c0'
	);
	is_deeply(
		[ @{ $old->{volumes}[0] }{qw(state cache_policy)}, @{ $old->{disks}[0] }{qw(serial volumes)} ],
		[ 'rebuilding', 'write_back', 'WD-WCAS81234567', 0 ],
		'tw_cli older unit and port tables'
	);
	is( $T->can('parse_port')->( $slurp->('t/data/raid-twcli-port-show-all.txt') )->{WWN},
		'5000c5000aaa0001', 'tw_cli port' );

	my $root = tempdir( CLEANUP => 1 );
	make_path( $root . '/sys/class/scsi_host/host0/device/target0:0:0/0:0:0:1/block/sdb' );
	make_path( $root . '/sys/class/scsi_host/host1/device/target1:0:1/1:0:1:0/block/sdc' );
	local $System::InvAndConf::Util::ROOT = $root;
	my @ran;
	no warnings 'redefine';
	local *System::InvAndConf::Util::find_in_path
		= sub { return $_[0] =~ /\A(?:cli64|tw_cli)\z/ ? '/usr/sbin/' . $_[0] : undef };
	local *System::InvAndConf::Util::run_command_status = sub {
		my ( $command, @args ) = @_;
		my $args = join( ' ', @args );
		push( @ran, basename($command) . ' ' . $args );
		$args =~ s/\Acurctrl=[0-9]+\s+//;
		my $file
			= $command =~ /cli64/
			? 'areca-'
			. (
				  $args =~ /\Asys/ ? 'sys-info'
				: $args =~ /\Ahw/  ? 'hw-info'
				: $args =~ /\Arsf/ ? 'rsf-info'
				: $args =~ /vol=/  ? 'vsf-info-vol'
				: $args =~ /\Avsf/ ? 'vsf-info'
				: $args =~ /drv=/  ? 'disk-info-drv'
				:                    'disk-info'
			)
			: 'twcli-' . ( $args eq 'show' ? 'show' : $args =~ m{/p} ? 'port-show-all' : 'c2-show-all' );
		return ( $slurp->( 't/data/raid-' . $file . '.txt' ), 0 );
	}; ## end *System::InvAndConf::Util::run_command_status = sub
	my $raid = $R->collect( os => 'linux', collected => { storage => { controllers => \@family } } );
	is_deeply(
		[
			map  { join( ' ', @{$_}{qw(name tool model battery_status)} ) }
			grep { $_->{driver} eq 'arcmsr' } @{ $raid->{controllers} }
		],
		['host0 cli64 ARC-1883 ok'],
		'Areca controller, the battery as a state'
	);
	is_deeply(
		[ grep { /cli64/ && !/(?:vol|drv)=/ } @ran ],
		[ map { 'cli64 ' . $_ } 'sys info', 'hw info', 'rsf info', 'vsf info', 'disk info' ],
		'Areca, one controller, no curctrl'
	);
	is_deeply(
		[
			map {
				join( ' ', map { $_ // '-' } @{$_}{qw(volume device cache_policy)} )
			} grep { $_->{controller} eq '0000:03:00.0' } @{ $raid->{volumes} }
		],
		[ '0 - write_back', '1 sdb write_back', '2 - write_back' ],
		'Areca volume disk from its Ch/Id/Lun'
	);
	is_deeply(
		[
			@{ ( grep { $_->{controller} eq '0000:03:00.0' } @{ $raid->{disks} } )[0] }
				{qw(serial firmware interface wwn)}
		],
		[ 'WD-WMAY01234567', '01.01D02', 'sata', '5001b4d402a1c3e9' ],
		'Areca disk details'
	);
	is_deeply(
		[ sort( grep { /\Atw_cli \/c[0-9]+ show all\z/ } @ran ) ],
		[ 'tw_cli /c0 show all', 'tw_cli /c2 show all' ],
		'tw_cli controllers matched in PCI address order'
	);
	is_deeply(
		[
			map  { join( ' ', @{$_}{qw(controller name model)} ) }
			grep { $_->{driver} eq '3w-9xxx' } @{ $raid->{controllers} }
		],
		[ '0000:04:00.0 host2 9650SE-2LP', '0000:05:00.0 host1 9690SA-8I' ],
		'tw_cli controllers'
	);
	is( ( grep { $_->{controller} eq '0000:05:00.0' && $_->{volume} == 1 } @{ $raid->{volumes} } )[0]{device},
		'sdc', 'tw_cli unit disk on target N' );

	@ran  = ();
	$raid = $R->collect( os => 'linux', collected => { storage => { controllers => [ @family[ 0, 1 ] ] } } );
	is( $unread_of->($raid), '0000:05:00.0', 'tw_cli with more controllers than the OS can not be matched' );
	is_deeply( [ map { $_->{controller} } @{ $raid->{controllers} } ], ['0000:03:00.0'], 'the Areca card still read' );
	like( $raid->{unread_errors}{'0000:05:00.0'}, qr/\Anot installed or can not see it: TWCLI/, 'why it was not read' );
	$raid = $R->collect(
		os        => 'linux',
		collected => {
			storage =>
				{ controllers => [ $family[0], { %{ $family[0] }, name => 'host9', pci_address => '0000:09:00.0' } ] }
		}
	);
	is_deeply(
		[ map { ( split( ' ', $_ ) )[1] } grep { /\Acli64 curctrl/ && /sys info/ } @ran ],
		[ 'curctrl=1', 'curctrl=2' ],
		'Areca, two controllers, curctrl'
	);
}

# FreeBSD volume disks, from CAM
{
	my $devlist = System::InvAndConf::Storage::Inventory::CAM::parse_devlist(<<'EOF_CAM');
scbus0 on mrsas0 bus 0:
<DELL PERC H730 Mini 4.30>         at scbus0 target 0 lun 0 (pass0,da0)
<DELL PERC H730 Mini 4.30>         at scbus0 target 1 lun 0 (pass1,da1)
scbus1 on mrsas0 bus 1:
<ATA ST4000NM0035-1V4 TN03>        at scbus1 target 0 lun 0 (pass2,da2)
scbus2 on twa0 bus 0:
<AMCC 9690SA-8I  DISK 4.10>        at scbus2 target 0 lun 0 (pass3,da3)
<AMCC 9690SA-8I  DISK 4.10>        at scbus2 target 1 lun 0 (pass4,da4)
scbus3 on arcmsr0 bus 0:
<Areca ARC-1883-VOL#000 R001>      at scbus3 target 0 lun 0 (pass5,da5)
<Areca data store R001>            at scbus3 target 0 lun 1 (pass6,da6)
scbus4 on ciss0 bus 0:
<HP RAID 1(1+0) OK>                at scbus4 target 0 lun 0 (pass7,da7)
EOF_CAM
	my %cache = ( CAM_devlist => $devlist );
	my $mrsas = {
		name        => 'mrsas0',
		driver      => 'mrsas',
		pci_address => '0000:03:00.0',
		raw         => { buses => [ 'scbus0', 'scbus1' ] }
	};
	is( $R->can('freebsd_cam_disk')->( $mrsas, \%cache, 0, 1 ), 'da1', 'CAM disk by target' );
	is( $R->can('freebsd_cam_disk')->( $mrsas, \%cache, 1, 0 ), 'da2', 'CAM disk on the second bus' );
	is( $R->can('freebsd_cam_disk')->( $mrsas, \%cache, 0, 5 ), undef, 'no CAM disk there' );
	is( $R->can('megaraid_volume_disk')->( $mrsas, 'freebsd', \%cache, 0 ),
		'da0', 'mrsas volume on the first bus, not a pass through disk' );
	is( $R->can('megaraid_volume_disk')->( { %{$mrsas}, driver => 'mfi' }, 'freebsd', \%cache, 0 ),
		undef, 'mfi volumes not from CAM' );

	my @ran;
	no warnings 'redefine';
	local *System::InvAndConf::Storage::Inventory::CAM::devlist = sub { push( @ran, 'devlist' ); return $devlist };
	local *System::InvAndConf::Util::find_in_path
		= sub { return $_[0] =~ /\A(?:storcli64|tw_cli|cli64|cciss_vol_status)\z/ ? '/usr/local/sbin/' . $_[0] : undef };
	local *System::InvAndConf::Util::run_command_status = sub {
		my ( $command, @args ) = @_;
		my $args = join( ' ', @args );
		my $tool = basename($command);
		if ( $tool eq 'storcli64' ) {
			my %files = ( '/call' => 'show', '/call/vall' => 'vall', '/call/eall/sall' => 'sall' );
			my $text  = $slurp->( 't/data/raid-storcli-' . $files{ $args[0] } . '.json' );
			$text =~ s{/dev/sda}{N/A};
			return ( $text, 0 );
		}
		if ( $tool eq 'tw_cli' ) {
			return (
				$slurp->(
					't/data/raid-twcli-'
						. ( $args eq 'show' ? 'show' : $args =~ m{/p} ? 'port-show-all' : 'c2-show-all' ) . '.txt'
				),
				0
			);
		}
		if ( $tool eq 'cciss_vol_status' ) {
			return ( "/dev/ciss0: (Smart Array P400) RAID 1(1+0) Volume 0 status: OK. \n", 0 );
		}
		my $file
			= $args =~ /\Asys/ ? 'sys-info'
			: $args =~ /\Ahw/  ? 'hw-info'
			: $args =~ /\Arsf/ ? 'rsf-info'
			: $args =~ /vol=/  ? 'vsf-info-vol'
			: $args =~ /\Avsf/ ? 'vsf-info'
			: $args =~ /drv=/  ? 'disk-info-drv'
			:                    'disk-info';
		return ( $slurp->( 't/data/raid-areca-' . $file . '.txt' ), 0 );
	}; ## end *System::InvAndConf::Util::run_command_status = sub
	my $root = tempdir( CLEANUP => 1 );
	make_path( $root . '/dev' );
	open( my $ciss, '>', $root . '/dev/ciss0' ) or die($OS_ERROR);
	close($ciss);
	local $System::InvAndConf::Util::ROOT = $root;
	my $raid = $R->collect(
		os        => 'freebsd',
		collected => {
			storage => {
				controllers => [
					$mrsas,
					{
						name        => 'twa0',
						driver      => 'twa',
						pci_address => '0000:05:00.0',
						raw         => { buses => ['scbus2'] }
					},
					{ name => 'twa1', driver => 'twa', pci_address => '0000:06:00.0', raw => { buses => [] } },
					{
						name        => 'arcmsr0',
						driver      => 'arcmsr',
						pci_address => '0000:07:00.0',
						raw         => { buses => ['scbus3'] }
					},
					{
						name        => 'ciss0',
						driver      => 'ciss',
						pci_address => '0000:08:00.0',
						raw         => { buses => ['scbus4'] }
					},
				]
			}
		}
	);
	my %disks;
	push( @{ $disks{ $_->{controller} } }, $_->{device} // '-' ) foreach @{ $raid->{volumes} };
	is_deeply(
		\%disks,
		{
			'0000:03:00.0' => ['da0'],
			'0000:05:00.0' => [ 'da3', 'da4' ],
			'0000:06:00.0' => [ '-',   '-' ],
			'0000:07:00.0' => [ 'da5', 'da6', '-' ],
			'0000:08:00.0' => ['da7'],
		},
		'FreeBSD volume disks for mrsas, twa, arcmsr, and ciss'
	);
	is_deeply( \@ran, ['devlist'], 'camcontrol devlist run once' );
}

# volume disks by WWN, before what the tool found
{
	my @volumes = (
		{ volume => 0, device => 'sdz', raw => { wwn => '6C81F660D4C180001D3A1F2B0C7D9E11' } },
		{ volume => 1, device => 'sdy', raw => { wwn => '6c81f660d4c180001d3a1f2b0c7d9e12' } },
		{ volume => 2, device => undef, raw => { wwn => '6c81f660d4c180001d3a1f2b0c7d9e13' } },
		{ volume => 3, device => undef, raw => {} },
	);
	$R->can('fill_wwn_disks')->(
		\@volumes,
		[
			{ name => 'sda', wwn => 'naa.6c81f660d4c180001d3a1f2b0c7d9e11' },
			{ name => 'da0', wwn => '6c81f660d4c180001d3a1f2b0c7d9e13' },
			{ name => 'sdb', wwn => '0x6c81f660d4c180001d3a1f2b0c7d9e12' },
			{ name => 'sdc', wwn => '0x6c81f660d4c180001d3a1f2b0c7d9e12' },
			{ name => 'sdd', wwn => undef },
		]
	);
	is_deeply(
		[ map { $_->{device} // '-' } @volumes ],
		[ 'sda', 'sdy', 'da0', '-' ],
		'volume disks by WWN, over the tool, not when two disks share it'
	);

	my $root = tempdir( CLEANUP => 1 );
	make_path( $root . '/sys/class/scsi_host/host0/device/target0:2:0/0:2:0:0/block/sdq' );
	local $System::InvAndConf::Util::ROOT = $root;
	no warnings 'redefine';
	local *System::InvAndConf::Util::find_in_path = sub { return $_[0] eq 'storcli64' ? '/usr/sbin/storcli64' : undef };
	local *System::InvAndConf::Util::run_command_status = sub {
		my %files = ( '/call' => 'show', '/call/vall' => 'vall', '/call/eall/sall' => 'sall' );
		my $text  = $slurp->( 't/data/raid-storcli-' . $files{ $_[1] } . '.json' );
		$text =~ s{"OS Drive Name" : "/dev/sda",}{};
		return ( $text, 0 );
	};
	my %collected = (
		storage => {
			controllers => [
				{
					name        => 'host0',
					driver      => 'megaraid_sas',
					pci_address => '0000:03:00.0',
					raw         => { hosts => ['host0'] }
				}
			],
			block_devices => [ { name => 'sdb', wwn => 'naa.6c81f660d4c180001d3a1f2b0c7d9e11' } ],
		},
	);
	is( $R->collect( os => 'linux', collected => \%collected )->{volumes}[0]{device},
		'sdb', 'storcli volume disk by its SCSI NAA Id' );
	delete( $collected{storage}{block_devices} );
	is( $R->collect( os => 'linux', collected => \%collected )->{volumes}[0]{device},
		'sdq', 'storcli volume disk on channel 2 without block devices' );
}

# arcconf on aacraid, logical devices at their number on the first bus
{
	my $root = tempdir( CLEANUP => 1 );
	make_path( $root . '/sys/class/scsi_host/host2/device/target2:0:1/2:0:1:0/block/sdf' );
	local $System::InvAndConf::Util::ROOT = $root;
	my $text = $slurp->('t/data/raid-arcconf-getconfig.txt');
	$text =~ s/\n[ \t]*Disk Name[ \t]*:.*//g;
	no warnings 'redefine';
	local *System::InvAndConf::Util::find_in_path = sub { return $_[0] eq 'arcconf' ? '/usr/sbin/arcconf' : undef };
	local *System::InvAndConf::Util::run_command_status         = sub { return ( $text, 0 ) };
	local *System::InvAndConf::Storage::Inventory::CAM::devlist = sub {
		return System::InvAndConf::Storage::Inventory::CAM::parse_devlist(
				  "scbus0 on aacraid0 bus 0:\n<Adaptec root V1.0>  at scbus0 target 0 lun 0 (pass0,da0)\n"
				. "<Adaptec data V1.0>  at scbus0 target 1 lun 0 (pass1,da1)\n" );
	};
	my $controller
		= { name => 'host2', driver => 'aacraid', pci_address => '0000:05:00.0', raw => { hosts => ['host2'] } };
	is_deeply(
		[
			map { $_->{device} // '-' } @{
				$R->collect( os => 'linux', collected => { storage => { controllers => [$controller] } } )
					->{volumes}
			}
		],
		[ '-', 'sdf' ],
		'arcconf on Linux without Disk Name, channel 0'
	);
	is_deeply(
		[
			map { $_->{device} // '-' } @{
				$R->collect(
					os        => 'freebsd',
					collected => {
						storage => {
							controllers =>
								[ { %{$controller}, name => 'aacraid0', raw => { buses => ['scbus0'] } } ]
						}
					}
				)->{volumes}
			}
		],
		[ 'da0', 'da1' ],
		'arcconf on FreeBSD, the first CAM bus'
	);
}

# write through while the battery charges is given as configured
{
	my $text = $slurp->('t/data/raid-ssacli-config-detail.txt');
	$text =~ s/Cache Status: OK/Cache Status: Temporarily Disabled/;
	no warnings 'redefine';
	local *System::InvAndConf::Util::find_in_path       = sub { return $_[0] eq 'ssacli' ? '/usr/sbin/ssacli' : undef };
	local *System::InvAndConf::Util::run_command_status = sub { return ( $text, 0 ) };
	my $controller = { name => 'host0', driver => 'hpsa', pci_address => '0000:5c:00.0' };
	foreach my $case ( [ 'Recharging', 'ok', [qw(write_back write_back write_through)] ],
		[ 'Failed (Replace Batteries)', 'failed', [qw(write_through write_through write_through)] ] )
	{
		my ( $battery, $state, $policies ) = @{$case};
		( my $with_battery = $text ) =~ s/Battery\/Capacitor Status: OK/Battery\/Capacitor Status: $battery/;
		local *System::InvAndConf::Util::run_command_status = sub { return ( $with_battery, 0 ) };
		my $raid = $R->collect( os => 'linux', collected => { storage => { controllers => [$controller] } } );
		is_deeply(
			[
				@{ $raid->{controllers}[0] }{qw(battery_status cache_status)},
				map { $_->{cache_policy} } @{ $raid->{volumes} }
			],
			[ $state, 'ok', @{$policies} ],
			'battery '
				. $battery
				. ', cache off for it, volumes set to write back given as '
				. join( ', ', @{$policies}[ 0, 1 ] )
		);
	} ## end foreach my $case ( [ 'Recharging', 'ok', [qw(write_back write_back write_through)...]])
}

# smartpqi, arcconf's WWN and LUNs, cciss_vol_status last
{
	my $text = $slurp->('t/data/raid-arcconf-getconfig.txt');
	$text =~ s/\n[ \t]*Disk Name[ \t]*:.*//g;
	$text =~ s/Unique Identifier(\s+): 0A1B2C3D/Unique Identifier$1: 600508B1001C9A1B2C3D4E5F60718293/;
	my $root = tempdir( CLEANUP => 1 );
	make_path( $root . '/sys/class/scsi_host/host3/device/target3:1:0/3:1:0:1/block/sdh' );
	local $System::InvAndConf::Util::ROOT = $root;
	my @ran;
	no warnings 'redefine';
	local *System::InvAndConf::Util::find_in_path
		= sub { return $_[0] =~ /\A(?:arcconf|cciss_vol_status)\z/ ? '/usr/sbin/' . $_[0] : undef };
	local *System::InvAndConf::Util::run_command_status = sub {
		push( @ran, basename( $_[0] ) );
		return ( $_[0] =~ /arcconf/ ? $text : '', 0 );
	};
	my $controller
		= { name => 'host3', driver => 'smartpqi', pci_address => '0000:05:00.0', raw => { hosts => ['host3'] } };
	my $raid = $R->collect(
		os        => 'linux',
		collected => {
			storage => {
				controllers   => [$controller],
				block_devices => [ { name => 'sdg', wwn => '0x600508b1001c9a1b2c3d4e5f60718293' } ],
			},
		}
	);
	is_deeply(
		[ map { $_->{device} // '-' } @{ $raid->{volumes} } ],
		[ 'sdg', 'sdh' ],
		'smartpqi via arcconf, a volume by WWN, another as a LUN on channel 1'
	);

	@ran = ();
	local *System::InvAndConf::Util::find_in_path
		= sub { return $_[0] eq 'cciss_vol_status' ? '/usr/sbin/cciss_vol_status' : undef };
	$raid = $R->collect(
		os        => 'freebsd',
		collected => { storage => { controllers => [ { %{$controller}, name => 'smartpqi0' } ] } }
	);
	is( $unread_of->($raid), '0000:05:00.0',
		'smartpqi with only cciss_vol_status and no device for it is not knowing' );
	is_deeply( \@ran, [], 'nothing run without the device' );
	make_path( $root . '/dev' );
	open( my $node, '>', $root . '/dev/smartpqi0' ) or die($OS_ERROR);
	close($node);
	is(
		$unread_of->(
			$R->collect(
				os        => 'freebsd',
				collected => { storage => { controllers => [ { %{$controller}, name => 'smartpqi0' } ] } }
			)
		),
		'0000:05:00.0',
		'cciss_vol_status giving nothing for smartpqi is not seeing it, not a failure'
	);
	local *System::InvAndConf::Util::run_command_status
		= sub { return ( $slurp->('t/data/raid-cciss_vol_status.txt'), 1 ) };
	$raid = $R->collect(
		os        => 'freebsd',
		collected => { storage => { controllers => [ { %{$controller}, name => 'smartpqi0' } ] } }
	);
	is_deeply(
		[ @{ $raid->{controllers}[0] }{qw(tool model)} ],
		[ 'cciss_vol_status', 'Smart Array P420i' ],
		'smartpqi read by cciss_vol_status on FreeBSD'
	);
}

# arcconf, every controller read once
{
	my @ran;
	no warnings 'redefine';
	local *System::InvAndConf::Util::find_in_path = sub { return $_[0] eq 'arcconf' ? '/usr/sbin/arcconf' : undef };
	local *System::InvAndConf::Util::run_command_status = sub {
		my ( $command, @args ) = @_;
		push( @ran, join( ' ', @args ) );
		my $text = $slurp->('t/data/raid-arcconf-getconfig.txt');
		$text =~ s/Controllers found: 1/Controllers found: 2/;
		$text =~ s/0:5:0:0/0:6:0:0/ if $args[1] == 2;
		return ( $text, 0 );
	};
	my $raid = $R->collect(
		os        => 'linux',
		collected => {
			storage => {
				controllers => [
					{ name => 'host3', driver => 'aacraid', pci_address => '0000:06:00.0' },
					{ name => 'host2', driver => 'aacraid', pci_address => '0000:05:00.0' },
				]
			}
		}
	);
	is_deeply( \@ran, [ 'GETCONFIG 1 AL', 'GETCONFIG 2 AL' ], 'arcconf run once for each controller' );
	is_deeply( [ map { $_->{name} } @{ $raid->{controllers} } ], [ 'host2', 'host3' ], 'arcconf controllers' );
	is( $raid->{volumes}[1]{spare}, 'active', 'a rebuilding disk is a spare in use' );
}

done_testing;
