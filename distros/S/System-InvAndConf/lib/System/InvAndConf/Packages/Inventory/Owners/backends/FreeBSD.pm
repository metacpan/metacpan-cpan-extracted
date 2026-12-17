package System::InvAndConf::Packages::Inventory::Owners::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                         qw(-no_match_vars);
use System::InvAndConf::Util                        qw();
use System::InvAndConf::Packages::Inventory::Owners qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Owners::backends::FreeBSD - who installed a file, via pkg which

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Uses C<pkg which>, with C<-j> for a jail or C<-r> for a root. Files of
the base system have no package, unless it was installed with pkgbase.

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Packages::Inventory::Owners/collect>.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my @command = ('pkg');
	if ( defined( $opts{target}{jail} ) ) {
		push( @command, '-j', $opts{target}{jail} );
	} elsif ( defined( $opts{target}{root} ) ) {
		push( @command, '-r', $opts{target}{root} );
	}

	return System::InvAndConf::Packages::Inventory::Owners::lookup(
		$opts{paths},
		sub {
			my ($batch) = @_;
			my ( $output, $exit ) = System::InvAndConf::Util::run_command_status( @command, 'which', @{$batch} );
			return undef if !defined($output) || $exit < 0;
			return parse_pkg_which($output);
		}
	);
} ## end sub collect

=head2 parse_pkg_which

Parses C<pkg which> output into a hash ref of paths to their packages,
the version taken off.

    parse_pkg_which("/usr/local/sbin/nginx was installed by package nginx-1.26.2_1,3\n");
    # { '/usr/local/sbin/nginx' => 'nginx' }

=cut

sub parse_pkg_which {
	my ($output) = @_;

	my %found;
	foreach my $line ( split( /\n/, $output // '' ) ) {
		next if $line !~ /\A(\/.*) was installed by package (\S+)-[^-]+\z/;
		$found{$1} //= $2;
	}

	return \%found;
} ## end sub parse_pkg_which

1;
