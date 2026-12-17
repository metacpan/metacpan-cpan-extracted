package System::InvAndConf::Packages::Inventory::Owners::backends::Linux::SUSE;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Inventory::Owners::backends::Linux::RHEL';

=head1 NAME

System::InvAndConf::Packages::Inventory::Owners::backends::Linux::SUSE - who installed a file, via rpm

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

The same as L<System::InvAndConf::Packages::Inventory::Owners::backends::Linux::RHEL>, as
both use rpm.

=cut

1;
