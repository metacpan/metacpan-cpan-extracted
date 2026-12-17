package System::InvAndConf::Storage::Config::Mounts::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use Cwd                      qw(realpath);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Storage::Config::Mounts::backends::Linux - mount and swap commands for Linux

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The tags a device may be given by, to their dir under /dev/disk.
our %TAGS = ( UUID => 'by-uuid', LABEL => 'by-label', PARTUUID => 'by-partuuid', PARTLABEL => 'by-partlabel' );

=head1 SYNOPSIS

    my $plan = System::InvAndConf::Storage::Config::Mounts->plan( os => 'linux', config => $config );

=head1 DESCRIPTION

Builds the commands L<System::InvAndConf::Storage::Config::Mounts> runs on Linux.
Each method returns an array ref of the command, unless said otherwise.
Only the host's fstab, C</etc/fstab>, is used, so the fstab is not
passed on.

=head1 METHODS

=head2 mount

Takes the fstab and the mount point.

    System::InvAndConf::Storage::Config::Mounts::backends::Linux->mount( '/etc/fstab', '/srv/nfs' );    # [ 'mount', '/srv/nfs' ]

=cut

sub mount {
	my ( $class, $fstab, $path ) = @_;

	return [ 'mount', $path ];
}

=head2 remount

Takes the fstab and the mount point. Remounts it with the options fstab
gives it now.

=cut

sub remount {
	my ( $class, $fstab, $path ) = @_;

	return [ 'mount', '-o', 'remount', $path ];
}

=head2 umount

Takes the mount point. Never forced or lazy, so a busy one fails.

=cut

sub umount {
	my ( $class, $path ) = @_;

	return [ 'umount', $path ];
}

=head2 swapon, swapoff

Take the device.

=cut

sub swapon {
	my ( $class, $device ) = @_;

	return [ 'swapon', $device ];
}

sub swapoff {
	my ( $class, $device ) = @_;

	return [ 'swapoff', $device ];
}

=head2 reload

Returns C<systemctl daemon-reload>, so systemd's units match fstab.

=cut

sub reload {
	return [ 'systemctl', 'daemon-reload' ];
}

=head2 default_options

Returns C<defaults>.

=cut

sub default_options {
	return 'defaults';
}

=head2 device_exists

Returns 1 if a device is there, 0 if not, or undef if it can not be
told, as for a remote or pseudo filesystem. C</dev> paths are checked,
and C<UUID=>, C<LABEL=>, C<PARTUUID=>, and C<PARTLABEL=> via
C</dev/disk>.

    System::InvAndConf::Storage::Config::Mounts::backends::Linux->device_exists('UUID=3f1c0a2e');

=cut

sub device_exists {
	my ( $class, $device ) = @_;

	my $path = _device_path($device);
	return undef if !defined($path);
	return 1     if -e System::InvAndConf::Util::root_path($path);
	return 0;
}

=head2 resolve_device

Returns the real path of a device, following C</dev/disk> links for
tags, or undef if it is not a local device or can not be resolved.

    System::InvAndConf::Storage::Config::Mounts::backends::Linux->resolve_device('UUID=3f1c0a2e');    # '/dev/sdb1'

=cut

sub resolve_device {
	my ( $class, $device ) = @_;

	my $path = _device_path($device);
	return undef if !defined($path);

	return realpath( System::InvAndConf::Util::root_path($path) );
}

# _device_path
#
# Turns a device into its path under /dev.
#
# Args...
#   - device :: Such as /dev/sdb1 or UUID=3f1c0a2e.
#
# Returns the path, or undef if it is not a local device.
#
# Example...
#   _device_path('LABEL=data');    # '/dev/disk/by-label/data'
sub _device_path {
	my ($device) = @_;

	return $device if $device =~ m{\A/dev/};
	if ( $device =~ /\A([A-Z]+)=(.+)\z/ ) {
		my $tag   = $1;
		my $value = $2;
		if ( defined( $TAGS{$tag} ) ) {
			return '/dev/disk/' . $TAGS{$tag} . '/' . $value;
		}
	}

	return undef;
} ## end sub _device_path

1;
