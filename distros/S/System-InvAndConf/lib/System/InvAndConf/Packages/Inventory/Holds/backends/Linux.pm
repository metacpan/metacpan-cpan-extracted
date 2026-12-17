package System::InvAndConf::Packages::Inventory::Holds::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);

=head1 NAME

System::InvAndConf::Packages::Inventory::Holds::backends::Linux - holds of a Linux family that can not be listed

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Used for families without holds that can be listed, Alpine, Gentoo, and
unknown ones, and the parent of the distro backends.

=head1 METHODS

=head2 collect

Returns undef.

=cut

sub collect {
	return undef;
}

1;
