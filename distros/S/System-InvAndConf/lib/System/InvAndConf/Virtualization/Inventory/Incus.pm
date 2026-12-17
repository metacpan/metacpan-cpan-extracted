package System::InvAndConf::Virtualization::Inventory::Incus;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use JSON;
use List::Util               qw(first);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Virtualization::Inventory::Incus - Incus and LXD instance listing

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Virtualization::Inventory::Incus;

    my $instances = System::InvAndConf::Virtualization::Inventory::Incus::list('incus');

=head1 DESCRIPTION

Incus and LXD run both containers and VMs, from the one list. Each
instance goes by its C<type>, a C<container> to
L<System::InvAndConf::Virtualization::Inventory::OSLVMs> and a C<virtual-machine> to
L<System::InvAndConf::Virtualization::Inventory::VirtualMachines>, so none is in both.

=head1 FUNCTIONS

=head2 list

Lists the instances of Incus or LXD, via C<incus list --format json> or
LXD's C<lxc list --format json>. Returns undef if the tool is not
installed or its socket is not there, else the decoded array ref. Dies
if it fails or does not return an array.

- kind :: C<incus> or C<lxd>.

    my $instances = list('incus');
    # [ { name => 'web', type => 'container', status => 'Running', ... } ]

=cut

sub list {
	my ($kind) = @_;

	my $command;
	my @sockets;
	if ( $kind eq 'incus' ) {
		$command = 'incus';
		@sockets = ('/var/lib/incus/unix.socket');
	} else {
		$command = 'lxc';
		@sockets = ( '/var/snap/lxd/common/lxd/unix.socket', '/var/lib/lxd/unix.socket' );
	}
	return undef if !defined( System::InvAndConf::Util::find_in_path($command) );

	my $socket_found = first { -S System::InvAndConf::Util::root_path($_) } @sockets;
	return undef if !defined($socket_found);

	my $output = System::InvAndConf::Util::run_command( $command, 'list', '--format', 'json' );
	die( $command . ' list failed' . "\n" ) if !defined($output);
	my $instances = JSON->new->decode($output);
	die( $command . ' list did not return an array' . "\n" ) if ref($instances) ne 'ARRAY';

	return $instances;
} ## end sub list

1;
