package System::InvAndConf::Storage::Inventory::BlockDevices;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use JSON                     qw();
use System::InvAndConf::Util qw();
use parent 'System::InvAndConf::Type';

=head1 NAME

System::InvAndConf::Storage::Inventory::BlockDevices - disks

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The SMART fields beyond if it has SMART and has it on, all volatile, as
# a disk asleep gives none of them.
our @SMART_HEALTH_FIELDS = qw(smart_passed bad_sectors wear available_spare power_on_hours data_written);

# ATA attributes counted as bad sectors, reallocated, pending, and offline
# uncorrectable, by ID.
our %ATA_BAD_SECTORS = map { $_ => 1 } qw(5 197 198);

# ATA attribute names, as smartctl's drive database gives them, of SSD
# wear. Wear_Range_Delta and the Intel timed workload ones are not wear
# over the disk's life, so are not here.
our %WEAR_ATTRIBUTES = map { $_ => 1 } qw(
	Media_Wearout_Indicator SSD_Life_Left Wear_Leveling_Count Percent_Lifetime_Remain
	Remaining_Lifetime_Perc Perc_Rated_Life_Used Percent_Lifetime_Used Lifetime_Left
	Percent_Life_Remaining Remaining_Life Perc_Rated_Life_Remain PCT_Life_Remaining
	Lifetime_Remaining DriveLife_Used Drive_Life_Remaining
);

# ATA attribute names of the spare blocks left, in percent.
our %SPARE_ATTRIBUTES = map { $_ => 1 }
	qw(Available_Reservd_Space Spares_Remaining_Perc Spare_Blocks_Remaining Spare_Block_Remaining Min_Spares_Remain_Perc);

=head1 SYNOPSIS

    use System::InvAndConf::Storage::Inventory::BlockDevices;

    my $disks = System::InvAndConf::Storage::Inventory::BlockDevices->collect;

=head1 DESCRIPTION

Collects an array ref of whole disks, as hash refs. Virtual disks, such
as loop devices, device mapper, md, and ZFS zvols, are left out.

- name :: Such as C<sda>, C<nvme0n1>, or C<ada0>.

- size :: In bytes.

- vendor, model, serial, firmware :: As the disk reports them.

- wwn :: The WWN, or undef if it has none.

- rotational :: 1 for spinning disks, 0 for SSDs, or undef.

- logical_sector_size, physical_sector_size :: In bytes.

- transport :: Such as C<sata>, C<ata>, C<sas>, C<nvme>, C<usb>, or
C<virtio>.

- controller :: The PCI address of the storage controller it is on, as
in L<System::InvAndConf::Storage::Inventory::StorageControllers>, or undef.

- encrypted :: 1 if the disk is itself a LUKS or GELI container, 0 if
not, or undef if it could not be told, see
L<System::InvAndConf::Storage::Inventory::Encryption>.

- encryption :: What encrypts it, C<luks1>, C<luks2>, C<luks>,
C<dm-crypt>, or C<geli>, or undef when C<encrypted> is not 1.

- trim :: 1 if the disk takes TRIM, UNMAP on SCSI, or discard as Linux
calls it, 0 if not, or undef if it could not be told. Whether it is used
is up to what is on it, see C<trim> of
L<System::InvAndConf::Storage::Inventory::Filesystems>.

- smart_supported, smart_enabled :: 1 or 0, if it has SMART and has it
on, see L</smart_fields>. Undef without smartctl or when it can not
open the disk, as when not root.

- smart_passed :: 1 or 0, its SMART overall health result.

- bad_sectors :: For ATA, the reallocated, pending, and offline
uncorrectable sectors added up, for NVMe its media errors, and for SCSI
its grown defects and uncorrected read, write, and verify errors.

- wear :: The percent of its rated endurance used, which for NVMe can
go over 100. Undef for spinning disks and SSDs that give none, see
L</parse_smartctl_json>.

- available_spare :: The percent of spare blocks left, for NVMe and
some SATA SSDs.

- power_on_hours :: Hours it has been powered on.

- data_written :: Bytes written to it over its life. For ATA only from
Device Statistics, as the attributes for it count in units that differ
by maker.

The fields from C<smart_passed> on are undef for a disk asleep, and are
volatile.

- raw :: Hash ref of extras, C<removable> on Linux and C<rotationrate>
on FreeBSD, and C<wear_source>, where C<wear> came from.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::Storage::Inventory::BlockDevices::backends::FreeBSD>

- Linux :: L<System::InvAndConf::Storage::Inventory::BlockDevices::backends::Linux>

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Type/collect>.

=head1 FUNCTIONS

Shared by the backends.

=head2 smart_fields

Returns a hash ref of a disk's SMART fields, as listed in L</DESCRIPTION>, and
C<raw>, a hash ref of C<wear_source>, see L</parse_smartctl_json>.

They are from C<smartctl -j -a -l devstat -n standby>, which leaves a
disk that is asleep asleep. If smartctl does not take C<-l devstat> for
the disk, it is asked again without it. For a disk asleep, or a
smartctl older than 7.0, without C<-j>, C<smart_supported> and
C<smart_enabled> are from C<smartctl -i>, see L</parse_smartctl_info>,
and the rest undef. Everything is undef if smartctl is not installed or
can not open the disk, as when not root.

- device :: The device path, such as C</dev/sda> or C</dev/nvme0>.

    smart_fields('/dev/sda');
    # { smart_supported => 1, smart_enabled => 1, smart_passed => 1, wear => 2, ..., raw => { wear_source => 'devstat' } }

=cut

sub smart_fields {
	my ($device) = @_;

	# smartctl exits with a bit mask. Bit 0 is a command line it did not
	# take, bit 1 the disk not opening or, with -n standby, being asleep,
	# and the others problems with the disk that still give the report.
	my @command = ( 'smartctl', '-j', '-a', '-n', 'standby' );
	my ( $output, $exit ) = System::InvAndConf::Util::run_command_status( @command, '-l', 'devstat', $device );
	if ( defined($output) && ( $exit & 1 ) ) {
		( $output, $exit ) = System::InvAndConf::Util::run_command_status( @command, $device );
	}
	my $report = defined($output) && !( $exit & 3 ) ? eval { JSON->new->decode($output) } : undef;
	return parse_smartctl_json($report) if ref($report) eq 'HASH';

	my %smart = ( ( map { $_ => undef } @SMART_HEALTH_FIELDS ), raw => { wear_source => undef } );
	( $output, $exit ) = System::InvAndConf::Util::run_command_status( 'smartctl', '-i', $device );
	if ( !defined($output) || ( $exit & 2 ) ) {
		return { %smart, smart_supported => undef, smart_enabled => undef };
	}

	return { %smart, %{ parse_smartctl_info($output) } };
} ## end sub smart_fields

=head2 parse_smartctl_json

Turns the decoded JSON of C<smartctl -j -a -l devstat> into a hash ref
of the SMART fields, as listed in L</DESCRIPTION>, with any it does not give
undef, and C<raw>, a hash ref of C<wear_source>, where C<wear> came
from...

- devstat :: The ATA Device Statistics C<Percentage Used Endurance
Indicator>, the standard one for SATA SSDs.

- nvme :: The NVMe C<percentage_used>.

- scsi :: The SCSI C<Percentage used endurance indicator>.

- An ATA attribute's name :: Such as C<Wear_Leveling_Count>, one of
C<%WEAR_ATTRIBUTES>, for SATA SSDs without the Device Statistics one.
Its normalized value, as all are, counts down from 100 as the disk
wears, so C<wear> is 100 minus it. A normalized value over 100 is not
used, as a few start at 200 or 253.

C<wear_source> is undef if there is no wear.

    parse_smartctl_json( JSON->new->decode($text) );
    # { smart_supported => 1, smart_enabled => 1, smart_passed => 1, bad_sectors => 0, wear => 3, ... }

=cut

sub parse_smartctl_json {
	my ($report) = @_;

	my %smart = map { $_ => undef } ( 'smart_supported', 'smart_enabled', @SMART_HEALTH_FIELDS );
	my $wear_source;
	my $support = $report->{smart_support};
	if ( ref($support) eq 'HASH' ) {
		$smart{smart_supported} = $support->{available} ? 1 : 0;
		$smart{smart_enabled}   = $support->{enabled}   ? 1 : 0;
	}
	my $status = $report->{smart_status};
	if ( ref($status) eq 'HASH' && defined( $status->{passed} ) ) {
		$smart{smart_passed} = $status->{passed} ? 1 : 0;
	}
	$smart{power_on_hours} = $report->{power_on_time}{hours} if ref( $report->{power_on_time} ) eq 'HASH';

	# NVMe, its health log always there
	my $nvme = $report->{nvme_smart_health_information_log};
	if ( ref($nvme) eq 'HASH' ) {
		$smart{smart_supported} = 1;
		$smart{smart_enabled}   = 1;
		$smart{wear}            = $nvme->{percentage_used};
		$smart{available_spare} = $nvme->{available_spare};
		$smart{bad_sectors}     = $nvme->{media_errors};
		# Data units are a thousand 512 byte blocks.
		$smart{data_written} = $nvme->{data_units_written} * 512_000 if defined( $nvme->{data_units_written} );
		if ( defined( $smart{wear} ) ) {
			$wear_source = 'nvme';
		}
	} ## end if ( ref($nvme) eq 'HASH' )

	# SCSI, bad sectors as the grown defect list and uncorrected errors
	if ( defined( $report->{scsi_percentage_used_endurance_indicator} ) ) {
		$smart{wear} = $report->{scsi_percentage_used_endurance_indicator};
		$wear_source = 'scsi';
	}
	my $error_log = $report->{scsi_error_counter_log};
	if ( defined( $report->{scsi_grown_defect_list} ) || ref($error_log) eq 'HASH' ) {
		$smart{bad_sectors} = $report->{scsi_grown_defect_list} // 0;
		foreach my $direction (qw(read write verify)) {
			next if ref( $error_log->{$direction} ) ne 'HASH';
			$smart{bad_sectors} += $error_log->{$direction}{total_uncorrected_errors} // 0;
		}
		my $written = ref( $error_log->{write} ) eq 'HASH' ? $error_log->{write}{gigabytes_processed} : undef;
		$smart{data_written} = sprintf( '%.0f', $written * 1_000_000_000 ) + 0
			if defined($written) && $written =~ /\A[0-9]+(?:\.[0-9]+)?\z/;
	} ## end if ( defined( $report->{scsi_grown_defect_list...}))

	# ATA attributes, bad sectors as reallocated, pending, and offline
	# uncorrectable, and wear and spare, by name, as their IDs mean
	# different things to different makers.
	my $attributes = ref( $report->{ata_smart_attributes} ) eq 'HASH' ? $report->{ata_smart_attributes}{table} : undef;
	foreach my $attribute ( @{ $attributes // [] } ) {
		my $name       = $attribute->{name} // '';
		my $normalized = $attribute->{value};
		if ( $ATA_BAD_SECTORS{ $attribute->{id} // '' } ) {
			$smart{bad_sectors} = ( $smart{bad_sectors} // 0 ) + ( $attribute->{raw}{value} // 0 );
		}
		next if !defined($normalized) || $normalized !~ /\A[0-9]+\z/ || $normalized > 100;
		if ( $WEAR_ATTRIBUTES{$name} && !defined( $smart{wear} ) ) {
			$smart{wear} = 100 - $normalized;
			$wear_source = $name;
		}
		if ( $SPARE_ATTRIBUTES{$name} && !defined( $smart{available_spare} ) ) {
			$smart{available_spare} = $normalized + 0;
		}
	} ## end foreach my $attribute ( @{ $attributes // [] } )

	# ATA Device Statistics, by page and offset, as the standard gives them,
	# its wear before that of any attribute.
	my $statistics
		= ref( $report->{ata_device_statistics} ) eq 'HASH' ? $report->{ata_device_statistics}{pages} : undef;
	foreach my $page ( @{ $statistics // [] } ) {
		foreach my $entry ( @{ $page->{table} // [] } ) {
			next if !defined( $entry->{value} );
			next if ref( $entry->{flags} ) eq 'HASH' && defined( $entry->{flags}{valid} ) && !$entry->{flags}{valid};
			my $statistic = ( $page->{number} // '' ) . '/' . ( $entry->{offset} // '' );
			if ( $statistic eq '1/24' ) {
				$smart{data_written} = $entry->{value} * ( $report->{logical_block_size} // 512 );
			} elsif ( $statistic eq '7/8' ) {
				$smart{wear} = $entry->{value};
				$wear_source = 'devstat';
			}
		} ## end foreach my $entry ( @{ $page->{table} // [] } )
	} ## end foreach my $page ( @{ $statistics // [] } )

	return { %smart, raw => { wear_source => $wear_source } };
} ## end sub parse_smartctl_json

=head2 parse_smartctl_info

Turns C<smartctl -i> output into a hash ref of C<smart_supported> and
C<smart_enabled>, 1 or 0, or undef where it does not say. C<SMART
support is: Available> or C<Unavailable> says if it is supported, and
C<Enabled> or C<Disabled> if it is on. NVMe disks have no such lines,
as their health log is always there, so they are 1 and 1.

    parse_smartctl_info("SMART support is: Available - device has SMART capability.\nSMART support is: Enabled\n");
    # { smart_supported => 1, smart_enabled => 1 }

=cut

sub parse_smartctl_info {
	my ($text) = @_;

	$text //= '';
	if ( $text =~ /^NVMe Version:/m ) {
		return { smart_supported => 1, smart_enabled => 1 };
	}
	my %smart = ( smart_supported => undef, smart_enabled => undef );
	while ( $text =~ /^SMART support is:\s+(\S+)/mg ) {
		my $state = $1;
		if ( $state eq 'Available' ) {
			$smart{smart_supported} = 1;
		} elsif ( $state eq 'Unavailable' ) {
			$smart{smart_supported} = 0;
			$smart{smart_enabled}   = 0;
		} elsif ( $state eq 'Enabled' ) {
			$smart{smart_enabled} = 1;
		} elsif ( $state eq 'Disabled' ) {
			$smart{smart_enabled} = 0;
		}
	} ## end while ( $text =~ /^SMART support is:\s+(\S+)/mg)

	return \%smart;
} ## end sub parse_smartctl_info

1;
