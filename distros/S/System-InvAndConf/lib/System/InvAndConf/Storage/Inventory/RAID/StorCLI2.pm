package System::InvAndConf::Storage::Inventory::RAID::StorCLI2;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                               qw(-no_match_vars);
use File::Basename                                        qw(basename);
use System::InvAndConf::Area                              qw();
use System::InvAndConf::Util                              qw();
use System::InvAndConf::Storage::Inventory::RAID          qw();
use System::InvAndConf::Storage::Inventory::RAID::StorCLI qw();
use System::InvAndConf::PCIIDs                            qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::RAID::StorCLI2 - Broadcom SAS4 and SAS5 MegaRAID and Dell PERC 12 and 13 controllers, via storcli2

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where storcli2 may be, in order.
our @COMMANDS = qw(storcli2 /opt/MegaRAID/storcli2/storcli2);

# storcli2 keys to the storcli keys they stand for, where they differ,
# for System::InvAndConf::Storage::Inventory::RAID::StorCLI's parser.
our %KEY_ALIASES = ();

=head1 SYNOPSIS

    use System::InvAndConf::Storage::Inventory::RAID::StorCLI2;

    my $found = System::InvAndConf::Storage::Inventory::RAID::StorCLI2->query( controller => $controller, os => 'linux', cache => {} );

=head1 DESCRIPTION

Reads Broadcom's SAS4 and SAS5 MegaRAID cards, such as the 9660, 9670,
and 9760, and Dell's PERC 12 and 13, such as the H965i and H975i, all
on the C<mpi3mr> driver, via C<storcli2>, see
L<System::InvAndConf::Storage::Inventory::RAID/Tools>. The older storcli does not see them.

The same driver runs the 9600 and 9700 eHBAs, which have no RAID and seldom have
storcli2, so the card is first told apart by its subsystem name in
C<pci.ids>, see L</card_kind>. An HBA is left out without storcli2
being needed. A card that can not be told apart needs it.

storcli2 takes the same commands as storcli, so its output is read and
parsed by
L<System::InvAndConf::Storage::Inventory::RAID::StorCLI/read_all>, with
C<%KEY_ALIASES> for renaming keys that storcli2 words differently, empty
as none are known yet. Volumes' OS disks are only from C<OS Drive Name>,
as which SCSI channel mpi3mr puts volumes on is not known.

=head1 METHODS

=head2 query

See L<System::InvAndConf::Storage::Inventory::RAID/Tools>. Returns C<none> for an HBA, and
for a card not known to be a RAID card that storcli2 shows no volumes
on. Returns undef for a card that may be a RAID card if storcli2 is not
installed, or if it does not see the controller.

=cut

sub query {
	my ( $class, %opts ) = @_;

	my $kind = card_kind( $opts{controller}, $opts{os}, $opts{collected}, $opts{cache} );
	return { none => 1 } if defined($kind) && $kind eq 'hba';
	my $command = System::InvAndConf::Storage::Inventory::RAID::find_tool(@COMMANDS);
	return undef if !defined($command);

	my $controllers = $opts{cache}{StorCLI2} //=
		System::InvAndConf::Storage::Inventory::RAID::StorCLI::read_all( $command, \%KEY_ALIASES );
	my $number
		= System::InvAndConf::Storage::Inventory::RAID::pick_controller( $controllers, $opts{controller}{pci_address} );
	return undef if !defined($number);
	my $found = $controllers->{$number};
	return { none => 1 } if !@{ $found->{volumes} } && ( $kind // '' ) ne 'raid';
	$found->{controller}{tool} = basename($command);

	return $found;
} ## end sub query

=head2 card_kind

Tells a C<mpi3mr> card's kind from its subsystem name in C<pci.ids>,
such as C<MegaRAID 9660-16i Tri-Mode Storage Adapter> or
C<eHBA 9600-16i Tri-Mode Storage Adapter>, see L</name_kind>. The PCI
IDs are from C<pci.devices> of the report so far, or found if it is
not there.

- controller :: The storage controller item, with C<pci_address>.

- os :: The OS, for finding the PCI devices.

- collected :: The report so far, may be undef.

- cache :: The collect's cache, the PCI devices and pci.ids being kept
in it.

Returns C<raid>, C<hba>, or undef if it can not tell.

    card_kind( $controller, 'linux', $collected, {} );    # 'hba'

=cut

sub card_kind {
	my ( $controller, $os, $collected, $cache ) = @_;

	my $devices = System::InvAndConf::Area::found( $collected, 'pci.devices' );
	if ( ref($devices) ne 'ARRAY' ) {
		require System::InvAndConf::PCI::Inventory::PCI;
		$devices = $cache->{StorCLI2_pci} //= System::InvAndConf::PCI::Inventory::PCI->collect( os => $os ) // [];
	}
	my ($device) = grep { ( $_->{address} // '' ) eq ( $controller->{pci_address} // '' ) } @{$devices};
	return undef if !defined($device);
	my $ids = $cache->{StorCLI2_ids} //= System::InvAndConf::PCIIDs::load();

	return name_kind(
		System::InvAndConf::PCIIDs::subsystem_name(
			$ids, @{$device}{qw(vendor_id device_id subvendor_id subdevice_id)}
		)
	);
} ## end sub card_kind

=head2 name_kind

Tells a card's kind from its name, C<hba> if it says HBA, eHBA, or IT
firmware, such as C<AOC-S4016L-L16IT>, C<raid> if it says MegaRAID,
PERC, RAID, or IR firmware, else undef.

    name_kind('PERC H965i Adapter');                        # 'raid'
    name_kind('eHBA 9600-16i Tri-Mode Storage Adapter');    # 'hba'

=cut

sub name_kind {
	my ($name) = @_;

	return undef  if !defined($name);
	return 'hba'  if $name =~ /\be?HBA/i            || $name =~ /[0-9]IT\b/;
	return 'raid' if $name =~ /MegaRAID|PERC|RAID/i || $name =~ /[0-9]IR\b/;

	return undef;
}

1;
