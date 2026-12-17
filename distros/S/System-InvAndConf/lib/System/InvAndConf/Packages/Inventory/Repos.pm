package System::InvAndConf::Packages::Inventory::Repos;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Type';
use Config::Tiny;
use File::Basename                       qw(basename);
use File::Slurp                          qw(read_file);
use System::InvAndConf::Util             qw();
use System::InvAndConf::Packages::Target qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Repos - package repositories

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Packages::Inventory::Repos;

    my $repos = System::InvAndConf::Packages::Inventory::Repos->collect;
    my $repos = System::InvAndConf::Packages::Inventory::Repos->collect( target => { jail => 'www' } );

=head1 DESCRIPTION

Collects an array ref of the package repos configured, enabled or not,
or undef if they can not be listed for the family or target. Each is a
hash ref of...

- name :: The repo's ID, alias, or section. For apt, the file it is in,
without its extension or the C<TOOL-> prefix of one it manages, TOOL
being L<System::InvAndConf::Util/tool_name>,
or C<sources.list> for the main file, so every entry in a file is one
repo. For apk, the tag, or the last two parts of the URL path, such as
C<v3.20/main>.

- url :: Where it is, as configured, with variables such as
C<$releasever> left as they are. If an apt file has more than one, they
are space separated.

- enabled :: 1 or 0.

- signed :: 1 if signatures are checked, 0 if not, or undef if it can
not be told.

- key :: The key or keyring it is checked with, such as a path or
URL, or undef if it is the system's own. C<inline> for an apt key in
the file itself.

- priority :: The priority, or undef if not set or not had. dnf and
zypper default it to 99, so it is 99 on RHEL and SUSE when not set.

- file :: The file it is defined in, under the target's root, or undef.

- managed :: 1 if added by
L<System::InvAndConf::Packages::Config::Repos>, which names its files
starting with C<TOOL->, or on Alpine marks its line with a
C<# TOOL NAME> line before it, else 0.

- extra :: Hash ref of what else the family has, such as C<suites> and
C<components> for apt, or C<url_type> for rpm.

Per family:

- FreeBSD :: C<pkg -vv>, with C<pkg -j> for a jail, and C<pkg -c> for
a root, so overrides in later files are applied. The file is the last
under C</etc/pkg> or C</usr/local/etc/pkg/repos> naming it.

- Debian :: C</etc/apt/sources.list> and the C<.list> and C<.sources>
files in C</etc/apt/sources.list.d>. Commented out lines are not
listed, except those disabled by
L<System::InvAndConf::Packages::Config::Repos>.

- RHEL :: The C<.repo> files in C</etc/yum.repos.d>. C<gpgcheck>
defaults to that of C<dnf.conf> or C<yum.conf>.

- SUSE :: The C<.repo> files in C</etc/zypp/repos.d>.

- Arch :: The repo sections of C</etc/pacman.conf>, with the URL from
C<Server>, or the first in the file it C<Include>s.

- Alpine :: C</etc/apk/repositories>. A commented out URL is a
disabled repo, as that is how Alpine ships those not used.

- OpenWrt :: The C<.list> files in C</etc/apk/repositories.d>, then
C</etc/apk/repositories>. Commented out lines are not listed. Feeds are
named as OpenWrt names them, such as C<core>, C<base>, or C<luci>.

- Gentoo :: C</usr/share/portage/config/repos.conf> overridden by
C</etc/portage/repos.conf>, a file or dir.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::Packages::Inventory::Repos::backends::FreeBSD>

- Linux :: L<System::InvAndConf::Packages::Inventory::Repos::backends::Linux>, which looks at
none, with L<System::InvAndConf::Packages::Inventory::Repos::backends::Linux::Debian>,
L<System::InvAndConf::Packages::Inventory::Repos::backends::Linux::RHEL>,
L<System::InvAndConf::Packages::Inventory::Repos::backends::Linux::SUSE>,
L<System::InvAndConf::Packages::Inventory::Repos::backends::Linux::Arch>,
L<System::InvAndConf::Packages::Inventory::Repos::backends::Linux::Alpine>,
L<System::InvAndConf::Packages::Inventory::Repos::backends::Linux::Gentoo>, and
L<System::InvAndConf::Packages::Inventory::Repos::backends::Linux::OpenWrt>.

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Packages::Type/collect>.

=head2 inventory

Returns the repos as the rows of an inventory, what L</collect> gives,
taking the same options, each with its C<extra> as C<raw>, and its
C<key> as C<signing_key>, as what stores rows has a key of its own.
Any user and password in C<url> or C<signing_key> are taken out.
Returns undef if they can not be told.

    my $repos = System::InvAndConf::Packages::Inventory::Repos->inventory;
    # [ { name => 'epel', url => 'https://x', signing_key => undef, raw => { url_type => 'metalink' }, ... } ]

=cut

sub inventory {
	my ( $class, %opts ) = @_;

	my $repos = $class->collect(%opts) // return undef;

	my @rows;
	foreach my $repo ( @{$repos} ) {
		# an apt or rpm URL can carry a user and password, not to be stored
		my %row = (
			%{$repo},
			url         => System::InvAndConf::Util::strip_url_credentials( $repo->{url} ),
			raw         => $repo->{extra} // {},
			signing_key => System::InvAndConf::Util::strip_url_credentials( $repo->{key} )
		);
		delete( @row{qw(extra key)} );
		push( @rows, \%row );
	} ## end foreach my $repo ( @{$repos} )

	return \@rows;
} ## end sub inventory

=head2 files_in

Returns the sorted paths of the files in a dir whose names match a
regexp, or an empty list if it can not be read.

    my @files = System::InvAndConf::Packages::Inventory::Repos->files_in( '/etc/yum.repos.d', qr/\.repo\z/ );

=cut

sub files_in {
	my ( $class, $dir, $match ) = @_;

	my $dir_handle;
	if ( !opendir( $dir_handle, $dir ) ) {
		return ();
	}
	my @files;
	foreach my $entry ( sort( readdir($dir_handle) ) ) {
		next if $entry !~ $match;
		next if !-f $dir . '/' . $entry;
		push( @files, $entry );
	}
	closedir($dir_handle);

	return map { $dir . '/' . $_ } @files;
} ## end sub files_in

=head2 fs_root

Returns the path the files of a normalized target are under, an empty
string for the host, the root for a root, and for a jail, its path from
C<jls --libxo json>, or undef if that can not be found.

    System::InvAndConf::Packages::Inventory::Repos->fs_root( { jail => 'www' } );    # '/usr/local/jails/www'

=cut

sub fs_root {
	my ( $class, $target ) = @_;

	return $target->{root} if defined( $target->{root} );
	return ''              if !defined( $target->{jail} );

	my $data   = System::InvAndConf::Util::libxo_json( 'jls', '-j', $target->{jail}, 'path' ) // {};
	my $listed = ref( $data->{'jail-information'} ) eq 'HASH' ? $data->{'jail-information'}{jail} : undef;
	my ($jail) = ref($listed) eq 'ARRAY' ? grep { ref($_) eq 'HASH' } @{$listed} : ();
	my $path   = $jail ? $jail->{path} : undef;
	return undef if !defined($path) || $path !~ m{\A/};
	return '' if $path eq '/';

	return $path;
} ## end sub fs_root

=head2 read_ini

Reads an INI file, as used for rpm repos and Portage, via
L<Config::Tiny>, returning its hash ref of sections, or undef if it can
not be read or parsed.

rpm repo files may continue a value on lines starting with whitespace,
such as more than one C<baseurl>, which Config::Tiny does not take, so
those lines are joined onto the line before, space separated, first.

    my $ini = System::InvAndConf::Packages::Inventory::Repos->read_ini('/etc/yum.repos.d/epel.repo');
    # { epel => { enabled => '1', metalink => 'https://...' } }

=cut

sub read_ini {
	my ( $class, $path ) = @_;

	my $text = read_file( $path, err_mode => 'quiet' );
	return undef if !defined($text);
	# Join indented continuation lines onto the line before, as yum
	# allows for a list of URLs, which Config::Tiny does not know.
	$text =~ s/
		\n[ \t]+           # a newline then indent
		(?![\w.\-]+\s*=)   # not followed by a key = value
		(?=[^\s#;\[])      # but by something, not a comment or section
	/ /gx;

	return Config::Tiny->read_string($text);
} ## end sub read_ini

=head2 is_true

Returns 1 if a config value is true, such as C<1>, C<yes>, C<true>, or
C<on>, 0 if it is anything else, or the default if undef.

    System::InvAndConf::Packages::Inventory::Repos->is_true( 'True', 0 );    # 1

=cut

sub is_true {
	my ( $class, $value, $default ) = @_;

	return $default if !defined($value);
	return 1        if $value =~ /\A\s*(?:1|yes|true|on|enabled)\s*\z/i;

	return 0;
}

=head2 to_int

Returns a value as an integer if it is one, else undef.

    System::InvAndConf::Packages::Inventory::Repos->to_int('10');    # 10
    System::InvAndConf::Packages::Inventory::Repos->to_int('x');     # undef

=cut

sub to_int {
	my ( $class, $value ) = @_;

	return undef if !defined($value);
	if ( $value =~ /\A\s*(-?[0-9]+)\s*\z/ ) {
		my $number = $1;
		return $number + 0;
	}

	return undef;
} ## end sub to_int

=head2 rpm_repos

Lists the repos in the C<.repo> files of a dir, for RHEL and SUSE.

- root :: The path the dir is under, an empty string for the host.

- dir :: The dir, such as C</etc/yum.repos.d>.

- gpgcheck :: The default for C<gpgcheck>.

- priority :: The default priority, or undef.

- extra :: Array ref of keys to add to C<extra> if set, such as
C<type>.

Returns an array ref as from L</collect>, sorted by name, or undef if the
dir is not there. A file that can not be read or parsed is left out, as
is everything if the dir can not be read.

    System::InvAndConf::Packages::Inventory::Repos->rpm_repos( root => '', dir => '/etc/yum.repos.d', gpgcheck => 1 );

=cut

sub rpm_repos {
	my ( $class, %opts ) = @_;

	my $dir = $opts{root} . $opts{dir};
	return undef if !-d $dir;

	my @repos;
	foreach my $path ( $class->files_in( $dir, qr/\.repo\z/ ) ) {
		my $ini = $class->read_ini($path);
		next if !defined($ini);
		my $file = substr( $path, length( $opts{root} ) );
		foreach my $name ( sort( keys( %{$ini} ) ) ) {
			# Config::Tiny keeps anything before the first section under _.
			next if $name eq '_';
			my $values = $ini->{$name};

			my %repo = (
				name     => $name,
				url      => undef,
				enabled  => $class->is_true( $values->{enabled}, 1 ),
				signed   => $opts{gpgcheck},
				key      => undef,
				priority => $opts{priority},
				file     => $file,
				managed  => 0,
				extra    => {},
			);
			foreach my $type (qw(baseurl mirrorlist metalink)) {
				next if !defined( $values->{$type} );
				next if $values->{$type} eq '';
				my @urls;
				foreach my $url ( split( /[\s,]+/, $values->{$type} ) ) {
					next if $url eq '';
					push( @urls, $url );
				}
				$repo{url} = join( ' ', @urls );
				$repo{extra}{url_type} = $type;
				last;
			} ## end foreach my $type (qw(baseurl mirrorlist metalink))
			if ( defined( $values->{gpgcheck} ) ) {
				$repo{signed} = $class->is_true( $values->{gpgcheck} );
			} elsif ( defined( $values->{pkg_gpgcheck} ) ) {
				$repo{signed} = $class->is_true( $values->{pkg_gpgcheck} );
			}
			if ( defined( $values->{gpgkey} ) ) {
				$repo{key} = $values->{gpgkey};
			}
			if ( defined( $class->to_int( $values->{priority} ) ) ) {
				$repo{priority} = $class->to_int( $values->{priority} );
			}
			my $tool_name = System::InvAndConf::Util::tool_name();
			if ( basename($file) =~ /\A\Q$tool_name\E-/ ) {
				$repo{managed} = 1;
			}
			if ( defined( $values->{name} ) ) {
				$repo{extra}{description} = $values->{name};
			}
			foreach my $key ( @{ $opts{extra} // [] } ) {
				if ( defined( $values->{$key} ) ) {
					$repo{extra}{$key} = $values->{$key};
				}
			}

			push( @repos, \%repo );
		} ## end foreach my $name ( sort( keys( %{$ini} ) ) )
	} ## end foreach my $path ( $class->files_in( $dir, qr/\.repo\z/...))

	return [ sort { $a->{name} cmp $b->{name} } @repos ];
} ## end sub rpm_repos

1;
