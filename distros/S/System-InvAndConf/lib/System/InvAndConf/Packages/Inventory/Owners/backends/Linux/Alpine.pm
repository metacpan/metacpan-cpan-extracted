package System::InvAndConf::Packages::Inventory::Owners::backends::Linux::Alpine;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                         qw(-no_match_vars);
use System::InvAndConf::Util                        qw();
use System::InvAndConf::Packages::Inventory::Owners qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Owners::backends::Linux::Alpine - who installed a file, via apk

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Uses C<apk info -W>, with C<--root> under a root.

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
the version taken off, and the root if a path is under it.

    parse_owned_by( "/usr/sbin/nginx is owned by nginx-1.26.2-r0\n", '' );    # { '/usr/sbin/nginx' => 'nginx' }

=cut

sub parse_owned_by {
	my ( $output, $root ) = @_;

	my %found;
	foreach my $line ( split( /\n/, $output // '' ) ) {
		next if $line !~ /\A(\/.*) is owned by (\S+)-[^-]+-r[0-9]+\z/;
		my ( $path, $package ) = ( $1, $2 );
		$path = substr( $path, length($root) ) if $root ne '' && index( $path, $root . '/' ) == 0;
		$found{$path} //= $package;
	}

	return \%found;
} ## end sub parse_owned_by

1;
