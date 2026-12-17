package System::InvAndConf::USB::Inventory::USB::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use File::Basename           qw(basename);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::USB::Inventory::USB::backends::Linux - Linux USB devices

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

C</sys/bus/usb/devices/*>, minus interfaces and root hubs.

=head1 METHODS

=head2 collect

Returns an array ref of USB device items.

=cut

sub collect {
	my @devices;
	foreach my $dir ( sort( glob( System::InvAndConf::Util::root_path('/sys/bus/usb/devices/*') ) ) ) {
		my $name = basename($dir);
		# Names with a colon are interfaces, and usbN are the root hubs.
		next if $name =~ /:/;
		next if $name =~ /\Ausb[0-9]+\z/;
		my $read = sub {
			my ($file) = @_;
			return System::InvAndConf::Util::read_text( $dir . '/' . $file );
		};
		my $vendor_id = $read->('idVendor');
		next if !defined($vendor_id);

		my $driver = readlink( $dir . '/driver' );
		my $speed  = $read->('speed');
		my %device = (
			name         => $name,
			port_path    => $name,
			vendor_id    => $vendor_id,
			product_id   => $read->('idProduct'),
			manufacturer => $read->('manufacturer'),
			product      => $read->('product'),
			serial       => $read->('serial'),
			usb_version  => $read->('version'),
			speed        => undef,
			class        => $read->('bDeviceClass'),
			raw          => {
				busnum => $read->('busnum'),
				devnum => $read->('devnum'),
				driver => undef,
			},
		);

		if ( defined($speed) ) {
			$device{speed} = $speed . 'Mbps';
		}
		if ( defined($driver) ) {
			$device{raw}{driver} = basename($driver);
		}
		push( @devices, \%device );
	} ## end foreach my $dir ( sort( glob( System::InvAndConf::Util::root_path...)))

	return \@devices;
} ## end sub collect

1;
