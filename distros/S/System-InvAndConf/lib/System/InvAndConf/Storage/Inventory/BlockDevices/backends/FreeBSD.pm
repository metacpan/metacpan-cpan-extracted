package System::InvAndConf::Storage::Inventory::BlockDevices::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                              qw(-no_match_vars);
use System::InvAndConf::Util                             qw();
use System::InvAndConf::Sysctl                           qw();
use System::InvAndConf::Storage::Inventory::CAM          qw();
use System::InvAndConf::Storage::Inventory::Encryption   qw();
use System::InvAndConf::Storage::Inventory::BlockDevices qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::BlockDevices::backends::FreeBSD - FreeBSD disks

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

C<geom disk list>, with the controller and firmware from C<camcontrol
devlist -v>, see L<System::InvAndConf::Storage::Inventory::CAM/disk_controllers> and
L<System::InvAndConf::Storage::Inventory::CAM/disk_firmware>. NVMe disks on nvd are not in
CAM, so their firmware is from C<nvmecontrol identify> of their
controller. The physical sector size is the stripe size where there is
one, as that is where FreeBSD puts it. Whether a disk is a GELI
container is from L<System::InvAndConf::Storage::Inventory::Encryption>.

Discard support is from C<diskinfo -v>, see L</parse_diskinfo_trim>, and
SMART from L<System::InvAndConf::Storage::Inventory::BlockDevices/smart_fields>,
asked of the controller for nvd disks, as smartctl does not take them.

=head1 METHODS

=head2 collect

Returns an array ref of block device items, or undef if geom fails.

=cut

sub collect {
	my $output = System::InvAndConf::Util::run_command( 'geom', 'disk', 'list' );
	return undef if !defined($output);

	my $disks       = parse_geom_disk_list( $output, \&_disk_transport );
	my $devlist     = System::InvAndConf::Storage::Inventory::CAM::devlist();
	my $controllers = System::InvAndConf::Storage::Inventory::CAM::disk_controllers($devlist) // {};
	my $firmware    = System::InvAndConf::Storage::Inventory::CAM::disk_firmware($devlist)    // {};
	foreach my $disk ( @{$disks} ) {
		$disk->{controller} = $controllers->{ $disk->{name} };
		$disk->{firmware}   = $firmware->{ $disk->{name} };
		my $smart_device = '/dev/' . $disk->{name};
		if ( $disk->{name} =~ /\Anvd([0-9]+)\z/ ) {
			my $unit = $1;
			$disk->{firmware} = nvd_firmware($unit);
			my $controller = System::InvAndConf::Sysctl::sysctl( 'dev.nvd.' . $unit . '.%parent' ) // '';
			$smart_device = '/dev/' . $controller if $controller =~ /\Anvme[0-9]+\z/;
		}
		my $encryption = System::InvAndConf::Storage::Inventory::Encryption::device_fields( $disk->{name} );
		$disk->{encrypted}  = $encryption->{encrypted};
		$disk->{encryption} = $encryption->{encryption};
		$disk->{trim} = parse_diskinfo_trim( System::InvAndConf::Util::run_command( 'diskinfo', '-v', $disk->{name} ) );
		my $smart     = System::InvAndConf::Storage::Inventory::BlockDevices::smart_fields($smart_device);
		my $smart_raw = delete( $smart->{raw} );
		%{$disk} = ( %{$disk}, %{$smart} );
		$disk->{raw} = { %{ $disk->{raw} // {} }, %{$smart_raw} };
	} ## end foreach my $disk ( @{$disks} )

	return $disks;
} ## end sub collect

=head2 nvd_firmware

Returns the firmware of a nvd disk, by its unit, from C<nvmecontrol
identify> of the controller it is on, C<dev.nvd.N.%parent>, or undef.

    nvd_firmware(0);    # '2B2QEXM7'

=cut

sub nvd_firmware {
	my ($unit) = @_;

	my $controller = System::InvAndConf::Sysctl::sysctl( 'dev.nvd.' . $unit . '.%parent' ) // '';
	return undef if $controller !~ /\Anvme[0-9]+\z/;

	return parse_nvme_firmware( System::InvAndConf::Util::run_command( 'nvmecontrol', 'identify', $controller ) );
}

=head2 parse_nvme_firmware

Takes C<nvmecontrol identify> output and returns its C<Firmware
Version>, or undef.

    parse_nvme_firmware("Model Number:                Samsung SSD 970 EVO Plus 1TB\nFirmware Version:            2B2QEXM7\n");
    # '2B2QEXM7'

=cut

sub parse_nvme_firmware {
	my ($text) = @_;

	return $1 if ( $text // '' ) =~ /^\s*Firmware Version:\s*(\S.*?)\s*$/m;

	return undef;
}

=head2 parse_diskinfo_trim

Takes C<diskinfo -v> output and returns 1 if its C<TRIM/UNMAP support>
line says C<Yes>, 0 if C<No>, or undef if it has none, as on older
releases.

    parse_diskinfo_trim("\tYes\t# TRIM/UNMAP support\n");    # 1

=cut

sub parse_diskinfo_trim {
	my ($text) = @_;

	return undef if ( $text // '' ) !~ /^\s*(Yes|No)\s+# TRIM\/UNMAP support/m;

	return $1 eq 'Yes' ? 1 : 0;
}

=head2 parse_geom_disk_list

Parses C<geom disk list> output into block device items, without
C<controller>, C<firmware>, C<encrypted>, and C<encryption>, which
L</collect> adds. C<vendor> is undef, as geom does not give it. The
second arg is an optional code ref called with the disk name to get its
transport.

    my $disks = parse_geom_disk_list( $text, sub { 'ata' } );
    # [ { name => 'ada0', size => 500107862016, model => 'Samsung SSD 860 EVO 500GB', rotational => 0, ... } ]

=cut

sub parse_geom_disk_list {
	my ( $text, $transport ) = @_;

	my @devices;
	foreach my $block ( split( /(?=^Geom name: )/m, $text // '' ) ) {
		next if $block !~ /^Geom name:\s+(\S+)/m;
		my $name = $1;

		my %fields;
		foreach my $line ( split( /\n/, $block ) ) {
			if ( $line =~ /\A\s*(?:[0-9]+\.\s+)?(\w+):\s*(.*?)\s*\z/ ) {
				$fields{$1} //= $2;
			}
		}

		# Mediasize looks like "500107862016 (466G)".
		my $size;
		my $media_size = $fields{Mediasize} // '';
		if ( $media_size =~ /\A([0-9]+)/ ) {
			$size = $1;
		}
		my $sector_size = $fields{Sectorsize};
		my $stripe_size = $fields{Stripesize} // 0;
		my $rotation    = $fields{rotationrate};
		my $serial      = $fields{ident};
		if ( defined($serial) && $serial eq '(null)' ) {
			$serial = undef;
		}
		my $wwn = $fields{lunid};
		if ( defined($wwn) && $wwn eq '' ) {
			$wwn = undef;
		}

		my %device = (
			name                 => $name,
			size                 => $size,
			vendor               => undef,
			model                => $fields{descr},
			serial               => $serial,
			wwn                  => $wwn,
			rotational           => undef,
			transport            => undef,
			logical_sector_size  => $sector_size,
			physical_sector_size => $sector_size,
			raw                  => { rotationrate => $rotation },
		);

		if ( !defined($rotation) || $rotation !~ /\A[0-9]+\z/ ) {
			$device{rotational} = undef;
		} elsif ( $rotation > 0 ) {
			$device{rotational} = 1;
		} else {
			$device{rotational} = 0;
		}
		if ( defined($transport) ) {
			$device{transport} = $transport->($name);
		}
		if ( $stripe_size =~ /\A[1-9][0-9]*\z/ ) {
			$device{physical_sector_size} = $stripe_size;
		}
		push( @devices, \%device );
	} ## end foreach my $block ( split( /(?=^Geom name: )/m,...))

	return \@devices;
} ## end sub parse_geom_disk_list

# _disk_transport
#
# Works out the transport of a disk from its name, checking the parent of
# da disks to tell USB from SCSI/SAS.
#
# Args...
#   - name :: The disk name, such as 'ada0', 'nda0', or 'da1'.
#
# Returns a string such as 'ata', 'nvme', 'usb', 'scsi', or undef.
#
# Example...
#   _disk_transport('nvd0');    # 'nvme'
sub _disk_transport {
	my ($name) = @_;

	return 'ata'    if $name =~ /\Aada[0-9]/;
	return 'nvme'   if $name =~ /\A(?:nda|nvd)[0-9]/;
	return 'mmc'    if $name =~ /\Ammcsd[0-9]/;
	return 'virtio' if $name =~ /\Avtbd[0-9]/;
	return 'atapi'  if $name =~ /\Acd[0-9]/;
	if ( $name =~ /\Ada([0-9]+)\z/ ) {
		my $parent = System::InvAndConf::Sysctl::sysctl( 'dev.da.' . $1 . '.%parent' ) // '';
		return 'usb' if $parent =~ /\Aumass/;
		return 'scsi';
	}

	return undef;
} ## end sub _disk_transport

1;
