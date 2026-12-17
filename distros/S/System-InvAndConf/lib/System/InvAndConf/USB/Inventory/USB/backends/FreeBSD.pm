package System::InvAndConf::USB::Inventory::USB::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                    qw(-no_match_vars);
use System::InvAndConf::Util   qw();
use System::InvAndConf::Sysctl qw();

=head1 NAME

System::InvAndConf::USB::Inventory::USB::backends::FreeBSD - FreeBSD USB devices

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

C<usbconfig> and C<usbconfig dump_device_desc>, minus root hubs.
FreeBSD does not give a stable port path, so C<port_path> is undef.

=head1 METHODS

=head2 collect

Returns an array ref of USB device items, empty in a jail usbconfig
fails in, as no USB controller was forwarded to it, see
L<System::InvAndConf::Sysctl/jail_hidden>, or undef if usbconfig fails
elsewhere or can not be run, or lists nothing when not run as root, as it
can not see the devices then.

=cut

sub collect {
	my ( $list, $exit ) = System::InvAndConf::Util::run_command_status('usbconfig');
	return []    if System::InvAndConf::Sysctl::jail_hidden($exit);
	return undef if !defined($list) || $exit != 0;

	my @devices;
	my $entries = parse_usbconfig_list($list);
	# Not root, the /dev/usb nodes can not be opened, so nothing is listed,
	# though usbconfig exits 0. As root a root hub always is.
	return undef if !defined( $entries->[0] ) && $EUID != 0;
	foreach my $entry ( @{$entries} ) {
		next if $entry->{address} == 1;
		my $descriptor = parse_usbconfig_descriptor(
			System::InvAndConf::Util::run_command( 'usbconfig', '-d', $entry->{name}, 'dump_device_desc' ) );
		push(
			@devices,
			{
				name         => $entry->{name},
				port_path    => undef,
				vendor_id    => $descriptor->{idVendor},
				product_id   => $descriptor->{idProduct},
				manufacturer => $descriptor->{iManufacturer},
				product      => $descriptor->{iProduct} // $entry->{description},
				serial       => $descriptor->{iSerialNumber},
				usb_version  => _bcd_version( $descriptor->{bcdUSB} ),
				speed        => $entry->{speed},
				class        => $descriptor->{bDeviceClass},
				raw          => { bus => $entry->{bus}, mode => $entry->{mode} },
			}
		);
	} ## end foreach my $entry ( @{$entries} )

	return \@devices;
} ## end sub collect

=head2 parse_usbconfig_list

Parses C<usbconfig> output into an array ref of hash refs with C<name>,
C<unit>, C<address>, C<description>, C<bus>, C<mode>, and C<speed>.
Address 1 is the root hub.

    parse_usbconfig_list("ugen0.2: <Logitech USB Receiver> at usbus0, cfg=0 md=HOST spd=FULL (12Mbps) pwr=ON (98mA)\n");
    # [ { name => 'ugen0.2', unit => 0, address => 2, description => 'Logitech USB Receiver', bus => 'usbus0',
    #     mode => 'HOST', speed => '12Mbps' } ]

=cut

sub parse_usbconfig_list {
	my ($text) = @_;

	my @entries;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		if ( $line =~ /\A(ugen([0-9]+)\.([0-9]+)):\s+<(.*)>\s+at\s+(usbus[0-9]+),.*?md=(\S+)\s+spd=\S+\s+\((\S+)\)/ ) {
			push(
				@entries,
				{
					name        => $1,
					unit        => $2,
					address     => $3,
					description => $4,
					bus         => $5,
					mode        => $6,
					speed       => $7,
				}
			);
		} ## end if ( $line =~ ...)
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return \@entries;
} ## end sub parse_usbconfig_list

=head2 parse_usbconfig_descriptor

Parses C<usbconfig dump_device_desc> output into a hash ref. String
descriptors, the C<i> fields, give the string, or undef for
C<< <no string> >>. Other fields give the hex value without the 0x.

    parse_usbconfig_descriptor("  idVendor = 0x046d \n  iProduct = 0x0002  <USB Receiver>\n");
    # { idVendor => '046d', iProduct => 'USB Receiver' }

=cut

sub parse_usbconfig_descriptor {
	my ($text) = @_;

	my %descriptor;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		# Such as "  iProduct = 0x0002  <USB Receiver>".
		next if $line !~ /\A\s+(\w+)\s*=\s*0x([0-9a-f]+)\s*(?:<(.*)>)?\s*\z/i;
		my $name   = $1;
		my $value  = lc($2);
		my $string = $3;
		if ( $name =~ /\Ai[A-Z]/ ) {
			$descriptor{$name} = undef;
			if ( defined($string) && $string ne 'no string' ) {
				$descriptor{$name} = $string;
			}
		} elsif ( $name =~ /\A(?:idVendor|idProduct)\z/ ) {
			$descriptor{$name} = sprintf( '%04x', hex($value) );
		} elsif ( $name eq 'bDeviceClass' ) {
			$descriptor{$name} = sprintf( '%02x', hex($value) );
		} else {
			$descriptor{$name} = $value;
		}
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return \%descriptor;
} ## end sub parse_usbconfig_descriptor

# _bcd_version
#
# Turns a BCD USB version, such as '0200', into '2.00', matching Linux.
#
# Args...
#   - bcd :: The hex digits, may be undef.
#
# Returns the version string, or undef.
#
# Example...
#   _bcd_version('0200');    # '2.00'
#   _bcd_version('0310');    # '3.10'
sub _bcd_version {
	my ($bcd) = @_;

	return undef if !defined($bcd);
	return undef if $bcd !~ /\A[0-9a-f]{3,4}\z/;
	$bcd = sprintf( '%04s', $bcd );

	# int() drops the leading zero of the major version, so 02 becomes 2.
	my $major = int( substr( $bcd, 0, 2 ) );
	my $minor = substr( $bcd, 2, 2 );

	return $major . '.' . $minor;
} ## end sub _bcd_version

1;
