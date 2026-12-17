package System::InvAndConf::Packages::Inventory::Repos::backends::Linux::RHEL;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Inventory::Repos::backends::Linux';
use System::InvAndConf::Packages::Inventory::Repos qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Repos::backends::Linux::RHEL - dnf and yum repos

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The main configs, the first found giving the gpgcheck default.
our @MAIN_CONFS = ( '/etc/dnf/dnf.conf', '/etc/yum.conf' );

=head1 DESCRIPTION

The C<.repo> files in C</etc/yum.repos.d>, for the host or a root.
C<gpgcheck> defaults to that of the C<[main]> section of C<dnf.conf>,
or C<yum.conf> without dnf, else off, and priority to 99. C<extra> has
C<url_type>, C<baseurl>, C<mirrorlist>, or C<metalink>, and
C<description>, the repo's C<name>.

=head1 METHODS

=head2 collect

Returns an array ref as from L<System::InvAndConf::Packages::Inventory::Repos>, or undef if
C</etc/yum.repos.d> is not there.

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
		dir      => '/etc/yum.repos.d',
		gpgcheck => main_gpgcheck($root),
		priority => 99,
	);
} ## end sub collect

=head2 main_gpgcheck

Returns 1 if C<gpgcheck> is on in the C<[main]> section of the first
main config found under a root, else 0.

    main_gpgcheck('');    # 1, with gpgcheck=1 in /etc/dnf/dnf.conf

=cut

sub main_gpgcheck {
	my ($root) = @_;

	foreach my $path (@MAIN_CONFS) {
		my $ini = System::InvAndConf::Packages::Inventory::Repos->read_ini( $root . $path );
		next if !defined($ini);
		my $main = $ini->{main} // {};
		if ( defined( $main->{gpgcheck} ) ) {
			return System::InvAndConf::Packages::Inventory::Repos->is_true( $main->{gpgcheck} );
		}
		if ( defined( $main->{pkg_gpgcheck} ) ) {
			return System::InvAndConf::Packages::Inventory::Repos->is_true( $main->{pkg_gpgcheck} );
		}
		return 0;
	} ## end foreach my $path (@MAIN_CONFS)

	return 0;
} ## end sub main_gpgcheck

1;
