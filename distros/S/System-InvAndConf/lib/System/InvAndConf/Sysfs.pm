package System::InvAndConf::Sysfs;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use JSON;
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Sysfs - Linux sysfs and lsblk lookups

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Disks left out of block devices and partitions, as they are virtual or
# show up again as storage pools.
our $SKIP_DISKS = qr/\A(?:loop|ram|zram|dm-|md|nbd|fd|zd|drbd)/;

=head1 SYNOPSIS

    use System::InvAndConf::Sysfs;

    my $controller = System::InvAndConf::Sysfs::pci_host_address( readlink('/sys/block/sda') );
    my $lsblk      = System::InvAndConf::Sysfs::lsblk( [ '-d', '-o', 'NAME,SERIAL' ] );

=head1 DESCRIPTION

What the Linux backends of L<System::InvAndConf::Storage::Inventory::BlockDevices>,
L<System::InvAndConf::Storage::Inventory::Partitions>, and
L<System::InvAndConf::Storage::Inventory::StorageControllers> share.

C<$SKIP_DISKS> matches the disk names left out, loop, ram, zram, device
mapper, md, nbd, floppy, ZFS zvols, and DRBD.

=head1 FUNCTIONS

=head2 pci_host_address

Takes a sysfs path, such as the target of a C</sys/block/sda> or
C</sys/class/scsi_host/host0> link, and returns the PCI address of the
device above the first SCSI host in it, or undef if there is no host,
no PCI device above it, or it is on USB.

    pci_host_address('../devices/pci0000:00/0000:00:17.0/ata3/host2/target2:0:0/2:0:0:0/block/sda');
    # '0000:00:17.0'
    pci_host_address('../devices/pci0000:00/0000:00:1d.0/nvme/nvme0/nvme0n1');    # undef

=cut

sub pci_host_address {
	my ($path) = @_;

	return undef if !defined($path);
	return undef if $path =~ /\/usb[0-9]+\//;
	my $pci_address;
	foreach my $part ( split( /\//, $path ) ) {
		return $pci_address if $part =~ /\Ahost[0-9]+\z/;
		if ( $part =~ /\A[0-9a-f]{4}:[0-9a-f]{2}:[0-9a-f]{2}\.[0-9a-f]\z/ ) {
			$pci_address = $part;
		}
	}

	return undef;
} ## end sub pci_host_address

=head2 lsblk

Runs C<lsblk -J -b> with each array ref of args in turn, until one
works, and returns a hash ref of device names to hash refs of the
columns asked for, lower cased as lsblk gives them. Empty if lsblk is
not installed or every try fails. Trying more than one set of args is
for columns only newer versions have.

    my $lsblk = lsblk( [ '-l', '-o', 'NAME,PTTYPE,PARTTYPENAME' ], [ '-l', '-o', 'NAME,PTTYPE' ] );
    # { sda1 => { name => 'sda1', pttype => 'gpt', parttypename => 'EFI System' } }

=cut

sub lsblk {
	my (@tries) = @_;

	foreach my $args (@tries) {
		my $output = System::InvAndConf::Util::run_command( 'lsblk', '-J', '-b', @{$args} );
		next if !defined($output);
		my $data = eval { JSON->new->decode($output) };
		next if ref($data) ne 'HASH';
		next if ref( $data->{blockdevices} ) ne 'ARRAY';

		my %devices_by_name;
		foreach my $device ( @{ $data->{blockdevices} } ) {
			next if ref($device) ne 'HASH';
			next if !defined( $device->{name} );
			$devices_by_name{ $device->{name} } = $device;
		}
		return \%devices_by_name;
	} ## end foreach my $args (@tries)

	return {};
} ## end sub lsblk

1;
