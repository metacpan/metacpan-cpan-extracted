package System::InvAndConf::Packages::Inventory::Repos::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);

=head1 NAME

System::InvAndConf::Packages::Inventory::Repos::backends::Linux - package repos of an unknown Linux family

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Used when the family is not known, so none can be listed. It is also the
parent of the distro backends.

=head1 METHODS

=head2 collect

Returns undef.

=cut

sub collect {
	return undef;
}

1;
