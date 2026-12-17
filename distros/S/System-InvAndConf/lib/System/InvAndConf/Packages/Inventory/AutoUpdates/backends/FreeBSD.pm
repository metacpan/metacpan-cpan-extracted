package System::InvAndConf::Packages::Inventory::AutoUpdates::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                              qw(-no_match_vars);
use System::InvAndConf::Packages::Inventory::AutoUpdates qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::AutoUpdates::backends::FreeBSD - FreeBSD, which has no automatic updates tool

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

FreeBSD has nothing like unattended-upgrades, so nothing is said.

=head1 METHODS

=head2 collect

Returns the hash ref of
L<System::InvAndConf::Packages::Inventory::AutoUpdates/collect> with every field undef
and C<raw> empty.

=cut

sub collect {
	return System::InvAndConf::Packages::Inventory::AutoUpdates::result();
}

1;
