package System::InvAndConf::Packages::Inventory::Owners::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);

=head1 NAME

System::InvAndConf::Packages::Inventory::Owners::backends::Linux - Linux families without a way known to find who installed a file

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Used for families without a way known to find who installed a file, such
as Gentoo and unknown ones.

=head1 METHODS

=head2 collect

Returns undef, as it can not be told.

=cut

sub collect {
	return undef;
}

1;
