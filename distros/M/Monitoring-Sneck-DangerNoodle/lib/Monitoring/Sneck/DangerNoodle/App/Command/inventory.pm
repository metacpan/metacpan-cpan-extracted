package Monitoring::Sneck::DangerNoodle::App::Command::inventory;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Monitoring::Sneck::DangerNoodle::App -command;
use POSIX qw(strftime);

=head1 NAME

Monitoring::Sneck::DangerNoodle::App::Command::inventory - show and search inventory

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    dangernoodle inventory show <slug:group:instance> [-t <type>] [-r]
    dangernoodle inventory list -t <type> [-s <slug>] [-g <group>] [-i <instance>]
        [-O <os>] [-R <os release>] [-K <kernel>] [--var <name=pattern>] [--iwhere <type=filter>] [-r]
        [-A <agent version>] [-V <virtualization>] [--offline|--online] [--not-seen <age>] [--paused|--not-paused] [--needs-reboot|--no-needs-reboot] [--cmdb|--no-cmdb]
        [--unsigned] [--where <field op value>] [--as-of <time>]
    dangernoodle inventory find <serial|uuid|asset tag|mac|wwn|sas address|ip|machine id|ssh host key|image digest|repo URL|firmware version|iqn|pci address>
    dangernoodle inventory locate <ip|mac> [-r]
    dangernoodle inventory unmanaged [-s <slug>] [-g <group>] [-i <instance>] [...]
    dangernoodle inventory dhcp [-s <slug>] [-g <group>] [-i <instance>] [...]
    dangernoodle inventory history <slug:group:instance> [-t <type>]
    dangernoodle inventory health [-s <slug>] [-g <group>] [-i <instance>] [...] [--skipped]
    dangernoodle inventory clones [-s <slug>] [-g <group>] [-i <instance>] [...] [--kind <kind>]
    dangernoodle inventory tables [--create <section> | --update <section> [--rekey-fresh] [--drop-history] [-y] | --drop <section> [--force]]

=head1 DESCRIPTION

-t is one of system, cpus, cpu_vulnerabilities, numa_nodes, memory_modules, hugepages, fru,
memory_arrays, pci_devices, pci_slots, system_slots, usb_devices,
block_devices, raid_controllers, raid_volumes, raid_disks,
enclosure_slots, iscsi_sessions, fc_ports, iscsi_targets,
iscsi_luns, iscsi_target_sessions, multipath, vpn_tunnels,
dhcp_scopes, dhcp_reservations, dhcp_leases,
network_interfaces, ip_addresses, optics, partitions,
filesystems, storage_pools, storage_volumes, storage_controllers, oslvms,
virtual_machines, vm_disks, holds, oslvm_holds, repos, oslvm_repos, package_proxies,
auto_updates,
services, oslvm_services, stale_processes, listening, oslvm_listening, arp, bridge_fdb,
wireless_radios, wireless_interfaces, wireless_stations, wireless_seen,
running_packages, oslvm_running_packages,
network_neighbors, managed_files, users, oslvm_users, groups, oslvm_groups,
sysctls, kernel_modules, fstab,
oslvm_fstab, zfs_datasets, bmc, bmc_lan, bmc_users, time, time_servers,
locale, oslvm_locale, locales, oslvm_locales, resolver, dns_servers, hosts_entries, boot, boot_settings,
boot_environments, firmware, ups, certificates, shares, share_clients, share_settings,
logging, audit, config_units, unit_drift, trust_keys, agent_settings, or a section of a
area from another distro, such as poudriere_jails. Packages
and vulnerabilities are shown by C<dangernoodle package> and C<dangernoodle vuln>.

-r includes rows no longer present.

--as-of lists the type as it was at a past time, anything PostgreSQL
takes, such as C<2026-10-01> or C<'2026-10-01 14:00'>, rebuilt from the
history, for incident response and audits. Each row is as it was then,
-r adding those already gone, and --where filters those. The instance
filter matches instances as they are now, so a instance deleted since
is left out. It can go back as far as prune_history and prune_inventory
keep, 365 days by default.

    dangernoodle inventory list -t packages -g web --as-of 2026-10-01 --where 'name=openssl*'

For list, the instance filter is the same as for C<instance list>.
--iwhere takes inventory filters as C<TYPE=FILTER>, which unlike
--where may name another type. Each may be given more than once, and
all but --iwhere comma separated.

find searches every instance for the value given, a serial, UUID, MAC,
and so on, and says which rows matched. A MAC may be written with
colons, dashes, Cisco's dots, or nothing between. For a ARP entry,
detail is its MAC. Area sections are searched by the row fields their
agents name for it, such as a jail's IP. history shows changes to an
instance's inventory, -t limiting it to one type.

locate works out who a IP or MAC is and who sees it: the instance whose
interface it is, the VM or OSLVM it is, its DHCP lease or reservation,
the instances whose ARP or NDP tables have it, with when each last
reported it, the bridge ports it is behind, a VM's tap or a physical
port it is out beyond, and the switch ports LLDP hears on those
interfaces, the owner's port being where the device itself is plugged
in. With no owner or guest it says it is unmanaged, and it warns when
the seers have more than one MAC for a address. -r includes rows no
longer present. ARP is only seen on the local network, and is as of
each seer's last report.

    dangernoodle inventory locate 192.0.2.50
    dangernoodle inventory locate 0000.5e00.5332

unmanaged lists the MACs in the ARP, NDP, and bridge forwarding tables
of the instances matched that no instance, VM, or OSLVM is, devices on
the network DangerNoodle does not know, with their addresses, a DHCP
lease's hostname if one has it, who sees them, and when they were first
and last seen. It takes the same instance filter as list, choosing
whose tables to look in. Whether something is managed is checked against
every instance.

    dangernoodle inventory unmanaged -g web

dhcp checks the DHCP servers of the instances matched against what their
ARP and NDP tables see: C<reservation_mac>, a reserved address seen with
another MAC, C<reservation_leased>, one the same server leased to
another MAC, and C<static_in_pool>, a address inside a pool seen with no
lease or reservation, a host set by hand where the server will hand it
out again. It takes the same instance filter as list, the servers and
seers both being from those matched.

    dangernoodle inventory dhcp

health lists why agents could not collect parts of their inventory,
each inventory section and error with how many instances have it and
which, most first, so unknown drift has a cause and a fix. It takes the
same instance filter as list. --skipped also lists sections skipped
with no error, as those turned off in the agent's config.

    dangernoodle inventory health -g db

clones lists machine IDs, system UUIDs, SSH host keys, MACs, and IPs
that instances not related to each other share, what cloned VMs and
reused images look like. A guest and its host, or a container and
another guest of its host, are related, so not listed for what they
share by design. --kind limits it to C<machine_id>, C<system_uuid>,
C<ssh_host_key>, C<mac>, or C<ip>, and may be given more than once or
comma separated. It takes the same instance filter as list, comparing
only the instances it matches. C<clone_ignore> in the config leaves out
shared addresses such as keepalived ones. See
L<Monitoring::Sneck::DangerNoodle::Inventory/CLONES>.

    dangernoodle inventory clones -g web --kind machine_id,ssh_host_key

--unsigned limits repos and oslvm_repos to those without signature
checks.

--where filters list on the type's fields, as C<field>, an operator, and
a value, and may be given more than once, each having to match. The
fields are those of the type, plus C<key>, C<first_seen>, C<last_seen>,
and C<removed_at>, and the C<oslvm_> types' C<oslvm>. An unknown field is
refused, listing the type's fields. A section of a area from another
distro, such as C<poudriere_jails>, takes any field of its rows,
compared as text, or as a number when compared with E<gt> and the like
to a number. C<data.FIELD> always means that field of its rows,
so a row field named C<key>, C<first_seen>, C<last_seen>, or
C<removed_at> can be used. It is refused for other types. show and list
print its rows' fields as columns.

    dangernoodle inventory list -t poudriere_jails --where 'version=14.*'
    dangernoodle inventory list -t poudriere_jails --where 'data.key=main'

- = :: Matches. A plain value is an exact match ignoring case, one with
C<*> or C<?> a glob over the whole field, and C</re/> a case insensitive
regex. An empty value matches unset or empty.

- != :: Does not match, rows with it unset included.

- !!= :: Does not match and is set. An empty value means set and not
empty.

- E<gt>, E<gt>=, E<lt>, E<lt>= :: Compares, as numbers for number
fields, as times for C<first_seen> and the like, else as text.

Numbers, true or false fields, and times take a plain value, true or
false being C<1>, C<0>, C<true>, C<false>, C<yes>, or C<no>.

    dangernoodle inventory list -t services --where 'name=nginx*' --where running=0
    dangernoodle inventory list -t listening --where port=5432 -g db
    dangernoodle inventory list -t share_clients --where 'options=/no_root_squash/'
    dangernoodle inventory list -t kernel_modules --where 'name=zfs*' -O freebsd
    dangernoodle inventory list -t block_devices --where 'size>=1000000000000'
    dangernoodle inventory list -t users --where 'shell!!=/nologin/'

Quote filters holding C<!>, C<E<gt>>, C<E<lt>>, or a glob, as the shell
would take them otherwise, especially C<!!>, which the shell expands as
history.

tables lists the sections of areas from other distros, whether each has a
table of its own, and what --update would do to one whose area changed.
migrate makes the table of each section installed and keeps it in line.
--create does so for one now, moving its rows over, --update brings one
in line with its area as installed here, after listing the steps and
asking, and --drop drops one. They need admin. See
L<Monitoring::Sneck::DangerNoodle::Sections>.

    dangernoodle inventory tables
    dangernoodle inventory tables --create poudriere_jails
    dangernoodle inventory tables --update poudriere_jails

To refresh the inventory of instances now instead of waiting for the
agents to push it, create an inventory job.

    dangernoodle job create -t inventory -g web

=cut

sub abstract { return 'show and search inventory' }

sub usage_desc { return '%c inventory <show|list|find|locate|unmanaged|dhcp|history|health|clones|tables> [name|value] %o' }

sub opt_spec {
	my ($class) = @_;

	return (
		[ 'type|t=s',  'inventory type' ],
		[ 'removed|r', 'include rows no longer present' ],
		$class->filter_opt_spec(', for list'),
		[ 'unsigned', 'only repos without signature checks, for list of repos and oslvm_repos' ],
		[ 'where=s@', 'filter on a field, as field, a operator, and a value, such as running=0, for list' ],
		[ 'skipped',  'also sections skipped with no error, for health' ],
		[ 'kind=s@',  'clone kinds, such as machine_id or mac, for clones' ],
		[ 'as-of=s',  'as it was at this past time, such as 2026-10-01, for list' ],
		[ 'create=s',     'give this area section a table of its own, for tables' ],
		[ 'update=s',     'bring the table of this area section in line with its area, for tables' ],
		[ 'drop=s',       'drop the table of this area section, for tables' ],
		[ 'rekey-fresh',  'on a key change not worked out from columns, mark every row removed, for tables --update' ],
		[ 'drop-history', 'drop the history table when history becomes none, for tables --update' ],
		[ 'force',        'drop even though its area is still installed, for tables --drop' ],
		[ 'yes|y',        'do not ask before running the steps, for tables --update' ],
	);
} ## end sub opt_spec

sub actions {
	return {
		show      => 'action_show',
		list      => 'action_list',
		find      => 'action_find',
		locate    => 'action_locate',
		unmanaged => 'action_unmanaged',
		dhcp      => 'action_dhcp',
		history   => 'action_history',
		health    => 'action_health',
		clones    => 'action_clones',
		tables    => 'action_tables',
	};
} ## end sub actions

# See option_actions in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_actions {
	my ($self) = @_;

	my %option_actions = ( type => [ 'show', 'list', 'history' ], removed => [ 'show', 'list', 'locate' ] );
	foreach my $option ( $self->filter_options ) {
		$option_actions{$option} = [ 'list', 'health', 'clones', 'unmanaged', 'dhcp' ];
	}
	$option_actions{skipped}  = ['health'];
	$option_actions{kind}     = ['clones'];
	$option_actions{unsigned} = ['list'];
	$option_actions{where}    = ['list'];
	$option_actions{'as-of'}  = ['list'];
	foreach my $option (qw(create update drop rekey-fresh drop-history force yes)) {
		$option_actions{$option} = ['tables'];
	}

	return \%option_actions;
} ## end sub option_actions

# See option_values in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_values {
	require Monitoring::Sneck::DangerNoodle::Inventory;

	return { kind => [@Monitoring::Sneck::DangerNoodle::Inventory::CLONE_KINDS] };
}

# See option_names in Monitoring::Sneck::DangerNoodle::App::Command. The
# types include the area sections the daemon knows of.
sub option_names {
	my ($self) = @_;

	return { %{ $self->SUPER::option_names }, type => 'inventory-type' };
}

# See arg_names in Monitoring::Sneck::DangerNoodle::App::Command.
sub arg_names {
	return {
		show    => 'full-name',
		history => 'full-name',
	};
}

my @SYSTEM_ORDER = qw(
	os os_release kernel arch hostname
	system_vendor system_product system_version system_serial system_uuid
	board_vendor board_name board_version board_serial
	chassis_vendor chassis_type chassis_serial chassis_asset_tag
	bios_vendor bios_version bios_date
	memory_total swap_total swap_encrypted cpu_packages cpu_cores cpu_threads
	virtualization_type virtualization mac mac_mode mac_profiles kernel_taint kernel_taint_flags kernel_lockdown
	machine_id ssh_host_keys boot_time
	collected_at first_seen last_seen
);

my %COLUMNS = (
	system =>
		[qw(hostname os os_release virtualization system_vendor system_product system_serial memory_total cpu_threads)],
	cpus                  => [qw(key vendor model cores threads max_mhz microcode)],
	cpu_vulnerabilities   => [qw(name state status)],
	numa_nodes            => [qw(node cpus cpu_count memory)],
	memory_modules        => [qw(key size type speed manufacturer part_number serial)],
	hugepages             => [qw(size total free reserved surplus)],
	fru                   => [qw(fru_id name kind manufacturer product part_number serial wattage source)],
	pci_devices => [
		qw(address vendor_name device_name class_name driver iommu_group physical_slot numa_node held_by link_width
			link_width_max sriov_vfs physical_function)
	],
	pci_slots             => [qw(name address card_present power latch speed speed_max)],
	system_slots          => [qw(designation type width in_use length slot_id address)],
	memory_arrays         => [qw(array_id location use error_correction max_capacity slots slots_used)],
	usb_devices           => [qw(name vendor_id product_id manufacturer product serial)],
	block_devices => [
		qw(name size model serial transport rotational controller encrypted enclosure slot trim smart_passed bad_sectors
			wear)
	],
	enclosure_slots       => [qw(enclosure slot description device status fault locate enclosure_name)],
	raid_controllers      => [qw(controller name tool model serial firmware status cache_size battery_status)],
	raid_volumes          => [qw(controller volume device name level size state status spare cache_policy)],
	raid_disks            => [qw(controller slot state status vendor model serial firmware size media volumes)],
	iscsi_sessions        => [qw(target portal initiator state devices)],
	fc_ports              => [qw(kind host wwpn wwnn port_id roles state speed)],
	iscsi_targets         => [qw(target kind enabled persisted auth initiators portals)],
	iscsi_luns            => [qw(target lun backend path size serial name)],
	iscsi_target_sessions => [qw(target initiator address)],
	multipath             => [qw(name wwid state active_paths total_paths failed_paths policy size)],
	optics                => [qw(interface form_factor type connector vendor part serial wavelength)],
	network_interfaces    =>
		[qw(name kind mac driver speed mtu parent members members_down mode stp vlan_id arp description)],
	ip_addresses           => [qw(address prefix_length interface family origin dhcp_server vhid carp_state)],
	routes                 => [qw(destination gateway interface family metric kind source)],
	vpn_tunnels            => [qw(kind name role peer endpoint listen networks)],
	dhcp_scopes            => [qw(daemon subnet interface ranges routers lease_time failover)],
	dhcp_reservations      => [qw(daemon name mac client_id ip scope)],
	dhcp_leases            => [qw(daemon ip mac hostname scope)],
	link_settings          => [qw(interface group name value fixed)],
	partitions             => [qw(name scheme type_name size label uuid encrypted)],
	filesystems            => [qw(mountpoint source fstype size read_only encrypted trim trim_by)],
	storage_pools          => [qw(name kind level size members trim)],
	storage_volumes        => [qw(pool name device size type thin origin)],
	storage_controllers    => [qw(pci_address name kind model firmware wwpn sas_address)],
	oslvms                 => [qw(name kind running os_release image ip_addresses managed_by)],
	virtual_machines       => [qw(name kind hypervisor running vcpus memory uuid managed_by pci_devices autostart)],
	vm_disks               => [qw(vm kind target source format bus size readonly)],
	holds                  => [qw(name)],
	oslvm_holds            => [qw(oslvm name)],
	interpreters           => [qw(name target version language language_version)],
	oslvm_interpreters     => [qw(oslvm name target version language language_version)],
	language_modules       => [qw(language language_version module version source)],
	package_proxies        => [qw(tool scheme applies_to proxy file)],
	oslvm_language_modules => [qw(oslvm language language_version module version source)],
	repos                  => [qw(name enabled signed managed priority url)],
	oslvm_repos            => [qw(oslvm name enabled signed managed priority url)],
	services               => [qw(name enabled running description stale)],
	oslvm_services         => [qw(oslvm name enabled running description stale)],
	stale_processes        => [qw(oslvm pid command username service files)],
	logging                => [qw(syslog_daemon rotator)],
	audit                  => [qw(daemon running enabled immutable failure rules rules_sha256)],
	config_units           => [qw(unit job_type module)],
	unit_drift             => [qw(unit item why)],
	listening              => [qw(protocol address port commands users packages)],
	network_neighbors      => [qw(interface protocol system_name chassis_id port_id vlan_id)],
	arp                    => [qw(interface family address mac permanent router)],
	bridge_fdb             => [qw(bridge port mac vlan_id permanent)],
	wireless_radios        => [qw(name config_name driver mac bands standards country disabled)],
	wireless_interfaces    => [qw(name radio mode ssid bssid channel width auth wpa hidden bridge signal)],
	wireless_stations      => [qw(interface mac signal tx_bitrate rx_bitrate connected_time authorized)],
	wireless_seen          => [qw(bssid ssid channel signal auth wpa interface associated own)],
	resource_limits        => [qw(subject_kind subject resource action amount per source)],
	oslvm_listening        => [qw(oslvm protocol address port commands users packages)],
	running_packages       => [qw(package commands services)],
	oslvm_running_packages => [qw(oslvm package commands services)],
	managed_files          => [qw(path mode owner owner_group size sha256)],
	users                  => [qw(name uid primary_group groups shell locked password_set ssh_keys)],
	oslvm_users            => [qw(oslvm name uid primary_group groups shell locked password_set ssh_keys)],
	groups                 => [qw(name gid members)],
	oslvm_groups           => [qw(oslvm name gid members)],
	sysctls                => [qw(name value persisted)],
	kernel_modules         => [qw(name loaded builtin persisted blacklisted refs taint)],
	fstab                  => [qw(kind mountpoint device fstype options mounted mounted_from)],
	oslvm_fstab            => [qw(oslvm kind mountpoint device fstype options mounted mounted_from)],
	zfs_datasets           => [qw(name type mountpoint)],
	bmc                    => [qw(manufacturer_name product_name firmware_revision ipmi_version interface reason)],
	bmc_lan                => [qw(channel ip_source ip netmask gateway mac vlan_id)],
	bmc_users              => [qw(channel user_id name enabled privilege ipmi_messaging)],
	time                   => [qw(timezone daemon running enabled synced stratum reference others)],
	time_servers           => [qw(name kind configured in_use selected)],
	locale                 => [qw(lang source)],
	oslvm_locale           => [qw(oslvm lang source)],
	locales                => [qw(name)],
	oslvm_locales          => [qw(oslvm name)],
	auto_updates           => [qw(tool enabled policy apply reboot)],
	resolver               => [qw(manager stub search nsswitch_hosts)],
	dns_servers            => [qw(position address link)],
	hosts_entries          => [qw(address names)],
	boot                   => [qw(firmware secure_boot tpm tpm_version loader kernel_params)],
	boot_settings          => [qw(source name value)],
	boot_environments      => [qw(name active active_reboot temporary created)],
	firmware               => [qw(kind device model driver driver_version firmware)],
	ups                    => [qw(software name mode server driver port role shutdown running)],
	certificates           => [qw(path sources common_name not_after issuer key_type key_bits self_signed error)],
	shares                 => [qw(protocol name path source read_only guest_ok)],
	share_clients          => [qw(protocol name client kind options)],
	share_settings         => [qw(protocol name value)],
	trust_keys             => [qw(source fingerprint principals namespaces valid_before active)],
	agent_settings         => [qw(signing_enforced required_signatures unsigned_job_types job_types file_checks)],
);

# The order inventory show prints types in, see show_types.
my @TYPE_ORDER = qw(cpus cpu_vulnerabilities numa_nodes memory_arrays memory_modules hugepages fru system_slots pci_devices pci_slots usb_devices
	storage_controllers raid_controllers
	raid_volumes raid_disks enclosure_slots block_devices partitions storage_pools storage_volumes filesystems iscsi_sessions
	fc_ports iscsi_targets iscsi_luns iscsi_target_sessions multipath vpn_tunnels
	dhcp_scopes dhcp_reservations dhcp_leases
	network_interfaces optics network_neighbors arp bridge_fdb wireless_radios wireless_interfaces
	wireless_stations wireless_seen ip_addresses routes link_settings oslvms virtual_machines vm_disks holds
	oslvm_holds interpreters oslvm_interpreters language_modules oslvm_language_modules package_proxies repos oslvm_repos auto_updates services oslvm_services stale_processes listening oslvm_listening
	running_packages oslvm_running_packages resource_limits managed_files users oslvm_users groups oslvm_groups sysctls
	kernel_modules fstab oslvm_fstab zfs_datasets bmc bmc_lan bmc_users time time_servers locale oslvm_locale
	locales oslvm_locales resolver dns_servers
	hosts_entries boot boot_settings boot_environments firmware ups certificates shares share_clients share_settings logging audit
	config_units unit_drift trust_keys agent_settings);

# _human_size
#
# Formats a byte count for display, such as 17179869184 as 16G.
#
# Args...
#   - bytes :: The byte count, may be undef.
#
# Returns the formatted string, or undef for undef.
#
# Example...
#   _human_size(17179869184);    # '16G'
#   _human_size(500107862016);   # '465.8G'
sub _human_size {
	my ($bytes) = @_;

	return undef if !defined($bytes);

	my @units = ( 'B', 'K', 'M', 'G', 'T', 'P' );
	my $unit  = 0;
	my $size  = $bytes;
	while ( $size >= 1024 && $unit < $#units ) {
		$size /= 1024;
		$unit++;
	}
	my $formatted = sprintf( '%.1f', $size );
	$formatted =~ s/\.0\z//;

	return $formatted . $units[$unit];
} ## end sub _human_size

# _display_rows
#
# Copies rows for display, with sizes made human readable and the boot
# time, seconds since the epoch, as a UTC time. The fields of a area
# section row's data are copied up into the row as they are, other than
# those the row already has, such as key.
#
# Args...
#   - rows :: Array ref of row hash refs.
#
# Returns a array ref of copies.
#
# Example...
#   $self->_display_rows( [ { size => 1073741824 } ] );    # [ { size => '1G' } ]
#   $self->_display_rows( [ { boot_time => 0 } ] );        # [ { boot_time => '1970-01-01T00:00:00Z' } ]
#   $self->_display_rows( [ { key => 'poudriere_jails|builder', section => 'poudriere_jails', data => { name => 'builder' } } ] );
#   # [ { key => 'poudriere_jails|builder', section => 'poudriere_jails', data => { ... }, name => 'builder' } ]
sub _display_rows {
	my ( $self, $rows ) = @_;

	my @display;
	foreach my $row ( @{$rows} ) {
		my %copy = %{$row};
		foreach my $key (qw(size memory memory_total swap_total)) {
			$copy{$key} = _human_size( $copy{$key} ) if defined( $copy{$key} );
		}
		if ( defined( $copy{boot_time} ) ) {
			$copy{boot_time} = strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime( $copy{boot_time} ) );
		}
		if ( ref( $copy{vars} ) eq 'HASH' ) {
			$copy{vars} = join( ' ', map { $_ . '=' . $copy{vars}{$_} } sort( keys( %{ $copy{vars} } ) ) );
		}
		if ( defined( $row->{section} ) && ref( $row->{data} ) eq 'HASH' ) {
			foreach my $field ( keys( %{ $row->{data} } ) ) {
				next if exists( $copy{$field} );
				$copy{$field} = $row->{data}{$field};
			}
		}
		push( @display, \%copy );
	} ## end foreach my $row ( @{$rows} )

	return \@display;
} ## end sub _display_rows

# _area_columns
#
# Works out the columns of a area section, which has no fixed ones, from
# the fields of its rows' data.
#
# Args...
#   - rows :: Array ref of area section row hash refs, each with data, a
#     hash ref of the row as the agent sent it.
#
# Returns a list of 'key' then the data field names of every row,
# sorted, other than key, full_name, present, and removed_at, as the
# row has those itself.
#
# Example...
#   _area_columns( [ { key => 'poudriere_jails|builder', data => { name => 'builder', version => '14.1' } } ] );
#   # ('key', 'name', 'version')
sub _area_columns {
	my ($rows) = @_;

	my %fields;
	foreach my $row ( @{$rows} ) {
		next if ref( $row->{data} ) ne 'HASH';
		$fields{$_} = 1 foreach keys( %{ $row->{data} } );
	}
	# Columns the row has itself, which are shown from it.
	delete( @fields{qw(key full_name present removed_at)} );

	return ( 'key', sort( keys(%fields) ) );
} ## end sub _area_columns

=head2 show_types

Returns the types C<inventory show> prints, in order, those in
C<@TYPE_ORDER>, then every other type of the sections installed, see
L<Monitoring::Sneck::DangerNoodle::Inventory/types>, or with columns,
sorted, so a section added to System::InvAndConf is shown without a
change here. C<system> is printed before them, as a row. Packages and
vulnerabilities are not, as C<dangernoodle package> and
C<dangernoodle vuln> show them.

    my @types = Monitoring::Sneck::DangerNoodle::App::Command::inventory::show_types();

=cut

sub show_types {
	require Monitoring::Sneck::DangerNoodle::Inventory;

	my %ordered = map { $_ => 1 } @TYPE_ORDER, 'system';
	my %rest    = map { $_ => 1 } grep { !$ordered{$_} && !/\A(?:oslvm_)?(?:packages|vulnerabilities)\z/ }
		( Monitoring::Sneck::DangerNoodle::Inventory::types(), keys(%COLUMNS) );

	return ( @TYPE_ORDER, sort( keys(%rest) ) );
} ## end sub show_types

# _type_columns
#
# Works out the columns a type is shown with, so a section added to
# System::InvAndConf is shown in full without a change here.
#
# Args...
#   - type :: The type name, such as 'pci_slots' or 'poudriere_jails'.
#   - rows :: Array ref of its row hash refs, as inventory.show or
#     inventory.list give them, used for a area section.
#
# Returns a list of the column names, those in %COLUMNS for the type if
# there, else for a area section those of _area_columns, else for a type
# of a section installed 'key' then its field names sorted, else 'key'.
#
# Example...
#   _type_columns( 'cpus', [] );         # ('key', 'vendor', 'model', ...), from %COLUMNS
#   _type_columns( 'new_section', [] );  # ('key', 'its', 'fields', ...)
sub _type_columns {
	my ( $type, $rows ) = @_;

	return @{ $COLUMNS{$type} } if defined( $COLUMNS{$type} );
	return _area_columns($rows) if Monitoring::Sneck::DangerNoodle::Inventory::is_area_section($type);
	no warnings 'once';
	my $fields = ( $Monitoring::Sneck::DangerNoodle::Inventory::TYPES{$type} // {} )->{fields};

	return ( 'key', ref($fields) eq 'HASH' ? sort( keys( %{$fields} ) ) : () );
} ## end sub _type_columns

sub action_show {
	my ( $self, $opt, $name ) = @_;

	my %args = ( name => $self->need_arg( $name, 'full name' ) );
	$args{type}    = $opt->{type} if defined( $opt->{type} );
	$args{removed} = 1            if $opt->{removed};

	require Monitoring::Sneck::DangerNoodle::Inventory;

	my $result = $self->call( 'inventory.show', \%args );
	if ( $self->json_mode ) {
		$self->print_json($result);
		return;
	}

	if ( exists( $result->{system} ) ) {
		if ( defined( $result->{system} ) ) {
			my $display_rows = $self->_display_rows( [ $result->{system} ] );
			my $system_row   = $display_rows->[0];
			$self->print_row( row => $system_row, order => \@SYSTEM_ORDER );
		} else {
			print 'no inventory reported for ' . $result->{full_name} . "\n";
		}
	}

	# Area sections, from other distros, come after the types known here.
	# Only array refs are sections, as full_name also fits the name pattern.
	my @area_sections = sort(
		grep { ref( $result->{$_} ) eq 'ARRAY' && Monitoring::Sneck::DangerNoodle::Inventory::is_area_section($_) }
			keys( %{$result} ) );
	foreach my $type ( show_types(), @area_sections ) {
		next if !exists( $result->{$type} );
		my $has_rows       = defined( $result->{$type}[0] );
		my $type_requested = defined( $opt->{type} );
		if ( !$has_rows && !$type_requested ) {
			next;
		}
		print "\n" . $type . "\n";
		my @columns = _type_columns( $type, $result->{$type} );
		push( @columns, 'vars', 'hidden_vars' )   if $type =~ /\A(?:oslvm_)?services\z/;
		push( @columns, 'linked' )                if $type eq 'network_neighbors';
		push( @columns, 'present', 'removed_at' ) if $opt->{removed};
		$self->print_table( columns => \@columns, rows => $self->_display_rows( $result->{$type} ) );
	} ## end foreach my $type ( show_types(), @area_sections)

	return;
} ## end sub action_show

sub action_list {
	my ( $self, $opt ) = @_;

	my $type = $self->need_arg( $opt->{type}, 'type, -t' );

	my %args = ( %{ $self->instance_filter($opt) }, type => $type );
	$args{removed}  = 1             if $opt->{removed};
	$args{unsigned} = 1             if $opt->{unsigned};
	$args{where}    = $opt->{where} if defined( $opt->{where} );
	$args{as_of}    = $opt->{as_of} if defined( $opt->{as_of} );

	require Monitoring::Sneck::DangerNoodle::Inventory;

	my $result  = $self->call( 'inventory.list', \%args );
	my @columns = ( 'full_name', _type_columns( $type, $result->{rows} ) );
	if ( $opt->{removed} && $type ne 'system' ) {
		push( @columns, 'present', 'removed_at' );
	}
	$self->print_table( columns => \@columns, rows => $self->_display_rows( $result->{rows} ), raw => $result->{rows} );

	return;
} ## end sub action_list

sub action_find {
	my ( $self, $opt, $value ) = @_;

	my $result = $self->call( 'inventory.find', { value => $self->need_arg( $value, 'value' ) } );
	my @rows;
	foreach my $found ( @{ $result->{rows} } ) {
		my $present = $found->{row}{present};
		if ( !defined($present) ) {
			$present = 1;
		}
		push(
			@rows,
			{
				full_name => $found->{full_name},
				type      => $found->{type},
				matched   => $found->{matched},
				key       => $found->{row}{key},
				# A ARP entry's key is its address, so this is the other half.
				detail  => $found->{type} eq 'arp' ? $found->{row}{mac} : undef,
				present => $present,
			}
		);
	} ## end foreach my $found ( @{ $result->{rows} } )
	$self->print_table(
		columns => [ 'full_name', 'type', 'key', 'matched', 'detail', 'present' ],
		rows    => \@rows,
		raw     => $result
	);

	return;
} ## end sub action_find

sub action_locate {
	my ( $self, $opt, $value ) = @_;

	my $result = $self->call( 'inventory.locate',
		{ value => $self->need_arg( $value, 'value' ), removed => $opt->{removed} ? 1 : 0 } );
	$self->print_table(
		columns => [qw(role full_name interface address mac detail last_seen present)],
		rows    => $result->{rows},
		raw     => $result
	);
	return if $self->json_mode || $self->csv_mode;

	# The verdicts go to stderr, so the table stays the only output.
	if ( $result->{unmanaged} ) {
		print STDERR 'unmanaged, no instance or guest of one is ' . $result->{value} . "\n";
	}
	foreach my $conflict ( @{ $result->{conflicts} } ) {
		print STDERR 'conflict, '
			. $conflict->{address}
			. ' is seen with '
			. join( ', ', @{ $conflict->{macs} } ) . "\n";
	}

	return;
} ## end sub action_locate

sub action_unmanaged {
	my ( $self, $opt ) = @_;

	my $result = $self->call( 'inventory.unmanaged', $self->instance_filter($opt) );
	my @rows;
	foreach my $device ( @{ $result->{rows} } ) {
		push(
			@rows,
			{
				%{$device},
				seen_by =>
					join( ', ', map { $_->{full_name} . ' ' . ( $_->{interface} // '?' ) } @{ $device->{seen} } ),
			}
		);
	} ## end foreach my $device ( @{ $result->{rows} } )
	$self->print_table(
		columns => [qw(mac addresses dhcp seen_by first_seen last_seen)],
		rows    => \@rows,
		raw     => $result->{rows}
	);

	return;
} ## end sub action_unmanaged

sub action_dhcp {
	my ( $self, $opt ) = @_;

	my $result = $self->call( 'inventory.dhcp_check', $self->instance_filter($opt) );
	my @rows;
	foreach my $problem ( @{ $result->{rows} } ) {
		push(
			@rows,
			{
				%{$problem},
				seen_by =>
					join( ', ', map { $_->{full_name} . ' ' . ( $_->{interface} // '?' ) } @{ $problem->{seen} } ),
			}
		);
	} ## end foreach my $problem ( @{ $result->{rows} } )
	$self->print_table(
		columns => [qw(check full_name scope address mac expected_mac seen_by)],
		rows    => \@rows,
		raw     => $result->{rows}
	);

	return;
} ## end sub action_dhcp

sub action_health {
	my ( $self, $opt ) = @_;

	my %args = %{ $self->instance_filter($opt) };
	$args{skipped} = 1 if $opt->{skipped};

	my $result = $self->call( 'inventory.health', \%args );
	my @rows;
	foreach my $row ( @{ $result->{rows} } ) {
		my @instances = @{ $row->{instances} };
		my $shown     = join( ', ', @instances[ 0 .. ( $#instances < 4 ? $#instances : 4 ) ] );
		$shown .= ', and ' . ( scalar(@instances) - 5 ) . ' more' if @instances > 5;
		push( @rows, { %{$row}, error => $row->{error} // 'skipped, no error given', instances => $shown } );
	}
	$self->print_table( columns => [qw(section error count instances)], rows => \@rows, raw => $result->{rows} );

	return;
} ## end sub action_health

sub action_clones {
	my ( $self, $opt ) = @_;

	my %args  = %{ $self->instance_filter($opt) };
	my $kinds = $self->split_list( $opt->{kind} );
	$args{kinds} = $kinds if defined( $kinds->[0] );

	my $result = $self->call( 'inventory.clones', \%args );
	my @rows;
	foreach my $row ( @{ $result->{rows} } ) {
		push(
			@rows,
			{
				%{$row},
				count     => scalar( @{ $row->{instances} } ),
				instances => join( ', ', @{ $row->{instances} } )
			}
		);
	} ## end foreach my $row ( @{ $result->{rows} } )
	$self->print_table( columns => [qw(kind value count instances)], rows => \@rows, raw => $result->{rows} );

	return;
} ## end sub action_clones

sub action_tables {
	my ( $self, $opt ) = @_;

	my @given = grep { defined( $opt->{$_} ) } qw(create update drop);
	die( 'give only one of --create, --update, or --drop' . "\n" ) if @given > 1;

	if ( defined( $opt->{create} ) ) {
		my $result = $self->call( 'inventory.tables_create', { section => $opt->{create} } );
		print 'made a table for ' . $result->{section} . ', moving ' . $result->{moved} . " rows\n";
		return;
	}
	if ( defined( $opt->{drop} ) ) {
		$self->call( 'inventory.tables_drop', { section => $opt->{drop}, force => $opt->{force} ? 1 : 0 } );
		print 'dropped the table of ' . $opt->{drop} . "\n";
		return;
	}
	if ( defined( $opt->{update} ) ) {
		my %args = (
			section      => $opt->{update},
			rekey_fresh  => $opt->{rekey_fresh}  ? 1 : 0,
			drop_history => $opt->{drop_history} ? 1 : 0,
		);
		my $planned = $self->call( 'inventory.tables_update', { %args, plan => 1 } );
		if ( !@{ $planned->{steps} } ) {
			print $opt->{update} . " is up to date\n";
			return;
		}
		print map { '- ' . $_ . "\n" } @{ $planned->{steps} };
		if ( !$opt->{yes} ) {
			print 'Run these steps? [y/N] ';
			my $answer = <STDIN> // '';
			if ( $answer !~ /\A\s*y(?:es)?\s*\z/i ) {
				print "not run\n";
				return;
			}
		}
		my $result = $self->call( 'inventory.tables_update', \%args );
		print map { 'done: ' . $_ . "\n" } @{ $result->{steps} };
		return;
	} ## end if ( defined( $opt->{update} ) )

	my $result = $self->call( 'inventory.tables', {} );
	my @rows   = map {
		{
			%{$_},
			steps   => join( '; ', @{ $_->{steps} } ),
			waiting => $_->{waiting} ? 'history waits for a table' : '',
		}
	} @{ $result->{rows} };
	$self->print_table( columns => [qw(section area state steps waiting)], rows => \@rows, raw => $result->{rows} );

	return;
} ## end sub action_tables

sub action_history {
	my ( $self, $opt, $name ) = @_;

	my %args = ( name => $self->need_arg( $name, 'full name' ) );
	$args{type} = $opt->{type} if defined( $opt->{type} );

	my $result = $self->call( 'inventory.history', \%args );
	$self->print_history( $result, extra => [ 'type', 'key' ], nested => 1 );

	return;
} ## end sub action_history

1;
