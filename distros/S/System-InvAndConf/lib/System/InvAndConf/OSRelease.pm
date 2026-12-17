package System::InvAndConf::OSRelease;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use List::Util               qw(first);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::OSRelease - os-release parsing and distro family detection

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The Linux families, in the order family looks for their tools, as
# release_family and family find them, and System::InvAndConf::Type
# names backends by them. Each a hash ref of...
#   - family :: Its name, as release_family and family return it.
#   - backend :: The distro part of a backend's name, such as Debian in
#     ...::backends::Linux::Debian.
#   - ids :: Matches an os-release ID, or one of ID_LIKE, lower cased, of
#     a distro of it. SUSE's by start, as its IDs carry a suffix, such as
#     opensuse-leap.
#   - tool :: A package tool only it has, which family goes by for a
#     system os-release does not place, or undef for none.
#   - path :: A dir that must also be there for the tool to count, as
#     emerge alone is not Gentoo.
# SUSE goes before RHEL, as it has rpm too. OpenWrt has no tool, as
# 25.12 and later use apk, as Alpine does, and it always has os-release.
our @FAMILIES = (
	{ family => 'debian', backend => 'Debian', ids => qr/\A(?:debian|ubuntu)\z/,  tool => 'dpkg-query' },
	{ family => 'arch',   backend => 'Arch',   ids => qr/\A(?:arch|archlinux)\z/, tool => 'pacman' },
	{ family => 'gentoo', backend => 'Gentoo', ids => qr/\Agentoo\z/, tool => 'emerge', path => '/var/db/pkg' },
	{ family => 'suse',   backend => 'SUSE',   ids => qr/\A(?:suse|opensuse|sles|sled)/, tool => 'zypper' },
	{
		family  => 'rhel',
		backend => 'RHEL',
		ids     => qr/\A(?:rhel|fedora|centos|rocky|almalinux|ol|amzn)\z/,
		tool    => 'rpm'
	},
	{ family => 'alpine',  backend => 'Alpine',  ids => qr/\Aalpine\z/,           tool => 'apk' },
	{ family => 'openwrt', backend => 'OpenWrt', ids => qr/\A(?:openwrt|lede)\z/, tool => undef },
);

=head1 SYNOPSIS

    use System::InvAndConf::OSRelease;

    my $release = System::InvAndConf::OSRelease::read_os_release();
    my $family  = System::InvAndConf::OSRelease::family( $OSNAME, $release );    # 'debian' on Ubuntu

=head1 DESCRIPTION

Reads os-release(5) and works out the distro family from it, which is
what picks a C<$distro> backend, such as
C<System::InvAndConf::Host::Inventory::Host::backends::Linux::Debian>.

The families are:

- debian :: Debian, Ubuntu, and their derivatives.

- rhel :: RHEL, Fedora, CentOS, Rocky, Alma, Oracle Linux, and Amazon
Linux.

- suse :: SUSE, openSUSE, SLES, and SLED.

- arch :: Arch and its derivatives.

- gentoo :: Gentoo.

- alpine :: Alpine.

- openwrt :: OpenWrt, and LEDE before it. Checked before the package
tools, as OpenWrt 25.12 and later use apk, as Alpine does.

They, how each is found, and its backend name are in C<@FAMILIES>, so a
family is added by adding it there.

=head1 FUNCTIONS

=head2 parse_os_release

Parses os-release(5) text into a hash ref of its keys. Quotes are
removed, as are backslash escapes in double quoted values. Comments,
blank lines, and malformed lines are ignored.

    my $os = parse_os_release(qq{ID=debian\nPRETTY_NAME="Debian GNU/Linux 13 (trixie)"\n});
    # { ID => 'debian', PRETTY_NAME => 'Debian GNU/Linux 13 (trixie)' }

=cut

sub parse_os_release {
	my ($text) = @_;

	my %os_release;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line !~ /\A\s*([A-Za-z0-9_]+)=(.*?)\s*\z/;
		my $key   = $1;
		my $value = $2;
		if ( $value =~ /\A"(.*)"\z/ ) {
			$value = $1;
			$value =~ s/\\(.)/$1/g;
		} elsif ( $value =~ /\A'(.*)'\z/ ) {
			$value = $1;
		}
		$os_release{$key} = $value;
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return \%os_release;
} ## end sub parse_os_release

=head2 read_os_release

Reads and parses the first of C</etc/os-release> and
C</usr/lib/os-release> under C<$System::InvAndConf::Util::ROOT> that
exists. Returns undef if neither can be read. Other full paths may be
given instead, which are used as is.

    my $os = read_os_release();

=cut

sub read_os_release {
	my (@paths) = @_;

	if ( !defined( $paths[0] ) ) {
		@paths = map { System::InvAndConf::Util::root_path($_) } ( '/etc/os-release', '/usr/lib/os-release' );
	}
	foreach my $path (@paths) {
		my $text = System::InvAndConf::Util::read_text($path);
		return parse_os_release($text) if defined($text);
	}

	return undef;
} ## end sub read_os_release

=head2 distro

Returns the C<ID> of an os-release hash ref, lower cased, such as
C<debian> or C<ubuntu>, or undef if it is undef, or the ID is missing
or empty.

    distro( { ID => 'Debian' } );    # 'debian'

=cut

sub distro {
	my ($release) = @_;

	return undef if !defined($release);
	return undef if !defined( $release->{ID} );
	return undef if $release->{ID} eq '';

	return lc( $release->{ID} );
}

=head2 distro_version

Returns the C<VERSION_ID> of an os-release hash ref, such as C<13> or
C<24.04>, or undef if it is undef, or the version is missing or empty,
as on rolling distros.

    distro_version( { VERSION_ID => '13' } );    # '13'

=cut

sub distro_version {
	my ($release) = @_;

	return undef if !defined($release);
	return undef if !defined( $release->{VERSION_ID} );
	return undef if $release->{VERSION_ID} eq '';

	return $release->{VERSION_ID};
}

=head2 distro_like

Returns the C<ID_LIKE> of an os-release hash ref, lower cased, such as
C<rhel centos fedora>, or undef if it is undef, or C<ID_LIKE> is missing
or empty.

    distro_like( { ID => 'rocky', ID_LIKE => 'rhel centos fedora' } );    # 'rhel centos fedora'

=cut

sub distro_like {
	my ($release) = @_;

	return undef if !defined($release);
	return undef if !defined( $release->{ID_LIKE} );
	return undef if $release->{ID_LIKE} =~ /\A\s*\z/;

	return lc( $release->{ID_LIKE} );
}

=head2 pretty_name

Returns the C<PRETTY_NAME> of an os-release hash ref, or undef if it is
undef, or the name is missing or empty.

    pretty_name( { PRETTY_NAME => 'Debian GNU/Linux 13 (trixie)' } );    # 'Debian GNU/Linux 13 (trixie)'

=cut

sub pretty_name {
	my ($release) = @_;

	return undef if !defined($release);
	return undef if !defined( $release->{PRETTY_NAME} );
	return undef if $release->{PRETTY_NAME} eq '';

	return $release->{PRETTY_NAME};
}

=head2 pid_os_release

Reads the C<PRETTY_NAME> of the OS a process sees, via
C</proc/$pid/root>, for the OS release of a running container. Returns
undef if the pid is not a number or it can not be read.

    pid_os_release(1234);    # 'Debian GNU/Linux 12 (bookworm)'

=cut

sub pid_os_release {
	my ($pid) = @_;

	return undef if !defined($pid);
	return undef if $pid !~ /\A[1-9][0-9]*\z/;
	my $root = System::InvAndConf::Util::root_path( '/proc/' . $pid . '/root' );

	return pretty_name( read_os_release( $root . '/etc/os-release', $root . '/usr/lib/os-release' ) );
}

=head2 ids

Returns the lower cased C<ID> followed by each C<ID_LIKE> of an
os-release hash ref, as a list.

    ids( { ID => 'linuxmint', ID_LIKE => 'ubuntu debian' } );    # ( 'linuxmint', 'ubuntu', 'debian' )

=cut

sub ids {
	my ($release) = @_;

	return () if !defined($release);

	my @candidates = ( $release->{ID}, split( /\s+/, $release->{ID_LIKE} // '' ) );
	my @ids;
	foreach my $candidate (@candidates) {
		next if !defined($candidate);
		next if $candidate eq '';
		push( @ids, lc($candidate) );
	}

	return @ids;
} ## end sub ids

=head2 is_like

Returns 1 if the C<ID> or an C<ID_LIKE> of an os-release hash ref is the
given ID, else 0.

    is_like( { ID => 'linuxmint', ID_LIKE => 'ubuntu debian' }, 'ubuntu' );    # 1

=cut

sub is_like {
	my ( $release, $id ) = @_;

	my $wanted_id = lc($id);
	my $match     = first { $_ eq $wanted_id } ids($release);
	return 1 if defined($match);

	return 0;
}

=head2 release_family

Works out the family from an os-release hash ref alone, by C<ID> and
C<ID_LIKE>, for a system whose tools are not the ones installed here,
such as a container. Returns the C<family> of the first of
C<@FAMILIES> one of its IDs matches, C<ID> before C<ID_LIKE>, or undef.

    release_family( { ID => 'rocky', ID_LIKE => 'rhel centos fedora' } );    # 'rhel'

=cut

sub release_family {
	my ($release) = @_;

	# the first of its IDs, ID before ID_LIKE, that a family has
	foreach my $id ( ids($release) ) {
		my $found = first { $id =~ $_->{ids} } @FAMILIES;
		return $found->{family} if defined($found);
	}

	return undef;
} ## end sub release_family

=head2 family

Works out the family of this system. Takes C<$OSNAME> and the hash ref from
L</read_os_release>. Goes by L</release_family>, then by the first of
C<@FAMILIES> whose C<tool> is installed. Returns undef if none fit, and for anything but
Linux, as the OS is the family there.

    my $family = family( 'linux', { ID => 'opensuse-leap', ID_LIKE => 'suse opensuse' } );    # 'suse'

=cut

sub family {
	my ( $os, $release ) = @_;

	return undef if !defined($os);
	return undef if $os ne 'linux';

	my $family = release_family($release);
	return $family if defined($family);

	# by its package tools, for a system os-release does not place
	foreach my $entry ( grep { defined( $_->{tool} ) } @FAMILIES ) {
		next if defined( $entry->{path} ) && !-d System::InvAndConf::Util::root_path( $entry->{path} );
		return $entry->{family} if defined( System::InvAndConf::Util::find_in_path( $entry->{tool} ) );
	}

	return undef;
} ## end sub family

1;
