package System::InvAndConf::Storage::Inventory::CAM;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                    qw(-no_match_vars);
use System::InvAndConf::Util   qw();
use System::InvAndConf::Sysctl qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::CAM - FreeBSD CAM buses and the PCI devices they are on

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Storage::Inventory::CAM;

    my $buses = System::InvAndConf::Storage::Inventory::CAM::buses();
    my $disks = System::InvAndConf::Storage::Inventory::CAM::disk_controllers();    # { da0 => '0000:01:00.0' }

=head1 DESCRIPTION

C<camcontrol devlist -v> lists each CAM bus, the driver it is on, and
the devices on it. Following the driver up the C<dev.> sysctl tree to
its PCI device gives both the storage controllers, for
L<System::InvAndConf::Storage::Inventory::StorageControllers>, and which controller each
disk is on, for L<System::InvAndConf::Storage::Inventory::BlockDevices>.

=head1 FUNCTIONS

=head2 devlist

Runs C<camcontrol devlist -v> and returns it as from L</parse_devlist>,
every bus included, an empty array ref if it fails in a jail, as
C</dev/xpt0> was not forwarded to it, see
L<System::InvAndConf::Sysctl/jail_hidden>, or undef if it fails
otherwise. For running it once and handing it to L</buses>,
L</disk_controllers>, and L</disk_firmware>.

    my $devlist = devlist();

=cut

sub devlist {
	my ( $output, $exit ) = System::InvAndConf::Util::run_command_status( 'camcontrol', 'devlist', '-v' );
	return []    if System::InvAndConf::Sysctl::jail_hidden($exit);
	return undef if !defined($output) || $exit != 0;

	return parse_devlist($output);
}

=head2 buses

Returns undef if C<camcontrol devlist -v> fails, else an array ref of
the buses that reach a PCI device, empty if it fails in a jail, as
from L</parse_devlist>, each with C<pci_device> added, as from
L<System::InvAndConf::Sysctl/pci_device>. USB, NVMe, iSCSI, CTL, and the
CAM transport's own bus are left out.

Takes the array ref from L</devlist>, else runs it.

    my $buses = buses();
    # [ { bus => 'scbus0', sim => 'mpr0', devices => [ 'da0', 'da1' ],
    #     pci_device => { name => 'mpr0', driver => 'mpr', unit => 0, pci_address => '0000:01:00.0' } } ]

=cut

sub buses {
	my $devlist = @_ ? $_[0] : devlist();
	return undef if !defined($devlist);

	my @buses;
	foreach my $bus ( @{$devlist} ) {
		next if $bus->{sim} =~ /\A(?:xpt|umass|nvme|iscsi|cfiscsi|ctl)/;
		my $device = System::InvAndConf::Sysctl::pci_device( $bus->{sim} );
		next if !defined($device);
		my %bus_with_device = %{$bus};
		$bus_with_device{pci_device} = $device;
		push( @buses, \%bus_with_device );
	}

	return \@buses;
} ## end sub buses

=head2 disk_controllers

Returns undef if C<camcontrol devlist -v> fails, else a hash ref of
disk names to the PCI address of the controller they are on.

Takes the array ref from L</devlist>, else runs it.

    disk_controllers();    # { da0 => '0000:01:00.0', ada0 => '0000:00:17.0' }

=cut

sub disk_controllers {
	my $buses = @_ ? buses( $_[0] ) : buses();
	return undef if !defined($buses);

	my %disks;
	foreach my $bus ( @{$buses} ) {
		foreach my $disk_name ( @{ $bus->{devices} } ) {
			$disks{$disk_name} = $bus->{pci_device}{pci_address};
		}
	}

	return \%disks;
} ## end sub disk_controllers

=head2 disk_firmware

Returns a hash ref of disk names, C<ada>, C<da>, and C<nda> ones, to
their firmware revision, the last word of their inquiry string, or
undef if L</devlist> fails.

ATA disks behind a SAS HBA, C<da> ones whose inquiry vendor is C<ATA>,
only have 4 characters of it there, as SCSI inquiry has no room for
more, so C<camcontrol identify> is asked for the whole of it, falling
back to the 4.

Takes the array ref from L</devlist>, else runs it.

    disk_firmware();    # { ada0 => 'RVT04B6Q', da0 => 'TN03', nda0 => '2B2QEXM7' }

=cut

sub disk_firmware {
	my $devlist = @_ ? $_[0] : devlist();
	return undef if !defined($devlist);

	my %firmware;
	foreach my $bus ( @{$devlist} ) {
		foreach my $name ( sort( keys( %{ $bus->{inquiries} // {} } ) ) ) {
			next if $name !~ /\A(?:ada|da|nda)[0-9]+\z/;
			my @words = split( /\s+/, $bus->{inquiries}{$name} );
			next if @words < 2;
			$firmware{$name} = $words[-1];
			if ( $name =~ /\Ada/ && $words[0] eq 'ATA' ) {
				my $identified
					= parse_identify_firmware(
						System::InvAndConf::Util::run_command( 'camcontrol', 'identify', $name ) );
				$firmware{$name} = $identified if defined($identified);
			}
		} ## end foreach my $name ( sort( keys( %{ $bus->{inquiries...}})))
	} ## end foreach my $bus ( @{$devlist} )

	return \%firmware;
} ## end sub disk_firmware

=head2 parse_identify_firmware

Takes C<camcontrol identify> output and returns its C<firmware revision>,
or undef.

    parse_identify_firmware("device model          Samsung SSD 860 EVO 500GB\nfirmware revision     RVT04B6Q\n");
    # 'RVT04B6Q'

=cut

sub parse_identify_firmware {
	my ($text) = @_;

	return $1 if ( $text // '' ) =~ /^firmware revision\s+(\S.*?)\s*$/m;

	return undef;
}

=head2 parse_devlist

Parses C<camcontrol devlist -v> output into an array ref of hash refs,
one per bus, of...

- bus :: Such as C<scbus0>.

- sim :: The driver it is on, such as C<mpr0>.

- sim_bus :: Which of the driver's buses it is, such as 0 for
C<bus 0>.

- devices :: The device names on it, other than pass ones.

- inquiries :: Those names to the inquiry string between C<< < >> and
C<< > >>, the vendor, model, and revision.

- addresses :: Those names to hash refs of their C<target> and C<lun>.

    parse_devlist("scbus0 on mpr0 bus 0:\n<ATA ST4000NM0035 TN03>  at scbus0 target 0 lun 0 (pass0,da0)\n");
    # [ { bus => 'scbus0', sim => 'mpr0', sim_bus => 0, devices => ['da0'],
    #     inquiries => { da0 => 'ATA ST4000NM0035 TN03' }, addresses => { da0 => { target => 0, lun => 0 } } } ]

=cut

sub parse_devlist {
	my ($text) = @_;

	my @buses;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		# A bus line looks like "scbus0 on mpr0 bus 0:".
		if ( $line =~ /\A(scbus-?[0-9]+)\s+on\s+(\S+)\s+bus\s*([0-9]+)?/ ) {
			my $bus_name = $1;
			my $sim      = $2;
			push(
				@buses,
				{
					bus       => $bus_name,
					sim       => $sim,
					sim_bus   => ( defined($3) ? $3 + 0 : undef ),
					devices   => [],
					inquiries => {},
					addresses => {}
				}
			);
			next;
		} ## end if ( $line =~ /\A(scbus-?[0-9]+)\s+on\s+(\S+)\s+bus\s*([0-9]+)?/)

		# Device lines belong to the last bus line seen, and look like
		# "<ATA ST4000NM0035 TN03>  at scbus0 target 0 lun 0 (pass0,da0)".
		next if !defined( $buses[-1] );
		my $current_bus = $buses[-1];
		if ( $line =~ /\bat\s+\Q$current_bus->{bus}\E\b.*\(([^)]*)\)\s*\z/ ) {
			my $device_list = $1;
			my $inquiry;
			$inquiry = $1 if $line =~ /\A<([^>]*)>/;
			my ( $target, $lun ) = $line =~ /\btarget\s+([0-9]+)\s+lun\s+([0-9]+)\b/ ? ( $1 + 0, $2 + 0 ) : ();
			foreach my $device_name ( split( /,/, $device_list ) ) {
				next if $device_name eq '';
				next if $device_name =~ /\Apass[0-9]+\z/;
				push( @{ $current_bus->{devices} }, $device_name );
				if ( defined($inquiry) && $inquiry ne '' ) {
					$current_bus->{inquiries}{$device_name} = $inquiry;
				}
				if ( defined($target) ) {
					$current_bus->{addresses}{$device_name} = { target => $target, lun => $lun };
				}
			} ## end foreach my $device_name ( split( /,/, $device_list...))
		} ## end if ( $line =~ /\bat\s+\Q$current_bus->{bus}\E\b.*\(([^)]*)\)\s*\z/(([(])))
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return \@buses;
} ## end sub parse_devlist

1;
