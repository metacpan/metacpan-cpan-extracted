package System::InvAndConf::Packages::Inventory::Repos::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                        qw(-no_match_vars);
use File::Slurp                                    qw(read_file);
use System::InvAndConf::Util                       qw();
use System::InvAndConf::Packages::Inventory::Repos qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Repos::backends::FreeBSD - FreeBSD pkg repos

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where pkg reads repo configs from, in order.
our @CONF_DIRS = ( '/etc/pkg', '/usr/local/etc/pkg/repos' );

=head1 DESCRIPTION

C<pkg -vv>, with C<pkg -j> for a jail and C<pkg -c> for a root, which
gives the repos as pkg sees them, overrides applied. The file is the
last config naming the repo, if the jail's path can be found.

=head1 METHODS

=head2 collect

Returns an array ref as from L<System::InvAndConf::Packages::Inventory::Repos>, or undef if pkg
fails.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $target = $opts{target} // {};
	my @where;
	if ( defined( $target->{jail} ) ) {
		@where = ( '-j', $target->{jail} );
	} elsif ( defined( $target->{root} ) ) {
		@where = ( '-c', $target->{root} );
	}

	my $repos = parse_pkg_config( System::InvAndConf::Util::run_command( 'pkg', @where, '-vv' ) );
	return undef if !defined($repos);

	my $root = System::InvAndConf::Packages::Inventory::Repos->fs_root($target);
	return $repos if !defined($root);

	my %files = conf_files($root);
	foreach my $repo ( @{$repos} ) {
		$repo->{file} = $files{ $repo->{name} };
		my $managed_file
			= $root . $CONF_DIRS[1] . '/' . System::InvAndConf::Util::tool_name() . '-' . $repo->{name} . '.conf';
		if ( -e $managed_file ) {
			$repo->{managed} = 1;
		}
	}

	return $repos;
} ## end sub collect

=head2 parse_pkg_config

Parses the C<Repositories> section of C<pkg -vv>, returning an array ref
as from L<System::InvAndConf::Packages::Inventory::Repos>, without C<file>, or undef if given
undef.

    parse_pkg_config(qq{Repositories:\n  FreeBSD: { \n    url : "pkg+https://pkg.FreeBSD.org/x",\n    enabled : yes,\n  }\n});
    # [ { name => 'FreeBSD', url => 'pkg+https://pkg.FreeBSD.org/x', enabled => 1, ... } ]

=cut

sub parse_pkg_config {
	my ($text) = @_;

	return undef if !defined($text);

	# Each repo's settings, by name, in the order listed.
	my @names;
	my %settings;
	my $in_repos;
	my $current;
	foreach my $line ( split( /\n/, $text ) ) {
		if ( $line =~ /\ARepositories:/ ) {
			$in_repos = 1;
			next;
		}
		next if !$in_repos;
		last if $line =~ /\A\S/;
		if ( $line =~ /\A\s+"?([^\s:"]+)"?\s*:\s*\{/ ) {
			$current = $1;
			push( @names, $current );
			$settings{$current} = {};
		} elsif ( defined($current) && $line =~ /\A\s+([a-z_]+)\s*:\s*"?(.*?)"?\s*,?\s*\z/ ) {
			my $setting_name  = $1;
			my $setting_value = $2;
			$settings{$current}{$setting_name} = $setting_value;
		}
	} ## end foreach my $line ( split( /\n/, $text ) )

	my @repos;
	foreach my $name ( sort(@names) ) {
		my $values = $settings{$name};
		my $type   = lc( $values->{signature_type} // 'none' );

		my %repo = (
			name     => $name,
			url      => $values->{url},
			enabled  => System::InvAndConf::Packages::Inventory::Repos->is_true( $values->{enabled}, 1 ),
			signed   => 1,
			key      => undef,
			priority => System::InvAndConf::Packages::Inventory::Repos->to_int( $values->{priority} ),
			file     => undef,
			managed  => 0,
			extra    => { signature_type => $type },
		);
		if ( $type eq 'none' ) {
			$repo{signed} = 0;
		} elsif ( $type eq 'pubkey' ) {
			$repo{key} = $values->{pubkey};
		} elsif ( $type eq 'fingerprints' ) {
			$repo{key} = $values->{fingerprints};
		}
		if ( defined( $values->{mirror_type} ) ) {
			$repo{extra}{mirror_type} = lc( $values->{mirror_type} );
		}

		push( @repos, \%repo );
	} ## end foreach my $name ( sort(@names) )

	return \@repos;
} ## end sub parse_pkg_config

=head2 conf_files

Returns a hash of repo names to the last config file naming each, the
path not including the root, read from under a root, an empty string for
the host.

    my %files = conf_files('');    # ( FreeBSD => '/etc/pkg/FreeBSD.conf' )

=cut

sub conf_files {
	my ($root) = @_;

	my %files;
	foreach my $dir (@CONF_DIRS) {
		foreach my $path ( System::InvAndConf::Packages::Inventory::Repos->files_in( $root . $dir, qr/\.conf\z/ ) ) {
			my $text = read_file( $path, err_mode => 'quiet' );
			next if !defined($text);
			$text =~ s/#[^\n]*//g;
			while ( $text =~ /^\s*"?([A-Za-z0-9_.\-]+)"?\s*[:=]?\s*\{/mg ) {
				my $repo_name = $1;
				$files{$repo_name} = substr( $path, length($root) );
			}
		}
	} ## end foreach my $dir (@CONF_DIRS)

	return %files;
} ## end sub conf_files

1;
