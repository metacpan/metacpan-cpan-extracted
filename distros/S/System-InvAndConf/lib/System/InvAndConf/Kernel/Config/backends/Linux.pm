package System::InvAndConf::Kernel::Config::backends::Linux;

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

System::InvAndConf::Kernel::Config::backends::Linux - sysctl and module steps for Linux

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    my $plan = System::InvAndConf::Kernel::Config->plan( os => 'linux', config => $config );

=head1 DESCRIPTION

Builds the steps L<System::InvAndConf::Kernel::Config> does on Linux. The sysctl,
modules-load.d, and modprobe.d files are owned whole, and deleted when
they would be empty.

=head1 METHODS

=head2 sysctl

Takes a name and value. Returns the command setting it.

    System::InvAndConf::Kernel::Config::backends::Linux->sysctl( 'vm.swappiness', 10 );    # [ 'sysctl', '-w', 'vm.swappiness=10' ]

=cut

sub sysctl {
	my ( $class, $name, $value ) = @_;

	return [ 'sysctl', '-w', $name . '=' . $value ];
}

=head2 load

Takes a name. Returns the command loading it.

=cut

sub load {
	my ( $class, $name ) = @_;

	return [ 'modprobe', $name ];
}

=head2 unload

Takes a name. Returns the command unloading it, along with those it
pulled in that nothing else uses.

=cut

sub unload {
	my ( $class, $name ) = @_;

	return [ 'modprobe', '-r', $name ];
}

=head2 sysctl_file

Takes C<facts>, as from L<System::InvAndConf::Kernel::Inventory::Sysctl/collect>, and C<set>, a
hash ref of names to values. Returns the step making the owned sysctl.d
file hold them, or nothing if it already does. C<absent> is also taken,
but is not needed, as a name not in C<set> is left out of the file.

=cut

sub sysctl_file {
	my ( $class, %opts ) = @_;

	return System::InvAndConf::Steps::file_step(
		path         => $opts{facts}{conf_path},
		current      => $opts{facts}{conf},
		content      => System::InvAndConf::Kernel::Inventory::Sysctl::owned_conf( $opts{set} ),
		delete_empty => 1,
	);
} ## end sub sysctl_file

=head2 module_files

Takes C<facts>, as from L<System::InvAndConf::Kernel::Inventory::Modules/collect>, C<load> and
C<blacklist>, array refs of names. Returns the steps making the owned
modules-load.d and modprobe.d files hold them, nothing for those that
already do.

=cut

sub module_files {
	my ( $class, %opts ) = @_;

	my $facts = $opts{facts};

	return (
		System::InvAndConf::Steps::file_step(
			path         => $facts->{blacklist_path},
			current      => $facts->{blacklist},
			content      => System::InvAndConf::Kernel::Inventory::Modules::owned_blacklist( $opts{blacklist} ),
			delete_empty => 1,
		),
		System::InvAndConf::Steps::file_step(
			path         => $facts->{persist_path},
			current      => $facts->{persist},
			content      => System::InvAndConf::Kernel::Inventory::Modules::owned_list( $opts{load} ),
			delete_empty => 1,
		),
	);
} ## end sub module_files

1;
