package System::InvAndConf::Packages::Inventory::AutoUpdates::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                              qw(-no_match_vars);
use System::InvAndConf::Packages::Inventory::AutoUpdates qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::AutoUpdates::backends::Linux - Linux families without an automatic updates tool known of

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Used for families without an automatic updates tool known of, such as
SUSE, Arch, and unknown ones, so nothing is said, and the parent of the
distro backends.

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
