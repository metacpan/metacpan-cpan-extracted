package System::InvAndConf::Host::Inventory::Host::backends::Linux::Debian;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Host::Inventory::Host::backends::Linux';
use System::InvAndConf::OSRelease qw();
use System::InvAndConf::Util      qw();

=head1 NAME

System::InvAndConf::Host::Inventory::Host::backends::Linux::Debian - Debian and derivatives host facts

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Files Debian and Ubuntu create when a reboot is needed.
our @REBOOT_REQUIRED_FILES = ( '/run/reboot-required', '/var/run/reboot-required' );

=head1 DESCRIPTION

Same as L<System::InvAndConf::Host::Inventory::Host::backends::Linux>, other than
L</reboot_required>.

=head1 METHODS

=head2 reboot_required

1 if C</run/reboot-required> exists. Ubuntu and its derivatives always
create it, so it missing means no reboot is needed there. Plain Debian
only does with some packages installed, so the kernel check is used
when it is missing.

    my $needed = System::InvAndConf::Host::Inventory::Host::backends::Linux::Debian->reboot_required( { ID => 'ubuntu' } );

=cut

sub reboot_required {
	my ( $class, $release ) = @_;

	return 1 if grep { -e System::InvAndConf::Util::root_path($_) } @REBOOT_REQUIRED_FILES;
	return 0 if System::InvAndConf::OSRelease::is_like( $release, 'ubuntu' );

	return $class->SUPER::reboot_required($release);
}

1;
