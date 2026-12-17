package System::InvAndConf::Host::Inventory::Host::backends::Linux::SUSE;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Host::Inventory::Host::backends::Linux';
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Host::Inventory::Host::backends::Linux::SUSE - SUSE and openSUSE host facts

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Same as L<System::InvAndConf::Host::Inventory::Host::backends::Linux>, other than
L</reboot_required>.

=head1 METHODS

=head2 reboot_required

Uses C<zypper needs-rebooting>, which exits 102 if a reboot is needed
and 0 if not, falling back to the kernel check for anything else.

    my $needed = System::InvAndConf::Host::Inventory::Host::backends::Linux::SUSE->reboot_required($release);

=cut

sub reboot_required {
	my ( $class, $release ) = @_;

	if ( defined( System::InvAndConf::Util::find_in_path('zypper') ) ) {
		my @zypper_status
			= System::InvAndConf::Util::run_command_status( 'zypper', '--non-interactive', 'needs-rebooting' );
		my $exit = $zypper_status[1];
		return 1 if $exit == 102;
		return 0 if $exit == 0;
	}

	return $class->SUPER::reboot_required($release);
} ## end sub reboot_required

1;
