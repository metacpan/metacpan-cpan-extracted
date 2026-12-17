package System::InvAndConf::USB::Inventory::USB;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Type';

=head1 NAME

System::InvAndConf::USB::Inventory::USB - USB devices

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::USB::Inventory::USB;

    my $devices = System::InvAndConf::USB::Inventory::USB->collect;

=head1 DESCRIPTION

Collects an array ref of USB devices, minus root hubs, as hash refs. USB
descriptors are usually only readable by root.

- name :: The device name, such as C<1-2> on Linux or C<ugen0.2> on
FreeBSD.

- port_path :: The stable port path, such as C<1-2.4>, on Linux.
FreeBSD has none.

- vendor_id, product_id :: Four lower case hex digits.

- manufacturer, product, serial :: The string descriptors.

- usb_version :: Such as C<2.00>.

- speed :: Such as C<480Mbps>.

- class :: The device class, two hex digits.

- raw :: Hash ref of extras, such as C<busnum>, C<devnum>, and
C<driver> on Linux, and C<bus> and C<mode> on FreeBSD.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::USB::Inventory::USB::backends::FreeBSD>

- Linux :: L<System::InvAndConf::USB::Inventory::USB::backends::Linux>

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Type/collect>.

=cut

1;
