package System::InvAndConf::Packages::Inventory::Holds::backends::Linux::Arch;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Inventory::Holds::backends::Linux';
use File::Slurp                                    qw(read_file);
use System::InvAndConf::Packages::Inventory::Holds qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Holds::backends::Linux::Arch - Arch ignored packages

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

The C<IgnorePkg> entries in the C<[options]> section of
C</etc/pacman.conf>, for the host or a root. These can only be read, as
changing them means editing pacman.conf. An entry may be a glob, which
is listed as is. Files it pulls in via C<Include> are not read.

=head1 METHODS

=head2 collect

Returns an array ref of the ignored package names, or undef if
pacman.conf can not be read.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $target = $opts{target} // {};
	my $root   = '';
	if ( defined( $target->{root} ) ) {
		$root = $target->{root};
	}

	my $text = read_file( $root . '/etc/pacman.conf', err_mode => 'quiet' );

	return parse_pacman_conf($text);
} ## end sub collect

=head2 parse_pacman_conf

Returns an array ref of the sorted C<IgnorePkg> names in pacman.conf's
C<[options]> section, or undef if given undef.

    parse_pacman_conf("[options]\nIgnorePkg = linux linux-headers\n#IgnorePkg = zsh\n");
    # [ 'linux', 'linux-headers' ]

=cut

sub parse_pacman_conf {
	my ($text) = @_;

	return undef if !defined($text);

	my %held;
	my $section = '';
	foreach my $line ( split( /\n/, $text ) ) {
		$line =~ s/#.*\z//;
		if ( $line =~ /\A\s*\[\s*([^\]]+?)\s*\]/ ) {
			$section = $1;
		} elsif ( $section eq 'options' && $line =~ /\A\s*IgnorePkg\s*=\s*(.*?)\s*\z/ ) {
			my $ignored = $1;
			foreach my $name ( split( ' ', $ignored ) ) {
				$held{$name} = 1;
			}
		}
	} ## end foreach my $line ( split( /\n/, $text ) )

	return [ sort( keys(%held) ) ];
} ## end sub parse_pacman_conf

1;
