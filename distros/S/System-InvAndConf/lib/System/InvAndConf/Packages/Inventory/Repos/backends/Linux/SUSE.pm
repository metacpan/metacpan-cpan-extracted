package System::InvAndConf::Packages::Inventory::Repos::backends::Linux::SUSE;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Inventory::Repos::backends::Linux';
use System::InvAndConf::Packages::Inventory::Repos qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Repos::backends::Linux::SUSE - zypper repos

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

The C<.repo> files in C</etc/zypp/repos.d>, for the host or a root.
C<gpgcheck> defaults to on and priority to 99, as zypper's do. C<extra>
has C<url_type>, C<description>, the repo's C<name>, and if set,
C<type> and C<autorefresh>.

=head1 METHODS

=head2 collect

Returns an array ref as from L<System::InvAndConf::Packages::Inventory::Repos>, or undef if
C</etc/zypp/repos.d> is not there.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $target = $opts{target} // {};
	my $root   = '';
	if ( defined( $target->{root} ) ) {
		$root = $target->{root};
	}

	return System::InvAndConf::Packages::Inventory::Repos->rpm_repos(
		root     => $root,
		dir      => '/etc/zypp/repos.d',
		gpgcheck => 1,
		priority => 99,
		extra    => [ 'type', 'autorefresh' ],
	);
} ## end sub collect

1;
