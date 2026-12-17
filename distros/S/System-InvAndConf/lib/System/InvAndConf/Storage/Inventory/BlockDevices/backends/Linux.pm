package System::InvAndConf::Storage::Inventory::BlockDevices::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                              qw(-no_match_vars);
use File::Basename                                       qw(basename dirname);
use System::InvAndConf::Util                             qw();
use System::InvAndConf::Sysfs                            qw();
use System::InvAndConf::Storage::Inventory::Encryption   qw();
use System::InvAndConf::Storage::Inventory::BlockDevices qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::BlockDevices::backends::Linux - Linux disks

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

C</sys/block/*>, filled in by C<lsblk> if installed, minus the disks
C<$System::InvAndConf::Sysfs::SKIP_DISKS> matches. lsblk gets its
strings from udev, which has the full ATA identify strings where sysfs
has the SCSI inquiry ones cut short.

The controller is the PCI device above the disk's SCSI host in its
sysfs path, via L<System::InvAndConf::Sysfs/pci_host_address>.

The firmware of an ATA disk is read from its IDENTIFY data, as the SCSI
inquiry revision in sysfs holds only 4 of its 8 characters, and older
lsblk versions give that too. See L</ata_firmware>.

Whether a disk is a LUKS container is from
L<System::InvAndConf::Storage::Inventory::Encryption>.

TRIM support is from C<queue/discard_max_bytes>, and SMART from
L<System::InvAndConf::Storage::Inventory::BlockDevices/smart_fields>.

=head1 METHODS

=head2 collect

Returns an array ref of block device items.

=cut

sub collect {
	my $lsblk = System::InvAndConf::Sysfs::lsblk( [ '-d', '-o', 'NAME,SERIAL,WWN,MODEL,VENDOR,REV,TRAN' ] );

	my @devices;
	foreach my $dir ( sort( glob( System::InvAndConf::Util::root_path('/sys/block/*') ) ) ) {
		my $name = basename($dir);
		next if $name =~ $System::InvAndConf::Sysfs::SKIP_DISKS;

		my $read = sub {
			my ($file) = @_;
			return System::InvAndConf::Util::read_text( $dir . '/' . $file );
		};
		my $sectors = $read->('size');
		my $link    = readlink($dir) // '';
		my %device  = (
			name                 => $name,
			size                 => undef,
			vendor               => $read->('device/vendor'),
			model                => $read->('device/model'),
			serial               => $read->('device/serial'),
			wwn                  => $read->('device/wwid')         // $read->('wwid'),
			firmware             => $read->('device/firmware_rev') // $read->('device/rev'),
			rotational           => $read->('queue/rotational'),
			logical_sector_size  => $read->('queue/logical_block_size'),
			physical_sector_size => $read->('queue/physical_block_size'),
			transport            => _guess_transport( $name, $link ),
			controller           => System::InvAndConf::Sysfs::pci_host_address($link),
		);
		if ( defined($sectors) && $sectors =~ /\A[0-9]+\z/ ) {
			$device{size} = $sectors * 512;
		}

		# sysfs only has a real WWN in naa., eui., or 0x form. Otherwise it is a
		# t10 vendor string, which is useless as a WWN.
		if ( defined( $device{wwn} ) && $device{wwn} !~ /\A(?:naa\.|eui\.|0x)/i ) {
			$device{wwn} = undef;
		}

		# lsblk's values win over sysfs where it has them.
		my $lsblk_device    = $lsblk->{$name} // {};
		my %lsblk_field_for = (
			serial    => 'serial',
			wwn       => 'wwn',
			model     => 'model',
			vendor    => 'vendor',
			firmware  => 'rev',
			transport => 'tran',
		);
		foreach my $device_field ( sort( keys(%lsblk_field_for) ) ) {
			my $lsblk_field = $lsblk_field_for{$device_field};
			if ( defined( $lsblk_device->{$lsblk_field} ) ) {
				$device{$device_field} = $lsblk_device->{$lsblk_field};
			}
		}
		my $ata_firmware = ata_firmware( $dir, $link );
		$device{firmware} = $ata_firmware if defined($ata_firmware);
		$device{raw}      = { removable => $read->('removable') };
		my $encryption = System::InvAndConf::Storage::Inventory::Encryption::device_fields($name);
		$device{encrypted}  = $encryption->{encrypted};
		$device{encryption} = $encryption->{encryption};
		my $discard_max = $read->('queue/discard_max_bytes');

		if ( defined($discard_max) && $discard_max =~ /\A[0-9]+\z/ ) {
			$device{trim} = $discard_max > 0 ? 1 : 0;
		} else {
			$device{trim} = undef;
		}
		my $smart     = System::InvAndConf::Storage::Inventory::BlockDevices::smart_fields( '/dev/' . $name );
		my $smart_raw = delete( $smart->{raw} );
		%device = ( %device, %{$smart} );
		$device{raw} = { %{ $device{raw} }, %{$smart_raw} };

		push( @devices, \%device );
	} ## end foreach my $dir ( sort( glob( System::InvAndConf::Util::root_path...)))

	return \@devices;
} ## end sub collect

=head2 ata_firmware

Returns the firmware revision of an ATA disk from the IDENTIFY data in
the C<id> file of its C<ata_device>, or undef if it is not an ATA disk,
has no C<id>, or its port has more than one device, such as behind a
port multiplier, as which is which can not be told.

Takes the disk's C</sys/block> dir and the target of its symlink.

    ata_firmware( '/sys/block/sda', '../devices/pci0000:00/0000:00:1f.2/ata1/host0/target0:0:0/0:0:0:0/block/sda' );
    # 'SBFM61.5'

=cut

sub ata_firmware {
	my ( $dir, $link ) = @_;

	return undef if !defined($link) || $link !~ m{\A(.*?/ata[0-9]+)/};
	my $port = dirname($dir) . '/' . $1;
	my @ids  = glob( $port . '/link*/dev*/ata_device/dev*/id' );
	return undef if @ids != 1;

	return parse_ata_firmware( System::InvAndConf::Util::read_text( $ids[0] ) );
} ## end sub ata_firmware

=head2 parse_ata_firmware

Takes the text of an C<ata_device> C<id> file, the 256 IDENTIFY words as
hex, and returns the firmware revision, words 23 to 26 as ASCII, high
byte first, trimmed, or undef if it is short or not printable.

    parse_ata_firmware($id_text);    # 'SBFM61.5'

=cut

sub parse_ata_firmware {
	my ($text) = @_;

	my @words = grep { /\A[0-9a-fA-F]{4}\z/ } split( /\s+/, $text // '' );
	return undef if @words < 27;
	my $firmware = join( '', map { pack( 'n', hex($_) ) } @words[ 23 .. 26 ] );
	$firmware                                    =~ s/\A[\s\0]+//;
	$firmware                                    =~ s/[\s\0]+\z//;
	return undef if $firmware eq '' || $firmware =~ /[^\x20-\x7e]/;

	return $firmware;
} ## end sub parse_ata_firmware

# _guess_transport
#
# Guesses the transport of a disk from its name and sysfs path, for when
# lsblk is not available.
#
# Args...
#   - name :: The device name, such as 'sda' or 'nvme0n1'.
#   - link :: The target of the /sys/block/$name symlink.
#
# Returns a string such as 'nvme', 'usb', 'sata', 'virtio', or undef.
#
# Example...
#   _guess_transport( 'nvme0n1', '...' );                            # 'nvme'
#   _guess_transport( 'sdb', '../devices/pci0000:00/.../usb2/...' );  # 'usb'
sub _guess_transport {
	my ( $name, $link ) = @_;

	return 'nvme'   if $name =~ /\Anvme/;
	return 'mmc'    if $name =~ /\Ammcblk/;
	return 'virtio' if $name =~ /\Avd/;
	return 'xen'    if $name =~ /\Axvd/;
	return 'usb'    if $link =~ /\/usb[0-9]/;
	return 'sata'   if $link =~ /\/ata[0-9]/;

	return undef;
} ## end sub _guess_transport

1;
