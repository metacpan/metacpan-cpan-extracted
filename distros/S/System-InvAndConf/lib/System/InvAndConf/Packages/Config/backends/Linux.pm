package System::InvAndConf::Packages::Config::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);

=head1 NAME

System::InvAndConf::Packages::Config::backends::Linux - package management of an unknown Linux family

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Used when the family is not known, so nothing can be managed. It is
also the parent of the distro backends, which inherit the defaults of
the methods here and override what they need.

=head1 METHODS

=head2 can_manage

Returns 1 if this backend can change packages. 0 here.

=cut

sub can_manage {
	return 0;
}

=head2 can_hold

Returns 1 if this backend can hold and unhold packages. 0 here.

=cut

sub can_hold {
	return 0;
}

=head2 facts

Returns a hash ref of what the backend adds to
L<System::InvAndConf::Packages::Config/facts>. Empty here.

=cut

sub facts {
	return {};
}

=head2 check

Dies if the system is in no state to change packages. Takes the facts
and the action. Does nothing here.

=cut

sub check {
	return;
}

=head2 full_only

Returns 1 if the action, with or without a refresh as the flag says, can
only be done as part of a full upgrade. Takes the action and the
refresh flag. 0 here.

=cut

sub full_only {
	return 0;
}

=head2 steps

Returns the list of steps for an action, each a hash ref of C<name>,
C<command>, C<env>, and optionally C<ok_exits> and C<fail_pattern>, a
regexp that fails a step that exited fine if its output matches. Takes
C<action>, C<packages>, C<full>, C<refresh>, C<dry_run>,
C<include_phased>, C<facts>, and C<target>.
For a dry run, the refresh step is still given, as it is listed as not
run, but the rest are built as if it had not been. Dies here.

=cut

sub steps {
	die("no supported package manager found\n");
}

1;
