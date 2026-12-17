package System::InvAndConf::Packages::Inventory::Installed::backends::Linux::Gentoo;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Inventory::Installed::backends::Linux';
use File::Slurp              qw(read_file);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Installed::backends::Linux::Gentoo - Gentoo installed packages

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

The Portage database in C</var/db/pkg>, under a root if given, a dir per
C<category/name-version>, so no tools are needed. The C<repository>
file in each is the repo it was built from, such as C<gentoo>.

The world file, C</var/lib/portage/world>, holds the packages asked for
by name, so the rest were only installed as dependencies. The sets in
C</var/lib/portage/world_sets> count as asked for too, for those that
are plain files of atoms in C</etc/portage/sets>, the only kind readable
without Portage.

=head1 METHODS

=head2 collect

Returns an array ref of packages, or undef if the database can not be
read.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $target = $opts{target} // {};
	my $root   = '';
	if ( defined( $target->{root} ) ) {
		$root = $target->{root};
	}

	my $packages = portage_packages( $root . '/var/db/pkg' );
	return undef if !defined($packages);

	add_details( $packages, world_atoms($root) );

	return $packages;
} ## end sub collect

=head2 portage_packages

Lists the packages in a Portage database dir, with names as
C<category/name>, the arch from each one's C<CHOST>, and the repo from
its C<repository>. C<automatic> is undef until L</add_details> fills it
in. Returns an array ref of packages, or undef if it can not be read.

    portage_packages('/var/db/pkg');
    # [ { name => 'dev-libs/openssl', version => '3.0.13-r2', arch => 'x86_64-pc-linux-gnu', origin => undef,
    #     manager => 'portage', repo => 'gentoo', automatic => undef } ]

=cut

sub portage_packages {
	my ($dir) = @_;

	my $categories;
	if ( !opendir( $categories, $dir ) ) {
		return undef;
	}
	my @category_names = sort( readdir($categories) );
	closedir($categories);
	my @packages;
	foreach my $category (@category_names) {
		next if $category =~ /\A\./;
		next if !-d "$dir/$category";
		my $entries;
		if ( !opendir( $entries, "$dir/$category" ) ) {
			next;
		}
		my @entry_names = sort( readdir($entries) );
		foreach my $entry (@entry_names) {
			next if $entry =~ /\A[.-]/;
			next if $entry !~ /\A(.+?)-([0-9][^-]*(?:-r[0-9]+)?)\z/;
			my $name    = $1;
			my $version = $2;
			my $arch    = System::InvAndConf::Util::read_text("$dir/$category/$entry/CHOST");
			my $repo    = System::InvAndConf::Util::read_text("$dir/$category/$entry/repository");
			push(
				@packages,
				{
					name      => $category . '/' . $name,
					version   => $version,
					arch      => $arch,
					origin    => undef,
					manager   => 'portage',
					repo      => $repo,
					automatic => undef,
				}
			);
		} ## end foreach my $entry (@entry_names)
		closedir($entries);
	} ## end foreach my $category (@category_names)

	return \@packages;
} ## end sub portage_packages

=head2 world_atoms

Reads the world file under a root, C<''> for the host, and the atoms of
the sets C<world_sets> names that are files in C<etc/portage/sets>.
Returns a hash ref as from L</parse_world> of all of them, or undef if
the world file can not be read.

    my $world = world_atoms('');    # { 'app-shells/zsh' => 1, ... }

=cut

sub world_atoms {
	my ($root) = @_;

	my $world = parse_world( scalar( read_file( $root . '/var/lib/portage/world', err_mode => 'quiet' ) ) );
	return undef if !defined($world);

	my $world_sets = read_file( $root . '/var/lib/portage/world_sets', err_mode => 'quiet' );
	if ( defined($world_sets) ) {
		foreach my $set_line ( split( /\n/, $world_sets ) ) {
			next if $set_line !~ /\A\s*\@([A-Za-z0-9_.+-]+)\s*\z/;
			my $set_file = $root . '/etc/portage/sets/' . $1;
			next if !-f $set_file;
			my $set_atoms = parse_world( scalar( read_file( $set_file, err_mode => 'quiet' ) ) );
			next if !defined($set_atoms);
			foreach my $atom ( keys( %{$set_atoms} ) ) {
				$world->{$atom} = 1;
			}
		} ## end foreach my $set_line ( split( /\n/, $world_sets...))
	} ## end if ( defined($world_sets) )

	return $world;
} ## end sub world_atoms

=head2 parse_world

Parses a Portage world or set file, an atom a line, such as
C<app-shells/zsh>, C<dev-lang/python:3.12>, or C<=www-servers/nginx-1.26.2>.
Sets, lines starting with C<@>, are left out. Returns a hash ref of the
C<category/name> of each to 1, or undef if given undef.

    parse_world("app-shells/zsh\ndev-lang/python:3.12\n=www-servers/nginx-1.26.2\n");
    # { 'app-shells/zsh' => 1, 'dev-lang/python' => 1, 'www-servers/nginx' => 1 }

=cut

sub parse_world {
	my ($text) = @_;

	return undef if !defined($text);

	my %atoms;
	foreach my $line ( split( /\n/, $text ) ) {
		$line =~ s/\A\s+|\s+\z//g;
		next if $line eq '' || $line =~ /\A[#\@]/;
		# a version operator in front means a version on the end
		my $has_version = ( $line =~ s/\A[<>=~!]+// );
		$line =~ s/[:\[].*\z//;
		if ($has_version) {
			$line =~ s/-[0-9][^-]*(?:-r[0-9]+)?\*?\z//;
		}
		next if $line !~ m{\A[^/\s]+/[^/\s]+\z};
		$atoms{$line} = 1;
	} ## end foreach my $line ( split( /\n/, $text ) )

	return \%atoms;
} ## end sub parse_world

=head2 add_details

Sets C<automatic> on each of an array ref of packages, 0 for those in a
hash ref as from L</parse_world> and 1 for the rest, or undef for all
if given undef, as when the world file can not be read. Returns
nothing.

    add_details( $packages, { 'app-shells/zsh' => 1 } );

=cut

sub add_details {
	my ( $packages, $world ) = @_;

	foreach my $package ( @{$packages} ) {
		$package->{automatic} = undef;
		if ( defined($world) ) {
			$package->{automatic} = $world->{ $package->{name} } ? 0 : 1;
		}
	}

	return;
} ## end sub add_details

1;
