package System::InvAndConf::Storage::Inventory::StorageControllers::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                     qw(-no_match_vars);
use System::InvAndConf::Sysctl                  qw();
use System::InvAndConf::Storage::Inventory::CAM qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::StorageControllers::backends::FreeBSD - FreeBSD storage controllers

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# RAID drivers whose controllers have no CAM bus of their own, as their
# volumes are disks of their own, such as mfid, found from their dev.
# sysctls instead.
our @NON_CAM_DRIVERS = qw(mfi);

=head1 DESCRIPTION

C<camcontrol devlist -v>, each bus's driver followed up its C<dev.>
sysctl tree to the PCI device, see L<System::InvAndConf::Storage::Inventory::CAM/buses>, so
the AHCI channels end up under C<ahci0>. The model is C<%desc>, and the
firmware and FC WWNs come from the driver's sysctls where it has them,
such as mpr and isp.

Controllers of the drivers in C<@NON_CAM_DRIVERS>, C<mfi>, have no CAM
bus unless a pass through module such as C<mfip> is loaded, so they are
found from their C<dev.> sysctls, C<mfi0> and up, outside of jails.

=head1 METHODS

=head2 collect

Returns an array ref of storage controller items, or undef if camcontrol
fails. It is empty instead if camcontrol fails in a jail.

=cut

sub collect {
	my $buses = System::InvAndConf::Storage::Inventory::CAM::buses();
	return undef if !defined($buses);

	my %controllers;
	foreach my $bus ( @{$buses} ) {
		my $device      = $bus->{pci_device};
		my $pci_address = $device->{pci_address};
		if ( !defined( $controllers{$pci_address} ) ) {
			$controllers{$pci_address} = controller_item($device);
		}
		my $controller = $controllers{$pci_address};
		push( @{ $controller->{raw}{buses} }, $bus->{bus} );
	}
	if ( !System::InvAndConf::Sysctl::jailed() ) {
		foreach my $driver (@NON_CAM_DRIVERS) {
			foreach my $unit ( 0 .. 63 ) {
				my $device = System::InvAndConf::Sysctl::pci_device( $driver . $unit ) // last;
				$controllers{ $device->{pci_address} } //= controller_item($device);
			}
		}
	}

	my @sorted_controllers;
	foreach my $pci_address ( sort( keys(%controllers) ) ) {
		push( @sorted_controllers, $controllers{$pci_address} );
	}

	return \@sorted_controllers;
} ## end sub collect

=head2 controller_item

Builds a storage controller item for a PCI device from its C<dev.>
sysctls. Takes a hash ref with C<name>, such as C<mpr0>, C<driver>,
C<unit>, and C<pci_address>, as from
L<System::InvAndConf::Sysctl/pci_device>.

    controller_item( { name => 'mpr0', driver => 'mpr', unit => 0, pci_address => '0000:01:00.0' } );
    # { name => 'mpr0', pci_address => '0000:01:00.0', driver => 'mpr', kind => 'sas',
    #   model => 'Avago Technologies (LSI) SAS3008', firmware => '16.00.12.00', ... }

=cut

sub controller_item {
	my ($device) = @_;

	my $prefix = 'dev.' . $device->{driver} . '.' . $device->{unit} . '.';
	# Returns the value of the first of the named sysctls under $prefix
	# that is set, or undef if none are.
	my $first_sysctl = sub {
		my (@names) = @_;
		foreach my $name (@names) {
			my $value = System::InvAndConf::Sysctl::sysctl( $prefix . $name );
			return $value if defined($value);
		}
		return undef;
	};
	my $wwpn = sysctl_wwn( $first_sysctl->('wwpn') );

	return {
		name         => $device->{name},
		pci_address  => $device->{pci_address},
		driver       => $device->{driver},
		kind         => controller_kind( $device->{driver}, defined($wwpn) ),
		model        => $first_sysctl->('%desc'),
		firmware     => $first_sysctl->(qw(firmware_version fw_version)),
		bios_version => undef,
		sas_address  => undef,
		wwpn         => $wwpn,
		wwnn         => sysctl_wwn( $first_sysctl->('wwnn') ),
		raw          => { buses => [] },
	};
} ## end sub controller_item

=head2 controller_kind

Works out the kind of a storage controller from its driver name and if
it has a WWPN. Returns C<fc>, C<raid>, C<sas>, C<sata>, C<virtio>, or
C<scsi>.

    controller_kind( 'mpr', 0 );     # 'sas'
    controller_kind( 'isp', 1 );     # 'fc'
    controller_kind( 'ahci', 0 );    # 'sata'

=cut

sub controller_kind {
	my ( $driver, $has_wwpn ) = @_;

	return 'fc'     if $has_wwpn;
	return 'fc'     if $driver eq 'ocs_fc';
	return 'raid'   if $driver =~ /\A(?:mrsas|mfi|aac|aacraid|ciss|arcmsr|twa|tws|amr|ips|hpt\w*)\z/;
	return 'sas'    if $driver =~ /\A(?:mpr|mps|mpt|mpi3mr|pms)\z/;
	return 'sata'   if $driver =~ /\A(?:ahci|ata|atapci|siis|mvs)\z/;
	return 'virtio' if $driver eq 'vtscsi';

	return 'scsi';
} ## end sub controller_kind

=head2 sysctl_wwn

Turns a WWN from a sysctl into 16 hex digits. isp gives them as
decimal 64 bit numbers. Returns undef for undef, zero, or anything
else.

    sysctl_wwn('2377900762149827670');    # '21000024ff123456'
    sysctl_wwn('0x21000024ff123456');     # '21000024ff123456'

=cut

sub sysctl_wwn {
	my ($value) = @_;

	return undef if !defined($value);
	# ~0 is the largest unsigned integer Perl holds, 2**64 - 1 on 64 bit.
	my $max_unsigned = ~0;
	my $hex;
	if ( $value =~ /\A0x([0-9a-f]{1,16})\z/i ) {
		# Already hex, so lower case it and pad it on the left with zeros.
		my $digits = lc($1);
		$hex = ( '0' x ( 16 - length($digits) ) ) . $digits;
	} elsif ( $value =~ /\A[0-9]{1,20}\z/ && $value <= $max_unsigned ) {
		$hex = sprintf( '%016x', $value );
	}
	return undef if !defined($hex);
	return undef if $hex =~ /\A0+\z/;

	return $hex;
} ## end sub sysctl_wwn

1;
