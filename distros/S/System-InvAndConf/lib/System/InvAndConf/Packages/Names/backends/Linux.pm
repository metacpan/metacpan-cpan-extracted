package System::InvAndConf::Packages::Names::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;

=head1 NAME

System::InvAndConf::Packages::Names::backends::Linux - Linux families without naming rules

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

For Linux families System::InvAndConf has no naming rules for. Language
module names can not be resolved, but mapped and plain names still
work. The families with rules subclass this.

=head1 METHODS

=head2 core_is_packaged

Returns 1 if perl's core modules are packages of their own, so a core
module is still installed. 0 here.

=cut

sub core_is_packaged {
	return 0;
}

1;
