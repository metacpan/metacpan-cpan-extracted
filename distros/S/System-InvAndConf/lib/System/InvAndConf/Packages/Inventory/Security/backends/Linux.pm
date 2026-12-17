package System::InvAndConf::Packages::Inventory::Security::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                            qw(-no_match_vars);
use System::InvAndConf::Packages::Inventory::Installed qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Security::backends::Linux - native vulnerability checks of a Linux family without one

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Used when the family is not known or has no native way to check, such
as Alpine, so only scanners can. It is also the parent of the distro
backends.

=head1 METHODS

=head2 collect

Returns undef here. In the distro backends, returns a hash ref of
C<items>, the vulnerabilities, and C<source>, or undef if it can not
check. SUSE and Gentoo also give C<db_time>, when their advisories were
last synced.

=cut

sub collect {
	return undef;
}

=head2 installed_versions

Returns a hash ref of the installed package names to versions, from
C<installed> in the options if given, else listed via
L<System::InvAndConf::Packages::Inventory::Installed> for the target.

    my $installed = System::InvAndConf::Packages::Inventory::Security::backends::Linux->installed_versions(%opts);

=cut

sub installed_versions {
	my ( $class, %opts ) = @_;

	my $installed = $opts{installed}
		// System::InvAndConf::Packages::Inventory::Installed->collect( target => $opts{target} );

	return System::InvAndConf::Packages::Inventory::Installed->versions($installed);
}

=head2 newest_mtime

Finds when anything directly in a dir last changed, for how fresh a
vulnerability database is. Returns seconds since the epoch, or undef if
it can not be read.

    System::InvAndConf::Packages::Inventory::Security::backends::Linux->newest_mtime('/var/cache/zypp/raw');

=cut

sub newest_mtime {
	my ( $class, $dir ) = @_;

	return undef if !defined($dir);
	return undef if !-d $dir;
	# stat field 9 is the mtime
	my @dir_stat = stat($dir);
	my $newest   = $dir_stat[9];
	my $dir_handle;
	if ( opendir( $dir_handle, $dir ) ) {
		foreach my $entry ( readdir($dir_handle) ) {
			next if $entry eq '.';
			next if $entry eq '..';
			my @entry_stat = stat( $dir . '/' . $entry );
			my $mtime      = $entry_stat[9];
			if ( defined($mtime) && $mtime > $newest ) {
				$newest = $mtime;
			}
		}
		closedir($dir_handle);
	} ## end if ( opendir( $dir_handle, $dir ) )

	return $newest;
} ## end sub newest_mtime

1;
