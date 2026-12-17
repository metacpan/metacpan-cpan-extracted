package System::InvAndConf::Packages::Inventory::Updates::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);

=head1 NAME

System::InvAndConf::Packages::Inventory::Updates::backends::Linux - pending updates of an unknown Linux family

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Used when the family is not known or has no backend of its own, such as
Gentoo, where working out what is pending means resolving all of
@world, too slow to do routinely.

=head1 METHODS

=head2 collect

Returns undef.

=cut

sub collect {
	return undef;
}

1;
