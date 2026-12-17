package System::InvAndConf::Virtualization::Inventory::VirtualMachines;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use System::InvAndConf::Area qw();
use parent 'System::InvAndConf::Type';

=head1 NAME

System::InvAndConf::Virtualization::Inventory::VirtualMachines - hosted VMs

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Virtualization::Inventory::VirtualMachines;

    my $vms = System::InvAndConf::Virtualization::Inventory::VirtualMachines->collect;

=head1 DESCRIPTION

Collects an array ref of the VMs hosted on the system, each with its own
kernel, as hash refs. Jails and containers are OSLVMs, not VMs, see
L<System::InvAndConf::Virtualization::Inventory::OSLVMs>.

Each source is only used if its tool is installed, and for those with a
daemon, if its socket is there, so a stopped libvirt is no VMs rather
than a failure. A tool that is there but fails dies, so a caller can
skip the lot instead of every VM in it looking removed.

- name :: The name.

- kind :: C<libvirt>, C<incus>, C<lxd>, or C<bhyve>.

- hypervisor :: Such as C<kvm> or C<bhyve>.

- uuid :: The VM's UUID.

- vcpus :: The vCPU count.

- memory :: In bytes.

- mac_addresses :: Lower cased and comma separated.

- disks :: The disk sources, comma separated.

- pci_devices :: The host PCI devices passed through to it, as
C<DDDD:BB:SS.F>, sorted and comma separated, from libvirt's C<hostdev>
devices and C<hostdev> interfaces, Incus's C<pci> devices and C<gpu>
devices with a C<pci> address, and vm-bhyve's C<passthruN>. Empty if
none.

- managed_by :: Such as C<libvirt> or C<vm-bhyve>.

- running :: 1 or 0.

- autostart :: 1 if it is started at boot, 0 if not, or undef if it can
not be told, as for a bhyve VM vm-bhyve does not know about.

- raw :: Hash ref of extras, such as C<os>, the libosinfo ID, for
libvirt, C<guest> and C<loader> for vm-bhyve, and C<disks>, an array ref
of its disks, as in L</collect_disks> but without C<vm> and C<kind>,
which that method reads.

How busy a VM is, is left to monitoring.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::Virtualization::Inventory::VirtualMachines::backends::FreeBSD>

- Linux :: L<System::InvAndConf::Virtualization::Inventory::VirtualMachines::backends::Linux>

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Type/collect>.

=head2 collect_disks

Returns an array ref of every disk of every VM, as
C<virtualization.vm_disks> of the report, from C<raw.disks> of the VMs.
Uses C<virtualization.virtual_machines> of C<collected>, the report so
far, if there, taking C<raw.disks> out of each, as the report then has
them here, else collects them, taking the options of L</collect>.
Returns undef if they can not be collected. CD-ROMs are left out.

- vm :: The VM's name.

- kind :: As the VM's.

- target :: The disk as the guest sees it, the libvirt target, such as
C<vda>, the Incus device name, such as C<root>, or vm-bhyve's C<diskN>.

- source :: The file, device, or C<POOL/VOLUME> backing it, a zvol as
its C</dev/zvol> path.

- format :: The libvirt driver type, such as C<qcow2> or C<raw>, or
vm-bhyve's C<diskN_dev>, such as C<file> or C<sparse-zvol>. Undef for
Incus.

- bus :: The libvirt target bus, such as C<virtio> or C<sata>, Incus's
C<io.bus>, or vm-bhyve's C<diskN_type>, such as C<virtio-blk> or
C<nvme>, or undef.

- size :: The size the guest sees, in bytes, or undef.

- allocated :: The bytes it takes on the host, or undef, as for Incus.

- readonly :: 1 or 0.

    my $disks = System::InvAndConf::Virtualization::Inventory::VirtualMachines->collect_disks( collected => $report );
    # [ { vm => 'db1', kind => 'libvirt', target => 'vda', source => '/var/lib/libvirt/images/db1.qcow2',
    #     format => 'qcow2', bus => 'virtio', size => 21474836480, allocated => 3221225472, readonly => 0 } ]

=cut

sub collect_disks {
	my ( $class, %opts ) = @_;

	my $reported = System::InvAndConf::Area::found( $opts{collected}, 'virtualization.virtual_machines' );
	my $vms      = $reported // $class->collect(%opts);
	return undef if ref($vms) ne 'ARRAY';

	my @disks;
	foreach my $vm ( @{$vms} ) {
		my $raw = $vm->{raw} // {};
		foreach my $disk ( @{ $raw->{disks} // [] } ) {
			push( @disks, { vm => $vm->{name}, kind => $vm->{kind}, %{$disk} } );
		}
		# they are now vm_disks of the report, and allocated changing as a
		# disk fills would change the VM with it
		delete( $raw->{disks} ) if defined($reported);
	}

	return \@disks;
} ## end sub collect_disks

=head1 FUNCTIONS

Shared by the backends.

=head2 cpu_count

Turns a CPU count or a CPU list, such as C<4>, C<0-3>, or C<0,2-3>, into
a count. Returns undef for anything else.

    cpu_count('4');        # 4
    cpu_count('0,2-3');    # 3

=cut

sub cpu_count {
	my ($value) = @_;

	return undef      if !defined($value);
	return $value + 0 if $value =~ /\A[0-9]+\z/;
	return undef      if $value !~ /\A[0-9]+(?:-[0-9]+)?(?:,[0-9]+(?:-[0-9]+)?)*\z/;

	my $count = 0;
	foreach my $range ( split( /,/, $value ) ) {
		my @range_ends = split( /-/, $range );
		my $start      = $range_ends[0];
		my $end        = $range_ends[1];
		if ( defined($end) ) {
			$count += $end - $start + 1;
		} else {
			$count += 1;
		}
	} ## end foreach my $range ( split( /,/, $value ) )

	return $count;
} ## end sub cpu_count

1;
