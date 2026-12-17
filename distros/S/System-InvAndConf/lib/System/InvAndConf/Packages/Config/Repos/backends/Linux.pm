package System::InvAndConf::Packages::Config::Repos::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English     qw(-no_match_vars);
use File::Slurp qw(read_file);

=head1 NAME

System::InvAndConf::Packages::Config::Repos::backends::Linux - repo management of an unknown Linux family

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Used when the family is not known, or can not have its repos managed,
Arch and Gentoo, so nothing can be. It is also the parent of the distro
backends, which inherit the defaults of the methods here and override
what they need.

The step methods take C<name>, C<repo>, the repo of that name from
L<System::InvAndConf::Packages::Inventory::Repos> or undef, C<fs_root>, the path the target's
files are under, and C<facts>, from
L<System::InvAndConf::Packages::Config::Repos/facts>, and return a list of steps as
in L<System::InvAndConf::Packages::Config::Repos/plan>. A step may have
C<after_write>, a path, to be left out if that path is not being
written. Paths in steps include C<fs_root>, but those written into
configs do not.

=head1 METHODS

=head2 can_manage

Returns 1 if this backend can change repos. 0 here.

=cut

sub can_manage {
	return 0;
}

=head2 key_kind

Returns the kind of key taken, C<pgp> or C<pem>, as from
L<System::InvAndConf::Packages::Config::Repos/key_kind>. C<pgp> here.

=cut

sub key_kind {
	return 'pgp';
}

=head2 url_types

Returns the list of URL types taken. C<baseurl> here.

=cut

sub url_types {
	return ('baseurl');
}

=head2 check_add

Dies if the cleaned up options of an add can not be used here. Takes a
hash ref of C<url>, C<url_type>, C<key>, C<key_name>, C<unsigned>,
C<suites>, C<components>, and C<priority>. Here, refuses C<suites>,
C<components>, and C<key_name>.

=cut

sub check_add {
	my ( $class, $add ) = @_;

	if ( defined( $add->{suites}[0] ) || defined( $add->{components}[0] ) ) {
		die("suites and components are only for apt\n");
	}
	die("key_name is only for apk\n") if defined( $add->{key_name} );

	return;
} ## end sub check_add

=head2 add_steps

Returns the steps to add or update a repo. Also takes what
L</check_add> does. Dies here.

=cut

sub add_steps {
	die("managing repos is not supported for this family\n");
}

=head2 remove_steps

Returns the steps to remove a repo added before. Dies here.

=cut

sub remove_steps {
	die("managing repos is not supported for this family\n");
}

=head2 toggle_steps

Returns the steps to enable a repo, or with C<enable> 0, disable it.
Dies here.

=cut

sub toggle_steps {
	die("managing repos is not supported for this family\n");
}

=head2 read_original

Returns the contents of a file to be edited, dying if it can not be
read.

    my $text = System::InvAndConf::Packages::Config::Repos::backends::Linux->read_original('/etc/apk/repositories');

=cut

sub read_original {
	my ( $class, $path ) = @_;

	my $text = read_file( $path, err_mode => 'quiet' );
	if ( !defined($text) ) {
		die( 'could not read ' . $path . ': ' . $OS_ERROR . "\n" );
	}

	return $text;
} ## end sub read_original

1;
