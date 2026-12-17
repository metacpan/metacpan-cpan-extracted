package System::InvAndConf::Kernel::Config::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                        qw(-no_match_vars);
use System::InvAndConf::Kernel::Config             qw();
use System::InvAndConf::Steps                      qw();
use System::InvAndConf::Kernel::Inventory::Modules qw();
use System::InvAndConf::Kernel::Inventory::Sysctl  qw();

=head1 NAME

System::InvAndConf::Kernel::Config::backends::FreeBSD - sysctl and module steps for FreeBSD

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    my $plan = System::InvAndConf::Kernel::Config->plan( os => 'freebsd', config => $config );

=head1 DESCRIPTION

Builds the steps L<System::InvAndConf::Kernel::Config> does on FreeBSD. Sysctls are
kept in C</etc/sysctl.conf> and modules loaded at boot via
C</boot/loader.conf>, both edited a name at a time.

=head1 METHODS

=head2 sysctl

Takes a name and value. Returns the command setting it.

    System::InvAndConf::Kernel::Config::backends::FreeBSD->sysctl( 'kern.ipc.somaxconn', 4096 );    # [ 'sysctl', 'kern.ipc.somaxconn=4096' ]

=cut

sub sysctl {
	my ( $class, $name, $value ) = @_;

	return [ 'sysctl', $name . '=' . $value ];
}

=head2 load

Takes a name. Returns the command loading it.

=cut

sub load {
	my ( $class, $name ) = @_;

	return [ 'kldload', $name ];
}

=head2 unload

Takes a name. Returns the command unloading it.

=cut

sub unload {
	my ( $class, $name ) = @_;

	return [ 'kldunload', $name ];
}

=head2 sysctl_file

Takes C<facts>, as from L<System::InvAndConf::Kernel::Inventory::Sysctl/collect>, C<set>, a
hash ref of names to values, and C<absent>, an array ref of names.
Returns the step editing C</etc/sysctl.conf>, or nothing if it is
already so.

=cut

sub sysctl_file {
	my ( $class, %opts ) = @_;

	my $current = $opts{facts}{conf};
	my $content = System::InvAndConf::Kernel::Inventory::Sysctl::edit_conf(
		$current,
		set    => $opts{set},
		absent => $opts{absent}
	);
	# no file and nothing to put in one
	if ( !defined($current) && $content eq '' ) {
		return ();
	}

	return System::InvAndConf::Steps::file_step(
		path    => $opts{facts}{conf_path},
		current => $current,
		content => $content,
	);
} ## end sub sysctl_file

=head2 module_files

Takes C<facts>, as from L<System::InvAndConf::Kernel::Inventory::Modules/collect>, C<load> and
C<remove>, array refs of names to load at boot or not. Returns the step
editing the C<NAME_load> lines of C</boot/loader.conf>, or nothing if it
is already so.

=cut

sub module_files {
	my ( $class, %opts ) = @_;

	my $current = $opts{facts}{persist};
	my $content = System::InvAndConf::Kernel::Inventory::Modules::edit_loader(
		$current,
		load   => $opts{load},
		remove => $opts{remove}
	);
	# no file and nothing to put in one
	if ( !defined($current) && $content eq '' ) {
		return ();
	}

	return System::InvAndConf::Steps::file_step(
		path    => $opts{facts}{persist_path},
		current => $current,
		content => $content,
	);
} ## end sub module_files

1;
