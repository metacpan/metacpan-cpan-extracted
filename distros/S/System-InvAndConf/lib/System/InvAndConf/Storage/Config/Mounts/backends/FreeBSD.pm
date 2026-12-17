package System::InvAndConf::Storage::Config::Mounts::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use Cwd                      qw(realpath);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Storage::Config::Mounts::backends::FreeBSD - mount and swap commands for FreeBSD and its jails

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    my $plan = System::InvAndConf::Storage::Config::Mounts->plan( os => 'freebsd', config => $config );

=head1 DESCRIPTION

Builds the commands L<System::InvAndConf::Storage::Config::Mounts> runs on FreeBSD.
Each method returns an array ref of the command, unless said otherwise.
Mounts are made with C<-F>, so a jail's mounts come from its own fstab.

=head1 METHODS

=head2 mount

Takes the fstab and the mount point.

    System::InvAndConf::Storage::Config::Mounts::backends::FreeBSD->mount( '/etc/fstab.www', '/usr/local/jails/www/srv' );
    # [ 'mount', '-F', '/etc/fstab.www', '/usr/local/jails/www/srv' ]

=cut

sub mount {
	my ( $class, $fstab, $path ) = @_;

	return [ 'mount', '-F', $fstab, $path ];
}

=head2 remount

Takes the fstab and the mount point. Updates it with the options the
fstab gives it now.

=cut

sub remount {
	my ( $class, $fstab, $path ) = @_;

	return [ 'mount', '-u', '-F', $fstab, $path ];
}

=head2 umount

Takes the mount point. Never forced, so a busy one fails.

=cut

sub umount {
	my ( $class, $path ) = @_;

	return [ 'umount', $path ];
}

=head2 swapon, swapoff

Take the device. A C<.eli> device is set up by swapon as a one time
geli device.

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

Returns undef, as there is nothing to reload.

=cut

sub reload {
	return undef;
}

=head2 default_options

Returns C<rw>.

=cut

sub default_options {
	return 'rw';
}

=head2 device_exists

Returns 1 if a C</dev> device is there, 0 if not, or undef for anything
else, such as a remote or pseudo filesystem. A C<.eli> swap device is
checked without the C<.eli>, as it is only made by swapon.

    System::InvAndConf::Storage::Config::Mounts::backends::FreeBSD->device_exists('/dev/gpt/swap0');

=cut

sub device_exists {
	my ( $class, $device ) = @_;

	return undef if $device !~ m{\A/dev/};
	# a GELI provider, such as /dev/ada0p3.eli, exists once its device does
	my $path = $device;
	$path =~ s/\.eli\z//;
	return 1 if -e System::InvAndConf::Util::root_path($path);
	return 0;
} ## end sub device_exists

=head2 resolve_device

Returns the real path of a C</dev> device, or undef for anything else.

=cut

sub resolve_device {
	my ( $class, $device ) = @_;

	return undef if $device !~ m{\A/dev/};
	return realpath( System::InvAndConf::Util::root_path($device) );
}

1;
