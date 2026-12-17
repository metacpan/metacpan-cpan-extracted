package System::InvAndConf::USB;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use parent qw(System::InvAndConf::Area);

=head1 NAME

System::InvAndConf::USB - USB devices

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The inventory sections this area gives, by name, see
# System::InvAndConf/Sections.
our %SECTIONS = (
	usb_devices => {
		path   => 'usb.devices',
		find   => ['serial'],
		fields => {
			name         => 'str',
			port_path    => 'str',
			vendor_id    => 'hex',
			product_id   => 'hex',
			manufacturer => 'str',
			product      => 'str',
			serial       => 'str',
			usb_version  => 'str',
			speed        => 'str',
			class        => 'hex',
		},
		key => [ [ 'port_path', [qw(vendor_id product_id serial)], 'name', [qw(vendor_id product_id)] ] ],
	},
);

# The parts of the area, each a key of its tree, with the module that
# collects it, in the order they are collected.
our @PARTS = ( { key => 'devices', module => 'System::InvAndConf::USB::Inventory::USB' }, );

=head1 SYNOPSIS

    use System::InvAndConf::USB;

    my $usb = System::InvAndConf::USB->collect;
    # { devices => [ ... ] }

=head1 DESCRIPTION

The entry point of the USB area, C<usb> in the report of
L<System::InvAndConf/collect>. The area only reads, so has no C<Config>
yet.

The parts are...

- devices :: L<System::InvAndConf::USB::Inventory::USB>, USB devices.

=head1 METHODS

=head2 collect

Inherited from L<System::InvAndConf::Area/collect>, which collects the
parts and returns the area's tree. It takes such options as C<want>
and C<os>.

    my $usb = System::InvAndConf::USB->collect( want => ['usb.devices'] );

=cut

1;
