package System::InvAndConf::Packages::Target;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                       qw(-no_match_vars);
use System::InvAndConf::OSRelease qw();
use System::InvAndConf::Target    qw();

=head1 NAME

System::InvAndConf::Packages::Target - what packages are looked at or changed on

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Packages::Target;

    my $target = System::InvAndConf::Target::normalize( { root => '/proc/1234/root' }, qw(root jail) );
    my $family = System::InvAndConf::Packages::Target::family($target);    # 'alpine' for an Alpine container

=head1 DESCRIPTION

Every package type takes a C<target>, see L<System::InvAndConf::Target>,
checked via its C<normalize> with C<root> and C<jail>, a hash ref of one
of:

- (empty) :: The host itself. The default, also given as undef.

- root :: A path the host's own tools are pointed at, such as a
container's C</proc/$pid/root> or a jail's root, via C<pkg -r>,
C<dpkg-query --admindir>, C<rpm --root>, C<pacman --dbpath>, C<apk
--root>, or the Portage database under it. Its family goes by its own
os-release, never the host's tools.

- jail :: A running FreeBSD jail's name or ID, reached via C<pkg -j>, so
the jail's own pkg config and ABI are used. A C<root> may be given too,
which is tried first where it can be.

Not every type can do every target, see each type's docs. Those that can
not return undef, as for anything else they can not tell.

=head1 FUNCTIONS

=head2 os_release

Returns the os-release hash ref of a normalized target, read under its
root if it has one, or undef if it can not be read. A jail without a
root has none.

    os_release( {} );                  # { ID => 'debian', VERSION_ID => '13', PRETTY_NAME => 'Debian GNU/Linux 13 (trixie)', ... }
    os_release( { jail => 'www' } );    # undef

=cut

sub os_release {
	my ($target) = @_;

	return System::InvAndConf::OSRelease::read_os_release() if System::InvAndConf::Target::is_host($target);
	return undef                                            if !defined( $target->{root} );

	return System::InvAndConf::OSRelease::read_os_release( $target->{root} . '/etc/os-release',
		$target->{root} . '/usr/lib/os-release' );
}

=head2 family

Returns the distro family of a normalized target, as from
L<System::InvAndConf::OSRelease/family>, or undef. For the host it may
also go by which tools are installed, for a root only by its
os-release, and on FreeBSD there is none, as the OS is the family.
Takes the target, and the OS, as C<$OSNAME>, defaulting to this system's.

    family( {} );                                # 'debian' on Ubuntu
    family( { root => '/proc/1234/root' } );     # 'alpine'

=cut

sub family {
	my ( $target, $os ) = @_;

	$os //= $OSNAME;
	return undef if $os ne 'linux';
	return System::InvAndConf::OSRelease::family( $os, os_release($target) )
		if System::InvAndConf::Target::is_host($target);

	return System::InvAndConf::OSRelease::release_family( os_release($target) );
} ## end sub family

=head2 of_oslvm

Returns how the packages of an OSLVM are reached, see
L<System::InvAndConf/OSLVMs>, a hash ref of the options to collect a
package type with, C<os>, C<target>, and for Linux C<family>, or undef
for one that is not read: one not running, of another kind, or whose
root is the host's own, as its packages are then the host's.

A running jail is reached by its path as C<root> and its C<runtime_id>
as C<jail>. A running LXC, Incus, LXD, or nspawn container is reached
by the root of its C<pid>, C</proc/PID/root>, with the host's tool for
its own family. Docker and Podman containers are not, as they are told
from their images, see L<System::InvAndConf::Packages/oslvm_scans>.

Dies for one that should be read but can not be reached, a jail without
a path, or a container without a pid or whose family is not known, so
it is skipped rather than taken to have none.

- oslvm :: A row of C<virtualization.oslvms>.

- how :: Limits it to jails, and how they are reached. C<jail_root>
for jails by C<root> and C<jail>, or C<jail> for jails by C<jail> alone,
for what is run inside one. Default :: jails and containers, jails by
C<root> and C<jail>

    of_oslvm( { kind => 'jail', name => 'www', running => 1, path => '/jails/www', runtime_id => 3 } );
    # { os => 'freebsd', target => { root => '/jails/www', jail => 3 } }
    of_oslvm( { kind => 'lxc', name => 'build', running => 1, pid => 4242 } );
    # { os => 'linux', family => 'debian', target => { root => '/proc/4242/root' } }
    of_oslvm( { kind => 'jail', name => 'www', running => 1, path => '/jails/www', runtime_id => 3 }, 'jail' );
    # { os => 'freebsd', target => { jail => 3 } }

=cut

sub of_oslvm {
	my ( $oslvm, $how ) = @_;

	return undef if !$oslvm->{running};
	my $kind = $oslvm->{kind} // '';

	if ( $kind eq 'jail' ) {
		die("jail has no path\n") if ( $oslvm->{path} // '' ) eq '';
		return undef              if same_root( $oslvm->{path} );
		my %target = ( jail => $oslvm->{runtime_id} );
		$target{root} = $oslvm->{path} if ( $how // '' ) ne 'jail';
		return { os => 'freebsd', target => \%target };
	}
	return undef if defined($how) || $kind !~ /\A(?:lxc|incus|lxd|nspawn)\z/;

	die("no pid to reach its root by\n") if ( $oslvm->{pid} // '' ) !~ /\A[1-9][0-9]*\z/;
	my $root = '/proc/' . $oslvm->{pid} . '/root';
	return undef if same_root($root);
	my $family = family( { root => $root }, 'linux' ) // die("unknown package family\n");

	return { os => 'linux', family => $family, target => { root => $root } };
} ## end sub of_oslvm

=head2 same_root

Returns 1 if a path is the host's own root, the same dir as C</> by
device and inode, otherwise 0. A path that can not be read is not. For
leaving out containers whose packages are the host's.

    same_root('/proc/1234/root');    # 0 for a container with its own root

=cut

sub same_root {
	my ($path) = @_;

	return 0 if !defined($path);
	my @root  = stat('/');
	my @other = stat($path);
	return 0 if !defined( $other[0] );
	return 0 if !defined( $root[0] );

	# stat fields 0 and 1 are the device and inode
	my $root_device  = $root[0];
	my $root_inode   = $root[1];
	my $other_device = $other[0];
	my $other_inode  = $other[1];
	if ( $root_device == $other_device && $root_inode == $other_inode ) {
		return 1;
	}
	return 0;
} ## end sub same_root

1;
