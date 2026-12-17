package System::InvAndConf::PCI::Inventory::PCI::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                 qw(-no_match_vars);
use System::InvAndConf::Util                qw();
use System::InvAndConf::Sysctl              qw();
use System::InvAndConf::PCI::Inventory::PCI qw();

=head1 NAME

System::InvAndConf::PCI::Inventory::PCI::backends::FreeBSD - FreeBSD PCI devices

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

C<pciconf -lvc>, the C<c> giving the capabilities. The PCIe link comes
from the C<link x4(x8) speed 8.0(8.0)> line of its PCI-Express
capability, see L<System::InvAndConf::PCI::Inventory::PCI/link_fields>,
and the VFs from the C<N VFs configured out of M supported> line of its
SR-IOV one.

pciconf does not say which physical function a VF belongs to, so that
is worked out from the physical function's C<First VF RID Offset> and
C<VF RID Stride>, kept in C<raw> as C<vf_rid_offset> and
C<vf_rid_stride>. The NUMA node is the C<%domain> sysctl of the device's
unit, such as C<dev.em.0.%domain>, so it is undef for a device without a
driver. In a jail pciconf needs C</dev/pci> forwarded to it. If it fails
there, the device was not forwarded and there is nothing to see, see
L<System::InvAndConf::Sysctl/jail_hidden>.

=head1 METHODS

=head2 collect

Returns an array ref of PCI device items, empty in a jail pciconf fails
in, or undef if pciconf fails elsewhere or can not be run. The
C<numa_node> of each is filled in from the C<dev> sysctls.

=cut

sub collect {
	my ( $output, $exit ) = System::InvAndConf::Util::run_command_status( 'pciconf', '-lvc' );
	return []    if System::InvAndConf::Sysctl::jail_hidden($exit);
	return undef if !defined($output) || $exit != 0;

	my $devices = parse_pciconf($output);
	# The NUMA domain is by the unit's sysctls, such as dev.em.0.%domain, only
	# on a kernel with more than one memory domain allowed.
	if ( grep { defined( $_->{driver} ) } @{$devices} ) {
		my $dev_sysctls = System::InvAndConf::Sysctl::sysctl_tree('dev') // {};
		foreach my $device ( @{$devices} ) {
			next if !defined( $device->{driver} ) || $device->{raw}{device} !~ /\A(.*?)([0-9]+)\z/;
			my $domain = $dev_sysctls->{ 'dev.' . $1 . '.' . $2 . '.%domain' };
			$device->{numa_node} = $domain + 0 if defined($domain) && $domain =~ /\A[0-9]+\z/;
		}
	}

	return $devices;
} ## end sub collect

=head2 parse_pciconf

Parses C<pciconf -lvc>, or C<pciconf -lv>, output into PCI device
items. Handles both the current C<vendor=/device=> format and the older
C<chip=/card=> one. The class name is the subclass if there is one,
else the class.

    my $devices = parse_pciconf($text);
    # [ { address => '0000:00:1f.6', vendor_id => '8086', device_id => '15bc', driver => 'em', ... } ]

=cut

sub parse_pciconf {
	my ($text) = @_;

	# The pciconf -lv names for the detail lines, and the keys they go in.
	my %pciconf_field_names = (
		vendor   => 'vendor_name',
		device   => 'device_name',
		class    => 'class',
		subclass => 'subclass',
	);

	my @devices;
	my $device;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		# Such as "em0@pci0:0:31:6: class=0x020000 rev=0x10 hdr=0x00 vendor=0x8086 device=0x15bc ...".
		if ( $line =~ /\A(\S+?)\@pci([0-9]+):([0-9]+):([0-9]+):([0-9]+):\s+(.*)\z/ ) {
			my $unit     = $1;
			my $domain   = $2;
			my $bus      = $3;
			my $slot     = $4;
			my $function = $5;
			my $rest     = $6;
			my %fields;
			while ( $rest =~ /(\w+)=(0x[0-9a-f]+)/gi ) {
				my $field_name  = $1;
				my $field_value = $2;
				$fields{$field_name} = $field_value;
			}
			$device = {
				address           => System::InvAndConf::Sysctl::pci_address( $domain, $bus, $slot, $function ),
				class_code        => _hex_digits( $fields{class}, 6 ),
				revision          => _hex_digits( $fields{rev},   2 ),
				driver            => undef,
				iommu_group       => undef,
				physical_slot     => undef,
				sriov_total_vfs   => undef,
				sriov_vfs         => undef,
				physical_function => undef,
				numa_node         => undef,
				raw               => { device => $unit },
				%{ System::InvAndConf::PCI::Inventory::PCI::link_fields() },
			};
			# Units without a driver attached are none0, none1, and so on.
			if ( $unit !~ /\Anone[0-9]+\z/ && $unit =~ /\A(.*?)[0-9]+\z/ ) {
				$device->{driver} = $1;
			}
			if ( defined( $fields{vendor} ) ) {
				$device->{vendor_id}    = _hex_digits( $fields{vendor},    4 );
				$device->{device_id}    = _hex_digits( $fields{device},    4 );
				$device->{subvendor_id} = _hex_digits( $fields{subvendor}, 4 );
				$device->{subdevice_id} = _hex_digits( $fields{subdevice}, 4 );
			} elsif ( defined( $fields{chip} ) ) {
				my $chip = hex( $fields{chip} );
				my $card = hex( $fields{card} // '0' );
				$device->{vendor_id}    = sprintf( '%04x', $chip & 0xffff );
				$device->{device_id}    = sprintf( '%04x', $chip >> 16 );
				$device->{subvendor_id} = sprintf( '%04x', $card & 0xffff );
				$device->{subdevice_id} = sprintf( '%04x', $card >> 16 );
			}
			push( @devices, $device );
			next;
		} ## end if ( $line =~ /\A(\S+?)\@pci([0-9]+):([0-9]+):([0-9]+):([0-9]+):\s+(.*)\z/)

		# Detail lines, such as "    vendor     = 'Intel Corporation'", belong
		# to the last device line.
		next if !defined($device);
		# Such as "                 link x4(x8) speed 8.0(8.0) ASPM disabled(L0s/L1)".
		if ( $line =~ /\A\s+link x([0-9]+)\(x([0-9]+)\) speed ([0-9.]+)\(([0-9.]+)\)/ ) {
			my ( $width, $width_max, $speed, $speed_max ) = ( $1, $2, $3, $4 );
			%{$device} = (
				%{$device},
				%{
					System::InvAndConf::PCI::Inventory::PCI::link_fields(
						$speed + 0,
						$speed_max + 0,
						$width + 0,
						$width_max + 0
					)
				}
			);
			next;
		} ## end if ( $line =~ /\A\s+link x([0-9]+)\(x([0-9]+)\) speed ([0-9.]+)\(([0-9.]+)\)/)
		# Under its SR-IOV ecap, such as "  4 VFs configured out of 64 supported"
		# and "  First VF RID Offset 0x0080, VF RID Stride 0x0002".
		if ( $line =~ /\A\s+([0-9]+) VFs configured out of ([0-9]+) supported/ ) {
			$device->{sriov_vfs}       = $1 + 0;
			$device->{sriov_total_vfs} = $2 + 0;
			next;
		}
		if ( $line =~ /\A\s+First VF RID Offset 0x([0-9a-f]+), VF RID Stride 0x([0-9a-f]+)/i ) {
			$device->{raw}{vf_rid_offset} = hex($1);
			$device->{raw}{vf_rid_stride} = hex($2);
			next;
		}
		if ( $line =~ /\A\s+(vendor|device|class|subclass)\s+=\s+'?(.*?)'?\s*\z/ ) {
			my $pciconf_field = $1;
			my $value         = $2;
			$device->{ $pciconf_field_names{$pciconf_field} } = $value;
		}
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	foreach my $item (@devices) {
		my $class    = delete( $item->{class} );
		my $subclass = delete( $item->{subclass} );
		$item->{class_name} = $subclass // $class;
	}

	# pciconf does not say which physical function a VF is of, but its
	# routing ID, the bus, slot, and function as 16 bits, is the physical
	# function's plus the RID offset, then the stride for each VF after the
	# first.
	my %device_at = map { $_->{address} => $_ } @devices;
	foreach my $physical_function (@devices) {
		my $offset = $physical_function->{raw}{vf_rid_offset};
		my $stride = $physical_function->{raw}{vf_rid_stride};
		next if !$physical_function->{sriov_vfs} || !defined($offset) || !defined($stride);
		my ( $domain, $bus, $slot, $function )
			= $physical_function->{address} =~ /\A([0-9a-f]+):([0-9a-f]+):([0-9a-f]+)\.([0-9a-f])\z/;
		my $routing_id = ( hex($bus) << 8 ) | ( hex($slot) << 3 ) | hex($function);
		foreach my $vf_number ( 0 .. $physical_function->{sriov_vfs} - 1 ) {
			my $vf_routing_id = $routing_id + $offset + $vf_number * $stride;
			my $vf_address    = System::InvAndConf::Sysctl::pci_address(
				hex($domain),
				$vf_routing_id >> 8,
				( $vf_routing_id >> 3 ) & 0x1f,
				$vf_routing_id & 0x7
			);
			next if !$device_at{$vf_address};
			$device_at{$vf_address}{physical_function} = $physical_function->{address};
		} ## end foreach my $vf_number ( 0 .. $physical_function...)
	} ## end foreach my $physical_function (@devices)

	return \@devices;
} ## end sub parse_pciconf

# _hex_digits
#
# Turns a 0x prefixed hex value into lower case hex digits padded to a
# width.
#
# Args...
#   - value :: The value, such as '0x020000', may be undef.
#   - width :: Digits to pad to.
#
# Returns the digits, or undef.
#
# Example...
#   _hex_digits( '0x8086', 4 );    # '8086'
#   _hex_digits( '0x4', 2 );       # '04'
sub _hex_digits {
	my ( $value, $width ) = @_;

	return undef if !defined($value);

	return sprintf( '%0' . $width . 'x', hex($value) );
}

1;
