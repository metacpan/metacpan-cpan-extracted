package System::InvAndConf::Storage::Inventory::StorageControllers::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                    qw(-no_match_vars);
use File::Basename             qw(basename);
use System::InvAndConf::Util   qw();
use System::InvAndConf::Sysfs  qw();
use System::InvAndConf::PCIIDs qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::StorageControllers::backends::Linux - Linux storage controllers

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

C</sys/class/scsi_host/*>, one per PCI device, with FC WWNs from
C</sys/class/fc_host/*>. An AHCI controller has a host per port, so its
first host gives the name and the rest are listed in C<raw>.

Fields come from the driver's own host attrs where it has them, such as
C<board_name>, C<version_fw>, and C<host_sas_address> for mpt3sas, the
model falling back to C<pci.ids>.

=head1 METHODS

=head2 collect

Returns an array ref of storage controller items.

=cut

sub collect {
	my $pci_ids;
	my %controllers;

	# Sort the hosts by number, so host10 comes after host9.
	my @host_dirs = glob( System::InvAndConf::Util::root_path('/sys/class/scsi_host/host[0-9]*') );
	my @unsorted_hosts;
	foreach my $host_dir (@host_dirs) {
		push( @unsorted_hosts, basename($host_dir) );
	}
	my @hosts = sort { _trailing_number($a) <=> _trailing_number($b) } @unsorted_hosts;

	foreach my $host (@hosts) {
		my $dir         = System::InvAndConf::Util::root_path( '/sys/class/scsi_host/' . $host );
		my $pci_address = System::InvAndConf::Sysfs::pci_host_address( readlink($dir) );
		next if !defined($pci_address);

		# Returns the first of the named attributes of this host that has
		# a value, or undef if none do. Drivers name them differently.
		my $first_host_attr = sub {
			my (@names) = @_;
			foreach my $name (@names) {
				my $value = System::InvAndConf::Util::read_text( $dir . '/' . $name );
				return $value if defined($value);
			}
			return undef;
		};
		my $driver = $first_host_attr->('proc_name');
		my $fc_dir = System::InvAndConf::Util::root_path( '/sys/class/fc_host/' . $host );
		my $is_fc  = -d $fc_dir;
		my $is_sas = -d System::InvAndConf::Util::root_path( '/sys/class/sas_host/' . $host );

		my $controller = $controllers{$pci_address};
		if ( !defined($controller) ) {
			$controller = {
				name         => $host,
				pci_address  => $pci_address,
				driver       => $driver,
				kind         => controller_kind( $driver, $is_fc, $is_sas ),
				model        => $first_host_attr->(qw(board_name model_name modelname)),
				firmware     => $first_host_attr->(qw(version_fw fw_version fwrev firmware_revision)),
				bios_version => $first_host_attr->(qw(version_bios optrom_bios_version option_rom_version)),
				sas_address  => $first_host_attr->('host_sas_address'),
				wwpn         => undef,
				wwnn         => undef,
				raw          => { hosts => [] },
			};
			$controllers{$pci_address} = $controller;
			if ( !defined( $controller->{model} ) ) {
				if ( !defined($pci_ids) ) {
					$pci_ids = System::InvAndConf::PCIIDs::load();
				}
				my $pci_dir = '/sys/bus/pci/devices/' . $pci_address;
				my $vendor  = lc( System::InvAndConf::Util::read_root( $pci_dir . '/vendor' ) // '' );
				my $device  = lc( System::InvAndConf::Util::read_root( $pci_dir . '/device' ) // '' );
				$vendor =~ s/\A0x//;
				$device =~ s/\A0x//;
				$controller->{model} = $pci_ids->{vendors}{$vendor}{devices}{$device};
			} ## end if ( !defined( $controller->{model} ) )
		} ## end if ( !defined($controller) )
		push( @{ $controller->{raw}{hosts} }, $host );

		# An FC card has a PCI function, and so a controller, per port.
		if ($is_fc) {
			if ( !defined( $controller->{wwpn} ) ) {
				$controller->{wwpn} = System::InvAndConf::Util::read_text( $fc_dir . '/port_name' );
			}
			if ( !defined( $controller->{wwnn} ) ) {
				$controller->{wwnn} = System::InvAndConf::Util::read_text( $fc_dir . '/node_name' );
			}
			if ( !defined( $controller->{raw}{supported_speeds} ) ) {
				$controller->{raw}{supported_speeds}
					= System::InvAndConf::Util::read_text( $fc_dir . '/supported_speeds' );
			}
		} ## end if ($is_fc)
	} ## end foreach my $host (@hosts)

	my @sorted_controllers;
	foreach my $pci_address ( sort( keys(%controllers) ) ) {
		push( @sorted_controllers, $controllers{$pci_address} );
	}

	return \@sorted_controllers;
} ## end sub collect

# _trailing_number
#
# Gets the number at the end of a name, for sorting names such as host2
# and host10 by number.
#
# Args...
#   - name :: A name ending in digits, such as 'host10'.
#
# Returns the trailing number, or undef if there is none.
#
# Example...
#   _trailing_number('host10');    # 10
sub _trailing_number {
	my ($name) = @_;

	if ( $name =~ /([0-9]+)\z/ ) {
		my $number = $1;
		return $number;
	}

	return undef;
} ## end sub _trailing_number

=head2 controller_kind

Works out the kind of a storage controller from its driver, as in
C<proc_name>, and if it has an FC or SAS host. Returns C<fc>, C<raid>,
C<sas>, C<sata>, C<virtio>, or C<scsi>.

- driver :: The driver name, such as C<mpt3sas>, may be undef.

- fc :: True if it has a C</sys/class/fc_host> entry.

- sas :: True if it has a C</sys/class/sas_host> entry.

    controller_kind( 'qla2xxx', 1, 0 );         # 'fc'
    controller_kind( 'megaraid_sas', 0, 0 );    # 'raid'
    controller_kind( 'ahci', 0, 0 );            # 'sata'

=cut

sub controller_kind {
	my ( $driver, $fc, $sas ) = @_;

	$driver //= '';
	return 'fc'     if $fc;
	return 'raid'   if $driver =~ /\A(?:megaraid(?:_sas)?|aacraid|hpsa|smartpqi|3w-.*|arcmsr|ips|cciss)\z/;
	return 'sas'    if $sas;
	return 'sas'    if $driver =~ /\A(?:mpt[23]sas|mpi3mr|isci|pm80xx|hisi_sas.*|mvsas)\z/;
	return 'sata'   if $driver =~ /\A(?:ahci|ata_piix|sata_.*|pata_.*)\z/;
	return 'virtio' if $driver eq 'virtio_scsi';

	return 'scsi';
} ## end sub controller_kind

1;
