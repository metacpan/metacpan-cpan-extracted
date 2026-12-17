#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English     qw(-no_match_vars);
use File::Slurp qw(read_file);
use FindBin     qw($Bin);
use JSON        qw();
use Test::More;
use File::Path               qw(make_path);
use File::Temp               qw(tempdir);
use System::InvAndConf::Test qw(fake_commands);
use System::InvAndConf::Storage::Inventory::BlockDevices;
use System::InvAndConf::Storage::Inventory::BlockDevices::backends::Linux;
use System::InvAndConf::Storage::Inventory::BlockDevices::backends::FreeBSD;

my $B = 'System::InvAndConf::Storage::Inventory::BlockDevices';
my $L = 'System::InvAndConf::Storage::Inventory::BlockDevices::backends::Linux';
my $F = 'System::InvAndConf::Storage::Inventory::BlockDevices::backends::FreeBSD';

# SMART, as smartctl -i says
my $ata = <<'EOF_SMART';
=== START OF INFORMATION SECTION ===
Device Model:     Samsung SSD 860 EVO 500GB
SMART support is: Available - device has SMART capability.
SMART support is: Enabled
EOF_SMART
is_deeply( $B->can('parse_smartctl_info')->($ata), { smart_supported => 1, smart_enabled => 1 }, 'ATA, on' );
( my $ata_off = $ata ) =~ s/Enabled/Disabled/;
is_deeply( $B->can('parse_smartctl_info')->($ata_off), { smart_supported => 1, smart_enabled => 0 }, 'ATA, off' );
is_deeply(
	$B->can('parse_smartctl_info')->("SMART support is: Unavailable - device lacks SMART capability.\n"),
	{ smart_supported => 0, smart_enabled => 0 },
	'no SMART'
);
is_deeply(
	$B->can('parse_smartctl_info')->(
		"Model Number:                       Samsung SSD 970 EVO Plus 1TB\nNVMe Version:                       1.3\n"),
	{ smart_supported => 1, smart_enabled => 1 },
	'NVMe always has it'
);
is_deeply(
	$B->can('parse_smartctl_info')->("Vendor:               QEMU\n"),
	{ smart_supported => undef, smart_enabled => undef },
	'nothing said'
);

# SMART health, as smartctl -j -a -l devstat gives it
my $smartctl_json = sub {
	my ($name) = @_;
	return scalar( read_file( $Bin . '/../data/smartctl-' . $name . '.json' ) );
};
my @health
	= qw(smart_supported smart_enabled smart_passed bad_sectors wear available_spare power_on_hours data_written);
my %health_of = (
	'ata-ssd-devstat'   => [ 1, 1, 1, 0,  4,     undef, 18234, 61234567890 * 512,  'devstat' ],
	'ata-ssd-attribute' => [ 1, 1, 1, 2,  18,    100,   41023, undef,              'Media_Wearout_Indicator' ],
	'ata-hdd'           => [ 1, 1, 1, 12, undef, undef, 47210, undef,              undef ],
	'nvme'              => [ 1, 1, 1, 0,  3,     100,   21044, 41234567 * 512_000, 'nvme' ],
	'scsi-ssd'          => [ 1, 1, 0, 15, 12,    undef, 30111, 523456789000000,    'scsi' ],
);
my %health_says = (
	'ata-ssd-devstat'   => 'ATA SSD, Device Statistics wear and bytes written before the attributes',
	'ata-ssd-attribute' => 'ATA SSD without Device Statistics, wear and spare from named attributes',
	'ata-hdd'           => 'ATA disk, bad sectors added up, no wear, an invalid statistic not used',
	'nvme'              => 'NVMe, from its health log',
	'scsi-ssd'          => 'SCSI SSD, failing, defects and uncorrected errors, gigabytes written',
);
foreach my $name ( sort( keys(%health_of) ) ) {
	my $smart = $B->can('parse_smartctl_json')->( JSON->new->decode( $smartctl_json->($name) ) );
	is_deeply( [ @{$smart}{@health}, $smart->{raw}{wear_source} ], $health_of{$name}, $health_says{$name} );
}
my $over_100 = $B->can('parse_smartctl_json')->(
	{
		ata_smart_attributes => {
			table => [
				{ id => 231, name => 'SSD_Life_Left',       value => 253, raw => { value => 0 } },
				{ id => 177, name => 'Wear_Leveling_Count', value => 90,  raw => { value => 0 } },
			]
		}
	}
);
is_deeply(
	[ $over_100->{wear}, $over_100->{raw}{wear_source} ],
	[ 10,                'Wear_Leveling_Count' ],
	'a normalized value over 100 not used'
);
is_deeply(
	$B->can('parse_smartctl_json')->( {} ),
	{ ( map { $_ => undef } @health ), raw => { wear_source => undef } },
	'nothing said'
);
{
	no warnings 'redefine';
	my %status;
	my @ran;
	local *System::InvAndConf::Util::run_command_status = fake_commands( \%status, ran => \@ran );

	my $json_command = 'smartctl -j -a -n standby -l devstat /dev/sda';
	my $info_command = 'smartctl -i /dev/sda';

	%status = ( $json_command => [ $smartctl_json->('ata-ssd-attribute'), 4 ] );
	is( $B->can('smart_fields')->('/dev/sda')->{wear}, 18, 'read despite disk problem exit bits' );
	is_deeply( \@ran, [$json_command], 'smartctl JSON of the device, once' );

	@ran    = ();
	%status = (
		$json_command                        => [ "smartctl: unknown option -l devstat\n", 1 ],
		'smartctl -j -a -n standby /dev/sda' => [ $smartctl_json->('nvme'),                0 ],
	);
	is( $B->can('smart_fields')->('/dev/sda')->{wear}, 3, 'without -l devstat if it is not taken' );
	is( scalar(@ran),                                  2, 'asked twice' );

	@ran    = ();
	%status = (
		$json_command => [ $smartctl_json->('standby'), 2 ],
		$info_command => [ $ata,                        0 ],
	);
	my $asleep = $B->can('smart_fields')->('/dev/sda');
	is_deeply(
		[ @{$asleep}{@health}, $asleep->{raw}{wear_source} ],
		[ 1, 1, ( undef, undef, undef, undef, undef, undef ), undef ],
		'asleep, if it has SMART from smartctl -i, no health'
	);
	is_deeply( \@ran, [ $json_command, $info_command ], 'smartctl -i for it' );

	%status = (
		$json_command                        => [ "smartctl: invalid option -- 'j'\n", 1 ],
		'smartctl -j -a -n standby /dev/sda' => [ "smartctl: invalid option -- 'j'\n", 1 ],
		$info_command                        => [ $ata,                                0 ],
	);
	is_deeply(
		[ @{ $B->can('smart_fields')->('/dev/sda') }{qw(smart_supported smart_enabled wear)} ],
		[ 1, 1, undef ],
		'smartctl before 7.0, smartctl -i'
	);

	%status = (
		$json_command => [ "Smartctl open device: /dev/sda failed: Permission denied\n", 2 ],
		$info_command => [ "Smartctl open device: /dev/sda failed: Permission denied\n", 2 ],
	);
	is_deeply(
		$B->can('smart_fields')->('/dev/sda'),
		{ ( map { $_ => undef } @health ), raw => { wear_source => undef } },
		'could not open it'
	);

	%status = ();
	is_deeply(
		$B->can('smart_fields')->('/dev/sda'),
		{ ( map { $_ => undef } @health ), raw => { wear_source => undef } },
		'no smartctl'
	);
}

# FreeBSD TRIM, from diskinfo -v
is( $F->can('parse_diskinfo_trim')->("ada0\n\t512\t# sectorsize\n\tYes\t# TRIM/UNMAP support\n"), 1,     'TRIM' );
is( $F->can('parse_diskinfo_trim')->("\tNo\t# TRIM/UNMAP support\n"),                             0,     'no TRIM' );
is( $F->can('parse_diskinfo_trim')->("\t512\t# sectorsize\n"),                                    undef, 'not said' );
is( $F->can('parse_diskinfo_trim')->(undef), undef, 'no diskinfo' );

# Linux TRIM support, from queue/discard_max_bytes
{
	my $root = tempdir( CLEANUP => 1 );
	local $System::InvAndConf::Util::ROOT = $root;
	my $put = sub {
		my ( $path, $content ) = @_;
		( my $dir = $root . $path ) =~ s{/[^/]+\z}{};
		make_path($dir);
		open( my $fh, '>', $root . $path ) or die($OS_ERROR);
		print $fh $content;
		close($fh);
	};
	$put->( '/sys/block/sda/queue/discard_max_bytes', "2147450880\n" );
	$put->( '/sys/block/sdb/queue/discard_max_bytes', "0\n" );
	$put->( '/sys/block/sdc/size',                    "0\n" );
	no warnings 'redefine';
	local *System::InvAndConf::Util::run_command_status                      = sub { return ( undef, -1 ) };
	local *System::InvAndConf::Storage::Inventory::Encryption::device_fields = sub { return {} };
	my $devices = $L->collect;
	is_deeply(
		[ map { [ @{$_}{qw(name trim smart_supported smart_enabled)} ] } @{$devices} ],
		[ [ 'sda', 1, undef, undef ], [ 'sdb', 0, undef, undef ], [ 'sdc', undef, undef, undef ] ],
		'trim from discard_max_bytes, unknown without it, no SMART without smartctl'
	);
}

done_testing;
