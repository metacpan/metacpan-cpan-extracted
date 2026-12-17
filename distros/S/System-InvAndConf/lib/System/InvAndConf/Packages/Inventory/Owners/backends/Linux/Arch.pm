package System::InvAndConf::Packages::Inventory::Owners::backends::Linux::Arch;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                         qw(-no_match_vars);
use System::InvAndConf::Util                        qw();
use System::InvAndConf::Packages::Inventory::Owners qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Owners::backends::Linux::Arch - who installed a file, via pacman

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Uses C<pacman -Qo>, with C<--root> and C<--dbpath> under a root, and the
paths under it, as pacman looks the files up on disk.

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Packages::Inventory::Owners/collect>.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $root    = $opts{target}{root} // '';
	my @command = ('pacman');
	if ( $root ne '' ) {
		push( @command, '--root', $root, '--dbpath', $root . '/var/lib/pacman' );
	}

	return System::InvAndConf::Packages::Inventory::Owners::lookup(
		$opts{paths},
		sub {
			my ($batch) = @_;
			my ( $output, $exit )
				= System::InvAndConf::Util::run_command_status( @command, '-Qo', map { $root . $_ } @{$batch} );
			return undef if !defined($output) || $exit < 0;
			return parse_owned_by( $output, $root );
		}
	);
} ## end sub collect

=head2 parse_owned_by

Parses C<pacman -Qo> output into a hash ref of paths to their packages,
taking off the root if a path is under it.

    parse_owned_by( "/usr/bin/nginx is owned by nginx 1.26.2-1\n", '' );    # { '/usr/bin/nginx' => 'nginx' }

=cut

sub parse_owned_by {
	my ( $output, $root ) = @_;

	my %found;
	foreach my $line ( split( /\n/, $output // '' ) ) {
		next if $line !~ /\A(\/.*) is owned by (\S+) \S+\z/;
		my ( $path, $package ) = ( $1, $2 );
		$path = substr( $path, length($root) ) if $root ne '' && index( $path, $root . '/' ) == 0;
		$found{$path} //= $package;
	}

	return \%found;
} ## end sub parse_owned_by

1;
