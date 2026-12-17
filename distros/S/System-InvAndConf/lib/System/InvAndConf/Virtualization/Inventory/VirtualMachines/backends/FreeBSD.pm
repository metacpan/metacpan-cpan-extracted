package System::InvAndConf::Virtualization::Inventory::VirtualMachines::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                                        qw(-no_match_vars);
use File::Basename                                                 qw(basename);
use System::InvAndConf::Util                                       qw();
use System::InvAndConf::Virtualization::Inventory::VirtualMachines qw();

=head1 NAME

System::InvAndConf::Virtualization::Inventory::VirtualMachines::backends::FreeBSD - FreeBSD hosted VMs

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

bhyve. VMs set up via vm-bhyve are listed whether running or not, from
their configs under C<vm_dir>. Any other running VM, from C</dev/vmm>,
is listed by name only.

A vm-bhyve VM is C<autostart> if it is in C<vm_list>. Disk sizes are
from the file, or for a zvol, C<volsize> and C<used> from ZFS.

=head1 METHODS

=head2 collect

Returns an array ref of VM items. Dies if C<vm_dir> is a ZFS dataset
whose mountpoint can not be found.

=cut

sub collect {
	my %vms;

	my $vm_dir = System::InvAndConf::Util::run_command( 'sysrc', '-n', 'vm_dir' );
	if ( defined($vm_dir) ) {
		$vm_dir =~ s/\s+\z//;
		# vm_dir may be "zfs:pool/dataset", in which case use its mountpoint.
		my $dataset;
		if ( $vm_dir =~ /\Azfs:(.+)\z/ ) {
			$dataset = $1;
			$vm_dir
				= System::InvAndConf::Util::run_command( 'zfs', 'get', '-H', '-o', 'value', 'mountpoint', $dataset );
			die( 'zfs get mountpoint failed for vm_dir' . "\n" ) if !defined($vm_dir);
			$vm_dir =~ s/\s+\z//;
		}
		# vm_list, the VMs started at boot, unset being none.
		my %autostart_names;
		my $vm_list = System::InvAndConf::Util::run_command( 'sysrc', '-n', 'vm_list' ) // '';
		foreach my $autostart_name ( split( /\s+/, $vm_list ) ) {
			$autostart_names{$autostart_name} = 1;
		}
		foreach my $dir ( sort( glob( System::InvAndConf::Util::root_path( $vm_dir . '/*' ) ) ) ) {
			my $name = basename($dir);
			next if $name =~ /\A\./;
			my $conf = System::InvAndConf::Util::read_text( $dir . '/' . $name . '.conf' );
			next if !defined($conf);
			my $vm_dataset;
			$vm_dataset = $dataset . '/' . $name if defined($dataset);
			my $vm = vm_bhyve_item( $name, $vm_dir . '/' . $name, parse_vm_bhyve_conf($conf), $vm_dataset );
			$vm->{autostart} = $autostart_names{$name} ? 1 : 0;
			# The sizes, from the file, or for a zvol, from ZFS, left undef
			# where neither can be read.
			foreach my $disk ( @{ $vm->{raw}{disks} } ) {
				if ( $disk->{source} =~ /\A\/dev\/zvol\/(.+)\z/ ) {
					my $zfs_output
						= System::InvAndConf::Util::run_command( 'zfs', 'get', '-Hp', '-o', 'value', 'volsize,used',
							$1 ) // '';
					my @zvol_sizes = split( /\n/, $zfs_output );
					$disk->{size}      = $zvol_sizes[0] if ( $zvol_sizes[0] // '' ) =~ /\A[0-9]+\z/;
					$disk->{allocated} = $zvol_sizes[1] if ( $zvol_sizes[1] // '' ) =~ /\A[0-9]+\z/;
				} else {
					my @stat = stat( System::InvAndConf::Util::root_path( $disk->{source} ) );
					next if !@stat;
					$disk->{size}      = $stat[7];
					$disk->{allocated} = $stat[12] * 512;
				}
			} ## end foreach my $disk ( @{ $vm->{raw}{disks} } )
			$vms{$name} = $vm;
		} ## end foreach my $dir ( sort( glob( System::InvAndConf::Util::root_path...)))
	} ## end if ( defined($vm_dir) )

	foreach my $device ( glob( System::InvAndConf::Util::root_path('/dev/vmm/*') ) ) {
		my $name = basename($device);
		if ( !defined( $vms{$name} ) ) {
			$vms{$name} = { name => $name, kind => 'bhyve', hypervisor => 'bhyve', autostart => undef };
		}
		$vms{$name}{running} = 1;
	}
	foreach my $vm ( values(%vms) ) {
		if ( !defined( $vm->{running} ) ) {
			$vm->{running} = 0;
		}
	}

	my @sorted_vms;
	foreach my $vm_name ( sort( keys(%vms) ) ) {
		push( @sorted_vms, $vms{$vm_name} );
	}

	return \@sorted_vms;
} ## end sub collect

=head2 parse_vm_bhyve_conf

Parses a vm-bhyve config, lines of C<key=value> with optional quotes,
into a hash ref. Comments and blank lines are ignored.

    parse_vm_bhyve_conf(qq{cpu=2\nmemory=2G\nnetwork0_mac="58:9c:fc:00:11:22"\n});
    # { cpu => 2, memory => '2G', network0_mac => '58:9c:fc:00:11:22' }

=cut

sub parse_vm_bhyve_conf {
	my ($text) = @_;

	my %conf;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line !~ /\A\s*([A-Za-z0-9_]+)\s*=\s*(.*?)\s*\z/;
		my $key   = $1;
		my $value = $2;
		$value =~ s/\A(["'])(.*)\1\z/$2/;
		$conf{$key} = $value;
	}

	return \%conf;
} ## end sub parse_vm_bhyve_conf

=head2 vm_bhyve_item

Builds a VM item from a parsed vm-bhyve config.

- name :: The VM name.

- dir :: The VM's dir, which disk files are relative to.

- conf :: The hash ref from L</parse_vm_bhyve_conf>.

- dataset :: The VM's ZFS dataset, such as C<tank/vm/db1>, if C<vm_dir>
is on ZFS, which zvol disks are under. Optional.

Memory without a unit is in MB, as for bhyve. Disks backed by a file,
the default C<diskN_dev>, are given as full paths, and zvols as their
C</dev/zvol> path when the dataset is known. The C<passthruN> keys, such
as C<2/0/0>, bus, slot, and function, give the PCI devices passed
through.

C<raw.disks> has a row per disk, as in
L<System::InvAndConf::Virtualization::Inventory::VirtualMachines/collect_disks>
but without C<vm> and C<kind>, with C<target> C<diskN>, C<bus> its
C<diskN_type>, such as C<virtio-blk>, and C<format> its C<diskN_dev>,
such as C<file> or C<sparse-zvol>. C<size> and C<allocated> are undef,
L</collect> filling them in.

    vm_bhyve_item( 'db1', '/vm/db1', { cpu => 2, memory => '2G', disk0_name => 'disk0.img' } );
    # { name => 'db1', kind => 'bhyve', hypervisor => 'bhyve', vcpus => 2, memory => 2147483648,
    #   disks => '/vm/db1/disk0.img', managed_by => 'vm-bhyve',
    #   raw => { disks => [ { source => '/vm/db1/disk0.img', target => 'disk0', format => 'file', ... } ] }, ... }

=cut

sub vm_bhyve_item {
	my ( $name, $dir, $conf, $dataset ) = @_;

	# Returns the keys such as disk0_name and disk1_name for a suffix such
	# as name, sorted by their number.
	my $indexed_keys = sub {
		my ($suffix)      = @_;
		my @matching_keys = grep { /\A[a-z]+[0-9]+_\Q$suffix\E\z/ } keys( %{$conf} );
		my @sorted_keys   = sort { _first_number($a) <=> _first_number($b) } @matching_keys;
		return @sorted_keys;
	};

	my @disks;
	foreach my $key ( $indexed_keys->('name') ) {
		next if $key !~ /\Adisk([0-9]+)_/;
		my $index  = $1;
		my $source = $conf->{$key};
		# diskN_dev is what backs it, diskN_type how the guest sees it.
		my $backing = $conf->{ 'disk' . $index . '_dev' } // 'file';
		if ( $backing eq 'file' && $source !~ /\A\// ) {
			# File disks may be relative to the VM's dir.
			$source = $dir . '/' . $source;
		} elsif ( $backing =~ /zvol\z/ && defined($dataset) ) {
			# zvol and sparse-zvol disks are datasets under the VM's.
			$source = '/dev/zvol/' . $dataset . '/' . $source;
		}
		push(
			@disks,
			{
				source    => $source,
				target    => 'disk' . $index,
				bus       => $conf->{ 'disk' . $index . '_type' },
				format    => $backing,
				size      => undef,
				allocated => undef,
				readonly  => 0,
			}
		);
	} ## end foreach my $key ( $indexed_keys->('name') )
	my %macs;
	foreach my $key ( $indexed_keys->('mac') ) {
		next if $key !~ /\Anetwork/;
		$macs{ lc( $conf->{$key} ) } = 1;
	}

	my %pci_devices;
	foreach my $key ( keys( %{$conf} ) ) {
		next if $key !~ /\Apassthru[0-9]+\z/;
		my $address = System::InvAndConf::Util::parse_pci_address( $conf->{$key} );
		$pci_devices{$address} = 1 if defined($address);
	}

	return {
		name       => $name,
		kind       => 'bhyve',
		hypervisor => 'bhyve',
		uuid       => $conf->{uuid},
		vcpus      => System::InvAndConf::Virtualization::Inventory::VirtualMachines::cpu_count( $conf->{cpu} ),
		memory     => System::InvAndConf::Util::size_bytes( $conf->{memory}, unit => 'M', decimal_b => 1, whole => 1 ),
		mac_addresses => join( ',', sort( keys(%macs) ) ),
		disks         => join( ',', map { $_->{source} } @disks ),
		pci_devices   => join( ',', sort( keys(%pci_devices) ) ),
		managed_by    => 'vm-bhyve',
		raw           => { guest => $conf->{guest}, loader => $conf->{loader}, disks => \@disks },
	};
} ## end sub vm_bhyve_item

# _first_number
#
# Gets the first run of digits in a name, for sorting keys such as
# disk2_name and disk10_name by number.
#
# Args...
#   - name :: A name holding digits, such as 'disk10_name'.
#
# Returns the number, or undef if there is none.
#
# Example...
#   _first_number('disk10_name');    # 10
sub _first_number {
	my ($name) = @_;

	if ( $name =~ /([0-9]+)/ ) {
		my $number = $1;
		return $number;
	}

	return undef;
} ## end sub _first_number

1;
