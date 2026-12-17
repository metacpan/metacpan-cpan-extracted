package System::InvAndConf::Packages::Inventory::Owners::backends::Linux::Debian;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                         qw(-no_match_vars);
use System::InvAndConf::Util                        qw();
use System::InvAndConf::Packages::Inventory::Owners qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Owners::backends::Linux::Debian - who installed a file, via dpkg-query

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Uses C<dpkg-query -S>, with C<--admindir> under a root. Paths with glob
characters are left out, as dpkg-query takes them as patterns.

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Packages::Inventory::Owners/collect>.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my @command = ('dpkg-query');
	if ( defined( $opts{target}{root} ) ) {
		push( @command, '--admindir=' . $opts{target}{root} . '/var/lib/dpkg' );
	}
	my @paths = grep { !/[*?\[\\]/ } @{ $opts{paths} };

	return System::InvAndConf::Packages::Inventory::Owners::lookup(
		\@paths,
		sub {
			my ($batch) = @_;
			my ( $output, $exit ) = System::InvAndConf::Util::run_command_status( @command, '-S', @{$batch} );
			# 1 is some not being found.
			return undef if !defined($output) || ( $exit != 0 && $exit != 1 );
			return parse_dpkg_search($output);
		}
	);
} ## end sub collect

=head2 parse_dpkg_search

Parses C<dpkg-query -S> output into a hash ref of paths to the first
package listed, without its architecture. Diversion lines, by a package
or local, are skipped.

    parse_dpkg_search("libssl3t64:amd64: /usr/lib/x86_64-linux-gnu/libssl.so.3\n");
    # { '/usr/lib/x86_64-linux-gnu/libssl.so.3' => 'libssl3t64' }

=cut

sub parse_dpkg_search {
	my ($output) = @_;

	my %found;
	foreach my $line ( split( /\n/, $output // '' ) ) {
		# diversion lines, "diversion by PACKAGE from: /path" and "... to: /path",
		# or for one made with dpkg-divert --local, "local diversion from: /path"
		# and "local diversion to: /path"
		next if $line =~ /\A(?:diversion by \S+|local diversion) (?:from|to): /;
		# Such as "libc6:amd64, libc6:i386: /path", one or more packages.
		next if $line !~ /\A(.+?): (\/.*)\z/;
		my ( $packages, $path ) = ( $1, $2 );
		my $package = ( split( /,\s*/, $packages ) )[0];
		$package =~ s/:.*//;
		$found{$path} //= $package;
	} ## end foreach my $line ( split( /\n/, $output // '' ))

	return \%found;
} ## end sub parse_dpkg_search

1;
