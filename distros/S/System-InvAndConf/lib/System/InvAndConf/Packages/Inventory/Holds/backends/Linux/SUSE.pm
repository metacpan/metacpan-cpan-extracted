package System::InvAndConf::Packages::Inventory::Holds::backends::Linux::SUSE;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Inventory::Holds::backends::Linux';
use File::Slurp                                    qw(read_file);
use System::InvAndConf::Packages::Inventory::Holds qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Holds::backends::Linux::SUSE - SUSE and openSUSE locked packages

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Reads zypper's locks, C</etc/zypp/locks>, for the host or a root. Only
package locks are holds, so those of patterns, patches, and products are
left out. A lock may be a glob, such as C<kernel-*>, which is listed as
is.

=head1 METHODS

=head2 collect

Returns an array ref of the locked package names, empty if there is no
locks file, or undef if it can not be read.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $target = $opts{target} // {};
	my $root   = '';
	if ( defined( $target->{root} ) ) {
		$root = $target->{root};
	}
	my $file = $root . '/etc/zypp/locks';
	return [] if !-e $file;

	my $text = read_file( $file, err_mode => 'quiet' );

	return parse_locks($text);
} ## end sub collect

=head2 parse_locks

Returns an array ref of the sorted C<solvable_name>s of the package locks
in a zypper locks file, or undef if given undef. A lock without a
C<type> is a package one.

    parse_locks("type: package\nsolvable_name: curl\n\ntype: pattern\nsolvable_name: x11\n");    # ['curl']

=cut

sub parse_locks {
	my ($text) = @_;

	return undef if !defined($text);

	my %held;
	foreach my $block ( split( /\n\s*\n/, $text ) ) {
		# a lock without a type is a package one
		if ( $block =~ /^type:\s*(\S+)/m ) {
			my $lock_type = $1;
			next if $lock_type ne 'package';
		}
		if ( $block =~ /^solvable_name:\s*(\S+)/m ) {
			my $name = $1;
			$held{$name} = 1;
		}
	} ## end foreach my $block ( split( /\n\s*\n/, $text ) )

	return [ sort( keys(%held) ) ];
} ## end sub parse_locks

1;
