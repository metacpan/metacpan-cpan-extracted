package System::InvAndConf::Packages::Inventory::Repos::backends::Linux::Gentoo;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Inventory::Repos::backends::Linux';
use System::InvAndConf::Packages::Inventory::Repos qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Repos::backends::Linux::Gentoo - Portage repos

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Portage's own defaults, overridden by /etc/portage/repos.conf.
our $DEFAULTS = '/usr/share/portage/config/repos.conf';

=head1 DESCRIPTION

The repos of C</usr/share/portage/config/repos.conf>, overridden by
C</etc/portage/repos.conf>, a file or the C<.conf> files of a dir, for
the host or a root, all enabled. The URL is C<sync-uri>. A repo is
signed if any C<sync-*-verify-*> setting is on, unsigned if it syncs
without one, and undef if it does not sync. The key is
C<sync-openpgp-key-path>. C<extra> has C<location> and C<sync_type> if
set.

=head1 METHODS

=head2 collect

Returns an array ref as from L<System::InvAndConf::Packages::Inventory::Repos>, or undef if
neither config is there.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $target = $opts{target} // {};
	my $root   = '';
	if ( defined( $target->{root} ) ) {
		$root = $target->{root};
	}
	my @files;
	# repos.conf may be a single file, or a dir handled below
	foreach my $possible_file ( $root . $DEFAULTS, $root . '/etc/portage/repos.conf' ) {
		if ( -f $possible_file ) {
			push( @files, $possible_file );
		}
	}
	push( @files,
		System::InvAndConf::Packages::Inventory::Repos->files_in( $root . '/etc/portage/repos.conf', qr/\.conf\z/ )
	);
	return undef if !defined( $files[0] );

	# Later files override earlier ones, key by key.
	my %repos;
	my %files;
	foreach my $path (@files) {
		my $ini = System::InvAndConf::Packages::Inventory::Repos->read_ini($path);
		next if !defined($ini);
		foreach my $name ( keys( %{$ini} ) ) {
			next if $name eq 'DEFAULT';
			# Config::Tiny keeps anything before the first section under _.
			next if $name eq '_';
			if ( !defined( $repos{$name} ) ) {
				$repos{$name} = {};
			}
			foreach my $key ( keys( %{ $ini->{$name} } ) ) {
				$repos{$name}{$key} = $ini->{$name}{$key};
			}
			$files{$name} = substr( $path, length($root) );
		} ## end foreach my $name ( keys( %{$ini} ) )
	} ## end foreach my $path (@files)

	my @repos;
	foreach my $name ( sort( keys(%repos) ) ) {
		my $values = $repos{$name};

		my %repo = (
			name     => $name,
			url      => $values->{'sync-uri'},
			enabled  => 1,
			signed   => undef,
			key      => $values->{'sync-openpgp-key-path'},
			priority => System::InvAndConf::Packages::Inventory::Repos->to_int( $values->{priority} ),
			file     => $files{$name},
			managed  => 0,
			extra    => {},
		);
		# any sync-*verify* setting turned on means it is checked
		my $verified = 0;
		foreach my $key ( keys( %{$values} ) ) {
			next if $key !~ /\Async-.*verify/;
			if ( System::InvAndConf::Packages::Inventory::Repos->is_true( $values->{$key}, 0 ) ) {
				$verified = 1;
			}
		}
		if ($verified) {
			$repo{signed} = 1;
		} elsif ( defined( $values->{'sync-type'} ) ) {
			$repo{signed} = 0;
		}
		if ( defined( $values->{location} ) ) {
			$repo{extra}{location} = $values->{location};
		}
		if ( defined( $values->{'sync-type'} ) ) {
			$repo{extra}{sync_type} = $values->{'sync-type'};
		}

		push( @repos, \%repo );
	} ## end foreach my $name ( sort( keys(%repos) ) )

	return \@repos;
} ## end sub collect

1;
