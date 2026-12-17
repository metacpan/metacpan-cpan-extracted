package System::InvAndConf::Virtualization::Inventory::VirtualMachines::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                                        qw(-no_match_vars);
use List::Util                                                     qw(first);
use System::InvAndConf::Util                                       qw();
use System::InvAndConf::Virtualization::Inventory::Incus           qw();
use System::InvAndConf::Virtualization::Inventory::VirtualMachines qw();

=head1 NAME

System::InvAndConf::Virtualization::Inventory::VirtualMachines::backends::Linux - Linux hosted VMs

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The libvirt connection VMs are listed from.
our $LIBVIRT_URI = 'qemu:///system';

=head1 DESCRIPTION

- libvirt :: C<virsh -r list>, C<virsh -r dumpxml>, and for the size of
each disk, C<virsh -r domblkinfo>, on C<$LIBVIRT_URI>, C<qemu:///system>
by default. Read only, so no polkit rule is needed.

- incus, lxd :: The VMs from C<incus list --format json> or
C<lxc list --format json>, see L<System::InvAndConf::Virtualization::Inventory::Incus>.

=head1 METHODS

=head2 collect

Returns an array ref of VM items. Dies if a tool that is there fails.

=cut

sub collect {
	my ($class) = @_;

	my @vms = @{ $class->libvirt };
	foreach my $incus_kind (qw(incus lxd)) {
		push( @vms, @{ $class->incus($incus_kind) } );
	}

	return \@vms;
} ## end sub collect

=head2 incus

Returns an array ref of VM items for the VMs of Incus or LXD, taking
C<incus> or C<lxd>, via L<System::InvAndConf::Virtualization::Inventory::Incus/list> and
L</parse_incus_vms>. Empty if it is not installed or its socket is not
there.

=cut

sub incus {
	my ( $class, $kind ) = @_;

	my $instances = System::InvAndConf::Virtualization::Inventory::Incus::list($kind);
	return [] if !defined($instances);

	return parse_incus_vms( $kind, $instances );
}

=head2 parse_incus_vms

Turns the instances from Incus or LXD, as from
L<System::InvAndConf::Virtualization::Inventory::Incus/list>, into VM items, for those of C<type>
C<virtual-machine> only. Containers, and any other type, are left out.

The vCPUs and memory come from C<limits.cpu> and C<limits.memory>, the
MACs from the C<volatile.*.hwaddr> keys, and the UUID from
C<volatile.uuid>. The PCI devices passed through are the C<pci> devices'
C<address> and the C<gpu> devices' C<pci>, from C<expanded_devices>, or
C<devices> without it. The disks are its C<disk> devices, except for the
cloud-init and agent config drives, and C<autostart> is 1 if
C<boot.autostart> is C<true>.

    my $vms = parse_incus_vms( 'incus', $instances );
    # [ { name => 'win', kind => 'incus', hypervisor => 'kvm', vcpus => 4, memory => 4294967296, ... } ]

=cut

sub parse_incus_vms {
	my ( $kind, $instances ) = @_;

	my @vms;
	foreach my $instance ( @{$instances} ) {
		next if ref($instance) ne 'HASH';
		next if !defined( $instance->{name} );
		next if ( $instance->{type} // '' ) ne 'virtual-machine';
		my $config = $instance->{config};
		if ( ref( $instance->{expanded_config} ) eq 'HASH' ) {
			$config = $instance->{expanded_config};
		}
		my $running = 0;
		if ( ( $instance->{status} // '' ) eq 'Running' ) {
			$running = 1;
		}
		$config = {} if ref($config) ne 'HASH';
		# MACs are in keys such as volatile.eth0.hwaddr.
		my @macs;
		foreach my $key ( sort( keys( %{$config} ) ) ) {
			next if $key !~ /\Avolatile\..+\.hwaddr\z/;
			push( @macs, lc( $config->{$key} ) );
		}
		my $devices = $instance->{devices};
		if ( ref( $instance->{expanded_devices} ) eq 'HASH' ) {
			$devices = $instance->{expanded_devices};
		}
		$devices = {} if ref($devices) ne 'HASH';
		my %pci_devices;
		my @disks;
		foreach my $device_name ( sort( keys( %{$devices} ) ) ) {
			my $device = $devices->{$device_name};
			next if ref($device) ne 'HASH';
			if ( ( $device->{type} // '' ) eq 'disk' ) {
				my $disk = _incus_disk( $instance->{name}, $device_name, $device );
				push( @disks, $disk ) if defined($disk);
				next;
			}
			my $address;
			if ( ( $device->{type} // '' ) eq 'pci' ) {
				$address = $device->{address};
			} elsif ( ( $device->{type} // '' ) eq 'gpu' ) {
				$address = $device->{pci};
			}
			$address = System::InvAndConf::Util::parse_pci_address($address);
			$pci_devices{$address} = 1 if defined($address);
		} ## end foreach my $device_name ( sort( keys( %{$devices...})))
		push(
			@vms,
			{
				name       => $instance->{name},
				kind       => $kind,
				hypervisor => 'kvm',
				uuid       => $config->{'volatile.uuid'},
				vcpus      => System::InvAndConf::Virtualization::Inventory::VirtualMachines::cpu_count(
					$config->{'limits.cpu'}
				),
				memory => System::InvAndConf::Util::size_bytes(
					$config->{'limits.memory'},
					unit      => 'B',
					decimal_b => 1,
					whole     => 1
				),
				mac_addresses => join( ',', @macs ),
				disks         => join( ',', map { $_->{source} } @disks ),
				pci_devices   => join( ',', sort( keys(%pci_devices) ) ),
				running       => $running,
				autostart     => ( lc( $config->{'boot.autostart'} // '' ) eq 'true' ? 1 : 0 ),
				raw           => { disks => \@disks },
			}
		);
	} ## end foreach my $instance ( @{$instances} )

	return \@vms;
} ## end sub parse_incus_vms

# _incus_disk
#
# Turns an Incus or LXD disk device of a VM into a disk row, as kept in
# raw.disks of a VM item. Disks of the instance's own volume are
# POOL/INSTANCE, custom volumes POOL/VOLUME, and host paths as given.
# The cloud-init and agent config drives are not disks of the guest's,
# so are left out.
#
# Args...
#   - instance :: The instance's name, such as 'win'.
#   - device_name :: The device's name, such as 'root', the target.
#   - device :: Hash ref of the device's settings, such as
#     { type => 'disk', path => '/', pool => 'default', size => '20GiB' }.
#
# Returns a hash ref of source, target, bus, format, size in bytes,
# allocated, and readonly, or undef for a config drive or a disk with
# no source.
#
# Example...
#   _incus_disk( 'win', 'root', { type => 'disk', path => '/', pool => 'default', size => '20GiB' } );
#   # { source => 'default/win', target => 'root', bus => undef, format => undef,
#   #   size => 21474836480, allocated => undef, readonly => 0 }
sub _incus_disk {
	my ( $instance, $device_name, $device ) = @_;

	my $source = $device->{source};
	return undef if defined($source) && $source =~ /\A(?:cloud-init|agent):/;
	if ( defined( $device->{pool} ) ) {
		$source = $device->{pool} . '/' . ( $source // $instance );
	}
	return undef if !defined($source);

	return {
		source    => $source,
		target    => $device_name,
		bus       => $device->{'io.bus'},
		format    => undef,
		size      => System::InvAndConf::Util::size_bytes( $device->{size}, unit => 'B', decimal_b => 1, whole => 1 ),
		allocated => undef,
		readonly  => ( lc( $device->{readonly} // '' ) eq 'true' ? 1 : 0 ),
	};
} ## end sub _incus_disk

=head2 libvirt

Returns an array ref of VM items for every libvirt domain on
C<$LIBVIRT_URI>, running or not. Empty if virsh is not installed or
libvirt's socket is not there.
Dies if listing the domains or reading one's XML fails. A disk whose size
can not be read has it undef, and C<autostart> is undef if virsh can
not list by it.

=cut

sub libvirt {
	return [] if !defined( System::InvAndConf::Util::find_in_path('virsh') );
	# libvirtd or the modular virtqemud, in /run or the older /var/run.
	my @sockets;
	foreach my $socket_name (qw(libvirt-sock virtqemud-sock)) {
		push( @sockets, '/run/libvirt/' . $socket_name, '/var/run/libvirt/' . $socket_name );
	}
	my $socket_found = first { -S System::InvAndConf::Util::root_path($_) } @sockets;
	return [] if !defined($socket_found);

	my @virsh            = ( 'virsh', '-r', '-c', $LIBVIRT_URI );
	my $all_names_output = System::InvAndConf::Util::run_command( @virsh, 'list', '--all', '--name' );
	die( 'virsh list failed' . "\n" ) if !defined($all_names_output);
	my $running_output = System::InvAndConf::Util::run_command( @virsh, 'list', '--name' );
	die( 'virsh list failed' . "\n" ) if !defined($running_output);
	my %running_names;
	foreach my $running_name ( split( /\n/, $running_output ) ) {
		next if $running_name eq '';
		$running_names{$running_name} = 1;
	}
	# Older virsh may not have --autostart, leaving it unknown.
	my $autostart_output = System::InvAndConf::Util::run_command( @virsh, 'list', '--all', '--autostart', '--name' );
	my %autostart_names;
	foreach my $autostart_name ( split( /\n/, $autostart_output // '' ) ) {
		next if $autostart_name eq '';
		$autostart_names{$autostart_name} = 1;
	}

	my @vms;
	foreach my $name ( sort( grep { $_ ne '' } split( /\n/, $all_names_output ) ) ) {
		my $xml = System::InvAndConf::Util::run_command( @virsh, 'dumpxml', $name );
		die( 'virsh dumpxml failed for ' . $name . "\n" ) if !defined($xml);
		my $domain = parse_virsh_dumpxml($xml);
		# The sizes, from domblkinfo, left undef for a disk it can not read,
		# such as one whose file is gone.
		foreach my $disk ( @{ $domain->{disks} } ) {
			my $blkinfo
				= System::InvAndConf::Util::run_command( @virsh, 'domblkinfo', $name,
					$disk->{target} // $disk->{source} );
			$disk->{size}      = undef;
			$disk->{allocated} = undef;
			next if !defined($blkinfo);
			$disk->{size}      = $1 if $blkinfo =~ /^Capacity:\s+([0-9]+)/m;
			$disk->{allocated} = $1 if $blkinfo =~ /^Allocation:\s+([0-9]+)/m;
		} ## end foreach my $disk ( @{ $domain->{disks} } )
		my %vm = (
			name          => $name,
			kind          => 'libvirt',
			hypervisor    => $domain->{hypervisor},
			uuid          => $domain->{uuid},
			vcpus         => $domain->{vcpus},
			memory        => $domain->{memory},
			mac_addresses => join( ',', @{ $domain->{mac_addresses} } ),
			disks         => join( ',', map { $_->{source} } @{ $domain->{disks} } ),
			pci_devices   => join( ',', @{ $domain->{pci_devices} } ),
			managed_by    => 'libvirt',
			running       => 0,
			autostart     => undef,
			raw           => { os => $domain->{os}, disks => $domain->{disks} },
		);
		if ( $running_names{$name} ) {
			$vm{running} = 1;
		}
		if ( defined($autostart_output) ) {
			$vm{autostart} = $autostart_names{$name} ? 1 : 0;
		}
		push( @vms, \%vm );
	} ## end foreach my $name ( sort( grep { $_ ne '' } split...))

	return \@vms;
} ## end sub libvirt

=head2 parse_virsh_dumpxml

Pulls what is inventoried out of a libvirt domain's XML, as printed by
C<virsh dumpxml>. Returns a hash ref of...

- hypervisor :: The domain type, such as C<kvm>.

- uuid, vcpus :: As the domain has them.

- memory :: In bytes.

- mac_addresses :: Array ref.

- disks :: Array ref of the disk devices, leaving out CD-ROMs, each a
hash ref of...

=over 4

- source :: The file, device, network name, or C<POOL/VOLUME>.

- target :: Such as C<vda>.

- bus :: Such as C<virtio>.

- format :: The driver type, such as C<qcow2>.

- readonly :: 1 or 0.

=back

- pci_devices :: Sorted array ref of the host PCI addresses of its PCI
C<hostdev> devices and C<hostdev> interfaces.

- os :: The libosinfo ID, if set.

    my $domain = parse_virsh_dumpxml($xml);
    # { hypervisor => 'kvm', uuid => '...', vcpus => 2, memory => 2147483648,
    #   mac_addresses => ['52:54:00:aa:bb:cc'],
    #   disks => [ { source => '/var/lib/libvirt/images/db1.qcow2', target => 'vda', bus => 'virtio',
    #                format => 'qcow2', readonly => 0 } ],
    #   pci_devices => ['0000:01:00.0'], os => 'http://debian.org/debian/12' }

=cut

sub parse_virsh_dumpxml {
	my ($xml) = @_;

	$xml //= '';
	my %domain;
	$domain{mac_addresses} = [];
	$domain{disks}         = [];
	$domain{pci_devices}   = [];
	$domain{hypervisor}    = undef;
	$domain{uuid}          = undef;
	$domain{vcpus}         = undef;
	$domain{os}            = undef;

	if ( $xml =~ /<domain\s[^>]*\btype=['"]([^'"]+)['"]/ ) {
		$domain{hypervisor} = $1;
	}
	if ( $xml =~ /<uuid>\s*([^<\s]+)\s*<\/uuid>/ ) {
		$domain{uuid} = $1;
	}
	if ( $xml =~ /<vcpu\b[^>]*>\s*([0-9]+)\s*<\/vcpu>/ ) {
		$domain{vcpus} = $1;
	}
	if ( $xml =~ /<libosinfo:os\s+id=['"]([^'"]+)['"]/ ) {
		$domain{os} = $1;
	}
	if ( $xml =~ /<memory\b([^>]*)>\s*([0-9]+)\s*<\/memory>/ ) {
		my $attributes = $1;
		my $amount     = $2;
		# libvirt's default unit is KiB.
		my $unit = 'KiB';
		if ( $attributes =~ /\bunit=['"]([^'"]+)['"]/ ) {
			$unit = $1;
		}
		$domain{memory}
			= System::InvAndConf::Util::size_bytes( $amount . $unit, unit => 'B', decimal_b => 1, whole => 1 );
	} ## end if ( $xml =~ /<memory\b([^>]*)>\s*([0-9]+)\s*<\/memory>/)
	my %macs;
	while ( $xml =~ /<mac\s+address=['"]([^'"]+)['"]/g ) {
		my $mac = $1;
		$macs{ lc($mac) } = 1;
	}
	$domain{mac_addresses} = [ sort( keys(%macs) ) ];
	while ( $xml =~ /<disk\b([^>]*)>(.*?)<\/disk>/gs ) {
		my $attributes = $1;
		my $body       = $2;
		next if $attributes !~ /\bdevice=['"]disk['"]/;
		# A file, block device, network disk, or pool volume, the last as
		# POOL/VOLUME.
		next if $body !~ /<source\b([^>]*)>/;
		my $source_attributes = $1;
		my $source;
		if ( $source_attributes =~ /\b(?:file|dev|name)=['"]([^'"]+)['"]/ ) {
			$source = $1;
		} elsif ( $source_attributes =~ /\bvolume=['"]([^'"]+)['"]/ ) {
			$source = $1;
			if ( $source_attributes =~ /\bpool=['"]([^'"]+)['"]/ ) {
				$source = $1 . '/' . $source;
			}
		} else {
			next;
		}
		my %disk = ( source => $source, target => undef, bus => undef, format => undef, readonly => 0 );
		if ( $body =~ /<target\b([^>]*)>/ ) {
			my $target_attributes = $1;
			$disk{target} = $1 if $target_attributes =~ /\bdev=['"]([^'"]+)['"]/;
			$disk{bus}    = $1 if $target_attributes =~ /\bbus=['"]([^'"]+)['"]/;
		}
		if ( $body =~ /<driver\b[^>]*\btype=['"]([^'"]+)['"]/ ) {
			$disk{format} = $1;
		}
		$disk{readonly} = 1 if $body =~ /<readonly\s*\/>/;
		push( @{ $domain{disks} }, \%disk );
	} ## end while ( $xml =~ /<disk\b([^>]*)>(.*?)<\/disk>/gs)
	# A PCI hostdev, or an SR-IOV VF as a hostdev interface, has the host's
	# address in its source, such as
	# <source><address domain='0x0000' bus='0x01' slot='0x00' function='0x0'/></source>.
	# The address outside the source is where the guest sees it.
	my %pci_devices;
	while ( $xml =~ /<(hostdev|interface)\b([^>]*)>(.*?)<\/\1>/gs ) {
		my $element    = $1;
		my $attributes = $2;
		my $body       = $3;
		if ( $element eq 'hostdev' ) {
			next if $attributes !~ /\btype=['"]pci['"]/;
		} else {
			next if $attributes !~ /\btype=['"]hostdev['"]/;
		}
		next if $body !~ /<source\b[^>]*>(.*?)<\/source>/s;
		my $source = $1;
		next if $source !~ /<address\b([^>]*)\/?>/;
		my $address_attributes = $1;
		my %part;
		foreach my $part_name (qw(domain bus slot function)) {
			if ( $address_attributes =~ /\b$part_name=['"](?:0x)?([0-9a-f]+)['"]/i ) {
				$part{$part_name} = hex($1);
			}
		}
		next if grep { !defined( $part{$_} ) } qw(bus slot function);
		my $address = sprintf( '%04x:%02x:%02x.%x', $part{domain} // 0, @part{qw(bus slot function)} );
		$pci_devices{$address} = 1;
	} ## end while ( $xml =~ /<(hostdev|interface)\b([^>]*)>(.*?)<\/\1>/gs)
	$domain{pci_devices} = [ sort( keys(%pci_devices) ) ];

	return \%domain;
} ## end sub parse_virsh_dumpxml

1;
