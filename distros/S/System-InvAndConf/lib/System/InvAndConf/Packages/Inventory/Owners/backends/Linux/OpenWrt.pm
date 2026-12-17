package System::InvAndConf::Packages::Inventory::Owners::backends::Linux::OpenWrt;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use System::InvAndConf::Util qw();
use System::InvAndConf::Packages::Inventory::Owners qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Owners::backends::Linux::OpenWrt - who installed a file, via apk on OpenWrt

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Uses C<apk info -W>, with C<--root> under a root, as on Alpine, but
splits the package from its version allowing for OpenWrt versions,
such as C<26.288.56989~75a306d> or C<27>, which often lack the C<-rN>.

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Packages::Inventory::Owners/collect>.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $root    = $opts{target}{root} // '';
	my @command = ('apk');
	if ( $root ne '' ) {
		push( @command, '--root', $root );
	}

	return System::InvAndConf::Packages::Inventory::Owners::lookup(
		$opts{paths},
		sub {
			my ($batch) = @_;
			my ( $output, $exit )
				= System::InvAndConf::Util::run_command_status( @command, 'info', '-W', @{$batch} );
			return undef if !defined($output) || $exit < 0;
			return parse_owned_by( $output, $root );
		}
	);
} ## end sub collect

=head2 parse_owned_by

Parses C<apk info -W> output into a hash ref of paths to their packages,
the version taken off, and the root if a path is under it. The version
is the first C<-> followed by a digit after which the rest is a version,
a digit then anything but C<->, and optionally C<-rN>, so
C<kmod-8021q-6.12.112-r1> is C<kmod-8021q>.

    parse_owned_by( "/www/luci-static/resources/luci.js is owned by luci-base-26.288.56989~75a306d\n", '' );
    # { '/www/luci-static/resources/luci.js' => 'luci-base' }

=cut

sub parse_owned_by {
	my ( $output, $root ) = @_;

	my %found;
	foreach my $line ( split( /\n/, $output // '' ) ) {
		next if $line !~ /\A(\/.*) is owned by (\S+?)-[0-9][^-\s]*(?:-r[0-9]+)?\z/;
		my $path    = $1;
		my $package = $2;
		if ( $root ne '' && index( $path, $root . '/' ) == 0 ) {
			$path = substr( $path, length($root) );
		}
		$found{$path} //= $package;
	} ## end foreach my $line ( split( /\n/, $output // '' ) )

	return \%found;
} ## end sub parse_owned_by

1;
