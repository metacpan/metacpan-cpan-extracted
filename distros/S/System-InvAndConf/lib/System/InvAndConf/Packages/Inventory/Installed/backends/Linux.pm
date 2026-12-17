package System::InvAndConf::Packages::Inventory::Installed::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);

=head1 NAME

System::InvAndConf::Packages::Inventory::Installed::backends::Linux - installed packages of an unknown Linux family

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Used when the family is not known or has no backend of its own, so
there is no telling what manages its packages.

=head1 METHODS

=head2 collect

Returns undef.

=cut

sub collect {
	return undef;
}

1;
