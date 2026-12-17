package System::InvAndConf::Packages::Inventory::Repos::backends::Linux::Arch;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Inventory::Repos::backends::Linux';
use File::Slurp qw(read_file);

=head1 NAME

System::InvAndConf::Packages::Inventory::Repos::backends::Linux::Arch - pacman repos

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

The repo sections of C</etc/pacman.conf>, for the host or a root, all
enabled, as a commented out section is not read. The URL is the first
C<Server>, or the first in the first file C<Include>d, which goes in
C<extra> as C<include>. A C<SigLevel> of C<Never>, in the section or
else C<[options]>, is unsigned.

=head1 METHODS

=head2 collect

Returns an array ref as from L<System::InvAndConf::Packages::Inventory::Repos>, or undef if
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

	return parse_pacman_conf( $text, $root );
} ## end sub collect

=head2 parse_pacman_conf

Parses pacman.conf, reading C<Include>d files under the root given,
an empty string for the host. Returns an array ref as from
L<System::InvAndConf::Packages::Inventory::Repos>, or undef if given undef.

    parse_pacman_conf( "[core]\nInclude = /etc/pacman.d/mirrorlist\n", '' );
    # [ { name => 'core', url => 'https://geo.mirror.pkgbuild.com/$repo/os/$arch', enabled => 1, signed => 1,
    #     key => undef, priority => undef, file => '/etc/pacman.conf', managed => 0,
    #     extra => { include => '/etc/pacman.d/mirrorlist' } } ]
    # url being the mirrorlist's first Server, undef if it has none or can not be read

=cut

sub parse_pacman_conf {
	my ( $text, $root ) = @_;

	return undef if !defined($text);

	# Repo sections in order, the settings in [options] going to $options.
	my @sections;
	my $section;
	my %options;
	foreach my $line ( split( /\n/, $text ) ) {
		$line =~ s/#.*\z//;
		if ( $line =~ /\A\s*\[\s*([^\]]+?)\s*\]/ ) {
			my $section_name = $1;
			if ( $section_name eq 'options' ) {
				$section = \%options;
			} else {
				$section = { name => $section_name };
				push( @sections, $section );
			}
		} elsif ( defined($section) && $line =~ /\A\s*(Server|Include|SigLevel)\s*=\s*(.*?)\s*\z/ ) {
			my $setting_name  = $1;
			my $setting_value = $2;
			# the first one wins
			if ( !defined( $section->{$setting_name} ) ) {
				$section->{$setting_name} = $setting_value;
			}
		}
	} ## end foreach my $line ( split( /\n/, $text ) )

	my @repos;
	foreach my $section (@sections) {
		my %repo = (
			name     => $section->{name},
			url      => $section->{Server},
			enabled  => 1,
			signed   => 1,
			key      => undef,
			priority => undef,
			file     => '/etc/pacman.conf',
			managed  => 0,
			extra    => {},
		);
		if ( defined( $section->{Include} ) ) {
			$repo{extra}{include} = $section->{Include};
			if ( !defined( $repo{url} ) ) {
				my $included = read_file( $root . $section->{Include}, err_mode => 'quiet' ) // '';
				if ( $included =~ /^\s*Server\s*=\s*(\S+)/m ) {
					my $included_server = $1;
					$repo{url} = $included_server;
				}
			}
		} ## end if ( defined( $section->{Include} ) )
		# a repo's own SigLevel, else the one in [options]
		my $level = '';
		if ( defined( $section->{SigLevel} ) ) {
			$level = $section->{SigLevel};
		} elsif ( defined( $options{SigLevel} ) ) {
			$level = $options{SigLevel};
		}
		if ( $level =~ /\bNever\b/ ) {
			$repo{signed} = 0;
		}

		push( @repos, \%repo );
	} ## end foreach my $section (@sections)

	return \@repos;
} ## end sub parse_pacman_conf

1;
