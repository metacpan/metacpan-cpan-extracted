package System::InvAndConf::Host::Inventory::Host::backends::Linux::RHEL;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Host::Inventory::Host::backends::Linux';
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Host::Inventory::Host::backends::Linux::RHEL - RHEL and derivatives host facts

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Same as L<System::InvAndConf::Host::Inventory::Host::backends::Linux>, other than
L</reboot_required>.

=head1 METHODS

=head2 reboot_required

Uses C<needs-restarting -r>, or C<dnf needs-restarting -r>, from
dnf-utils or yum-utils, falling back to the kernel check if neither is
there or says something not recognized.

    my $needed = System::InvAndConf::Host::Inventory::Host::backends::Linux::RHEL->reboot_required($release);

=cut

sub reboot_required {
	my ( $class, $release ) = @_;

	foreach my $command ( [ 'needs-restarting', '-r' ], [ 'dnf', 'needs-restarting', '-r' ] ) {
		next if !defined( System::InvAndConf::Util::find_in_path( $command->[0] ) );
		my ($output) = System::InvAndConf::Util::run_command_status( @{$command} );
		my $needed = parse_needs_restarting($output);
		return $needed if defined($needed);
	}

	return $class->SUPER::reboot_required($release);
} ## end sub reboot_required

=head2 parse_needs_restarting

Parses the output of C<needs-restarting -r>. The exit code is not used,
as C<dnf> also exits 1 when the plugin is not installed. Returns 1 if a
reboot is needed, 0 if not, or undef if given undef or the output is
not recognized.

    parse_needs_restarting("Reboot should not be necessary.\n");    # 0

=cut

sub parse_needs_restarting {
	my ($output) = @_;

	return undef if !defined($output);
	return 1     if $output =~ /Reboot is required/i;
	return 0     if $output =~ /Reboot should not be necessary/i;

	return undef;
}

1;
