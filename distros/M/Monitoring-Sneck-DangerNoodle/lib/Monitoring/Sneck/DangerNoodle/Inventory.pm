package Monitoring::Sneck::DangerNoodle::Inventory;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use JSON;
use Socket                                  qw();
use Monitoring::Sneck::DangerNoodle::Target ();
use System::InvAndConf                      ();

=head1 NAME

Monitoring::Sneck::DangerNoodle::Inventory - stores inventory reported by agents

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::Inventory;

    my $inventory = Monitoring::Sneck::DangerNoodle::Inventory->new( schema => $schema );

    my $changes = $inventory->apply( $instance_id, $report, 'agent:www:web:web-01' );

=head1 DESCRIPTION

Agents report inventory as a single JSON document, either pushed
on their own via C</api/v1/inventory> or returned as the stdout of a
C<inventory> job.

Each device is matched to its existing row by a key worked out from its
fields. Matched rows are updated, new ones inserted, and rows no longer
reported get C<present> set to false and C<removed_at> set. A device that
comes back gets C<present> set to true again.

C<last_seen> is updated on every report, but as the history triggers
ignore it, history only gets a row when something actually changed.

=head1 REPORT FORMAT

    {
        "format_version": 1,
        "system": { "os": "freebsd", "system_serial": "...", ... },
        "cpus": [ { "package_id": 0, "model": "...", "microcode": "f4", ... } ],
        "cpu_vulnerabilities": [ { "name": "meltdown", "state": "mitigated", "status": "Mitigation: PTI" } ],
        "numa_nodes": [ { "node": 0, "cpus": "0-7,16-23", "cpu_count": 16, "memory": 68719476736 } ],
        "memory_modules": [ ... ],
        "hugepages": [ { "size": 2097152, "total": 512, "free": 128, "reserved": 0, "surplus": 0 } ],
        "fru": [ { "fru_id": "2", "name": "PSU1", "kind": "psu", "part_number": "PWS-920P-SQ", "serial": "...", ... } ],
        "pci_devices": [ ... ],
        "usb_devices": [ ... ],
        "block_devices": [ { "name": "da7", "serial": "...", "enclosure": "500605b00ab12345", "slot": 7, ... } ],
        "raid_controllers": [ { "controller": "0000:03:00.0", "model": "Smart Array P420i", "battery_status": "ok", ... } ],
        "raid_volumes": [ { "controller": "0000:03:00.0", "volume": 1, "level": "5", "state": "degraded", ... } ],
        "raid_disks": [ { "controller": "0000:03:00.0", "slot": "2I:1:6", "serial": "...", "state": "failed", ... } ],
        "enclosure_slots": [ { "enclosure": "500605b00ab12345", "slot": 7, "device": "da7", "status": "ok", ... } ],
        "iscsi_sessions": [ { "target": "iqn.2005-10.org.example:tank", "portal": "192.0.2.20:3260", ... } ],
        "fc_ports": [ { "kind": "remote", "host": "host3", "wwpn": "500507680b21ac2b", ... } ],
        "iscsi_targets": [ { "target": "iqn.2012-06.org.example:tank", "kind": "ctld", "auth": "chap", ... } ],
        "iscsi_luns": [ { "target": "iqn.2012-06.org.example:tank", "lun": 0, "path": "/dev/zvol/tank/vol0", ... } ],
        "multipath": [ { "name": "mpatha", "wwid": "3600a098038303053453f463045727a2f", "state": "degraded", "paths": "sdb,sdc", ... } ],
        "vpn_tunnels": [ { "kind": "wireguard", "name": "wg0", "role": "peer", "endpoint": "vpn.example.com:51820", ... } ],
        "dhcp_scopes": [ { "daemon": "kea", "subnet": "192.0.2.0/24", "ranges": "192.0.2.100-192.0.2.200", ... } ],
        "dhcp_reservations": [ { "daemon": "kea", "mac": "52:54:00:12:34:56", "ip": "192.0.2.5", ... } ],
        "dhcp_leases": [ { "daemon": "kea", "ip": "192.0.2.150", "mac": "52:54:00:12:34:57", ... } ],
        "iscsi_target_sessions": [ { "target": "iqn.2012-06.org.example:tank", "initiator": "iqn...", ... } ],
        "optics": [ { "interface": "ix0", "form_factor": "SFP", "vendor": "FINISAR CORP.", ... } ],
        "network_interfaces": [ { "name": "bond0", "kind": "bond", "members": "eth0,eth1", ... } ],
        "ip_addresses": [ ... ],
        "partitions": [ ... ],
        "filesystems": [ { "mountpoint": "/", "source": "/dev/mapper/root", "encrypted": true, "encryption": "luks2", ... } ],
        "storage_pools": [ ... ],
        "storage_volumes": [ { "pool": "lvm/vg0", "name": "root", "device": "/dev/vg0/root", "type": "linear", ... } ],
        "packages": [ { "name": "openssl", "version": "3.0.15,1", "repo": "FreeBSD", "automatic": false, ... } ],
        "vulnerabilities": [ { "package": "curl", "vuln_id": "...", ... } ],
        "oslvm_packages": [ { "oslvm": "jail/www", "name": "nginx", ... } ],
        "oslvm_vulnerabilities": [ { "oslvm": "jail/www", "package": "nginx", ... } ],
        "skipped_oslvms": [ "jail/db" ],
        "partial": { "raid_controllers": [ "0000:04:00.0" ], "raid_volumes": [ "0000:04:00.0" ], "raid_disks": [ "0000:04:00.0" ] },
        "holds": [ { "name": "linux-image-amd64" } ],
        "oslvm_holds": [ { "oslvm": "jail/www", "name": "nginx" } ],
        "skipped_oslvm_holds": [ "jail/db" ],
        "package_proxies": [ { "tool": "apt", "scheme": "http", "proxy": "http://proxy.example.com:3128/", ... } ],
        "interpreters": [ { "name": "python3", "target": "/usr/local/bin/python3.11", "language": "python", ... } ],
        "language_modules": [ { "language": "perl", "module": "App::cpanminus", "source": "manual", ... } ],
        "oslvm_interpreters": [ { "oslvm": "jail/www", "name": "php", ... } ],
        "oslvm_language_modules": [ { "oslvm": "jail/www", "language": "python", ... } ],
        "skipped_oslvm_interpreters": [ "jail/db" ],
        "repos": [ { "name": "epel", "url": "https://...", "enabled": true, "signed": true, ... } ],
        "oslvm_repos": [ { "oslvm": "jail/www", "name": "FreeBSD", ... } ],
        "skipped_oslvm_repos": [ "jail/db" ],
        "services": [ { "name": "sshd", "enabled": true, "running": true, "vars": { "sshd_flags": "-4" } } ],
        "oslvm_services": [ { "oslvm": "jail/www", "name": "nginx", ... } ],
        "skipped_oslvm_services": [ "jail/db" ],
        "listening": [ { "protocol": "tcp", "address": "*", "port": 22, "packages": "libc6,openssh-server", ... } ],
        "arp": [ { "interface": "eth0", "family": "inet", "address": "192.0.2.1", "mac": "00:00:5e:00:53:01", ... } ],
        "bridge_fdb": [ { "bridge": "virbr0", "port": "vnet3", "mac": "52:54:00:12:34:58", ... } ],
        "wireless_radios": [ { "name": "phy0", "driver": "ath9k", "bands": "2g", ... } ],
        "wireless_interfaces": [ { "name": "wlan0", "radio": "phy0", "mode": "ap", "ssid": "Office", ... } ],
        "wireless_stations": [ { "interface": "wlan0", "mac": "00:00:5e:00:53:40", "signal": -52, ... } ],
        "wireless_seen": [ { "bssid": "00:00:5e:00:53:41", "ssid": "Neighbor", "signal": -80, ... } ],
        "network_neighbors": [ { "interface": "eth0", "system_name": "core-sw1", "port_id": "Ethernet12", ... } ],
        "oslvm_listening": [ { "oslvm": "jail/www", "protocol": "tcp", ... } ],
        "skipped_oslvm_listening": [ "jail/db" ],
        "running_packages": [ { "package": "nginx", "commands": "nginx", "services": "nginx.service" } ],
        "oslvm_running_packages": [ { "oslvm": "jail/www", "package": "nginx", ... } ],
        "managed_files": [ { "path": "/etc/motd", "sha256": "...", "mode": "0644", ... } ],
        "users": [ { "name": "jdoe", "uid": 2001, "groups": "ops,wheel", "locked": false, ... } ],
        "groups": [ { "name": "ops", "gid": 2000, "members": "jdoe" } ],
        "oslvm_users": [ { "oslvm": "jail/www", "name": "www", ... } ],
        "oslvm_groups": [ { "oslvm": "jail/www", "name": "www", ... } ],
        "skipped_oslvm_users": [ "jail/db" ],
        "sysctls": [ { "name": "kern.ipc.somaxconn", "value": "4096", "persisted": "4096" } ],
        "kernel_modules": [ { "name": "zfs", "loaded": true, "builtin": false, "persisted": true, ... } ],
        "fstab": [ { "kind": "mount", "mountpoint": "/srv/nfs", "device": "nas:/srv", "fstype": "nfs", "mounted": true, ... } ],
        "oslvm_fstab": [ { "oslvm": "jail/www", "kind": "mount", "mountpoint": "/srv/data", ... } ],
        "skipped_oslvm_fstab": [ "jail/db" ],
        "zfs_datasets": [ { "name": "zroot/srv", "type": "filesystem", "mountpoint": "/srv", "raw": { ... } } ],
        "bmc": [ { "firmware_revision": "1.71", "manufacturer_name": "Supermicro", ... } ],
        "bmc_lan": [ { "channel": 1, "ip_source": "static", "ip": "192.0.2.10", "mac": "0c:c4:7a:00:00:01", ... } ],
        "bmc_users": [ { "channel": 1, "user_id": 2, "name": "ADMIN", "enabled": true, "privilege": "administrator", ... } ],
        "time": [ { "timezone": "America/Chicago", "daemon": "chrony", "synced": true, "reference": "pool.ntp.org", ... } ],
        "time_servers": [ { "name": "pool.ntp.org", "kind": "pool", "configured": true, "in_use": true, "selected": true } ],
        "locale": [ { "lang": "en_US.UTF-8", "vars": { "LANG": "en_US.UTF-8", "LC_TIME": "en_GB.UTF-8" }, "source": "/etc/default/locale" } ],
        "locales": [ { "name": "en_US.UTF-8" } ],
        "oslvm_locale": [ { "oslvm": "jail/www", "lang": "C.UTF-8", ... } ],
        "oslvm_locales": [ { "oslvm": "jail/www", "name": "C.UTF-8" } ],
        "skipped_oslvm_locale": [ "jail/db" ],
        "auto_updates": [ { "tool": "unattended-upgrades", "enabled": true, "policy": "security", "apply": "install", ... } ],
        "resolver": [ { "manager": "systemd-resolved", "stub": true, "search": "example.com", "nsswitch_hosts": "files dns", ... } ],
        "dns_servers": [ { "address": "192.0.2.53", "link": "eth0", "position": 1 } ],
        "hosts_entries": [ { "address": "192.0.2.10", "names": "db1,db1.example.com" } ],
        "boot": [ { "firmware": "uefi", "secure_boot": true, "tpm": true, "tpm_version": "2.0", "loader": "grub", ... } ],
        "boot_settings": [ { "source": "/etc/default/grub", "name": "GRUB_TIMEOUT", "value": "5" } ],
        "boot_environments": [ { "name": "default", "active": true, "active_reboot": true, ... } ],
        "firmware": [ { "kind": "nic", "device": "enp3s0", "driver": "igb", "firmware": "3.25, 0x800005d0", ... } ],
        "ups": [ { "software": "nut", "name": "rack1", "mode": "netclient", "server": "ups1.example.com", "shutdown": true, ... } ],
        "certificates": [ { "path": "/etc/letsencrypt/live/www.example.org/cert.pem", "sources": "certbot,nginx", "common_name": "www.example.org", "not_after": "2027-02-03T11:22:33Z", ... } ],
        "audit": [ { "daemon": "auditd", "running": true, "enabled": true, "rules": 42, "rules_sha256": "...", ... } ],
        "config_units": [ { "unit": "kernel", "job_type": "kernel_config", "module": "System::InvAndConf::Kernel::Config" }, ... ],
        "shares": [ { "protocol": "nfs", "name": "/srv", "path": "/srv", "source": "/etc/exports", ... } ],
        "share_clients": [ { "protocol": "nfs", "name": "/srv", "client": "10.0.0.0/24", "options": "rw,sync", ... } ],
        "share_settings": [ { "protocol": "smb", "name": "workgroup", "value": "HOME" } ],
        "trust_keys": [ { "fingerprint": "SHA256:...", "principals": "jdoe", "source": "allowed_signers", ... } ],
        "agent_settings": [ { "signing_enforced": true, "required_signatures": 2, "file_paths": [ "/etc/motd" ], ... } ],
        "areas": { "poudriere_jails": { "area": "poudriere", "key": [ "name" ], "find": [ "ip" ], "rows": [ { "name": "builder", ... }, ... ] } }
    }

Each item may also have C<raw>, a hash of anything OS specific. Unknown
fields are ignored. A missing section is treated as empty, marking
everything in it removed. An agent that could not collect a section
should list it in C<skipped>, an array of section names, which leaves
it untouched.

=head2 KEYS

A row's key is its section's name, then the values of the fields the
section's C<key> names, all joined with C<|>, such as
C<packages|curl|amd64>, C<services|nginx>, or
C<fstab|mount|/srv/nfs>. Each section says what its C<key> is, those of
L<System::InvAndConf/sections> and of
L<Monitoring::Sneck::DangerNoodle::AgentSections>, and
L<System::InvAndConf/row_key> is what works a key out, so...

- a missing value :: Is empty, so C<memory_modules||DIMM A1> for a
module without a bank.

- one of several fields :: The first a row has is used, so a disk is
C<block_devices|WWN>, else by its serial, else by its name.

- a section with only ever one row :: Is just its name, such as C<audit>.

- a row inside a OSLVM :: Has the OSLVM first, so
C<jail/www|services|nginx>.

- a section of a area from another distro :: Is keyed the same, such as
C<poudriere_jails|builder>. See L</AREAS>.

If two items in one report have the same key, later ones get C<#2>,
C<#3>, and so on added.

=head2 SYSTEM

Besides the DMI fields, the system section has the following.

- distro :: The distro, lower cased, such as C<debian>, C<ubuntu>, or
C<freebsd>.

- distro_version :: Its version, such as C<13>, C<24.04>, or
C<14.3-RELEASE-p4>. Null on rolling distros.

- distro_like :: The distros it is like, C<ID_LIKE> from os-release,
lower cased and space separated, such as C<rhel centos fedora> on Rocky.
Null where there are none. Used, with C<distro>, to look up names in a
C<packages> mapping, see L<Monitoring::Sneck::DangerNoodle::CMDB/LANGUAGE MODULES>.

- virtualization_type :: C<vm>, C<container>, or C<none> for bare metal.

- virtualization :: What it runs under, named as by
C<systemd-detect-virt>, such as C<kvm>, C<vmware>, C<microsoft>,
C<oracle>, C<bhyve>, C<xen>, C<jail>, C<lxc>, or C<docker>, C<unknown>
if it is a VM of some other kind, or C<none>.

- boot_time :: When it last booted, as seconds since the epoch.

- fqdn :: The hostname's canonical name, as the resolver gives it, lower
cased. Null if it can not be resolved.

- fqdn_reverse_match :: True if the FQDN's first address resolves back to
it, false if to another name, null without a FQDN or a reverse name.

- cpu_governor, cpu_freq_driver, cpu_epp, cpu_turbo, cpu_idle_driver,
cpu_cstate_limit, cpu_min_mhz, cpu_max_mhz :: The CPU power settings,
see L<System::InvAndConf::CPU::Inventory::Power>. The cpufreq governor,
or on FreeBSD C<powerd> or C<powerdxx> if running, the frequency
driver, such as C<intel_pstate>, the energy performance preference,
whether turbo is on, the idle driver, the C-state limit, from the kernel
command line or C<hw.acpi.cpu.cx_lowest>, and the frequency limits.
Null where not known, as on most VMs.

- virt_extensions, virt_iommu, virt_nested, virt_hypervisor :: Whether
it can host VMs, see L<System::InvAndConf::CPU::Inventory::Virtualization>.
C<vmx> or C<svm> if the CPU has them, whether the IOMMU is on, whether
nested virtualization is on, and the hypervisor module loaded,
C<kvm_intel>, C<kvm_amd>, or C<vmm>.

- crash_enabled, crash_requested, crash_reserved, crash_device,
crash_target, crash_collector :: Whether a kernel panic would leave a
dump, see L<System::InvAndConf::Kernel::Inventory::CrashDumps>. True if
Linux's crash kernel is loaded or FreeBSD has a dump device, Linux's
C<crashkernel=>, the bytes reserved for it, 0 when that failed,
FreeBSD's dump device, where the dump is written, such as C</var/crash>
or C<nfs:nas.example.com:/export:/var/crash>, and the collector, such
as Linux's C<core_collector> or FreeBSD's C<minidump> or C<full>.

- coredump_storage :: systemd-coredump's C<Storage>, C<external>,
C<journal>, or C<none>, when it handles program cores, else null.

- watchdog_device, watchdog_driver, watchdog_timeout, watchdog_active,
watchdog_nowayout, watchdog_fed_by :: The hardware watchdog, see
L<System::InvAndConf::Host::Inventory::Watchdog>. The device, such as
C<watchdog0> or C<fido>, its driver, such as C<iTCO_wdt> or C<ichwd>,
on Linux its timeout in seconds, whether started, and whether it can
be stopped once started, and what feeds it, comma separated,
C<systemd>, C<watchdog>, or C<watchdogd>. Null without one.

- machine_id :: C</etc/machine-id> on Linux, C<kern.hostuuid> on
FreeBSD. Unlike C<system_uuid>, it is there on VMs and cheap boards
alike, and survives a rename. It changes on a reinstall.

- swap_total :: Swap in bytes.

- swap_encrypted :: True if every active swap device is encrypted,
false if any is not, null without swap.

- mac :: The mandatory access control framework in use, C<selinux>,
C<apparmor>, C<mac> for FreeBSD's with a C<mac_*> module loaded, or
C<none>.

- mac_mode :: For SELinux, C<enforcing>, C<permissive>, or C<disabled>.
For AppArmor, C<enforcing> if it is enabled, else C<disabled>. Null
otherwise.

- mac_profiles :: AppArmor profiles loaded, or on FreeBSD the C<mac_*>
modules loaded. Null otherwise.

- kernel_taint :: Linux only, the kernel's taint number, 0 when clean.

- kernel_taint_flags :: Its flags decoded, comma separated and sorted,
such as C<out_of_tree,proprietary,unsigned>, the names
L<System::InvAndConf::Kernel::Inventory::Taint> gives them. Null when clean or on FreeBSD.

- kernel_lockdown :: Linux only, C<none>, C<integrity>, or
C<confidentiality>, null when the kernel has no lockdown.

- ssh_host_keys :: The SHA256 fingerprints of the SSH host keys, as
C<ssh-keygen -l> gives them, such as C<SHA256:nThbg6kXUpJWGl7E1IGOCspRomTxdCARLviKw6E5SY8>,
comma separated and sorted, case kept. Searched by find. Null without
any.

C<raw> may add C<selinux_policy>, such as C<targeted>,
C<apparmor_enforce> and C<apparmor_complain>, profile counts by mode,
and C<mac_modules>, the FreeBSD modules, comma separated.

=head2 CPU VULNERABILITIES

- cpus :: Each package has C<microcode>, its microcode revision as lower
case hex, if known, and C<flags>, its feature flags, such as C<aes>, C<avx2>,
or C<vmx>, lower cased, sorted, and comma separated. FreeBSD's are from
C<dmesg.boot>, with C<.> as C<_>, so C<SSE4.2> is C<sse4_2> as on Linux,
though some names differ between the two.

- cpu_vulnerabilities :: One per CPU vulnerability the kernel knows of,
with C<name>, as Linux names them under
C</sys/devices/system/cpu/vulnerabilities>, such as C<meltdown> or
C<spectre_v2>, FreeBSD's mapped to the same names where there is one,
C<state>, C<mitigated>, C<vulnerable>, C<not_affected>, or C<unknown>,
and C<status>, the kernel's own text, such as C<Mitigation: PTI>.

- numa_nodes :: One per NUMA node, with C<node>, C<cpus>, as a range
such as C<0-7,16-23>, empty for a node with only memory, C<cpu_count>,
and C<memory> in bytes. A host without NUMA has one node. Up to 1024
items. See L<System::InvAndConf::CPU::Inventory::NUMA>.

- hugepages :: One per hugepage size, with C<size> in bytes, and
C<total>, C<free>, C<reserved>, and C<surplus> pages. Empty on FreeBSD,
whose superpages are automatic. Up to 64 items. See
L<System::InvAndConf::Memory::Inventory::Hugepages>.

- memory_arrays :: The board's memory arrays, from SMBIOS type 16, with
C<array_id>, their number in the order found, C<location>, C<use>, such
as C<System Memory>, C<error_correction>, such as C<None> or
C<Multi-bit ECC>, C<max_capacity>, in bytes, as the board says, and
C<slots> and C<slots_used>, the memory devices with a module counted
against the array. Needs dmidecode on the agent. See
L<System::InvAndConf::Memory::Inventory::Arrays>.

=head2 NETWORK AND STORAGE

- network_interfaces :: Every interface but loopback and the veth and
epair ends of containers and jails, with C<name>, C<mac>, C<driver>,
C<pci_address>, C<speed> in Mbps, C<mtu>, C<kind>, C<physical>,
C<wlan>, C<bond>, C<bridge>, C<vlan>, C<lagg>, C<wireguard>, C<tun>,
C<tap>, C<vxlan>, C<macvlan>, C<ipvlan>, C<gif>, C<gre>, or C<other>,
C<parent>, the device a VLAN, macvlan, vxlan, or wlan sits on,
C<members>, the ports of a bond, bridge, or lagg, comma separated,
C<members_down>, those of them whose link is down, C<mode>, a bond's
mode or a lagg's protocol, C<stp>, whether a bridge runs spanning tree,
C<vlan_id>, C<description>, what it is for, and C<arp>, false where ARP
is turned off.

- ip_addresses :: Addresses on any interface, virtual ones included,
with C<interface>, C<address>, C<prefix_length>, and C<family>, inet
or inet6. Loopback, link local, and temporary IPv6 privacy addresses
are left out. A CARP address has C<vhid> and C<carp_state>, C<MASTER>,
C<BACKUP>, or C<INIT>. C<origin> is how it was set, C<static>, C<dhcp>,
C<slaac>, or C<dhcpv6>, and C<dhcp_server> the server that leased a
DHCP one, from the client's lease file, null if that can not be read.
C<dhcp_server> can be searched with C<find>.

- routes :: The routing table, minus loopback, link local, multicast,
and the host routes to its own addresses, with C<destination>, as
CIDR or C<default>, C<gateway>, undef for a connected route,
C<interface>, C<family>, C<metric>, C<kind>, C<default>, C<static>,
C<connected>, C<dhcp>, or C<dynamic>, and C<source>, the protocol on
Linux or the flags on FreeBSD.

- vpn_tunnels :: Configured tunnels, not their live state, with C<kind>,
C<wireguard>, C<ipsec>, or C<openvpn>, C<name>, the WireGuard interface,
IPsec connection, or OpenVPN config, C<role>, C<peer> for WireGuard,
C<client> or C<server> for OpenVPN, and how a IPsec connection starts,
C<peer>, the WireGuard public key or IPsec remote ID, C<endpoint>,
C<listen>, the port it listens on, C<networks>, what goes through it,
C<local_networks>, the IPsec local side, and C<source>, the file or
command. One row per WireGuard peer. Keys and secrets are never read.
C<endpoint> and C<peer> can be searched via find.

- dhcp_scopes :: What the DHCP servers on the host hand out from, see
L<System::InvAndConf::Network::Inventory::DHCPServer>, with C<daemon>,
C<isc-dhcpd>, C<kea>, or C<dnsmasq>, C<family>, C<subnet>, as CIDR, null
if not known, C<interface>, C<ranges>, comma separated C<first-last>,
C<routers>, C<dns_servers>, C<domain>, C<lease_time> and
C<max_lease_time> in seconds, C<failover>, the failover or HA peer,
C<name>, the shared network or libvirt network, C<source>, the config
file, and C<managed_by>, C<libvirt> for a libvirt network. C<subnet> can
be searched via find.

- dhcp_reservations :: The static hosts of those servers, with
C<daemon>, C<family>, C<name>, C<mac>, C<client_id>, C<ip>, C<scope>,
the subnet of the scope it is in, and C<source>. C<mac>, C<ip>, and
C<client_id> can be searched via find, so a MAC from
C<network_interfaces> leads to the reservation for it.

- dhcp_leases :: Their active leases, with C<daemon>, C<family>,
C<ip>, C<mac>, C<client_id>, C<hostname>, and C<scope>. MACs here and
in reservations are lower cased and split by colons, as interface MACs
are. Lease times are left out, as they change on every renewal, so a row
only changes when a address goes to another client. C<mac>, C<ip>, and C<hostname> can
be searched via find.

- link_settings :: What ethtool, or C<ifconfig -m> on FreeBSD, says of
each physical interface, with C<interface>, C<group>, C<name>,
C<value>, and C<fixed>, true where the driver does not let it change.
The groups are C<link>, speed in Mbps, duplex, autonegotiation, and
wake-on, C<feature>, the offloads on or off, C<ring> and C<ring_max>,
C<channel> and C<channel_max>, C<coalesce>, and C<pause>, the last four
Linux only, and C<priv_flag>, the driver's private flags, on FreeBSD
only C<fw_lldp> of ixl and C<fw_lldp_agent> of ice. The C<network>
var's C<link> sets them, see
L<Monitoring::Sneck::DangerNoodle::CMDB/NETWORK>.

- optics :: The pluggable module in each physical interface, from
C<ethtool -m>, or C<ifconfig -v> on FreeBSD, with C<interface>,
C<form_factor>, such as C<SFP> or C<QSFP28>, C<connector>, such as
C<LC>, C<type>, such as C<10G Base-SR>, C<vendor>, C<part>,
C<revision>, C<serial>, and C<wavelength> in nm. FreeBSD does not show
the revision or wavelength, and copper has no wavelength.

- pci_devices :: Each PCI device, with C<address>, its IDs and names,
C<driver>, C<iommu_group> and C<physical_slot>, the firmware's name
for the slot it is in, both Linux only, and C<held_by>, the VM it is
passed through to, as C<kind/name>, and C<link_speed>,
C<link_speed_max>, in GT/s, C<link_width>, and C<link_width_max>, in
lanes, its PCIe link now and the most it can do, a link below its most
being power saving or a card in the wrong slot. The link fields are
volatile, as power saving and devices asleep change them. A SR-IOV
physical function has C<sriov_total_vfs> and C<sriov_vfs>, the most VFs
it can have and how many are on, and a VF C<physical_function>, the
address of its physical function. C<numa_node> is the NUMA node it is
attached to, undef if it is tied to none.

- pci_slots :: The PCI slots the kernel knows of, Linux only, from
C</sys/bus/pci/slots>, such as NVMe bays and other hot plug slots,
with C<name>, which is the C<physical_slot> of the PCI devices in it,
C<address>, the domain, bus, and device, C<card_present>, C<power>, and
C<latch>, null where the hot plug driver does not say, and C<speed> and
C<speed_max>, in GT/s. C<speed> is volatile.

- block_devices :: Each whole disk, with C<controller>, the PCI address
of the storage controller it is on, and C<enclosure> and C<slot>, the
enclosure slot it is in, if any. C<trim> is true if it takes TRIM, or UNMAP
on SCSI, and C<smart_supported> and C<smart_enabled> say if it has SMART
and if it is on, null without smartctl. C<smart_passed> is its SMART
health result, C<bad_sectors> its reallocated, pending, and
uncorrectable sectors, NVMe media errors, or SCSI defects and
uncorrected errors, C<wear> the percent of its rated endurance used,
C<available_spare> the percent of spare blocks left, and
C<power_on_hours> and C<data_written>, in bytes, how long it has run and
how much it has had written. These are volatile, and null for a disk
asleep when looked at. Thresholds and alerts are left to monitoring.

- raid_controllers :: Hardware RAID controllers read with their own
tool, with C<controller>, the PCI address, C<name>, C<driver>, C<tool>,
such as C<ssacli>, C<storcli64>, or C<sas3ircu>, C<model>,
C<serial>, C<firmware>, C<status>, as the tool words it,
C<cache_status>, C<ok>, C<disabled>, C<failed>, C<absent>, or
C<other>, C<cache_size> in bytes, and C<battery_status>, of the battery
or capacitor backing the cache, C<ok>, C<degraded>, C<failed>,
C<absent>, or C<other>. Charging and learn cycles count as C<ok> in
both, so they make no history.

- raid_volumes :: Their volumes, with C<controller>, C<volume>, the
number on it, C<device>, the disk the OS sees it as, if known, C<name>,
C<level>, such as C<1+0> or C<5>, C<size> in bytes, C<state>,
C<optimal>, C<degraded>, C<rebuilding>, C<failed>, or C<other>,
C<status>, the tool's own words, C<spare>, C<none>, C<designated>, or
C<active>, and C<cache_policy>, C<write_back> or C<write_through> as in
effect, a volume dropping to write through usually being a dead
battery, though one set to write back is given as C<write_back> while
its battery is C<ok>, as while it charges.

- raid_disks :: The disks behind them, which the OS can not see, with
C<controller>, C<slot>, as the controller's tools name it, such as
C<1I:1:3> or C<32:0>, C<vendor>, C<model>, C<serial>, C<firmware>,
C<size> in bytes, C<media>, hdd or ssd, C<interface>, sas, sata, or
nvme, C<wwn>, C<state>, C<ok>, C<failed>, C<predictive_failure>,
C<rebuilding>, C<spare>, C<unconfigured>, C<jbod>, or C<other>,
C<status>, the tool's own words, and C<volumes>, the volume numbers it
is in, comma separated.

A controller in C<partial> under these, such as C<< partial =>
{ raid_disks => ['0000:04:00.0'] } >>, could not be read this time, as
its tool is missing or failed, so what is stored for it is left alone
while the rest are updated. Any section whose definition has C<partial>,
see L<System::InvAndConf/Sections>, is handled the same way, by the
field it names.
- enclosure_slots :: The disk slots of SES enclosures, empty ones too,
with C<enclosure>, its logical ID, usually its SAS address, else the
OS's name for it, C<enclosure_name>, C<slot>, C<description>, such as
C<Slot 07>, C<device>, the disk in it, C<status>, such as C<ok>,
C<not installed>, or C<critical>, and C<fault> and C<locate>, whether
those lights are on. Which enclosure is the front one is not something
the hardware says.

- iscsi_sessions :: The iSCSI sessions the host is logged into, with
C<target>, C<portal>, C<initiator>, C<state>, as the OS words it, such
as C<logged_in> or C<connected>, and C<devices>, the disks it gives,
comma separated. Only the initiator side.

- fc_ports :: Fibre Channel ports, with C<kind>, C<local> for the
host's own or C<remote> for what the fabric shows it, C<host>, the HBA
port, such as C<host3> or C<isp0>, C<wwpn>, C<wwnn>, C<port_id>,
C<roles>, such as C<fcp target>, C<state>, C<speed>, and C<fabric>.
FreeBSD gives only its local ports, with their WWNs and speed.

- iscsi_targets :: The iSCSI targets it serves, via ctld or LIO, with
C<target>, C<kind>, C<ctld> or C<lio>, C<portals>, comma separated,
C<auth>, C<none>, C<chap>, C<mutual>, or C<deny>, C<initiators>, the
IQNs and networks allowed in, comma separated, C<*> for any,
C<enabled>, and C<persisted>, whether it is in the saved config, so
comes back after a reboot. CHAP secrets are never sent. On FreeBSD the
portals, auth, and initiators are null where C</etc/ctl.conf> is in the
UCL form.

- iscsi_luns :: The LUNs of those targets, with C<target>, C<lun>,
C<backend>, such as C<block> or C<fileio>, C<path>, the zvol, device,
or file behind it, C<size> in bytes, C<serial>, and C<name>, the
backing store's name.

- iscsi_target_sessions :: The initiators logged into those targets,
with C<target>, C<initiator>, and C<address>, null where the OS does
not say.

- multipath :: Multipath devices, dm-multipath on Linux and gmultipath on
FreeBSD, with C<name>, C<wwid>, C<device>, such as C<dm-3> or
C<multipath/disk1>, C<size> in bytes, C<policy>, C<state>, C<ok>,
C<degraded>, or C<failed>, C<paths>, C<active_paths>, C<total_paths>,
and C<failed_paths>, the paths not usable. A LUN that should have two
paths but has one shows as C<total_paths> 1. C<wwid> can be searched
via find.

- partitions :: With C<name>, C<disk>, C<scheme>, gpt, mbr, or bsd,
C<number>, C<start> and C<size> in bytes, C<type>, the GPT type GUID
or MBR type, C<type_name>, such as C<freebsd-zfs>, C<label>, and
C<uuid>.

- filesystems :: Mounted filesystems, minus pseudo ones such as proc and
tmpfs, with C<mountpoint>, C<source>, the device, dataset, or remote
path, C<fstype>, C<size> in bytes for local ones other than ZFS, whose
size moves with the pool, C<read_only>, and C<options>, C<trim>, true if TRIM is
sent for it, false if nothing was found that does, null for those it
does not apply to, such as NFS, or when it could not be told, and
C<trim_by>, what sends it, comma separated, C<mount> for the C<discard>
mount option, C<fstrim> for a fstrim timer or cron job, C<ufs> for the
UFS trim flag, or C<autotrim> for the ZFS pool's. With C<trim> of
C<block_devices>, this finds disks that take TRIM but get none.

- storage_pools :: ZFS pools, mdraid arrays, LVM volume groups, gmirrors,
gconcats, gstripes, and graid arrays, with C<name>, C<kind>, zfs,
mdraid, lvm, gmirror, gconcat, gstripe, or graid, C<uuid>, C<level>, such as mirror, raidz2, or raid1, C<size> in bytes,
and C<members>, the comma separated devices it is built from, and
C<trim>, for ZFS whether C<autotrim> is on, null for the rest.

- storage_volumes :: What is carved out of those pools, LVM logical
volumes, ZFS zvols, and graid volumes, with C<kind>, lvm, zfs, or graid, C<pool>, the pool as
C<kind/name>, such as C<lvm/vg0>, C<name>, C<device>, such as C</dev/vg0/root>, null for a
thin pool, C<size> in bytes, C<type>, the LVM segment type, such as
C<linear>, C<raid1>, C<thin>, or C<thin-pool>, C<snapshot>, or C<zvol>,
or the graid RAID level, such as C<raid1>,
C<thin>, true if space is only taken as it is written, C<origin>, the
snapshot or clone source, or a thin volume's thin pool, and C<uuid>.
A filesystem's C<source> leads to its volume, the volume's C<pool> to
its pool, and the pool's C<members> to its disks. C<uuid> can be
searched via find. How full a thin pool is is left to monitoring.

A C<kind> in C<partial> under either, such as C<< partial =>
{ storage_pools => ['lvm'] } >>, could not be read this time, as LVM's
tools fail when the agent is not root, so its pools or volumes are left
alone while the other kinds are updated.

- storage_controllers :: HBAs, RAID controllers, and SATA controllers,
one per PCI device, with C<name>, such as C<host2> or C<mpr0>,
C<pci_address>, C<driver>, C<kind>, sas, fc, raid, sata, virtio, or
scsi, C<model>, C<firmware>, C<bios_version>, C<wwpn> and C<wwnn> for
FC, and C<sas_address>. WWNs and SAS addresses are 16 lower case hex
digits.

C<block_devices> items may have C<controller>, the PCI address of the
storage controller the disk is on.

C<block_devices>, C<partitions>, and C<filesystems> have C<encrypted>
and C<encryption>. A disk or partition is encrypted when it is itself a
LUKS or GELI container. A filesystem is encrypted when anything under
its source is, a dm-crypt mapper, directly or through LVM, a GELI
provider, or a ZFS dataset with encryption on. C<encryption> says
which, C<luks1>, C<luks2>, C<luks>, C<dm-crypt>, C<geli>, or C<zfs>.
Both are null for network and pseudo filesystems, and where the agent
could not tell.

How full a filesystem or pool is, and its health, are left to
monitoring.

=head2 OSLVMS

OSLVMs, OS level virtualization machines, are the jails and containers
on an instance, which share its kernel. Hosted VMs are not OSLVMs, see
L</VIRTUAL MACHINES>.

- oslvms :: With C<name>, C<kind>, jail, docker, podman, lxc, incus,
lxd, or nspawn, C<runtime_id>, the jid or container ID, C<hostname>,
C<path>, its root, C<os_release>, as for the system, C<image> and
C<image_digest> for containers, C<ip_addresses>, comma separated,
C<managed_by>, such as C<bastille> or C<compose:web>, and C<running>.
For Incus and LXD, only instances of type C<container>.

A C<kind> in C<partial> under C<oslvms>, such as C<< partial =>
{ oslvms => ['docker'] } >>, could not be read this time, as its tool
failed, so its OSLVMs are left alone, as is everything stored for what
is inside them, the C<oslvm_> types and area rows with a C<oslvm> of
that kind, while the other kinds are updated.

=head2 VIRTUAL MACHINES

Virtual machines are the VMs hosted on an instance, each with its own
kernel.

- virtual_machines :: With C<name>, C<kind>, bhyve, libvirt, incus, or
lxd, C<hypervisor>, such as C<bhyve> or C<kvm>, C<uuid>, C<vcpus>,
C<memory> in bytes, C<mac_addresses>, comma separated, C<disks>,
C<managed_by>, such as C<vm-bhyve>, C<running>, C<autostart>, whether it
starts on boot, null if not known, and C<pci_devices>,
the host PCI addresses passed through to it, comma separated. For
Incus and LXD, only instances of type C<virtual-machine>.

- vm_disks :: One per disk of those VMs, CD-ROMs left out, with C<vm>,
C<kind>, C<target>, the device the guest sees, such as C<vda> or
C<disk0>, C<source>, the file, device, volume, or zvol, C<format>, such
as C<qcow2>, C<raw>, or C<zvol>, C<bus>, such as C<virtio> or
C<ahci-hd>, C<size>, its size as the guest sees it in bytes, and C<readonly>.
C<source> can be searched via find.

How busy OSLVMs and VMs are is left to monitoring, such as
OSLV::Monitor.

C<ip_addresses> of OSLVMs and C<mac_addresses> of VMs are lower cased
and sorted, so their order does not show up as a change.

=head2 WHERE THINGS RUN

A host's inventory lists the VMs and OSLVMs on it, and the guests may be
instances of their own. After each inventory is stored, L</link_hosts>
matches them up, so each instance knows what it runs on, kept as
C<host_instance_id>, C<host_kind>, and C<host_guest_name> on the
instance, see L<Monitoring::Sneck::DangerNoodle::Schema::Result::Instance>.

- VMs :: A VM is an instance whose C<system_uuid> is the VM's C<uuid>,
or that has a network interface with one of the VM's C<mac_addresses>.

- OSLVMs :: An OSLVM is an instance whose hostname, from its inventory
or its last poll, is the OSLVM's C<hostname>, and that has one of the
OSLVM's C<ip_addresses>. An OSLVM with no addresses recorded goes by
hostname alone.

When more than one host claims an instance, it is linked to none and
C<host_kind> is C<ambiguous>. Only present VMs and OSLVMs count, so a
guest moved to another host follows it on the next inventory from
either, and one deleted from its host is unlinked.

=head2 BLAST RADIUS

What else a job on an instance would hit, from the inventory, see
L</dependents>. Each dependent is another instance, with why.

- Guests :: The VMs and OSLVMs on it that are instances, see
L</WHERE THINGS RUN>.

- Network mounts :: Instances with a mounted NFS or SMB filesystem, or
an fstab entry for one, whose source names it, by any of its hostnames,
its instance name, or its addresses, such as C<nas:/export/srv> or
C<//nas/share>. CMDB C<mounts> vars naming it count too.

- Share clients :: Instances named as clients of its NFS exports and
Samba shares, by hostname or address, and those with an address in a
client network. Exports to anyone or a netgroup are listed as such, as
they name no instance.

- iSCSI initiators :: Instances with a C<iscsi_sessions> row naming a
target it serves, by IQN. Initiators logged into its targets that are
no instance, such as a VMware host, are listed as such, as are targets
any initiator may use.

- Links :: Instances cabled to it, either side having heard the other
by LLDP or CDP, see L</neighbor_instance>. A switch, being no instance,
is not a dependent, but L</neighbors> lists it.

- Nameservers :: Instances with a C<dns_servers> row naming one of its
addresses, with its place among them, or that it is the only one.

- Time servers :: Instances with a C<time_servers> row naming it, by any
of its hostnames, its instance name, or its addresses.

- Gateways :: Instances with a route via one of its addresses.

Loopback and link local addresses are never matched, as they name no
other instance.

What it listens on is listed alongside, as that is what the rest may be
using, but who is not known.

=head2 PACKAGES

- packages :: The installed packages, with C<name>, C<version>,
C<arch>, C<origin>, the port origin or source package, C<manager>, pkg,
dpkg, rpm, pacman, or portage, C<update_version>, the version a
pending update would bring, C<""> if none, or null if not known,
C<repo>, the repo it came from as the package manager names it, such as
C<FreeBSD>, C<epel>, or C<deb.debian.org/debian trixie/main>, and
C<automatic>, true if it was only installed as a dependency. The last
two are null where the package manager cannot say. A package of a perl,
python, or php module also has C<language>, C<language_version>, the
version in its name, null if it has none, and C<module>, lower cased,
so C<py311-requests> is python 3.11 C<requests>.

- vulnerabilities :: The known vulnerabilities of them, with
C<package>, C<version>, C<vuln_id>, a VuXML ID, CVE, or advisory ID,
C<cves>, comma separated, C<summary>, C<url>, and if known,
C<severity>, critical, high, medium, low, or unknown, C<fixed_version>,
C<source>, what found it, such as C<debsecan> or C<trivy>, and
C<target>, the file a language package was found in.

Each may have up to 50000 items.

The system section adds C<pending_updates>, how many packages have
updates, C<vuln_source>, what checked for vulnerabilities, such as
C<pkg audit>, C<debsecan>, C<dnf>, C<zypper>, C<arch-audit>, or
C<glsa-check>, and C<vuln_db_time>, when its database was last updated,
as seconds since the epoch, if known. C<trivy_db_time> and
C<trivy_scan_time> are when Trivy's database was built and when it last
scanned, if Trivy is used. An agent that could not check for
vulnerabilities leaves C<vulnerabilities> out and lists it in
C<skipped>.

=head2 LANGUAGE MODULES

- interpreters :: What C<perl>, C<python3>, C<python>, and C<php> point
to, with C<name>, C<path>, C<target>, the file it runs with symlinks
followed, C<version>, C<language>, and C<language_version>, its C<X.Y>.

- language_modules :: The perl, python, and php modules no package
installed, with C<language>, C<language_version>, C<module>, as it names
itself, C<version>, C<source>, C<manual>, as from cpan, pip, or pecl,
C<core>, for php's compiled in extensions, or C<unknown> where who
installed it cannot be told, and C<path>, the file it was told by.

- oslvm_interpreters, oslvm_language_modules :: The same inside jails,
with C<oslvm>. C<skipped_oslvm_interpreters> lists the jails whose could
not be told.

With the packages, these say whether a module of a C<packages> var is
there however it got there, see
L<Monitoring::Sneck::DangerNoodle::CMDB/LANGUAGE MODULES>.

=head2 PACKAGES INSIDE OSLVMS

C<oslvm_packages> and C<oslvm_vulnerabilities> are the same as
C<packages> and C<vulnerabilities>, for what is installed inside the
instance's OSLVMs, such as jails, with C<oslvm> added, the OSLVM's
C<kind/name>. Items without one are dropped.

Every C<oslvm_> type is stored in its host type's table, with C<oslvm>
null for the host's own. C<oslvm_packages> and
C<oslvm_vulnerabilities> may each have up to 200000 items, the other
C<oslvm_> types up to 50000.

C<skipped_oslvms> lists the OSLVMs whose packages could not be
collected, which leaves what is stored for those alone. An OSLVM no
longer reported at all has its packages and vulnerabilities marked
removed, as for any other item, unless its kind is in C<partial> of
C<oslvms>, see L</OSLVMS>.

=head2 HOLDS

- holds :: The packages held back from upgrades, by C<name>, such as
C<pkg lock>, C<apt-mark hold>, dnf versionlock, zypper locks, or Arch's
C<IgnorePkg>. A zypper lock or C<IgnorePkg> entry may be a glob.

- oslvm_holds :: The same inside OSLVMs, with C<oslvm>.

C<skipped_oslvm_holds> lists the OSLVMs whose holds could not be
collected, which leaves what is stored for those alone.

=head2 REPOS

- repos :: The package repos configured, enabled or not, with C<name>,
C<url>, as configured, C<enabled>, C<signed>, if signatures are
checked, C<signing_key>, the key or keyring they are checked with if
not the system's own, C<priority>, C<file>, where it is set up, and
C<managed>, if added by a repo job. C<raw> holds what else the family
has, such as apt's suites and components. C<signed> is null where it
could not be told.

- oslvm_repos :: The same inside OSLVMs, with C<oslvm>.

C<skipped_oslvm_repos> lists the OSLVMs whose repos could not be
collected, which leaves what is stored for those alone. C<url> can be
searched via find, matching the whole URL.

=head2 PACKAGE PROXIES

See L<System::InvAndConf::Packages::Inventory::Proxy>.

- package_proxies :: The proxies the package tools are set to use, with
C<tool>, C<apt>, C<dnf>, C<yum>, C<zypper>, C<pkg>, or C<environment>
for C</etc/environment>, C<scheme>, C<http>, C<https>, C<ftp>, or C<no>
for the hosts not to proxy, C<applies_to>, the repo or host it is
limited to, if any, C<proxy>, with any user and password left out, and
C<file>, null for apt, which is read via C<apt-config dump>. Up to 1024
items. C<proxy> can be searched via find.

=head2 SERVICES

- services :: The services that are enabled, running, or enabled by
default, with C<name>, such as C<sshd> or C<ssh.service>, C<enabled>, if
it starts at boot, C<default_enabled>, if it does on a fresh install,
from the vendor preset under systemd or C</etc/defaults/rc.conf> on
FreeBSD, C<running>, and C<description>, where the service manager has
one. C<enabled>, C<default_enabled>, and C<running> may be null where
they could not be told, C<default_enabled> always under OpenRC.
C<rcvar> is the rc.conf var that enables it on FreeBSD, such as
C<zfs_enable>, which several services may share, empty for one without,
which always runs, and null elsewhere.
C<vars> is a hash of the service's vars, rc.conf vars with its prefix
on FreeBSD, its C</etc/conf.d> file under OpenRC, or the env files of
its unit under systemd, to their values, left out where they could not
be read or the agent does not report them. C<hidden_vars> lists, comma
separated, the names the agent withheld as looking like secrets.
C<any_vars> lists, comma separated, those in C<vars> that are not the
service's own, set through the CMDB's C<services> C<any_var>, see
L<Monitoring::Sneck::DangerNoodle::CMDB/SERVICES>.
C<stale> is true if one of its processes runs a binary or library an
upgrade replaced or removed, null if the agent could not tell, and
C<stale_files> lists those files, comma separated, see
L<System::InvAndConf::Services::Stale>. Restart only those with a
C<service> job's C<only_stale>.

- oslvm_services :: The same inside OSLVMs, with C<oslvm>.

C<skipped_oslvm_services> lists the OSLVMs whose services could not be
collected, which leaves what is stored for those alone. It is separate
from C<skipped_oslvms>, so packages and services can fail
independently.

- stale_processes :: Every process running a binary or library an
upgrade replaced or removed, with C<pid>, C<command>, C<username>,
C<files>, the deleted files, comma separated, C<service>, the service
it is of, if any, and C<oslvm>, C<jail/NAME> for one in a FreeBSD jail.
Up to 10000 items. Linux container processes are left out. Skipped
when the agent has C<services.stale_processes> in its C<inventory_skip>.

=head2 RESOURCE LIMITS

- resource_limits :: The limits on services, jails, and users, with
C<subject_kind>, C<service> for a systemd unit, or C<jail>, C<user>,
C<loginclass>, or C<process> for a rctl rule, C<subject>, the name,
C<resource>, C<memory>, C<cpu>, or C<tasks> for a unit, systemd's
C<MemoryMax>, C<CPUQuota>, and C<TasksMax>, or the rctl resource, such
as C<memoryuse>, C<maxproc>, or C<pcpu>, C<action>, C<limit> for a unit
or the rctl action, such as C<deny>, C<amount>, bytes, a percent of one
CPU, or a count, C<per>, the rctl per if any, and C<source>, C<systemd>
or C<rctl>. Only limits that are set are listed, so a unit at the
defaults has none. The C<services> var sets them, see
L<Monitoring::Sneck::DangerNoodle::CMDB>.

=head2 MANAGED FILES

- managed_files :: The files on the host under its agent's
C<file_paths>, the paths C<files_deploy> jobs may change there, with
C<path>, C<sha256>, C<size>, C<mode>, as octal such as C<0644>,
C<owner>, and C<owner_group>, both as names, or numbers where there is
no name. Up to 50000 items. Used by C<cmdb drift> to tell which
declared files differ, see
L<Monitoring::Sneck::DangerNoodle::ManagedFiles/file_drift>.

=head2 LISTENING

- listening :: The TCP, UDP, and SCTP sockets listening, one per
protocol, address, and port, with C<protocol>, C<address>, such as
C<192.0.2.10>, C<0.0.0.0> for any IPv4 address, C<::> for any IPv6
one, or C<*> for both, C<port>, and C<commands> and C<users>, those
holding it, sorted and comma separated. Either of the last two may be
null if not known, such as for a socket held by the kernel.
C<packages> is the packages those processes run, their binaries and the
libraries they have loaded, comma separated, or null if not looked up,
see L</EXPOSURE>.

- oslvm_listening :: The same inside OSLVMs, with C<oslvm>.

- arp :: The ARP and NDP tables, one row per neighbor, with
C<interface>, C<family>, inet or inet6, C<address>, C<mac>, null while
it is not known yet, C<permanent>, true for a static entry, and
C<router>, true for a IPv6 neighbor that says it is a router. The
kernel's state for each, such as reachable or stale, is left out, as it
changes by the minute. Dynamic entries come and go as the host talks to
its neighbors, so the rows here are as of the last report. C<mac> and
C<address> can be searched via find. Up to 50000 items.

- bridge_fdb :: The forwarding tables of bridges, one row per MAC
behind a member port, with C<bridge>, C<port>, C<mac>, C<vlan_id>, on a
bridge that filters VLANs, and C<permanent>, true for a static entry.
The bridge's own MACs and its ports' are left out. On a host with VMs
or containers, the port of a guest's MAC is its tap, vnet, veth, or
epair, and a MAC behind a physical port is out on the network beyond
it. Learned entries age out after minutes, so the rows here are as of
the last report. C<mac> can be searched via find. Up to 50000 items.

- wireless_radios :: Wi-Fi radios, with C<name>, such as C<phy0>,
C<config_name>, OpenWrt's name for it, such as C<radio0>, C<driver>,
C<device>, such as its PCI address, C<mac>, C<bands>, of C<2g>, C<5g>,
C<6g>, C<60g>, and C<s1g>, C<standards>, the 802.11 ones, such as
C<ac,ax,n>, C<modes>, the interface modes it supports, C<country>, the
regulatory one, and C<disabled>, on OpenWrt. C<mac> can be searched via
find. Up to 256 items.

- wireless_interfaces :: The interfaces on those radios, with C<name>,
C<radio>, C<mode>, such as C<ap>, C<station>, C<mesh>, or C<monitor>,
C<mac>, C<ssid>, C<bssid>, its own for a access point, else that of
the one a station is joined to, C<frequency> in MHz, C<channel>,
C<band>, C<width>, such as C<80> or C<80+80>, C<txpower> in dBm, how it
is secured, as C<auth>, of C<psk>, C<sae>, C<eap>, C<owe>, C<wep>, or
C<none>, C<wpa>, the WPA versions, and C<ciphers>, C<hidden>, for a
access point on OpenWrt, C<bridge>, the one it is a port of, and for a
station C<connected>, C<signal> in dBm, and C<tx_bitrate> in Mbit/s.
On OpenWrt, also C<config_name>, its C<wifi-iface> section, and
C<network>. C<signal> and C<tx_bitrate> change on every report, so make
no history. C<mac>, C<bssid>, and C<ssid> can be searched via find. Up
to 1024 items.

- wireless_stations :: The clients of the instance's access points,
with C<interface>, C<mac>, C<signal>, C<tx_bitrate>, C<rx_bitrate>,
C<connected_time> in seconds, C<inactive_ms>, and C<authorized>.
Clients come and go, so the rows here are as of the last report, and
only their coming and going makes history. C<mac> can be searched via
find. Up to 10000 items.

- wireless_seen :: The access points the instance can see, with
C<bssid>, C<ssid>, null if hidden, C<hidden>, C<frequency>, C<channel>,
C<band>, C<signal>, C<auth>, C<wpa>, and C<ciphers> as for interfaces,
C<interface>, the one that saw it, C<associated>, true if that one is
joined to it, and C<own>, true if it is the instance's own. As of the
last report, and only a access point appearing, going, or changing how
it is secured makes history. C<bssid> and C<ssid> can be searched via
find. Up to 10000 items.

- network_neighbors :: What is on the other end of each interface, by
LLDP, CDP, and the like, with C<interface>, the local one, C<protocol>,
C<source>, lldpd, networkd, or NetworkManager, C<chassis_id> and
C<chassis_id_type>, such as C<mac>, MACs lower cased, C<system_name>,
C<system_description>, C<port_id>, C<port_id_type>, and
C<port_description>, its port, C<vlan_id>, the port's PVID,
C<management_addresses>, and C<capabilities>, such as
C<bridge,router>, comma separated. Neighbors that are instances are
linked to them, see L</BLAST RADIUS>.

C<skipped_oslvm_listening> lists the OSLVMs whose listening sockets
could not be collected, which leaves what is stored for those alone.

=head2 EXPOSURE

See L<System::InvAndConf::Packages::Processes>.

- running_packages :: Each package something on the host is running, its
binary or a library it has loaded, with C<package>, and C<commands> and
C<services>, those using it, comma separated. Up to 20000 items.
C<package> can be searched via find.

- oslvm_running_packages :: The same inside OSLVMs, with C<oslvm>.

With C<packages> on C<listening>, these give each vulnerability a
C<exposure>, as C<vuln list> shows it...

- listening :: A socket on a address other than loopback is held by
something using the package.

- local :: Only sockets on loopback are.

- running :: Something runs it, but nothing listening.

- installed :: Nothing runs it.

It is null when the instance did not say, such as for a language package
found by Trivy, a agent too old to look, or one with C<packages.running> in its C<inventory_skip>
off.

=head2 USERS

- users :: The local users, read from the passwd and shadow files, never
NSS, with C<name>, C<uid>, C<gid>, C<primary_group>, C<groups>, the
supplementary groups, sorted and comma separated, C<home>, C<shell>,
C<comment>, C<login_class>, FreeBSD only, C<expire>, C<YYYY-MM-DD> or
null for never, C<locked> and C<password_set>, null if the agent could
not read the shadow file, and C<ssh_keys>, the fingerprints of its
authorized keys as C<TYPE SHA256:...>, sorted and comma separated, C<''>
for none, or null if they could not be read. Password hashes are never
sent.

- groups :: The local groups, with C<name>, C<gid>, and C<members>,
comma separated.

- oslvm_users, oslvm_groups :: The same inside jails, the only OSLVMs
agents read them from, with C<oslvm>.

C<users> and C<groups> may each have up to 50000 items.
C<skipped_oslvm_users> lists the jails whose users and groups could not
be read, which leaves what is stored for those alone. Used by C<cmdb
drift> to tell which users the CMDB declares differ, see
L<Monitoring::Sneck::DangerNoodle::CMDB/user_drift>.

=head2 KERNEL

- sysctls :: The host's sysctls kept for the next boot, a set of
hardening ones every agent reads, such as C<kernel.kptr_restrict> and
C<security.bsd.see_other_uids>, see
L<System::InvAndConf::Kernel::Inventory::Sysctl/default_names>, plus those matching its
C<globs> of C<kernel.sysctls> in the agent's C<inventory_options>, with C<name>, C<value>, and
C<persisted>, the value kept for the next boot, or null if it is not.
Values have whitespace collapsed.

- kernel_modules :: The kernel modules loaded or built in, plus those
in the files C<kernel_config> jobs manage, with C<name>, C<loaded>,
C<builtin>, C<persisted>, loaded at boot from those files,
C<blacklisted>, Linux only, C<refs>, how many hold it, null if not
loaded, and C<taint>, the taint flags it brought in, comma separated,
such as C<out_of_tree,proprietary>, or on FreeBSD C<out_of_tree> for
one loaded from outside C</boot/kernel>. Null when none.

Each may have up to 50000 items. Used by C<cmdb drift> to tell which
of those the CMDB declares differ, see
L<Monitoring::Sneck::DangerNoodle::CMDB/kernel_drift>.

=head2 MOUNTS AND ZFS

- fstab :: The host's fstab entries, with C<kind>, C<mount> or C<swap>,
C<mountpoint>, C<device>, C<fstype>, C<options>, C<dump>, C<pass>,
C<mounted>, if mounted or swapped on now, and C<mounted_from>, what is
mounted there now.

- oslvm_fstab :: The same for running jails with a C<mount.fstab>, with
C<oslvm>, their mount points as seen inside the jail.
C<skipped_oslvm_fstab> lists the jails whose fstab could not be read.

- zfs_datasets :: ZFS datasets, with C<name>, C<type>, C<mountpoint>, and
C<raw>, a hash of C<properties>, those set on it or inherited, to their
values, and C<sources>, to where each was set.

Used by C<cmdb drift>, see L<Monitoring::Sneck::DangerNoodle::CMDB/mount_drift>
and L<Monitoring::Sneck::DangerNoodle::CMDB/zfs_drift>.

=head2 BMC

Read in band, via the IPMI device and ipmitool, see L<System::InvAndConf::BMC>.

- bmc :: One item, or none if there is no BMC, with C<device>, such as
C</dev/ipmi0>, C<interface>, such as C<KCS>, C<reason>, why it could
not be read, such as its driver not being loaded, and from C<ipmitool
mc info>, C<device_id>, C<device_revision>, C<firmware_revision>,
C<aux_firmware>, C<ipmi_version>, C<manufacturer_id>,
C<manufacturer_name>, C<product_id>, and C<product_name>.

- bmc_lan :: Its LAN channels, with C<channel>, C<ip_source>, C<static>,
C<dhcp>, C<bios>, or C<other>, C<ip>, C<netmask>, C<gateway>, C<mac>,
and C<vlan_id>, null if none. C<raw> has C<auth_types>,
C<cipher_suites>, and C<cipher_suite_privileges> as ipmitool gives
them. Up to 16 items. C<ip> and C<mac> can be searched via find.

- bmc_users :: Its users on each LAN channel, with C<channel>,
C<user_id>, the slot, C<name>, null for the anonymous user, C<enabled>,
null if ipmitool does not say, C<privilege>, such as C<administrator>
or C<no_access>, C<ipmi_messaging>, C<link_auth>, and C<callin>. Empty
slots are left out, and passwords are never sent. Up to 1024 items.

Sensors and the event log are left to monitoring.

=head2 AUTO UPDATES

See L<System::InvAndConf::Packages::Inventory::AutoUpdates>.

- auto_updates :: One item, with C<tool>, C<unattended-upgrades>,
C<dnf5-automatic>, C<dnf-automatic>, C<yum-cron>, or null for none,
C<enabled>, if it runs, C<policy>, C<security> or C<all>, C<apply>,
C<install>, C<download>, or C<notify>, and C<reboot>, C<never>,
C<when_needed>, or C<when_changed>. C<raw> has the settings it went by.
Every field is null on FreeBSD and the families other than Debian and
RHEL.

=head2 NAME RESOLUTION

See L<System::InvAndConf::Network::Inventory::Resolver>.

- resolver :: One item, with C<manager>, what writes C</etc/resolv.conf>,
C<systemd-resolved>, C<resolvconf>, C<NetworkManager>, C<netconfig>, or
null, C<stub>, if it points at systemd-resolved's stub, C<search> and
C<options>, comma separated in the order given, and C<nsswitch_hosts>,
the C<hosts:> line of C</etc/nsswitch.conf>.

- dns_servers :: The nameservers, with C<address>, C<link>, the
interface systemd-resolved has it for, null for global or without it,
and C<position>, from 1, in the order used. Behind systemd-resolved's
stub, those it forwards to. Up to 64 items. C<address> can be searched
via find.

- hosts_entries :: The C</etc/hosts> entries, with C<address> and
C<names>, comma separated, other than the localhost names, Debian's
C<ip6-*> ones, and the host's own short name and FQDNs. Up to 4096
items. C<address> and C<names> can be searched via find.

=head2 TRUST

What each agent says it trusts and how it is set up. Trust only comes
from the agent's own C<allowed_signers>, never from this.

- trust_keys :: Each key that counts when the agent checks signed jobs,
with C<fingerprint>, as C<ssh-keygen -l> gives it, C<algorithm>,
C<principals>, comma separated, C<source>, C<allowed_signers> or
C<keyring>, C<namespaces>, C<valid_after> and C<valid_before>, as
written in the file, such as C<20270101Z>, C<cert_authority>, and
C<active>, false for the keys of a keyring that ran out. Up to 4096
items. C<fingerprint> can be searched via find.

- agent_settings :: One item, with C<signing_enforced>,
C<allowed_signers>, the path, C<required_signatures>,
C<unsigned_job_types> and C<job_types>, comma separated, the latter null
for all, C<file_paths>, a array of globs, C<file_checks>,
C<signing_name>, C<keyring_job_id>, C<keyring_not_after>,
C<inventory>, a hash of the agent's inventory settings, as named in
L<Monitoring::Sneck::DangerNoodle::Agent::Inventory/collect>, such as
C<{ "skip": ["bmc"] }> for C<bmc> in C<inventory_skip>, and
C<versions>, what made the report, as L<System::InvAndConf/versions>
gives it. A section whose digest there is not that of the server's own
is named in the C<warnings> of L</apply>, as fields one has and the
other lacks are dropped or left empty.

=head2 LOGGING

See L<System::InvAndConf::Logging>.

- logging :: One item, with C<syslog_daemon>, C<rsyslog>, C<syslog_ng>, or
C<syslogd>, the one running, or null, C<rotator>, C<logrotate> or
C<newsyslog>, or null, C<managed>, what logging_config tasks set up, as
their drop-ins say, a hash of C<remote>, C<journald>, and C<rotate>, as
in the C<logging> var with the defaults filled in, and C<remote_intact>
and so on, false if the drop-in was changed by hand since, and
C<journald>, the settings journald reads from all its files, null
without journald. Used by C<cmdb drift>, see
L<Monitoring::Sneck::DangerNoodle::CMDB/logging_drift>.

=head2 AUDIT

See L<System::InvAndConf::Audit>.

- audit :: One item, with C<daemon>, C<auditd>, or null if not
installed, C<running>, C<enabled>, if the kernel is auditing,
C<immutable>, if the rules are locked until reboot, C<failure>,
C<silent>, C<printk>, or C<panic>, C<backlog_limit>, C<rules>, how many
are loaded, and C<rules_sha256>, a hash of them, for telling hosts whose
rules differ. On FreeBSD, C<flags> and C<naflags> from
C<audit_control>, and C<immutable>, C<failure>, and C<backlog_limit> are
null.

=head2 CONFIG UNITS

See L<System::InvAndConf/config_units>.

- config_units :: Each config unit the agent can set up, those of
System::InvAndConf areas from other distros included, with C<unit>, its
key, such as C<kernel>, C<job_type>, such as C<kernel_config>, and
C<module>, the module planning it. Those from other distros are what
make their job types known, see L<Monitoring::Sneck::DangerNoodle::Units>.
For one from another distro whose CMDB var the agent has, C<drift_sha256>
is the SHA256 of that var as canonical JSON, which its drift was worked
out from, or C<drift_error>, why it could not be.

- unit_drift :: Each thing a config unit from another distro would
change to match its CMDB var, from a dry run of its plan, with C<unit>,
C<item>, what it would do, and C<why>, if it was refused. None for a unit
that matches.

=head2 AREAS

System::InvAndConf areas from other distros, such as one for poudriere,
send their inventory under C<areas>, a hash of section names to
sections. It is only sent when the agent has such areas. Each section
has the following.

- area :: The area it is from, lower case letters, digits, and C<_>,
starting with a letter, such as C<poudriere>.

- key :: A non-empty array of the row fields that tell its rows apart,
such as C<["name"]>.

- find :: Optional, an array of at most 16 row fields C<inventory find>
searches, such as C<["ip", "image_digest"]>, each letters, digits, and
C<_>. None if left out.

- rows :: An array of rows, each a hash of whatever the area collects.
Anything not a hash is ignored.

The section name is lower case letters, digits, and C<_>, starting with
a letter, at most 63 long, and must start with its area and C<_>, such
as C<poudriere_jails>. It may not be the name of a type above. A row's
key is the section name, then the values of its C<key> fields, all
joined with C<|>, a missing value being empty, so
C<poudriere_jails|builder>. Duplicates get C<#2> and so on, as for other
types.

Each row is kept whole as JSON in C<inventory_area_rows>, with its
C<area> and C<section>, and is compared as a whole, so any change to it
is one change in the history.

A report is refused if it has more than 64 sections, a section more
than 4096 rows, or a row larger than 64 KiB as JSON, see
C<$MAX_AREA_SECTIONS>, C<$MAX_AREA_ROWS>, and C<$MAX_AREA_ROW_BYTES>. A
bad section, such as one with a bad name, a name not starting with its
area, no C<key>, or a bad C<find>, is also refused.

Each section's C<area>, C<key>, and C<find> are kept in
C<inventory_area_sections>, one row per section name for every
instance, the last report sending it winning.

A section the agent could not collect is named in C<skipped>, as for
other sections, and keeps its rows as they were. Rows with a C<oslvm>
field are, as for the C<oslvm_> types, those inside that OSLVM, and
C<area_skipped_oslvms>, a hash of sections to arrays of the OSLVMs that
could not be read, such as C<< { poudriere_jails => [ 'jail/db' ] } >>,
keeps those OSLVMs' rows as they were and drops any sent for them. A section no longer
sent, or every section when C<areas> is left out, has its rows marked
removed, as the area was uninstalled or turned off.

Each section can then be used as a type by L</types>, L</scope>,
L</source_of>, L</where_condition>, and so on, so by
C<dangernoodle inventory> too. Its C<--where> fields are C<key>,
C<first_seen>, C<last_seen>, and C<removed_at>, plus any field of its
rows, see L</where_condition>, C<data.FIELD> always being the row
field, so C<data.key> is a row's own C<key>. C<inventory find>
searches the C<find> fields of each section, compared as other types'
fields are, ignoring case. Area sections have no L</clones> kinds.

A section whose area gives C<fields> can be given a table of its own by
C<inventory tables --create>, see
L<Monitoring::Sneck::DangerNoodle::Sections>. Its rows then go there,
keyed and cleaned by the definition the server keeps, whatever the
agent sends, with its fields typed as any other type's, and it is a
entry of C<%TYPES>, flagged C<area>, so it is handled as a built-in
type. Fields its area does not know go in C<extra> if C<area_extra> is
C<keep>, see L</new>, else are dropped. A mismatch between the C<key>
or C<find> sent and the server's is in the C<warnings> of L</apply>.

=head2 LOCALE

See L<System::InvAndConf::Locale>.

- locale :: One item, with C<lang>, its C<LANG>, C<vars>, every
variable the default locale sets, C<LANG>, C<LC_*>, and C<LANGUAGE>, and
C<source>, the file it is set in, such as C</etc/default/locale> or
C</etc/login.conf>.

- locales :: The locales there, by C<name>, glibc's written as
C<en_US.UTF-8> rather than C<en_US.utf8>.

- oslvm_locale, oslvm_locales :: The same for running jails, with
C<oslvm>, read from the host via each jail's root.
C<skipped_oslvm_locale> lists the jails whose could not be read.

Used by C<cmdb drift>, see
L<Monitoring::Sneck::DangerNoodle::CMDB/locale_drift>.

=head2 TIME

See L<System::InvAndConf::Time>.

- time :: One item, with C<timezone>, such as C<America/Chicago>,
C<rtc_local>, if the hardware clock keeps local time, C<daemon>,
C<chrony>, C<ntpd>, C<ntpsec>, C<openntpd>, C<timesyncd>, or null for
none, C<running>, C<enabled>, C<synced>, if it says it is in sync, null
if it could not be asked, C<stratum>, C<reference>, the server it is
synced to, and C<others>, other time daemons running, comma separated.

- time_servers :: The servers of the daemon in use, with C<name>, as
configured where known, else the address, C<kind>, C<server>, C<pool>,
C<peer>, C<fallback>, C<dhcp>, or C<refclock>, C<configured>, if in its
config, C<in_use>, null if it cannot be told, as for ntpd with a pool,
and C<selected>, the one synced to. C<raw> has C<addresses>, those in
use. Up to 256 items.

Offsets, jitter, and reach are left out, as they change every time.
They are for monitoring.

=head2 BOOT

See L<System::InvAndConf::Boot>. Jails and containers boot with their host, so
agents in them skip these.

- boot :: One item, with C<firmware>, C<uefi> or C<bios>,
C<secure_boot>, C<tpm>, C<tpm_version>, C<1.2> or C<2.0>, C<loader>,
C<grub>, C<systemd-boot>, or C<loader> for FreeBSD's, and on Linux
C<cmdline>, the kernel command line, and C<kernel_params>, the same
minus C<BOOT_IMAGE> and C<initrd>, so the same params match across
kernels.
C<raw> has C<boot_current>, C<boot_path>, and C<boot_order>, from the
EFI boot entries.

- boot_settings :: The boot loader's settings, GRUB's variables or
FreeBSD's C<loader.conf> minus its C<*_load> lines (those are kernel
modules), with C<source>, the file or C<grubby>, C<name>, and C<value>.
Up to 1024 items.

- boot_environments :: FreeBSD boot environments, with C<name>,
C<active>, booted from now, C<active_reboot>, booted from next,
C<temporary>, only for the next boot, and C<created>. Empty when C</> is
not on ZFS, and skipped on Linux. Up to 1024 items.

=head2 FIRMWARE

See L<System::InvAndConf::Firmware::Inventory::Firmware>.

- firmware :: The host's firmware versions in one place, those of its
physical NICs, GPUs, and storage controllers, and of the BIOS, BMC, TPM,
and Intel ME, with C<kind>, C<nic>, C<gpu>, C<storage>, C<bios>,
C<bmc>, C<tpm>, or C<me>, C<device>, the interface name for NICs, the
PCI address for GPUs and storage controllers, and the kind for the
others, C<pci_address>,
C<vendor>, C<model>, C<driver>, C<driver_version>, null where it is
just the kernel release, and C<firmware>. A storage controller's
firmware is the RAID tool's, as in C<raid_controllers>, where it has
one, else the driver's. SR-IOV VFs are left out, as they share their
physical function's firmware, as is anything with neither a firmware
nor a driver version, but for a BMC that can not be read. Up to 1024
items. C<firmware> and C<driver_version> can be searched via find.

Disk firmware is in C<block_devices> and C<raid_disks>.

=head2 FRU

See L<System::InvAndConf::Host::Inventory::FRU>.

- fru :: Power supplies, boards, and other replaceable parts, from
C<ipmitool fru>, else SMBIOS type 39, with C<fru_id>, the IPMI FRU ID or
the SMBIOS location, C<name>, C<kind>, C<psu>, C<board>, or C<other>,
C<manufacturer>, C<product>, C<part_number>, C<serial>, C<version>,
C<wattage>, from SMBIOS only, and C<source>, C<ipmi> or C<smbios>. Up to
1024 items. C<serial> and C<part_number> can be searched via find.

- system_slots :: Every slot the board lists, from SMBIOS type 9, PCIe,
M.2, media card, SIM, and so on, with C<designation>, C<type>, such as
C<PCI Express 3 x16> or C<Other>, C<width>, such as C<x8>, C<in_use>,
C<length>, C<slot_id>, C<address>, the PCI address of what is in it or
of the port above it, depending on the board, and C<characteristics>,
such as C<Hot-plug devices are supported>. Needs dmidecode on the
agent.

=head2 UPS

See L<System::InvAndConf::Power::Inventory::UPS>.

- ups :: Each UPS NUT or apcupsd watches or drives, with C<software>,
C<nut> or C<apcupsd>, C<name>, C<mode>, C<standalone>, C<netserver>, or
C<netclient>, C<server>, the host it is watched on, null when local,
C<driver>, C<port>, C<description>, C<role>, NUT's C<primary> or
C<secondary>, C<shutdown>, true if it shuts the host down, and
C<running>, if the daemon is running. Up to 64 items. C<server> can be
searched via find.

=head2 TLS CERTIFICATES

See L<System::InvAndConf::TLS::Inventory::Certificates>.

- certificates :: Each TLS certificate file ACME clients keep or services
use, with C<path>, C<sources>, the ways it was found, comma separated,
such as C<certbot,nginx>, C<error>, why a file a service names could
not be read, such as C<not found>, C<subject>, C<common_name>, C<sans>,
comma separated, C<issuer>, C<serial>, C<not_before> and C<not_after>,
ISO 8601 in UTC, which sort by time, C<key_type>, C<key_bits>,
C<signature_algorithm>, C<sha256>, the fingerprint in hex, C<self_signed>,
C<ca>, and C<chain>, how many certificates the file has. Up to 1024
items. C<sha256>, C<common_name>, C<serial>, and C<sans> can be searched
via find.

=head2 SHARES

See L<System::InvAndConf::Shares>. Only the host's shares are reported.

- shares :: Each NFS export and Samba share, with C<protocol>, C<nfs>
or C<smb>, C<name>, the path, C<V4:> for FreeBSD's NFSv4 root, or the
share's name, C<path>, C<source>, the file, C<exportfs>, C<testparm>,
C<usershare>, or C<zfs:DATASET>, C<filesystem>, the mount point an NFS
path is on, and for Samba C<read_only>, C<guest_ok>, and C<comment>.
C<raw> has C<options>, all of a Samba share's options. Up to 4096
items. C<path> can be searched via find.

- share_clients :: Who each is shared with, with C<protocol>, C<name>,
C<client>, C<kind>, C<options>, comma separated, C<exported_with>, the
other paths on its line, comma separated, and C<source>, the file and
line. For NFS, a client is a host, netgroup, network as CIDR, or C<*>
for anyone, with C<kind> C<host>, C<netgroup>, C<network>, or C<any>,
and its options as FreeBSD gives them, per line, not per path. For
Samba, a client is a user, group, or host from C<valid users>, C<write
list>, C<hosts allow>, and the like, the options saying which, or an
entry of a usershare's ACL. Up to 4096 items. C<client> can be searched
via find.

- share_settings :: Samba's C<[global]> settings, with C<protocol>,
C<name>, and C<value>, as C<testparm -s> gives them, only those not the
default. Up to 1024 items.

=head2 REBOOT REQUIRED

The system section's C<reboot_required> is true if the system needs a
reboot to finish updates, such as a new kernel, false if not, or left
out if the agent could not tell. Instances with it set match
C<--needs-reboot>.

=head2 CLONES

Cloned VMs and reused images show up as instances reporting the same
identifiers, before DHCP leases, systemd, or SSH known hosts start
misbehaving. L</clones> looks for these, each a kind.

- machine_id :: The system's C<machine_id>.

- system_uuid :: The system's C<system_uuid>. Not for containers, which
see their host's.

- ssh_host_key :: Any of the system's C<ssh_host_keys>.

- mac :: A present network interface's C<mac>, other than the VRRP and
CARP virtual ones, C<00:00:5e:00:01:*> and C<00:00:5e:00:02:*>.

- ip :: A present address, other than CARP ones, which have a C<vhid>.
Loopback and link local addresses are not stored.

A area section with a table of its own, see L</AREAS>, adds the fields
of its present rows typed C<inet> to C<ip> and C<macaddr> to C<mac>, such
as a jail's address. Repeats by design, such as jail addresses in a
private range, are for C<clone_ignore>.

Instances sharing one by design are left out, being related: a guest and
the host it runs on, see L</WHERE THINGS RUN>, and two guests of one host
where either is a container, as a jail without its own network stack
sees the host's interfaces. A container sharing one with its host is
left out of that value altogether, as it got it from the host. Two VMs
on one host are not related, as that is where clones usually are. A value is listed when at least two
unrelated instances share it, with only the instances that have an
unrelated partner. C<clone_ignore> in the config leaves out more, such as
keepalived addresses, see L</validate_clone_ignore>.

=head2 PLACEHOLDER VALUES

String values firmware vendors use as placeholders, such as "To be
filled by O.E.M.", "Default string", "Not Specified", "0123456789", or
all zero UUIDs, are stored as null. This keeps searches by serial from
matching half the fleet.

=head1 SECTIONS

DangerNoodle has no inventory types of its own. Each is a section of a
System::InvAndConf area installed on the server, of System-InvAndConf
itself or any other distro, defined there with its fields, key, find
fields, volatile fields, history, and so on, see
L<System::InvAndConf/Sections>, plus the agent's own state, see
L<Monitoring::Sneck::DangerNoodle::AgentSections>. So a new type is a
section in a area, and nothing here.

Each section with fields gets a table, made and kept in line by
L<Monitoring::Sneck::DangerNoodle::Sections> on migrate, and a entry of
C<%TYPES>, from L</type_definition>, which every function here takes it
from. A section of a area from another distro is reported under
C<areas>, see L</AREAS>, the rest each as a top level list, and
C<system> as a hash, being one row per instance. A section with
C<oslvm> also gets a C<oslvm_> type for the rows inside OSLVMs, sharing
its table, such as C<oslvm_packages>.

A section's C<index> gets a index for each of its entries, on its
fields, of the rows that are present, named by them, and a C<transient>
section is not held by a soak, as its rows change on their own.
DangerNoodle adds only C<%SECTION_INDEXES>, the indexes its own queries
need that C<index> can not say.

=cut

# The indexes DangerNoodle's own queries need that a section's index can
# not say, see SECTIONS, by section, then the end of their name, to what
# follows ON TABLE: those also for rows that are gone, on a lower cased
# value, or only for some rows.
our %SECTION_INDEXES = (
	certificates => {
		not_after => '(not_after)',
		sha256    => '(sha256)',
	},
	dns_servers => {
		address => '(address)',
	},
	hosts_entries => {
		address => '(address)',
	},
	packages => {
		language_module => '(language, module) WHERE (language IS NOT NULL)',
	},
	repos => {
		url => '(lower(url)) WHERE present',
	},
	shares => {
		path => '(path)',
	},
	time_servers => {
		lower_name => '(lower(name))',
	},
);

# History modes, see System::InvAndConf/Sections.
our %HISTORY_MODES = map { $_ => 1 } qw(full presence none);

# Every inventory section with fields, by name, plus a oslvm_ one for each
# also holding the rows inside OSLVMs, see SECTIONS. Built from the
# System::InvAndConf areas installed and the agent's own sections, then by
# Monitoring::Sneck::DangerNoodle::Sections::refresh from those with a
# table.
our %TYPES;
load_types( installed_sections() );

# The roles locate gives, in the order it lists them.
our @LOCATE_ROLES = qw(owner guest dhcp seen_by bridge_port wifi_client owner_port seer_port);

# What clones checks, in the order it lists them, see CLONES.
our @CLONE_KINDS = qw(machine_id system_uuid ssh_host_key mac ip);

# Per clone kind, a query giving instance_id and value rows.
our %CLONE_SQL = (
	# Values as text, as addresses and MACs are matched as they print.
	machine_id => 'SELECT instance_id, machine_id AS value FROM invarea_system',
	# A container sees its host's DMI.
	system_uuid => q{SELECT instance_id, lower(system_uuid) AS value FROM invarea_system
		WHERE virtualization_type IS DISTINCT FROM 'container'},
	ssh_host_key => q{SELECT instance_id, unnest( string_to_array( ssh_host_keys, ',' ) ) AS value
		FROM invarea_system},
	# 00:00:5e:00:01 and 02 are the VRRP and CARP virtual MACs.
	mac => q{SELECT instance_id, mac::text AS value FROM invarea_network_interfaces
		WHERE present AND mac::text NOT LIKE '00:00:5e:00:01:%' AND mac::text NOT LIKE '00:00:5e:00:02:%'},
	ip => 'SELECT instance_id, host(address) AS value FROM invarea_ip_addresses WHERE present AND vhid IS NULL',
);

# Max items per section, so a broken agent can't flood the database.
our $MAX_ITEMS = 4096;

# Limits on the areas section, see AREAS. Max sections, max rows per
# section, max bytes per row as canonical JSON, and max find fields per
# section.
our $MAX_AREA_SECTIONS    = 64;
our $MAX_AREA_ROWS        = 4096;
our $MAX_AREA_ROW_BYTES   = 65536;
our $MAX_AREA_FIND_FIELDS = 16;

my $PLACEHOLDER = qr/\A(?:
	to\ be\ filled\ by\ o\.?e\.?m\.?
	|default\ string
	|not\ specified
	|not\ applicable
	|not\ available
	|system\ (?:serial\ number|product\ name|manufacturer|version|name)
	|(?:chassis|base\ ?board)\ serial\ number
	|type\d+\ -\ board\ serial\ number
	|chassis\ manufacture
	|o\.e\.m\.?
	|oem
	|none
	|n\/a
	|na
	|unknown
	|default
	|empty
	|x+
)\z/xi;

# Only checked for identifier fields, as a stepping or version of 0 is real.
my $PLACEHOLDER_ID = qr/\A(?:0+|f+|1234567890|0123456789|123456789|[0\-]+|[f\-]+)\z/i;

=head1 AS OF

Every inventory table has a history table its trigger writes the whole
row to on each add, change, and removal, a removal being a change of
C<present>. So a type can be rebuilt as it was at a past time, as
C<inventory.list> does with C<as_of>: each row is the old side of its
first history row after that time, or, if it has not changed since, as it
is now if it was first seen by then. Only history after the time is
needed, so it works back as far as the type's C<keep_days>, else
C<prune_history>, and C<prune_inventory> both keep, and no further, as
a row pruned then may be missing. The instance filter matches the
instances as they are now.

A type whose history mode is C<none> has no as of. With C<track> or
C<presence>, the fields whose changes are not logged, and C<raw>, are
blank, and C<--where> on them is refused. Ignored and volatile fields
show their value as of the last change logged, which is usually still
right, see L</SECTIONS>.

=head1 METHODS

=head2 new

- schema :: A connected L<Monitoring::Sneck::DangerNoodle::Schema>.

- config :: Optional config hash ref, for C<area_extra>, see L</AREAS>.

=cut

sub new {
	my ( $blank, %opts ) = @_;

	if ( !defined( $opts{schema} ) ) {
		die('"schema" not specified');
	}

	my $self = { schema => $opts{schema}, config => $opts{config} // {} };
	bless $self;

	return $self;
} ## end sub new

=head2 normalize

Validates a report and returns a cleaned up copy, with values typed,
placeholders removed, and keys added. Dies if the report is not a hash,
has an unsupported C<format_version>, or a section is not an array or has
too many items, or C<areas> holds a bad section, see L</AREAS>.

    my $clean = $inventory->normalize($report);

The returned hash has C<system>, a hash of system fields plus C<raw>,
C<skipped>, a hash of skipped section names, and an array ref of items
for each type, each item being a hash of fields plus C<key> and C<raw>.
It also has C<partial>, a hash of the types with C<partial_by> sent a
list to hashes of those values. It also has C<areas>, an array ref of the rows of every area section,
each a hash of C<key>, C<area>, C<section>, and C<data>, the row as
sent, and C<area_sections>, a hash of each section sent to a hash of its
C<area> and its C<key> and C<find> field arrays.

=cut

sub normalize {
	my ( $self, $report ) = @_;

	if ( ref($report) ne 'HASH' ) {
		die( 'inventory must be a JSON object' . "\n" );
	}
	my $format_version = $report->{format_version} // 1;
	if ( $format_version !~ /\A[0-9]+\z/ || $format_version != 1 ) {
		die( 'unsupported inventory format_version "' . $format_version . '"' . "\n" );
	}

	my %skipped;
	if ( ref( $report->{skipped} ) eq 'ARRAY' ) {
		foreach my $skipped_section ( @{ $report->{skipped} } ) {
			if ( !defined($skipped_section) || ref($skipped_section) ) {
				next;
			}
			$skipped{$skipped_section} = 1;
		}
	}

	my %clean = ( skipped => \%skipped );
	my %oslvm_skipped_lists
		= map { $_->{oslvm_skipped_list} => 1 } grep { defined( $_->{oslvm_skipped_list} ) } values(%TYPES);
	foreach my $list ( sort( keys(%oslvm_skipped_lists) ) ) {
		my %skipped_names;
		if ( ref( $report->{$list} ) eq 'ARRAY' ) {
			foreach my $skipped_name ( @{ $report->{$list} } ) {
				if ( !defined($skipped_name) || ref($skipped_name) ) {
					next;
				}
				$skipped_names{$skipped_name} = 1;
			}
		}
		$clean{$list} = \%skipped_names;
	} ## end foreach my $list ( sort( keys(%oslvm_skipped_lists...)))

	# For a type with partial_by, the values of that field, such as RAID
	# controllers, whose rows could not be read this time.
	my %partial;
	my $partial_given = ref( $report->{partial} ) eq 'HASH' ? $report->{partial} : {};
	foreach my $type ( grep { defined( $TYPES{$_}{partial_by} ) } keys(%TYPES) ) {
		my $values = $partial_given->{$type};
		next if ref($values) ne 'ARRAY';
		$partial{$type} = { map { $_ => 1 } grep { defined($_) && !ref($_) } @{$values} };
	}
	$clean{partial} = \%partial;

	my $system = {};
	if ( ref( $report->{system} ) eq 'HASH' ) {
		$system = $report->{system};
	}
	$clean{system} = _clean_item( $system, $TYPES{system}{fields} );

	foreach my $type ( keys(%TYPES) ) {
		# area sections come in areas, below, and system above
		next if $TYPES{$type}{area} || $TYPES{$type}{single};
		my $items = $report->{$type} // [];
		if ( ref($items) ne 'ARRAY' ) {
			die( '"' . $type . '" must be a array' . "\n" );
		}
		my $max = $TYPES{$type}{max} // $MAX_ITEMS;
		if ( scalar( @{$items} ) > $max ) {
			die( '"' . $type . '" has more than ' . $max . ' items' . "\n" );
		}

		my %seen;
		my @clean_items;
		foreach my $item ( @{$items} ) {
			next if ref($item) ne 'HASH';
			my $clean_item = _clean_item( $item, $TYPES{$type}{fields} );
			if ( $TYPES{$type}{oslvm} ) {
				my $oslvm = $clean_item->{oslvm};
				next if !defined($oslvm);
				my $skipped_names = $clean{ $TYPES{$type}{skipped_list} };
				next if $skipped_names->{$oslvm};
			}
			my $key = $TYPES{$type}{key}->($clean_item);
			$seen{$key}++;
			$key .= '#' . $seen{$key} if $seen{$key} > 1;
			$clean_item->{key} = $key;
			push( @clean_items, $clean_item );
		} ## end foreach my $item ( @{$items} )
		$clean{$type} = \@clean_items;
	} ## end foreach my $type ( keys(%TYPES) )

	# Per area section, the OSLVMs whose rows were not read, so are left
	# alone, as skipped_oslvms is for the built-in types.
	my %area_skipped_oslvms;
	if ( ref( $report->{area_skipped_oslvms} ) eq 'HASH' ) {
		foreach my $section ( keys( %{ $report->{area_skipped_oslvms} } ) ) {
			my $names = $report->{area_skipped_oslvms}{$section};
			next if ref($names) ne 'ARRAY';
			$area_skipped_oslvms{$section} = { map { $_ => 1 } grep { defined($_) && !ref($_) } @{$names} };
		}
	}
	$clean{area_skipped_oslvms} = \%area_skipped_oslvms;

	my $areas = $report->{areas};
	if ( ref($areas) ne 'HASH' ) {
		$areas = {};
	}
	if ( scalar( keys( %{$areas} ) ) > $MAX_AREA_SECTIONS ) {
		die( '"areas" has more than ' . $MAX_AREA_SECTIONS . ' sections' . "\n" );
	}
	# utf8, so length is the size in bytes.
	my $row_json = JSON->new->utf8->canonical(1);
	my @area_rows;
	my @warnings;
	my %area_sections;
	foreach my $section ( sort( keys( %{$areas} ) ) ) {
		my $refuse = sub { die( '"areas" section "' . $section . '" ' . $_[0] . "\n" ) };
		if ( $section !~ /\A[a-z][a-z0-9_]{0,62}\z/ ) {
			$refuse->('is not lower case letters, digits, and _, starting with a letter, at most 63 long');
		}
		if ( $section eq 'system' || ( exists( $TYPES{$section} ) && !$TYPES{$section}{area} ) ) {
			$refuse->('is the name of a inventory type');
		}
		my $section_info = $areas->{$section};
		if ( ref($section_info) ne 'HASH' ) {
			$refuse->('is not a object');
		}
		my $area = $section_info->{area};
		if ( !defined($area) || ref($area) || $area !~ /\A[a-z][a-z0-9_]*\z/ ) {
			$refuse->('has no "area", or one not lower case letters, digits, and _, starting with a letter');
		}
		my $prefix = $area . '_';
		if ( index( $section, $prefix ) != 0 || length($section) == length($prefix) ) {
			$refuse->( 'does not start with its area and _, "' . $prefix . '", followed by more' );
		}
		my $key_fields = $section_info->{key};
		if ( ref($key_fields) ne 'ARRAY' ) {
			$refuse->('needs "key", a array of field names');
		}
		foreach my $key_field ( @{$key_fields} ) {
			if ( !defined($key_field) || ref($key_field) || $key_field !~ /\A\w+\z/a ) {
				$refuse->('has a "key" field that is not letters, digits, and _');
			}
		}
		my $find_fields = $section_info->{find} // [];
		if ( ref($find_fields) ne 'ARRAY' || scalar( @{$find_fields} ) > $MAX_AREA_FIND_FIELDS ) {
			$refuse->( 'has "find" that is not a array of at most ' . $MAX_AREA_FIND_FIELDS . ' field names' );
		}
		foreach my $find_field ( @{$find_fields} ) {
			if ( !defined($find_field) || ref($find_field) || $find_field !~ /\A\w+\z/a ) {
				$refuse->('has a "find" field that is not letters, digits, and _');
			}
		}
		$area_sections{$section} = { area => $area, key => [ @{$key_fields} ], find => [ @{$find_fields} ] };
		my $rows = $section_info->{rows};
		if ( ref($rows) ne 'ARRAY' ) {
			$refuse->('needs "rows", a array');
		}
		if ( scalar( @{$rows} ) > $MAX_AREA_ROWS ) {
			$refuse->( 'has more than ' . $MAX_AREA_ROWS . ' rows' );
		}

		# A section with a table of its own is keyed and cleaned by the
		# server's definition, whatever the agent says, see
		# Monitoring::Sneck::DangerNoodle::Sections. Fields the area does not
		# know go in extra, if area_extra keeps them.
		my $typed = $TYPES{$section};
		my @typed_items;
		my $keep_extra;
		if ( defined($typed) ) {
			my @said   = ( join( ',', @{$key_fields} ), join( ',', sort( @{$find_fields} ) ) );
			my @server = (
				join( ',', @{ $typed->{key_fields} } ),
				join( ',', sort( @{ $typed->{find} }, @{ $typed->{find_list} } ) )
			);
			if ( "@said" ne "@server" ) {
				push( @warnings,
						  '"areas" section "'
						. $section
						. '" sent key or find unlike those of its table, which are used' );
			}
			my $extra_mode = $self->{config}{area_extra_sections}{$section} // $self->{config}{area_extra} // 'drop';
			$keep_extra = $extra_mode eq 'keep';
		} ## end if ( defined($typed) )
		my $row_key_fields = defined($typed) ? $typed->{key_fields} : $key_fields;

		my %seen;
		foreach my $row ( @{$rows} ) {
			next if ref($row) ne 'HASH';
			next
				if defined( $row->{oslvm} ) && !ref( $row->{oslvm} ) && $area_skipped_oslvms{$section}{ $row->{oslvm} };
			if ( length( $row_json->encode($row) ) > $MAX_AREA_ROW_BYTES ) {
				$refuse->( 'has a row larger than ' . $MAX_AREA_ROW_BYTES . ' bytes as JSON' );
			}
			# A missing value, or one that is a hash or array, is empty.
			my @key_values;
			foreach my $key_field ( @{$row_key_fields} ) {
				my $value = $row->{$key_field};
				if ( !defined($value) || ( ref($value) && !JSON::is_bool($value) ) ) {
					$value = '';
				}
				push( @key_values, "$value" );
			}
			my $key = defined($typed) ? $typed->{key}->($row) : join( '|', $section, @key_values );
			$seen{$key}++;
			$key .= '#' . $seen{$key} if $seen{$key} > 1;
			if ( !defined($typed) ) {
				push( @area_rows, { key => $key, area => $area, section => $section, data => $row } );
				next;
			}
			my $item  = _clean_item( $row, $typed->{fields} );
			my %extra = map { $_ => $row->{$_} } grep { !exists( $typed->{fields}{$_} ) } keys( %{$row} );
			$item->{extra} = $keep_extra && %extra ? \%extra : undef;
			$item->{raw}   = $row;
			$item->{key}   = $key;
			push( @typed_items, $item );
		} ## end foreach my $row ( @{$rows} )
		$clean{$section} = \@typed_items if defined($typed);
	} ## end foreach my $section ( sort( keys( %{$areas} ) ))
	# What made the report says what each of its sections' rows are made
	# of. Where that is not as here, fields one has and the other lacks
	# are dropped or left empty, so it is said.
	my $versions = ( ref( $report->{agent_settings} ) eq 'ARRAY' ? $report->{agent_settings}[0] : undef );
	$versions = ref($versions) eq 'HASH' ? $versions->{versions} : undef;
	if ( ref($versions) eq 'HASH' && ref( $versions->{sections} ) eq 'HASH' ) {
		my @differ = grep {
				   defined( $TYPES{$_} )
				&& defined( $TYPES{$_}{digest} )
				&& ( $versions->{sections}{$_} // '' ) ne $TYPES{$_}{digest}
		} sort( keys( %{ $versions->{sections} } ) );
		if (@differ) {
			my $there
				= defined( $versions->{library} ) && !ref( $versions->{library} ) ? $versions->{library} : 'unknown';
			my $named
				= join( ', ', @differ > 10 ? ( @differ[ 0 .. 9 ], 'and ' . ( @differ - 10 ) . ' more' ) : @differ );
			push( @warnings,
					  'the agent and this differ on what the rows of some sections are made of, so'
					. ' fields of them are dropped or left empty: '
					. $named
					. ', its System::InvAndConf being '
					. substr( $there, 0, 32 )
					. ' and the one here '
					. System::InvAndConf->VERSION );
		} ## end if (@differ)
	} ## end if ( ref($versions) eq 'HASH' && ref( $versions...))

	$clean{areas}         = \@area_rows;
	$clean{area_sections} = \%area_sections;
	$clean{warnings}      = \@warnings;

	return \%clean;
} ## end sub normalize

=head2 apply

Normalizes a report and stores it in one transaction. Returns a hash ref
of type names to hash refs counting C<added>, C<changed>, C<removed>,
and C<unchanged>, with C<system> counting C<added> or C<changed>, and
C<area_rows> counting the rows of every area section, see L</AREAS>.
C<warnings>, a array ref, is there when something sent was not used as
sent, such as a area section's key unlike that of its table, or the
agent's sections not being those here.
Each area section sent also has its area and C<key> and C<find> fields
kept in C<inventory_area_sections>.

- instance_id :: The instance ID.

- report :: The decoded report.

- changed_by :: Who to record in the history, such as
C<agent:www:web:web-01>.

=cut

sub apply {
	my ( $self, $instance_id, $report, $changed_by ) = @_;

	my $schema = $self->{schema};
	my %changes;

	$schema->txn_do(
		sub {
			# Shared, so reports do not wait on each other, only on a
			# inventory tables command, whose changes are then seen, see
			# CONCURRENCY in Monitoring::Sneck::DangerNoodle::Sections.
			require Monitoring::Sneck::DangerNoodle::Sections;
			$schema->storage->dbh_do(
				sub {
					# loaded at run time, so seen once at compile time
					no warnings 'once';
					$_[1]->do( 'SELECT pg_advisory_xact_lock_shared(?)',
						undef, $Monitoring::Sneck::DangerNoodle::Sections::LOCK_KEY );
				}
			);
			Monitoring::Sneck::DangerNoodle::Sections::refresh($schema);
			my $clean = $self->normalize($report);
			$changes{warnings} = $clean->{warnings} if @{ $clean->{warnings} };

			$schema->set_changed_by($changed_by) if defined($changed_by);

			my %system = (
				%{ $clean->{system} },
				skipped      => [ sort( keys( %{ $clean->{skipped} } ) ) ],
				collected_at => \'now()',
				last_seen    => \'now()'
			);
			my $system_row = $schema->resultset('InvAreaSystem')->find( { instance_id => $instance_id } );
			if ( defined($system_row) ) {
				$changes{system}{changed} = _update_row( $system_row, \%system );
			} else {
				$schema->resultset('InvAreaSystem')->create( { %system, instance_id => $instance_id } );
				$changes{system}{added} = 1;
			}

			foreach my $type ( sort( keys(%TYPES) ) ) {
				# system, done above
				next if $TYPES{$type}{single};
				next if $clean->{skipped}{$type};
				my $skipped_list;
				my $skip_column;
				if ( $TYPES{$type}{oslvm} ) {
					$skipped_list = $clean->{ $TYPES{$type}{skipped_list} };
				} elsif ( $TYPES{$type}{area} && exists( $TYPES{$type}{fields}{oslvm} ) ) {
					$skipped_list = $clean->{area_skipped_oslvms}{$type};
				} elsif ( defined( $TYPES{$type}{partial_by} ) ) {
					# such as the rows of a RAID controller not read this time
					$skipped_list = $clean->{partial}{$type};
					$skip_column  = $TYPES{$type}{partial_by};
				}
				# a area section with a table not sent has its rows removed
				$changes{$type} = $self->_apply_type( $instance_id, $type, $clean->{$type} // [],
					$skipped_list, $skip_column,
					exists( $TYPES{$type}{fields}{oslvm} ) ? $clean->{partial}{oslvms} : undef );
			} ## end foreach my $type ( sort( keys(%TYPES) ) )

			# Rows left alone are of a skipped section, or of a skipped OSLVM of
			# a section, as SECTION|OSLVM.
			my %area_skipped = %{ $clean->{skipped} };
			foreach my $section ( keys( %{ $clean->{area_skipped_oslvms} } ) ) {
				$area_skipped{ $section . '|' . $_ } = 1
					foreach keys( %{ $clean->{area_skipped_oslvms}{$section} } );
			}
			my @area_rows = grep { !$clean->{skipped}{ $_->{section} } } @{ $clean->{areas} };
			$changes{area_rows}
				= $self->_apply_type( $instance_id, 'areas', \@area_rows, \%area_skipped, undef,
					$clean->{partial}{oslvms} );

			# What each section is told apart and found by, last report
			# winning. An upsert, so two agents adding a section at once
			# do not fail on the unique section.
			my $section_json = JSON->new->canonical(1);
			foreach my $section ( sort( keys( %{ $clean->{area_sections} } ) ) ) {
				my $section_info = $clean->{area_sections}{$section};
				$schema->storage->dbh_do(
					sub {
						my ( $storage, $dbh ) = @_;
						$dbh->do(
							q{INSERT INTO inventory_area_sections ( section, area, key, find ) VALUES ( ?, ?, ?, ? )
							ON CONFLICT ( section ) DO UPDATE SET area = EXCLUDED.area, key = EXCLUDED.key,
							find = EXCLUDED.find, last_seen = now()},
							undef,
							$section,
							$section_info->{area},
							$section_json->encode( $section_info->{key} ),
							$section_json->encode( $section_info->{find} ),
						);
					}
				);
			} ## end foreach my $section ( sort( keys( %{ $clean->{area_sections...}})))
		}
	);

	return \%changes;
} ## end sub apply

# _apply_type
#
# Stores the items of one type for a instance. Must be called inside a
# transaction.
#
# Args...
#   - instance_id :: The instance ID.
#   - type :: The type name, a key of %TYPES, such as 'pci_devices', or
#     'areas' for the rows of every area section, see AREAS.
#   - items :: Array ref of normalized items, each with a key.
#   - skipped_names :: Optional hash ref of names whose rows are left
#     alone. For the oslvm_ types, OSLVM kind/names, from the report list
#     the type names in skipped_list. For areas, the skipped sections.
#     For a type with partial_by, the values of that field not read this
#     time, such as RAID controllers.
#   - skip_column :: Optional column skipped_names are of, such as
#     'controller'. Default :: 'section' for areas, else 'oslvm'
#   - unread_oslvm_kinds :: Optional hash ref of the OSLVM kinds not read
#     this time, such as { docker => 1 }, from partial of oslvms. Rows
#     inside a OSLVM of one, by its kind/name, are left alone.
#
# Returns a hash ref with the counts added, changed, removed, and
# unchanged.
#
# Example...
#   $self->_apply_type( 4, 'usb_devices', [ { key => '1-1', name => '1-1', ... } ] );
#   # { added => 1, changed => 0, removed => 2, unchanged => 0 }
#   $self->_apply_type( 4, 'areas', [ { key => 'poudriere_jails|builder', section => 'poudriere_jails', ... } ],
#       { poudriere_ports => 1 } );
#   $self->_apply_type( 4, 'raid_disks', \@disks, { '0000:03:00.0' => 1 }, 'controller' );
sub _apply_type {
	my ( $self, $instance_id, $type, $items, $skipped_names, $skip_column, $unread_oslvm_kinds ) = @_;

	my $source = 'InventoryAreaRow';
	$skip_column //= 'section' if $type eq 'areas';
	if ( $type ne 'areas' ) {
		$source = $TYPES{$type}{source};
		$skip_column //= 'oslvm';
	}
	my $type_rows = $self->{schema}->resultset($source);
	my %search    = %{ scope($type) };
	$search{instance_id} = $instance_id;
	my %existing;
	my $existing_rows = $type_rows->search( \%search );
	while ( my $existing_row = $existing_rows->next ) {
		$existing{ $existing_row->key } = $existing_row;
	}

	# Rows left alone: those whose skip_column value is skipped, a area row
	# of a skipped OSLVM by its section and oslvm, and any row inside a
	# OSLVM of a kind not read this time, as which of those are still there
	# is not known.
	my $skipped      = $skipped_names      // {};
	my $unread_kinds = $unread_oslvm_kinds // {};
	if ( %{$skipped} || %{$unread_kinds} ) {
		my $has_oslvm = $type eq 'areas' || exists( $TYPES{$type}{fields}{oslvm} );
		foreach my $existing_key ( keys(%existing) ) {
			my $row  = $existing{$existing_key};
			my $name = %{$skipped} ? $row->get_column($skip_column) : undef;
			if ( defined($name) && $skipped->{$name} ) {
				delete( $existing{$existing_key} );
				next;
			}
			next if !$has_oslvm;
			my $oslvm;
			if ( $type eq 'areas' ) {
				my $data = $row->get_inflated_column('data');
				$oslvm = ref($data) eq 'HASH' && !ref( $data->{oslvm} ) ? $data->{oslvm} : undef;
			} else {
				$oslvm = $row->get_column('oslvm');
			}
			next if !defined($oslvm);
			my ($kind) = $oslvm =~ m{\A([^/]+)/};
			my $area_oslvm_skipped = $type eq 'areas' && defined($name) && $skipped->{ $name . '|' . $oslvm };
			if ( $area_oslvm_skipped || ( defined($kind) && $unread_kinds->{$kind} ) ) {
				delete( $existing{$existing_key} );
			}
		} ## end foreach my $existing_key ( keys(%existing) )
	} ## end if ( %{$skipped} || %{$unread_kinds} )

	my %counts = ( added => 0, changed => 0, removed => 0, unchanged => 0 );
	my @unchanged;
	foreach my $item ( @{$items} ) {
		my %values = ( %{$item}, present => 1, removed_at => undef );
		my $row    = delete( $existing{ $item->{key} } );
		if ( defined($row) ) {
			my %update_values = %values;
			$update_values{last_seen} = \'now()';
			if ( _update_row( $row, \%update_values, 1 ) ) {
				$counts{changed}++;
			} else {
				$counts{unchanged}++;
				push( @unchanged, $row->id );
			}
		} else {
			$type_rows->create( { %values, instance_id => $instance_id } );
			$counts{added}++;
		}
	} ## end foreach my $item ( @{$items} )

	# Done in one go, as a instance can have thousands of packages.
	while ( my @batch = splice( @unchanged, 0, 5000 ) ) {
		$type_rows->search( { id => { -in => \@batch } } )->update( { last_seen => \'now()' } );
	}

	foreach my $row ( values(%existing) ) {
		next if !$row->present;
		$row->update( { present => 0, removed_at => \'now()' } );
		$counts{removed}++;
	}

	return \%counts;
} ## end sub _apply_type

# _update_row
#
# Updates a row with only the values that really differ, so the change
# counts are right. jsonb columns, such as raw, a service's vars, and a
# area row's data, are compared
# as canonical JSON, as PostgreSQL formats jsonb differently than JSON
# does. Scalar refs, literal SQL such
# as \'now()', are always set but never count as a change.
#
# Args...
#   - row :: A DBIx::Class row.
#   - values :: Hash ref of column names to new values.
#   - only_if_changed :: If true, nothing is written unless a value other
#     than literal SQL changed, for when the caller sets those itself.
#
# Returns 1 if anything other than literal SQL changed, otherwise 0.
#
# Example...
#   _update_row( $row, { serial => 'ABC', last_seen => \'now()' } );    # 1 if serial changed
sub _update_row {
	my ( $row, $values, $only_if_changed ) = @_;

	my $json    = JSON->new->canonical(1);
	my $changed = 0;
	my %literal;
	foreach my $column ( sort( keys( %{$values} ) ) ) {
		my $new = $values->{$column};
		if ( ref($new) eq 'SCALAR' ) {
			$literal{$column} = $new;
			next;
		}
		if ( ( $row->result_source->column_info($column)->{data_type} // '' ) eq 'jsonb' ) {
			my $old = $row->get_inflated_column($column);
			next if $json->encode( [$old] ) eq $json->encode( [$new] );
			$row->set_inflated_columns( { $column => $new } );
			$changed = 1;
			next;
		}
		my $old = $row->get_column($column);
		if ( !defined($old) && !defined($new) ) {
			next;
		}
		if ( defined($old) && defined($new) ) {
			next if $old eq $new;
		}
		$row->set_column( $column => $new );
		$changed = 1;
	} ## end foreach my $column ( sort( keys( %{$values} ) ))

	if ( $changed || !$only_if_changed ) {
		foreach my $literal_column ( keys(%literal) ) {
			$row->set_column( $literal_column => $literal{$literal_column} );
		}
	}
	$row->update if $row->is_changed;

	return $changed;
} ## end sub _update_row

# _clean_item
#
# Picks the known fields out of a item and types them. Unknown fields are
# dropped. raw is kept if it is a hash.
#
# Args...
#   - item :: Hash ref as sent by the agent.
#   - fields :: Hash ref of field names to types, 'str', 'int', 'bool',
#     'hex', 'mac', 'ip', 'wwn', 'list', 'hex_digest', 'text', or 'hash'.
#
# Returns a hash ref of every field, undef where missing or invalid, plus
# raw.
#
# Example...
#   _clean_item( { vendor_id => '0x8086', serial => 'Default string' }, { vendor_id => 'hex', serial => 'str' } );
#   # { vendor_id => '8086', serial => undef, raw => undef }
sub _clean_item {
	my ( $item, $fields ) = @_;

	my %clean;
	foreach my $field ( keys( %{$fields} ) ) {
		$clean{$field} = _clean_value( $item->{$field}, $fields->{$field}, $field );
	}
	$clean{raw} = undef;
	if ( ref( $item->{raw} ) eq 'HASH' ) {
		$clean{raw} = $item->{raw};
	}

	return \%clean;
} ## end sub _clean_item

# _clean_value
#
# Types a single value.
#
# Args...
#   - value :: The value from the report.
#   - type :: 'str', 'bigint', 'double precision', a number that may be negative
#     or have a fraction, such as a signal in dBm, 'boolean', 'hex', 'macaddr',
#     'inet', 'cidr', 'wwn', 'list',
#     'hex_digest', 'text', a string never treated as a placeholder,
#     'text_empty', the same but with '' kept rather than made undef, or
#     'hash', a hash of names to strings, such as a service's vars, or
#     'json', a hash or array kept as is, such as what logging_config set up.
#   - field :: Optional field name. Identifier fields, those with serial,
#     uuid, asset, wwn, or machine_id in the name, also have values such
#     as all zeros treated as placeholders.
#
# Returns the cleaned value, or undef if it is missing, invalid, or a
# placeholder. Strings are trimmed. hex values are lower case without a
# leading 0x. macaddr values are 48 bit MACs as clean_mac gives them. inet
# values are a IPv4 or IPv6 address as PostgreSQL prints it, without a zone
# or prefix length, and cidr values a network with its prefix length, its
# host bits zero, so both cast and compare as stored. wwn values, also used
# for SAS addresses, are 16 lower case hex digits, without a leading 0x or
# separators, and all zeros is undef. list values are comma separated
# items, lower cased, sorted, and deduplicated. list_exact values are the same,
# but keep their case. hex_digest values, such as
# sha256:..., are lower cased. boolean values are 1 or 0. hash values keep
# the entries whose values are strings, numbers, or JSON booleans, as
# strings, and drop the rest. json values are kept if a hash or array.
#
# A array, for any type but json, is its items joined by a comma, those
# that are undef, hashes, or arrays left out, as System::InvAndConf gives a
# list as a array. It is then cleaned as that text, so a list is sorted and
# text keeps its order.
#
# Example...
#   _clean_value( ' Samsung ', 'str' );           # 'Samsung'
#   _clean_value( 'To be filled by O.E.M.', 'str' );  # undef
#   _clean_value( '0x10DE', 'hex' );              # '10de'
#   _clean_value( '512', 'bigint' );              # 512
#   _clean_value( '-48.5', 'double precision' );  # -48.5
#   _clean_value( '', 'text_empty' );             # ''
#   _clean_value( 'FE80::1%em0', 'inet' );        # 'fe80::1'
#   _clean_value( '192.0.2.0/24', 'cidr' );       # '192.0.2.0/24'
#   _clean_value( '0000.5E00.5301', 'macaddr' );   # '00:00:5e:00:53:01'
#   _clean_value( '21:00:00:24:FF:12:34:56', 'wwn' );    # '21000024ff123456'
#   _clean_value( '10.0.0.6, 10.0.0.5,10.0.0.5', 'list' );    # '10.0.0.5,10.0.0.6'
#   _clean_value( [ 'P', 'OE' ], 'list' );        # 'oe,p'
#   _clean_value( [ 'lab.example.com', 'example.com' ], 'text' );    # 'lab.example.com,example.com'
#   _clean_value( { nginx_enable => 'YES', nope => [] }, 'hash' );    # { nginx_enable => 'YES' }
sub _clean_value {
	my ( $value, $type, $field ) = @_;

	return undef                                                                if !defined($value);
	return ( ref($value) eq 'HASH' || ref($value) eq 'ARRAY' ) ? $value : undef if $type eq 'json';
	if ( ref($value) eq 'ARRAY' ) {
		$value = join( ',', grep { defined($_) && !ref($_) } @{$value} );
	}
	if ( $type eq 'hash' ) {
		return undef if ref($value) ne 'HASH';
		my %clean;
		foreach my $name ( keys( %{$value} ) ) {
			my $item_value = $value->{$name};
			next if !defined($item_value);
			next if ref($item_value) && !JSON::is_bool($item_value);
			$clean{$name} = "$item_value";
		}
		return \%clean;
	} ## end if ( $type eq 'hash' )
	if ( ref($value) && !JSON::is_bool($value) ) {
		return undef;
	}

	if ( $type eq 'boolean' ) {
		return 1 if $value;
		return 0;
	}

	$value = "$value";
	$value =~ s/\A\s+//;
	$value =~ s/\s+\z//;
	if ( $value eq '' ) {
		# Kept where empty means something, such as no update pending, unlike undef.
		return '' if $type eq 'text_empty';
		return undef;
	}

	if ( $type eq 'bigint' ) {
		return undef if $value !~ /\A[0-9]{1,18}\z/;
		return $value + 0;
	}
	if ( $type eq 'double precision' ) {
		return undef if $value !~ /\A-?[0-9]{1,15}(?:\.[0-9]{1,6})?\z/;
		return $value + 0;
	}
	if ( $type eq 'hex' ) {
		$value = lc($value);
		$value =~ s/\A0x//;
		return undef if $value !~ /\A[0-9a-f]+\z/;
		return $value;
	}
	return clean_mac($value) if $type eq 'macaddr';

	if ( $type eq 'list' || $type eq 'list_exact' ) {
		my %items;
		foreach my $list_item ( split( /\s*,\s*/, $value ) ) {
			next if $list_item eq '';
			$list_item         = lc($list_item) if $type eq 'list';
			$items{$list_item} = 1;
		}
		return undef if !%items;
		return join( ',', sort( keys(%items) ) );
	} ## end if ( $type eq 'list' || $type eq 'list_exact')
	if ( $type eq 'hex_digest' ) {
		$value = lc($value);
		return undef if $value !~ /\A(?:[a-z0-9]+:)?[0-9a-f]{32,128}\z/;
		return $value;
	}
	if ( $type eq 'wwn' ) {
		return clean_wwn($value);
	}
	# Written out by inet_ntop, which prints a address as PostgreSQL does, so
	# a stored value compares equal to the next report's.
	if ( $type eq 'inet' || $type eq 'cidr' ) {
		my ( $address, $prefix_length ) = split( m{/}, lc($value), 2 );
		$address =~ s/%.*\z//;
		my $family = $address =~ /:/ ? Socket::AF_INET6() : Socket::AF_INET();
		my $packed = Socket::inet_pton( $family, $address );
		return undef                                 if !defined($packed);
		return Socket::inet_ntop( $family, $packed ) if $type eq 'inet';
		my $bits = length($packed) * 8;
		$prefix_length //= $bits;
		return undef if $prefix_length !~ /\A[0-9]{1,3}\z/ || $prefix_length > $bits;
		# PostgreSQL refuses a cidr with host bits set.
		return undef if unpack( 'B*', $packed ) !~ /\A[01]{$prefix_length}0*\z/;
		return Socket::inet_ntop( $family, $packed ) . '/' . $prefix_length;
	} ## end if ( $type eq 'inet' || $type eq 'cidr' )

	# Package names and versions are what they are, never placeholders.
	if ( $type eq 'text' || $type eq 'text_empty' ) {
		return $value;
	}

	return undef if $value =~ $PLACEHOLDER;
	my $is_id_field = 0;
	if ( defined($field) && $field =~ /serial|uuid|asset|wwn|machine_id/ ) {
		$is_id_field = 1;
	}
	if ( $is_id_field && $value =~ $PLACEHOLDER_ID ) {
		return undef;
	}

	return $value;
} ## end sub _clean_value

=head1 FUNCTIONS

=head2 clean_wwn

Returns a WWN as bare lower case hex, 16 or 32 digits, from the forms
it is written in, such as C<21:00:00:24:FF:12:34:56>,
C<0x5000C500A1B2C3D4>, Linux sysfs's C<naa.6c81f660...> or
C<eui.0025388b91c0e8a1>, or FreeBSD's bare C<lunid>. Returns undef for
anything else or all zeros. 32 digits are NAA 6 IDs, as RAID volumes
and SAN LUNs have, and NVMe namespace GUIDs.

    clean_wwn('naa.6C81F660D4C180001D3A1F2B0C7D9E11');    # '6c81f660d4c180001d3a1f2b0c7d9e11'
    clean_wwn('21:00:00:24:ff:12:34:56');                # '21000024ff123456'

=cut

sub clean_wwn {
	my ($value) = @_;

	return undef if !defined($value) || ref($value);
	$value = lc($value);
	$value =~ s/\A\s*(?:naa\.|eui\.|0x)//;
	$value =~ s/[\s:\-]//g;
	return undef if $value !~ /\A[0-9a-f]{16}(?:[0-9a-f]{16})?\z/;
	return undef if $value =~ /\A0+\z/;

	return $value;
} ## end sub clean_wwn

=head2 clean_mac

Returns a 48 bit MAC as lower case hex pairs split by colons, as MACs
are stored, from the forms it is written in, such as
C<00:00:5E:00:53:01>, Windows' C<00-00-5E-00-53-01>, Cisco's
C<0000.5e00.5301>, bare C<00005e005301>, or with single digit pairs as
some tools print them, C<0:0:5e:0:53:1>. Returns undef for anything else
or all zeros.

    clean_mac('0000.5E00.5301');    # '00:00:5e:00:53:01'
    clean_mac('0:0:5e:0:53:1');     # '00:00:5e:00:53:01'

=cut

sub clean_mac {
	my ($value) = @_;

	return undef if !defined($value) || ref($value);
	my $hex = lc($value);
	$hex =~ s/\A\s+//;
	$hex =~ s/\s+\z//;
	if ( $hex =~ /\A[0-9a-f]{1,2}(?:[:\-][0-9a-f]{1,2}){5}\z/ ) {
		$hex = join( '', map { length($_) == 1 ? '0' . $_ : $_ } split( /[:\-]/, $hex ) );
	} elsif ( $hex =~ /\A[0-9a-f]{4}\.[0-9a-f]{4}\.[0-9a-f]{4}\z/ ) {
		$hex =~ s/\.//g;
	}
	return undef if $hex !~ /\A[0-9a-f]{12}\z/;
	return undef if $hex =~ /\A0+\z/;

	return join( ':', unpack( '(A2)*', $hex ) );
} ## end sub clean_mac

=head2 host_claims

Works out which hosts claim an instance as a guest, from facts about the
instance and the VMs and OSLVMs that might be it. Pure, for testing, the
lookups being done by L</host_of>. Takes a hash ref of the instance's
facts and array refs of VM and OSLVM items.

- facts :: C<system_uuid>, C<hostnames>, an array ref of the names it
goes by, C<macs>, an array ref of its interface MACs, and C<ips>, an
array ref of its addresses. Any may be undef or empty.

- vms :: Hashes with C<instance_id>, the host, C<kind>, C<name>,
C<uuid>, and C<mac_addresses>, comma separated, as stored.

- oslvms :: Hashes with C<instance_id>, C<kind>, C<name>, C<hostname>,
and C<ip_addresses>, comma separated, as stored.

Returns a hash ref of host instance IDs to hash refs of C<kind> and
C<name>, the first VM or OSLVM of each host that matched.

    my $claims = host_claims(
        { system_uuid => '6f1c2b3a-...', hostnames => ['db1'], macs => ['52:54:00:aa:bb:cc'], ips => [] },
        [ { instance_id => 4, kind => 'libvirt', name => 'db1', uuid => '6F1C2B3A-...', mac_addresses => '52:54:00:aa:bb:cc' } ],
        [],
    );
    # { 4 => { kind => 'libvirt', name => 'db1' } }

=cut

sub host_claims {
	my ( $facts, $vms, $oslvms ) = @_;

	my $uuid = defined( $facts->{system_uuid} ) ? lc( $facts->{system_uuid} ) : undef;
	my %macs = map { lc($_) => 1 } grep { defined($_) && $_ ne '' } @{ $facts->{macs} // [] };
	my %ips  = map { lc($_) => 1 } grep { defined($_) && $_ ne '' } @{ $facts->{ips}  // [] };
	my %hostnames
		= map { lc($_) => 1 } grep { defined($_) && $_ ne '' } @{ $facts->{hostnames} // [] };

	my %claims;
	foreach my $vm ( @{ $vms // [] } ) {
		next if !defined( $vm->{instance_id} );
		my $matched = 0;
		if ( defined($uuid) && defined( $vm->{uuid} ) && lc( $vm->{uuid} ) eq $uuid ) {
			$matched = 1;
		}
		if ( !$matched && %macs ) {
			foreach my $mac ( split( /,/, $vm->{mac_addresses} // '' ) ) {
				$matched = 1 if $macs{ lc($mac) };
			}
		}
		next if !$matched;
		$claims{ $vm->{instance_id} } //= { kind => $vm->{kind}, name => $vm->{name} };
	} ## end foreach my $vm ( @{ $vms // [] } )

	foreach my $oslvm ( @{ $oslvms // [] } ) {
		next if !defined( $oslvm->{instance_id} );
		next if !defined( $oslvm->{hostname} ) || !$hostnames{ lc( $oslvm->{hostname} ) };
		my @oslvm_ips = grep { $_ ne '' } split( /,/, $oslvm->{ip_addresses} // '' );
		if ( defined( $oslvm_ips[0] ) ) {
			my $shared = 0;
			foreach my $ip (@oslvm_ips) {
				$shared = 1 if $ips{ lc($ip) };
			}
			next if !$shared;
		}
		$claims{ $oslvm->{instance_id} } //= { kind => $oslvm->{kind}, name => $oslvm->{name} };
	} ## end foreach my $oslvm ( @{ $oslvms // [] } )

	return \%claims;
} ## end sub host_claims

=head2 host_of

Finds what an instance runs on, see L</WHERE THINGS RUN>. Takes the
instance ID. Returns undef if no host claims it, or a hash ref of
C<host_instance_id>, C<kind>, and C<name>, with C<host_instance_id>
undef and C<kind> C<ambiguous> when more than one does.

    my $host = $inventory->host_of(7);
    # { host_instance_id => 4, kind => 'libvirt', name => 'db1' }

=cut

sub host_of {
	my ( $self, $instance_id ) = @_;

	my $schema   = $self->{schema};
	my $instance = $schema->resultset('Instance')->find($instance_id);
	return undef if !defined($instance);
	my $system = $schema->resultset('InvAreaSystem')->find( { instance_id => $instance_id } );

	my %facts = ( hostnames => [ $instance->hostname ], macs => [], ips => [] );
	if ( defined($system) ) {
		$facts{system_uuid} = $system->system_uuid;
		push( @{ $facts{hostnames} }, $system->hostname );
	}
	my $interfaces = $schema->resultset('InvAreaNetworkInterfaces')
		->search( { instance_id => $instance_id, present => 1, mac => { '!=' => undef } }, { columns => ['mac'] } );
	while ( my $interface = $interfaces->next ) {
		push( @{ $facts{macs} }, $interface->mac );
	}
	my $addresses = $schema->resultset('InvAreaIpAddresses')
		->search( { instance_id => $instance_id, present => 1 }, { columns => ['address'] } );
	while ( my $address = $addresses->next ) {
		push( @{ $facts{ips} }, $address->address );
	}

	# Anything that might be it, host_claims deciding.
	my @vm_conditions;
	if ( defined( $facts{system_uuid} ) ) {
		push( @vm_conditions, \[ 'lower(uuid) = ?', lc( $facts{system_uuid} ) ] );
	}
	foreach my $mac ( @{ $facts{macs} } ) {
		push( @vm_conditions, { mac_addresses => { -like => '%' . $mac . '%' } } );
	}
	my @vms;
	if ( defined( $vm_conditions[0] ) ) {
		my $vm_rs = $schema->resultset('InvAreaVirtualMachines')->search(
			{
				instance_id => { '!=' => $instance_id },
				present     => 1,
				-or         => \@vm_conditions,
			},
			{ columns => [qw(instance_id kind name uuid mac_addresses)] }
		);
		while ( my $vm = $vm_rs->next ) {
			push( @vms, { map { $_ => $vm->get_column($_) } qw(instance_id kind name uuid mac_addresses) } );
		}
	} ## end if ( defined( $vm_conditions[0] ) )
	my @hostnames = map { lc($_) } grep { defined($_) && $_ ne '' } @{ $facts{hostnames} };
	my @oslvms;
	if ( defined( $hostnames[0] ) ) {
		my $oslvm_rs = $schema->resultset('InvAreaOslvms')->search(
			{
				instance_id => { '!=' => $instance_id },
				present     => 1,
				-or         => [ map { \[ 'lower(hostname) = ?', $_ ] } @hostnames ],
			},
			{ columns => [qw(instance_id kind name hostname ip_addresses)] }
		);
		while ( my $oslvm = $oslvm_rs->next ) {
			push( @oslvms, { map { $_ => $oslvm->get_column($_) } qw(instance_id kind name hostname ip_addresses) } );
		}
	} ## end if ( defined( $hostnames[0] ) )

	my $claims = host_claims( \%facts, \@vms, \@oslvms );
	my @hosts  = sort { $a <=> $b } keys( %{$claims} );
	return undef if !defined( $hosts[0] );
	if ( defined( $hosts[1] ) ) {
		return { host_instance_id => undef, kind => 'ambiguous', name => undef };
	}

	return { host_instance_id => $hosts[0], %{ $claims->{ $hosts[0] } } };
} ## end sub host_of

=head2 link_hosts

Works out where things run after an instance's inventory is stored, see
L</WHERE THINGS RUN>. Takes the instance ID. It checks the instance
itself, every instance the VMs and OSLVMs in its inventory could be, and
every instance linked to it before, so a guest that moved away is
unlinked. Returns a hash ref of the instance IDs whose host changed to
their new C<host_instance_id>, undef for unlinked.

    my $changed = $inventory->link_hosts(4);
    # { 7 => 4, 9 => undef }

=cut

sub link_hosts {
	my ( $self, $instance_id ) = @_;

	my $schema = $self->{schema};
	my %check  = ( $instance_id => 1 );

	my $linked = $schema->resultset('Instance')->search( { host_instance_id => $instance_id }, { columns => ['id'] } );
	while ( my $guest = $linked->next ) {
		$check{ $guest->id } = 1;
	}

	# Instances the VMs and OSLVMs of this one could be.
	my %uuids;
	my %macs;
	my %hostnames;
	my $vm_rs = $schema->resultset('InvAreaVirtualMachines')
		->search( { instance_id => $instance_id, present => 1 }, { columns => [qw(uuid mac_addresses)] } );
	while ( my $vm = $vm_rs->next ) {
		$uuids{ lc( $vm->uuid ) } = 1 if defined( $vm->uuid );
		foreach my $mac ( split( /,/, $vm->mac_addresses // '' ) ) {
			$macs{ lc($mac) } = 1 if $mac ne '';
		}
	}
	my $oslvm_rs = $schema->resultset('InvAreaOslvms')
		->search( { instance_id => $instance_id, present => 1 }, { columns => ['hostname'] } );
	while ( my $oslvm = $oslvm_rs->next ) {
		$hostnames{ lc( $oslvm->hostname ) } = 1 if defined( $oslvm->hostname ) && $oslvm->hostname ne '';
	}
	if (%uuids) {
		my @uuid_list = keys(%uuids);
		my $systems   = $schema->resultset('InvAreaSystem')->search(
			{
				-and =>
					[ \[ 'lower(system_uuid) IN (' . join( ',', ('?') x scalar(@uuid_list) ) . ')', @uuid_list ] ]
			},
			{ columns => ['instance_id'] }
		);
		while ( my $system = $systems->next ) {
			$check{ $system->instance_id } = 1;
		}
	} ## end if (%uuids)
	if (%macs) {
		my $interfaces = $schema->resultset('InvAreaNetworkInterfaces')
			->search( { present => 1, mac => { -in => [ keys(%macs) ] } }, { columns => ['instance_id'] } );
		while ( my $interface = $interfaces->next ) {
			$check{ $interface->instance_id } = 1;
		}
	}
	if (%hostnames) {
		my @names    = keys(%hostnames);
		my $name_sql = 'lower(hostname) IN (' . join( ',', ('?') x scalar(@names) ) . ')';
		my $systems  = $schema->resultset('InvAreaSystem')
			->search( { -and => [ \[ $name_sql, @names ] ] }, { columns => ['instance_id'] } );
		while ( my $system = $systems->next ) {
			$check{ $system->instance_id } = 1;
		}
		my $instances
			= $schema->resultset('Instance')->search( { -and => [ \[ $name_sql, @names ] ] }, { columns => ['id'] } );
		while ( my $instance = $instances->next ) {
			$check{ $instance->id } = 1;
		}
	} ## end if (%hostnames)

	my %changed;
	foreach my $id ( sort { $a <=> $b } keys(%check) ) {
		my $row = $schema->resultset('Instance')->find($id);
		next if !defined($row);
		my $host = $self->host_of($id);
		my %new  = (
			host_instance_id => $host->{host_instance_id},
			host_kind        => $host->{kind},
			host_guest_name  => $host->{name},
		);
		my $same = 1;
		foreach my $column ( keys(%new) ) {
			my $old = $row->get_column($column);
			if ( ( defined($old) ? $old : "\0" ) ne ( defined( $new{$column} ) ? $new{$column} : "\0" ) ) {
				$same = 0;
			}
		}
		next if $same;
		$row->update( \%new );
		$changed{$id} = $new{host_instance_id};
	} ## end foreach my $id ( sort { $a <=> $b } keys(%check...))

	return \%changed;
} ## end sub link_hosts

=head2 source_host

Returns the host part of a network filesystem source, lower cased, or
undef if it has none, as for a local device. C<host:/path> is NFS and
C<//host/share> is SMB, a bracketed IPv6 address being taken as is.

    source_host('nas.example.org:/export/srv');    # 'nas.example.org'
    source_host('//NAS/share');                     # 'nas'
    source_host('[fd00::1]:/export');               # 'fd00::1'
    source_host('/dev/sda1');                       # undef

=cut

sub source_host {
	my ($source) = @_;

	return undef if !defined($source);
	$source =~ s/\A\s+|\s+\z//g;
	my $host;
	if ( $source =~ m{\A//([^/]+)/} ) {
		$host = $1;
	} elsif ( $source =~ /\A\[([^\]]+)\]:/ ) {
		$host = $1;
	} elsif ( $source =~ /\A([^\/:\s]+):/ ) {
		$host = $1;
	}
	return undef if !defined($host) || $host eq '';
	$host = lc($host);
	$host =~ s/\.\z//;

	return $host;
} ## end sub source_host

=head2 in_network

Returns 1 if an address is in a network given as CIDR, or is that
address when no prefix length is given, otherwise 0. Addresses of the
other family, and anything not an address, give 0.

    in_network( '192.0.2.10', '192.0.2.0/24' );    # 1
    in_network( '2001:db8::10', '2001:db8::/32' );  # 1
    in_network( '198.51.100.1', '192.0.2.0/24' );   # 0

=cut

sub in_network {
	my ( $address, $network ) = @_;

	return 0 if !defined($address) || !defined($network);
	my ( $network_address, $prefix ) = split( /\//, $network, 2 );
	my $address_bits = _address_bits($address);
	my $network_bits = _address_bits($network_address);
	return 0 if !defined($address_bits) || !defined($network_bits);
	return 0 if length($address_bits) != length($network_bits);
	$prefix //= length($address_bits);
	return 0 if $prefix !~ /\A[0-9]+\z/ || $prefix > length($address_bits);

	return substr( $address_bits, 0, $prefix ) eq substr( $network_bits, 0, $prefix ) ? 1 : 0;
} ## end sub in_network

=head2 clones

Finds identifiers more than one instance reports, see L</CLONES>. Takes
the schema, then these options.

- instance_ids :: Array ref of the instance IDs to look at. The rest are
left out, as if they had no inventory. Required.

- kinds :: Optional array ref of the kinds to check, as in
C<@CLONE_KINDS>. Default :: all

- ignore :: Optional array ref of C<kind:pattern> strings, as for the
C<clone_ignore> config setting, see L</validate_clone_ignore>.

Returns an array ref, sorted by kind then value, of hash refs of
C<kind>, C<value>, and C<instance_ids>, the sorted IDs of the unrelated
instances sharing it.

    my $clones = clones( $schema, instance_ids => [ 1 .. 40 ], ignore => ['ip:10.0.0.1'] );
    # [ { kind => 'machine_id', value => '6e2b...', instance_ids => [ 3, 9 ] } ]

=cut

sub clones {
	my ( $schema, %opts ) = @_;

	my @instance_ids = @{ $opts{instance_ids} // [] };
	return [] if !defined( $instance_ids[0] );
	my %wanted_kinds = map { $_ => 1 } @{ $opts{kinds} // \@CLONE_KINDS };
	foreach my $kind ( keys(%wanted_kinds) ) {
		die( 'clone kind "' . $kind . '" is not one of ' . join( ', ', @CLONE_KINDS ) . "\n" )
			if !$CLONE_SQL{$kind};
	}
	my $ignore = validate_clone_ignore( $opts{ignore} );

	# Each guest's host, and which instances are containers, for telling
	# apart what they share by design.
	my ( %host_of, %is_container );
	my $instance_rs = $schema->resultset('Instance')
		->search( { host_instance_id => { '!=' => undef } }, { columns => [qw(id host_instance_id)] } );
	while ( my $row = $instance_rs->next ) {
		$host_of{ $row->id } = $row->host_instance_id;
	}
	my $container_rs = $schema->resultset('InvAreaSystem')
		->search( { virtualization_type => 'container' }, { columns => ['instance_id'] } );
	while ( my $row = $container_rs->next ) {
		$is_container{ $row->instance_id } = 1;
	}
	my $related = sub {
		my ( $first, $second ) = @_;
		return 1 if ( $host_of{$first}  // 0 ) == $second;
		return 1 if ( $host_of{$second} // 0 ) == $first;
		return 1
			if defined( $host_of{$first} )
			&& ( $host_of{$second} // 0 ) == $host_of{$first}
			&& ( $is_container{$first} || $is_container{$second} );
		return 0;
	}; ## end $related = sub

	# Area sections with a table of their own add their inet fields to ip and
	# their macaddr fields to mac.
	my %area_sql;
	foreach my $area_field ( _area_address_fields() ) {
		my ( $definition, $field, $field_type ) = @{$area_field};
		push(
			@{ $area_sql{ $field_type eq 'inet' ? 'ip' : 'mac' } },
			'SELECT instance_id, '
				. match_sql( '"' . $field . '"', $field_type )
				. ' AS value FROM '
				. $definition->{table}
				. ' WHERE present'
		);
	} ## end foreach my $area_field ( _area_address_fields)

	my @clones;
	foreach my $kind ( grep { $wanted_kinds{$_} } @CLONE_KINDS ) {
		my $sql
			= 'SELECT value, array_agg( DISTINCT instance_id ) FROM ( '
			. join( ' UNION ALL ', $CLONE_SQL{$kind}, @{ $area_sql{$kind} // [] } )
			. ' ) found WHERE value IS NOT NULL AND value <> \'\' AND instance_id = ANY ( ? )'
			. ' GROUP BY value HAVING count( DISTINCT instance_id ) > 1';
		my $found = $schema->storage->dbh_do(
			sub {
				my ( $storage, $dbh ) = @_;
				return $dbh->selectall_arrayref( $sql, {}, \@instance_ids );
			}
		);
		foreach my $found_row ( @{$found} ) {
			my ( $value, $sharing ) = @{$found_row};
			next if _clone_ignored( $ignore, $kind, $value );
			my %unrelated;
			# A container whose host has it too got it from the host.
			my %in_set = map  { $_ => 1 } @{$sharing};
			my @sorted = sort { $a <=> $b }
				grep { !( $is_container{$_} && defined( $host_of{$_} ) && $in_set{ $host_of{$_} } ) } @{$sharing};
			foreach my $first_index ( 0 .. $#sorted ) {
				foreach my $second_index ( $first_index + 1 .. $#sorted ) {
					next if $related->( $sorted[$first_index], $sorted[$second_index] );
					$unrelated{ $sorted[$first_index] }  = 1;
					$unrelated{ $sorted[$second_index] } = 1;
				}
			}
			next if !%unrelated;
			push(
				@clones,
				{
					kind         => $kind,
					value        => $value,
					instance_ids => [ sort { $a <=> $b } keys(%unrelated) ],
				}
			);
		} ## end foreach my $found_row ( @{$found} )
	} ## end foreach my $kind ( grep { $wanted_kinds{$_} } @CLONE_KINDS)

	my %kind_order = map { $CLONE_KINDS[$_] => $_ } 0 .. $#CLONE_KINDS;
	@clones = sort { $kind_order{ $a->{kind} } <=> $kind_order{ $b->{kind} } || $a->{value} cmp $b->{value} } @clones;

	return \@clones;
} ## end sub clones

=head2 installed_sections

Returns a hash ref of every inventory section the System::InvAndConf
areas installed here give, those from other distros found and registered
by L<System::InvAndConf/register_installed>, see
L<System::InvAndConf/sections>, plus the agent's own, see
L<Monitoring::Sneck::DangerNoodle::AgentSections>, by name.

    my $sections = installed_sections();
    # { cpus => { area => 'cpu', under_areas => 0, fields => { ... }, key => sub { ... }, ... }, ... }

=cut

sub installed_sections {
	require System::InvAndConf;
	require Monitoring::Sneck::DangerNoodle::AgentSections;
	System::InvAndConf->register_installed;
	my %sections = %{ System::InvAndConf->sections };
	foreach my $name ( keys(%Monitoring::Sneck::DangerNoodle::AgentSections::SECTIONS) ) {
		$sections{$name} = {
			%{ $Monitoring::Sneck::DangerNoodle::AgentSections::SECTIONS{$name} },
			area        => 'dangernoodle',
			under_areas => 0,
		};
	}

	return \%sections;
} ## end sub installed_sections

=head2 type_definition

Returns the C<%TYPES> entry of a section from its definition, see
L<System::InvAndConf/Sections>, adding what DangerNoodle needs: its
table C<invarea_SECTION>, its history table C<invarea_SECTION_history>
with the row as C<invarea_SECTION_id>, its result class C<InvArea> plus
the section in camel case, C<find> split into C<find> and C<find_list>,
the C<list> fields, C<key>, a sub giving the key of a row, as
L<System::InvAndConf/row_key> works it out from the fields the
definition names, C<key_fields>, those fields, C<indexes>, those of its
C<index> and of
C<%SECTION_INDEXES>, and C<soak_skip>, its C<transient>.

- name :: The section, such as C<cpus>.

- definition :: Its definition, with C<area> and C<under_areas>.

    my $definition = type_definition( 'cpus', System::InvAndConf->sections->{cpus} );
    # { section => 'cpus', table => 'invarea_cpus', source => 'InvAreaCpus', fields => { ... }, key => sub { ... }, ... }

=cut

sub type_definition {
	my ( $name, $definition ) = @_;

	my ( %fields, %was );
	foreach my $field ( keys( %{ $definition->{fields} // {} } ) ) {
		my $spec = $definition->{fields}{$field};
		$fields{$field} = ref($spec) eq 'HASH' ? $spec->{type} : $spec;
		$was{$field}    = $spec->{was} if ref($spec) eq 'HASH' && defined( $spec->{was} );
	}
	my @find = @{ $definition->{find} // [] };
	# Its key is worked out from the fields its definition names, see
	# System::InvAndConf/row_key. One whose area is no longer installed
	# has a sub dying instead, see Sections.
	my @key_fields = @{ System::InvAndConf->key_fields($definition) };
	my $key
		= ref( $definition->{key} ) eq 'CODE'
		? $definition->{key}
		: sub { return System::InvAndConf->row_key( $name, $definition, $_[0] ) };

	# Each of index as a index of its fields, named by them.
	my %indexes = %{ $SECTION_INDEXES{$name} // {} };
	foreach my $together ( @{ $definition->{index} // [] } ) {
		my @index_fields = ref($together) eq 'ARRAY' ? @{$together} : ($together);
		$indexes{ join( '_', @index_fields ) } = '(' . join( ', ', @index_fields ) . ') WHERE present';
	}

	return {
		section            => $name,
		area_name          => $definition->{area},
		path               => $definition->{path},
		area               => $definition->{under_areas} ? 1 : 0,
		source             => 'InvArea' . join( '', map { ucfirst($_) } split( /_/, $name ) ),
		table              => 'invarea_' . $name,
		history_id         => 'invarea_' . $name . '_id',
		fields             => \%fields,
		was                => \%was,
		key                => $key,
		key_fields         => \@key_fields,
		single             => $definition->{single} ? 1 : 0,
		find               => [ grep { ( $fields{$_} // '' ) !~ /\Alist/ } @find ],
		find_list          => [ grep { ( $fields{$_} // '' ) =~ /\Alist/ } @find ],
		volatile           => [ @{ $definition->{volatile} // [] } ],
		history            => { %{ $definition->{history}  // {} } },
		max                => $definition->{max},
		oslvm_skipped_list => ( $definition->{oslvm}   // {} )->{skipped_list},
		oslvm_max          => ( $definition->{oslvm}   // {} )->{max},
		partial_by         => ( $definition->{partial} // {} )->{by},
		indexes            => %indexes                 ? \%indexes : undef,
		soak_skip          => $definition->{transient} ? 1         : 0,
		class_suffix       => $definition->{class_suffix},
		# what its rows are made of, to tell a agent whose own differs, undef
		# for one whose area is gone, as its key is not known
		digest => ref( $definition->{key} ) eq 'CODE' ? undef : System::InvAndConf->section_digest($definition),
	};
} ## end sub type_definition

=head2 load_types

Fills C<%TYPES> from a hash ref of sections to definitions, see
L</type_definition>, those without fields left out, as their rows stay
in C<inventory_area_rows>. A section with C<oslvm> also gets a C<oslvm_>
type for the rows inside OSLVMs, in the same table, told apart by
C<oslvm> being set, keyed by the OSLVM then its own key.

    load_types( installed_sections() );

=cut

sub load_types {
	my ($sections) = @_;

	%TYPES = ();
	foreach my $name ( sort( keys( %{$sections} ) ) ) {
		next if !$sections->{$name}{fields};
		$TYPES{$name} = type_definition( $name, $sections->{$name} );
	}
	foreach my $type ( grep { defined( $TYPES{$_}{oslvm_skipped_list} ) } sort( keys(%TYPES) ) ) {
		my $base = $TYPES{$type};
		$base->{host} = 1;
		$TYPES{ 'oslvm_' . $type } = {
			%{$base},
			section      => 'oslvm_' . $type,
			oslvm        => 1,
			host         => 0,
			skipped_list => $base->{oslvm_skipped_list},
			# the lists of what was not read are the host's
			partial_by => undef,
			fields     => { %{ $base->{fields} }, oslvm => 'text' },
			# found, indexed, and made via the base type, as they share its table
			find      => [],
			find_list => [],
			indexes   => undef,
			key       => sub {
				my ($item) = @_;
				return ( $item->{oslvm} // '' ) . '|' . $base->{key}->($item);
			},
			max => $base->{oslvm_max},
		};
	} ## end foreach my $type ( grep { defined( $TYPES{$_}{oslvm_skipped_list...})})

	return;
} ## end sub load_types

=head2 parse_history_config

Checks the C<inventory_history> mapping of the config, a hash ref of
types or area sections to strings of space separated tokens, in any
order...

- full, presence, none :: The mode.

- ignore:a,b or track:a,b :: The fields, replacing the type's list.

- keep:N :: C<keep_days>.

Returns a hash ref of C<settings>, each type or section to a hash ref
of the C<history> keys it overrides, such as
C<< { keep_days => 30 } >>, and C<warnings>, a array ref of things
worth logging, such as a area section, whose settings only apply once
it has a typed table. Undef gives empty ones.

Dies on a name that is neither a type, other than a C<oslvm_> one, nor
could be a area section, a unknown token, a mode or field list given
twice, C<ignore> with C<track>, a C<keep> that is not a whole number of
days, 1 or more, or a field the type does not have, or tracking a volatile one.

    my $parsed = parse_history_config( { arp => 'keep:30', foo_neighbors => 'ignore:signal,rate keep:90' } );
    # { settings => { arp => { keep_days => 30 }, foo_neighbors => { ignore => [ 'signal', 'rate' ], keep_days => 90 } },
    #   warnings => [ 'inventory_history for foo_neighbors applies once it has a typed table' ] }

=cut

sub parse_history_config {
	my ($history_config) = @_;

	my %parsed = ( settings => {}, warnings => [] );
	return \%parsed                                                   if !defined($history_config);
	die( '"inventory_history" in the config must be a mapping' . "\n" ) if ref($history_config) ne 'HASH';

	foreach my $name ( sort( keys( %{$history_config} ) ) ) {
		my $refuse     = sub { die( '"inventory_history" ' . $name . ' in the config ' . $_[0] . "\n" ) };
		my $definition = $TYPES{$name};
		if ( defined($definition) && $definition->{oslvm} ) {
			$refuse->('is a oslvm_ type, which shares its history with its base type');
		}
		if ( !defined($definition) && !is_area_section($name) ) {
			$refuse->('is not a inventory type or area section');
		}
		my $value = $history_config->{$name};
		$refuse->('must be a string of tokens, such as "keep:30"') if !defined($value) || ref($value);

		my %settings;
		foreach my $token ( split( ' ', $value ) ) {
			if ( $HISTORY_MODES{$token} ) {
				$refuse->('gives the mode twice') if defined( $settings{mode} );
				$settings{mode} = $token;
			} elsif ( $token =~ /\A(ignore|track):([a-z][a-z0-9_]*(?:,[a-z][a-z0-9_]*)*)\z/ ) {
				$refuse->('gives ignore or track twice') if $settings{ignore} || $settings{track};
				$settings{$1} = [ split( /,/, $2 ) ];
			} elsif ( $token =~ /\Akeep:(.*)\z/ ) {
				my $keep_days = $1;
				$refuse->( 'has keep:' . $keep_days . ', not a whole number of days, 1 or more' )
					if $keep_days !~ /\A[1-9][0-9]{0,5}\z/;
				$settings{keep_days} = $keep_days;
			} else {
				$refuse->(
					'has "' . $token . '", not full, presence, none, ignore:FIELDS, track:FIELDS, or keep:DAYS' );
			}
		} ## end foreach my $token ( split( ' ', $value ) )

		my @fields = ( @{ $settings{ignore} // [] }, @{ $settings{track} // [] } );
		if ( defined($definition) ) {
			foreach my $field (@fields) {
				$refuse->( 'names "' . $field . '", not one of its fields' )
					if !exists( $definition->{fields}{$field} );
			}
			my %volatile = map { $_ => 1 } @{ $definition->{volatile} // [] };
			foreach my $field ( @{ $settings{track} // [] } ) {
				$refuse->( 'tracks "' . $field . '", which changes on its own' ) if $volatile{$field};
			}
		} else {
			push( @{ $parsed{warnings} }, 'inventory_history for ' . $name . ' applies once it has a typed table' );
		}
		$parsed{settings}{$name} = \%settings;
	} ## end foreach my $name ( sort( keys( %{$history_config...})))

	return \%parsed;
} ## end sub parse_history_config

=head2 history_settings

Returns a type's history settings, its C<history> from C<%TYPES>, or
with those of the config, as from
L</parse_history_config>, laid over it. A C<oslvm_> type has its base
type's. C<ignore> and C<track> replace each other, as only one may be
given. Undef for a unknown type.

    history_settings( 'arp', { arp => { mode => 'presence' } } );    # { keep_days => 30, mode => 'presence' }

=cut

sub history_settings {
	my ( $type, $config_settings ) = @_;

	return undef if !defined($type);
	( my $base_type = $type ) =~ s/\Aoslvm_//;
	my $definition = $TYPES{$base_type};
	return undef if !defined($definition);

	return merge_history( $definition->{history}, ( $config_settings // {} )->{$base_type} );
} ## end sub history_settings

=head2 merge_history

Returns a new hash ref of history settings, those of the config laid
over a section's own. C<ignore> and C<track> replace each other, as
only one may be given, so if the config gives either, the section's
own of both are dropped first.

- history :: The section's own C<history>, a hash ref. Undef for none.

- overrides :: The section's settings from the config, as in the
C<settings> of L</parse_history_config>. Undef for none.

    merge_history( { track => ['state'], keep_days => 30 }, { ignore => ['signal'] } );
    # { keep_days => 30, ignore => ['signal'] }

=cut

sub merge_history {
	my ( $history, $overrides ) = @_;

	my %settings = %{ $history // {} };
	$overrides //= {};
	delete( @settings{qw(ignore track)} ) if $overrides->{ignore} || $overrides->{track};

	return { %settings, %{$overrides} };
} ## end sub merge_history

# _area_address_fields
#
# Lists the fields typed inet or macaddr of every area section with a table
# of its own, for clones, unmanaged, and locate, which take them as a
# instance's addresses and MACs too.
#
# Returns a list of array refs of the section's %TYPES entry, the field,
# and its type, inet or macaddr, sorted by section and field.
#
# Example...
#   _area_address_fields();    # ( [ $TYPES{poudriere_jails}, 'ip', 'inet' ] )
sub _area_address_fields {
	my @found;
	foreach my $type ( sort( keys(%TYPES) ) ) {
		my $definition = $TYPES{$type};
		next if !$definition->{area};
		foreach my $field ( sort( keys( %{ $definition->{fields} } ) ) ) {
			my $field_type = $definition->{fields}{$field};
			push( @found, [ $definition, $field, $field_type ] ) if $field_type eq 'inet' || $field_type eq 'macaddr';
		}
	}

	return @found;
} ## end sub _area_address_fields

=head2 validate_clone_ignore

Checks a C<clone_ignore> list, an array ref of C<kind:pattern> strings,
the kind being one of C<@CLONE_KINDS>. For C<ip>, the pattern is an
address or a CIDR network, such as C<10.0.0.1> or C<192.0.2.0/24>. For
the rest, it is a pattern as in L<Monitoring::Sneck::DangerNoodle::Target/PATTERNS>,
matched against the value as stored, so MACs are lower case and colon
separated.

Returns a hash ref of kinds to array refs, CIDRs for C<ip> and compiled
patterns for the rest. Undef gives an empty hash ref. Dies on a bad
entry.

    validate_clone_ignore( [ 'ip:192.0.2.0/24', 'mac:52:54:00:*' ] );
    # { ip => ['192.0.2.0/24'], mac => [ qr/\A52\:54\:00\:.*\z/ ] }

=cut

sub validate_clone_ignore {
	my ($entries) = @_;

	return {}                                     if !defined($entries);
	die( '"clone_ignore" must be a list' . "\n" ) if ref($entries) ne 'ARRAY';
	my %ignore;
	foreach my $entry ( @{$entries} ) {
		if ( !defined($entry) || ref($entry) || $entry !~ /\A([a-z_]+):(.+)\z/s || !$CLONE_SQL{$1} ) {
			die(      '"clone_ignore" entries must be KIND:PATTERN, KIND being one of '
					. join( ', ', @CLONE_KINDS )
					. ', not "'
					. ( $entry // 'undef' ) . '"'
					. "\n" );
		}
		my ( $kind, $pattern ) = ( $1, $2 );
		if ( $kind eq 'ip' ) {
			my ( $address, $prefix ) = split( /\//, $pattern, 2 );
			my $bits = _address_bits($address);
			if ( !defined($bits) || ( defined($prefix) && ( $prefix !~ /\A[0-9]+\z/ || $prefix > length($bits) ) ) ) {
				die( '"clone_ignore" entry "' . $entry . '" is not a address or CIDR network' . "\n" );
			}
			push( @{ $ignore{ip} }, lc($pattern) );
			next;
		}
		my $compiled = eval { Monitoring::Sneck::DangerNoodle::Target::compile_patterns( [$pattern], 1 ) };
		if ( !defined($compiled) ) {
			my $error = $EVAL_ERROR // 'bad pattern';
			chomp($error);
			die( '"clone_ignore" entry "' . $entry . '": ' . $error . "\n" );
		}
		push( @{ $ignore{$kind} }, @{$compiled} );
	} ## end foreach my $entry ( @{$entries} )

	return \%ignore;
} ## end sub validate_clone_ignore

# _clone_ignored
#
# Checks a shared value against the clone_ignore list.
#
# Args...
#   - ignore :: Hash ref from validate_clone_ignore.
#   - kind :: The kind, such as 'ip' or 'mac'.
#   - value :: The shared value, as stored.
#
# Returns 1 if an entry for that kind covers it, otherwise 0.
#
# Example...
#   _clone_ignored( { ip => ['192.0.2.0/24'] }, 'ip', '192.0.2.7' );    # 1
sub _clone_ignored {
	my ( $ignore, $kind, $value ) = @_;

	my $entries = $ignore->{$kind} // [];
	return 0 if !defined( $entries->[0] );
	if ( $kind eq 'ip' ) {
		foreach my $network ( @{$entries} ) {
			return 1 if in_network( $value, $network );
		}
		return 0;
	}

	return Monitoring::Sneck::DangerNoodle::Target::patterns_match( $entries, $value, 1 ) ? 1 : 0;
} ## end sub _clone_ignored

# _address_bits
#
# Turns an IP address into a string of its bits, for prefix compares.
#
# Args...
#   - address :: An IPv4 or IPv6 address.
#
# Returns a string of 32 or 128 0s and 1s, or undef if it is not an
# address.
#
# Example...
#   _address_bits('192.0.2.1');    # '11000000000000000000001000000001'
sub _address_bits {
	my ($address) = @_;

	return undef if !defined($address) || $address eq '';
	my $packed = Socket::inet_pton( Socket::AF_INET(), $address );
	if ( !defined($packed) ) {
		$packed = Socket::inet_pton( Socket::AF_INET6(), $address );
	}
	return undef if !defined($packed);

	return unpack( 'B*', $packed );
} ## end sub _address_bits

=head2 dependents

Finds what depends on an instance, see L</BLAST RADIUS>. Takes the
instance ID, and optionally a hash ref to cache the fleet wide lookups
in across calls, for checking many targets. Returns a hash ref with the
keys below.

- dependents :: Array ref, sorted by full name, of hash refs of
C<instance_id>, C<full_name>, and C<via>, why it depends on it, such as
C<guest libvirt db1>, C<mounts nfs nas:/export/srv at /srv>,
C<fstab nfs nas:/export/srv at /srv>, C<CMDB mount of nas:/export/srv at
/srv>, C<client of nfs /export/srv>,
C<iscsi initiator of iqn.2012-06.org.example:tank>,
C<linked on eth0 to igb1>, its interface then this one's,
C<nameserver 192.0.2.53, 1 of 2>, C<nameserver 192.0.2.53, its only one>,
C<ntp server ntp1.example.org>, or
C<routes default via 192.0.2.1 on eth0>. An instance depending on it in more than one way is listed once per way.

- others :: Array ref of strings for share clients and iSCSI initiators
that are not instances, such as C<nfs /export/srv is exported to anyone>,
C<... to netgroup trusted>,
C<iscsi iqn.2012-06.org.example:tank is used by iqn.1998-01.com.vmware:esx1 from 192.0.2.40>,
or C<iscsi iqn.2012-06.org.example:tank is open to any initiator>.

- offers :: Array ref of what it listens on, hash refs of C<protocol>,
C<address>, C<port>, and C<commands>, sorted by port.

    my $found = $inventory->dependents(4);
    # { dependents => [ { instance_id => 7, full_name => 'www:web:web-02', via => 'mounts nfs web-01:/srv at /mnt/srv' } ],
    #   others => [], offers => [ { protocol => 'tcp', address => '*', port => 2049, commands => 'nfsd' } ] }

=cut

sub dependents {
	my ( $self, $instance_id, $cache ) = @_;

	$cache //= {};
	my $schema = $self->{schema};
	my $fleet  = $self->_fleet_names($cache);
	my $target = $fleet->{$instance_id};
	return { dependents => [], others => [], offers => [] } if !defined($target);
	my %names = map { $_ => 1 } @{ $target->{names} };
	my %ips   = map { $_ => 1 } @{ $target->{ips} };
	my $named = sub {
		my ($host) = @_;
		return 0 if !defined($host);
		return 1 if $names{$host} || $ips{$host};
		return 0;
	};

	my @found;
	foreach my $other ( values( %{$fleet} ) ) {
		next if $other->{id} == $instance_id;
		if ( defined( $other->{host_instance_id} ) && $other->{host_instance_id} == $instance_id ) {
			push(
				@found,
				[
					$other,
					'guest ' . join( ' ', grep { defined($_) } $other->{host_kind}, $other->{host_guest_name} )
				]
			);
		}
	} ## end foreach my $other ( values( %{$fleet} ) )
	foreach my $mount ( @{ $self->_network_mounts($cache) } ) {
		next if $mount->{instance_id} == $instance_id;
		next if !$named->( $mount->{host} );
		my $other = $fleet->{ $mount->{instance_id} };
		next if !defined($other);
		push(
			@found,
			[
				$other,
				$mount->{how} . ' ' . $mount->{fstype} . ' ' . $mount->{source} . ' at ' . $mount->{mountpoint}
			]
		);
	} ## end foreach my $mount ( @{ $self->_network_mounts($cache...)})

	my @others;
	my $clients = $schema->resultset('InvAreaShareClients')
		->search( { instance_id => $instance_id, present => 1 }, { order_by => [ 'protocol', 'name', 'client' ] } );
	while ( my $client = $clients->next ) {
		my $share = ( $client->protocol // '?' ) . ' ' . ( $client->name // '?' );
		my $kind  = $client->kind   // '';
		my $who   = $client->client // '';
		if ( $kind eq 'any' ) {
			push( @others, $share . ' is exported to anyone' );
		} elsif ( $kind eq 'netgroup' ) {
			push( @others, $share . ' is exported to netgroup ' . $who );
		} elsif ( $kind eq 'host' ) {
			my $host = lc($who);
			$host =~ s/\.\z//;
			foreach my $other ( values( %{$fleet} ) ) {
				next if $other->{id} == $instance_id;
				my $matched = grep { $_ eq $host } @{ $other->{names} }, @{ $other->{ips} };
				push( @found, [ $other, 'client of ' . $share ] ) if $matched;
			}
		} elsif ( $kind eq 'network' ) {
			foreach my $other ( values( %{$fleet} ) ) {
				next if $other->{id} == $instance_id;
				my $matched = grep { in_network( $_, $who ) } @{ $other->{ips} };
				push( @found, [ $other, 'client of ' . $share . ' via ' . $who ] ) if $matched;
			}
		}
	} ## end while ( my $client = $clients->next )

	# iSCSI, by the targets it serves, those logged in that are no
	# instance, and targets open to any initiator.
	my %served;
	my $targets = $schema->resultset('InvAreaIscsiTargets')
		->search( { instance_id => $instance_id, present => 1 }, { order_by => ['target'] } );
	while ( my $served_target = $targets->next ) {
		next if !defined( $served_target->target );
		$served{ lc( $served_target->target ) } = 1;
		my $initiators = $served_target->initiators // '';
		if ( ( $served_target->auth // '' ) ne 'deny' && grep { $_ eq '*' } split( /,/, $initiators ) ) {
			push( @others, 'iscsi ' . $served_target->target . ' is open to any initiator' );
		}
	}
	if (%served) {
		my %known;
		foreach my $session ( @{ $self->_iscsi_initiators($cache) } ) {
			next if $session->{instance_id} == $instance_id;
			next if !$served{ $session->{target} };
			my $other = $fleet->{ $session->{instance_id} };
			next if !defined($other);
			push( @found, [ $other, 'iscsi initiator of ' . $session->{target} ] );
			$known{ $session->{target} . "\0" . ( $session->{initiator} // '' ) } = 1;
		}
		my $logged_in
			= $schema->resultset('InvAreaIscsiTargetSessions')->search( { instance_id => $instance_id, present => 1 },
				{ order_by => [ 'target', 'initiator', 'address' ] } );
		my %listed;
		while ( my $session = $logged_in->next ) {
			my $initiator = lc( $session->initiator // '' );
			next if $known{ lc( $session->target // '' ) . "\0" . $initiator };
			my $line = 'iscsi ' . ( $session->target // '?' ) . ' is used by ' . ( $session->initiator // '?' );
			$line .= ' from ' . $session->address if defined( $session->address );
			push( @others, $line )                if !$listed{$line}++;
		}
	} ## end if (%served)

	# links, either side having heard the other
	foreach my $neighbor ( @{ $self->_fleet_neighbors($cache) } ) {
		my $heard = $self->neighbor_instance( $neighbor, $cache );
		next if !defined($heard);
		my ( $other_id, $other_side, $this_side );
		if ( $neighbor->{instance_id} == $instance_id && $heard != $instance_id ) {
			( $other_id, $other_side, $this_side ) = ( $heard, $neighbor->{port_id}, $neighbor->{interface} );
		} elsif ( $heard == $instance_id && $neighbor->{instance_id} != $instance_id ) {
			( $other_id, $other_side, $this_side )
				= ( $neighbor->{instance_id}, $neighbor->{interface}, $neighbor->{port_id} );
		} else {
			next;
		}
		my $other = $fleet->{$other_id} // next;
		push( @found, [ $other, 'linked on ' . ( $other_side // '?' ) . ' to ' . ( $this_side // '?' ) ] );
	} ## end foreach my $neighbor ( @{ $self->_fleet_neighbors...})

	# nameservers, time servers, and gateways naming it
	foreach my $use ( @{ $self->_fleet_uses($cache) } ) {
		next if $use->{instance_id} == $instance_id;
		next if !$named->( $use->{host} );
		my $other = $fleet->{ $use->{instance_id} } // next;
		push( @found, [ $other, $use->{via} ] );
	}

	my %seen;
	my @dependents;
	foreach my $hit ( sort { $a->[0]{full_name} cmp $b->[0]{full_name} || $a->[1] cmp $b->[1] } @found ) {
		my ( $other, $via ) = @{$hit};
		next if $seen{ $other->{id} . "\0" . $via }++;
		push( @dependents, { instance_id => $other->{id}, full_name => $other->{full_name}, via => $via } );
	}

	my @offers;
	my $listening = $schema->resultset('InvAreaListening')
		->search( { instance_id => $instance_id, present => 1 }, { order_by => [ 'port', 'protocol', 'address' ] } );
	while ( my $socket = $listening->next ) {
		push(
			@offers,
			{
				protocol => $socket->protocol,
				address  => $socket->address,
				port     => $socket->port,
				commands => $socket->commands,
			}
		);
	} ## end while ( my $socket = $listening->next )

	return { dependents => \@dependents, others => \@others, offers => \@offers };
} ## end sub dependents

=head2 own_macs

Returns a hash ref of C<INSTANCE_ID|MAC> for each present interface MAC
of the instances given, for leaving out the ARP and NDP entries a host
has for its own addresses, as FreeBSD lists those. Takes a array ref of
instance IDs.

    my $own = $inventory->own_macs( [ 4, 7 ] );    # { '4|00:00:5e:00:53:01' => 1, ... }

=cut

sub own_macs {
	my ( $self, $instance_ids ) = @_;

	my %own;
	my $interfaces
		= $self->{schema}->resultset('InvAreaNetworkInterfaces')
		->search( { instance_id => { -in => $instance_ids }, present => 1, mac => { '!=' => undef } },
			{ columns => [ 'instance_id', 'mac' ] } );
	while ( my $interface = $interfaces->next ) {
		$own{ $interface->instance_id . '|' . lc( $interface->mac ) } = 1;
	}

	return \%own;
} ## end sub own_macs

=head2 locate

Works out what a IP or MAC is and who sees it. It goes one step out from
what is given, a IP to the MACs the ARP and NDP tables have for it, a
MAC to the addresses they have for it, and either to the interface of
the instance it is on, then gathers each role from those.

- value :: A IPv4 or IPv6 address, or a MAC in a form L</clean_mac>
takes.

- instance_ids :: Array ref of the IDs of the instances to look in.

- removed :: If true, rows no longer present count too.

Returns a hash ref of...

- value, kind :: What was given and if it was taken as a C<ip> or
C<mac>.

- addresses, macs :: Sorted array refs of the addresses and MACs it was
found by.

- rows :: Array ref of hash refs of C<role>, C<instance_id>,
C<interface>, C<address>, C<mac>, C<detail>, C<last_seen>, and
C<present>, sorted by role in the order below, then instance ID,
interface, and address. The roles are...

  - owner :: The instance whose interface has the MAC or address, with
  C<detail> saying which matched, C<network_interfaces>,
  C<ip_addresses>, or both. Its addresses are comma separated.

  - guest :: The host of a OSLVM with the address, or of a VM with the
  MAC, C<detail> being C<oslvm KIND/NAME> or C<vm KIND/NAME>, or
  the instance with a row of a area section with a table of its own
  holding it in a field typed C<inet> or C<macaddr>, C<detail> being the
  section and the row's key.

  - dhcp :: A lease or reservation for the MAC or address on a DHCP
  server instance, C<detail> being the daemon, C<lease> or
  C<reservation>, the hostname or name, and the scope.

  - seen_by :: A ARP or NDP entry for it, the instance and interface
  that has it, C<detail> being C<permanent> and C<router> if they apply.
  Entries a host has for its own addresses are left out.

  - bridge_port :: A bridge forwarding entry for the MAC, the instance
  and the port it is behind, C<detail> being the bridge, the VLAN and
  C<permanent> if they apply, the VM of that instance with the MAC, as
  C<vm KIND/NAME>, so the port is its tap or vnet, or C<physical port>,
  so the MAC is out on the network beyond it.

  - wifi_client :: A Wi-Fi client with the MAC, the instance and the
  access point interface it is joined to, C<detail> being the SSID, if
  known, and its signal in dBm.

  - owner_port, seer_port :: What LLDP or CDP hears on the interface of
  a owner, or of a seer or physical bridge port, C<detail> being the
  switch and port. The owner's is the port the device itself is on, a
  seer's only the switch it is behind.

- unmanaged :: 1 if there is no owner or guest, so it is something on
the network no instance is, else 0.

- conflicts :: Array ref of hash refs of C<address> and C<macs>, a
sorted array ref, for each address the seers have more than one MAC
for, which is a IP conflict, a failover, or ARP spoofing.

Dies if the value is neither a IP nor a MAC.

    my $found = $inventory->locate( value => '192.0.2.50', instance_ids => [ 4, 7, 9 ] );
    # { kind => 'ip', macs => [ '00:00:5e:00:53:32' ], unmanaged => 0, conflicts => [],
    #   rows => [ { role => 'owner', instance_id => 9, interface => 'eth0', detail => 'ip_addresses,network_interfaces', ... },
    #             { role => 'seen_by', instance_id => 4, interface => 'eth0', address => '192.0.2.50', ... } ], ... }

=cut

sub locate {
	my ( $self, %opts ) = @_;

	my $schema = $self->{schema};
	my $value  = $opts{value};
	die( '"value" is required' . "\n" ) if !defined($value) || ref($value) || $value eq '';

	my %result = ( value => $value );
	my %addresses;
	my %macs;
	my $mac = clean_mac($value);
	if ( defined($mac) ) {
		$result{kind} = 'mac';
		$macs{$mac} = 1;
	} else {
		# Put in the form the tools agents read print, such as 2001:db8::5.
		( my $trimmed = $value ) =~ s/\A\s+|\s+\z//g;
		my $family = Socket::AF_INET();
		my $packed = Socket::inet_pton( $family, $trimmed );
		if ( !defined($packed) ) {
			$family = Socket::AF_INET6();
			$packed = Socket::inet_pton( $family, $trimmed );
		}
		die( '"' . $value . '" is not a IP address or MAC' . "\n" ) if !defined($packed);
		$result{kind} = 'ip';
		$addresses{ Socket::inet_ntop( $family, $packed ) } = 1;
	} ## end else [ if ( defined($mac) ) ]

	my %scope = ( instance_id => { -in => $opts{instance_ids} } );
	$scope{present} = 1 if !$opts{removed};
	my $own = $self->own_macs( $opts{instance_ids} );
	# Conditions for a column being any of a set of values, as the text find
	# matches, mac being a macaddr and the rest, address and ip, inet, or for
	# a comma separated list column having any of them.
	my $any_of = sub {
		my ( $column, $values ) = @_;
		my $match = match_sql( $column, $column eq 'mac' ? 'macaddr' : 'inet' );
		return map { \[ $match . ' = ?', $_ ] } sort( keys( %{$values} ) );
	};
	my $any_in_list = sub {
		my ( $column, $values ) = @_;
		return map { \[ q{? = ANY ( string_to_array( lower(} . $column . q{), ',' ) )}, $_ ] }
			sort( keys( %{$values} ) );
	};
	# A ARP or NDP row a host has for one of its own addresses.
	my $is_own = sub {
		my ($arp_row) = @_;
		return defined( $arp_row->mac ) && $own->{ $arp_row->instance_id . '|' . lc( $arp_row->mac ) };
	};

	# One step out, from the ARP and NDP tables.
	my $arp_rs = $schema->resultset('InvAreaArp');
	foreach my $arp_row (
		$arp_rs->search( { %scope, -or => [ $any_of->( 'address', \%addresses ), $any_of->( 'mac', \%macs ) ] } )
		->all )
	{
		next if $is_own->($arp_row);
		$addresses{ lc( $arp_row->address ) } = 1 if defined( $arp_row->address );
		$macs{ lc( $arp_row->mac ) }          = 1 if defined( $arp_row->mac );
	}

	# Owners, by interface MAC or address, keyed by instance ID and
	# interface. Their interface's MAC and addresses are a step out too.
	# Either set may be empty, and a empty -or is not valid SQL.
	my %owners;
	if (%addresses) {
		foreach my $address_row ( $schema->resultset('InvAreaIpAddresses')
			->search( { %scope, -or => [ $any_of->( 'address', \%addresses ) ] } )
			->all )
		{
			$owners{ $address_row->instance_id . '|' . ( $address_row->interface // '' ) }{ip_addresses} = 1;
		}
	}
	if (%macs) {
		foreach my $interface_row ( $schema->resultset('InvAreaNetworkInterfaces')
			->search( { %scope, -or => [ $any_of->( 'mac', \%macs ) ] } )
			->all )
		{
			$owners{ $interface_row->instance_id . '|' . ( $interface_row->name // '' ) }{network_interfaces} = 1;
		}
	}
	my @rows;
	my @owner_ids = map { ( split( /\|/, $_, 2 ) )[0] } keys(%owners);
	my %owner_macs;
	foreach my $interface_row ( $schema->resultset('InvAreaNetworkInterfaces')
		->search( { %scope, instance_id => { -in => \@owner_ids } } )
		->all )
	{
		my $owner_key = $interface_row->instance_id . '|' . ( $interface_row->name // '' );
		next if !$owners{$owner_key} || !defined( $interface_row->mac );
		$owner_macs{$owner_key} = lc( $interface_row->mac );
		$macs{ lc( $interface_row->mac ) } = 1;
	}
	my %owner_addresses;
	foreach my $address_row (
		$schema->resultset('InvAreaIpAddresses')->search( { %scope, instance_id => { -in => \@owner_ids } } )->all )
	{
		my $owner_key = $address_row->instance_id . '|' . ( $address_row->interface // '' );
		next if !$owners{$owner_key};
		push( @{ $owner_addresses{$owner_key} }, lc( $address_row->address ) );
		$addresses{ lc( $address_row->address ) } = 1;
	}
	foreach my $owner_key ( keys(%owners) ) {
		my ( $instance_id, $interface ) = split( /\|/, $owner_key, 2 );
		push(
			@rows,
			{
				role        => 'owner',
				instance_id => $instance_id,
				interface   => $interface,
				address     => join( ',', sort( @{ $owner_addresses{$owner_key} // [] } ) ) || undef,
				mac         => $owner_macs{$owner_key},
				detail      => join( ',', sort( keys( %{ $owners{$owner_key} } ) ) ),
			}
		);
	} ## end foreach my $owner_key ( keys(%owners) )

	# Guests, OSLVMs by address and VMs by MAC, on the host that has them.
	my @guest_sources = (
		[ 'InvAreaOslvms',          'oslvm', 'ip_addresses',  \%addresses, 'address' ],
		[ 'InvAreaVirtualMachines', 'vm',    'mac_addresses', \%macs,      'mac' ],
	);
	foreach my $guest_source (@guest_sources) {
		my ( $source, $label, $column, $values, $field ) = @{$guest_source};
		next if !%{$values};
		foreach my $guest_row (
			$schema->resultset($source)->search( { %scope, -or => [ $any_in_list->( $column, $values ) ] } )->all )
		{
			my @matching = grep { $values->{$_} } split( /,/, lc( $guest_row->get_column($column) // '' ) );
			push(
				@rows,
				{
					role        => 'guest',
					instance_id => $guest_row->instance_id,
					$field      => join( ',', @matching ),
					detail      => $label . ' ' . ( $guest_row->kind // 'unknown' ) . '/' . ( $guest_row->name // '' ),
					last_seen   => $guest_row->get_column('last_seen'),
					present     => $guest_row->present ? 1 : 0,
				}
			);
		} ## end foreach my $guest_row ( $schema->resultset($source...))
	} ## end foreach my $guest_source (@guest_sources)

	# Rows of area sections with a table of their own holding the address or
	# MAC, such as a jail's, as guests of the instance that sent them.
	foreach my $area_field ( _area_address_fields() ) {
		my ( $definition, $field, $field_type ) = @{$area_field};
		my $values = $field_type eq 'inet' ? \%addresses : \%macs;
		next if !%{$values};
		my $match = match_sql( $field, $field_type );
		my $area_rows
			= $schema->resultset( $definition->{source} )
			->search( { %scope, -or => [ map { \[ $match . ' = ?', $_ ] } sort( keys( %{$values} ) ) ] } );
		while ( my $area_row = $area_rows->next ) {
			push(
				@rows,
				{
					role                                          => 'guest',
					instance_id                                   => $area_row->instance_id,
					( $field_type eq 'inet' ? 'address' : 'mac' ) => lc( $area_row->get_column($field) ),
					detail    => $definition->{section} . ' ' . $area_row->key =~ s{\A\Q$definition->{section}\E\|}{}r,
					last_seen => $area_row->get_column('last_seen'),
					present   => $area_row->present ? 1 : 0,
				}
			);
		} ## end while ( my $area_row = $area_rows->next )
	} ## end foreach my $area_field ( _area_address_fields)

	# DHCP leases and reservations, on the server that has them.
	foreach my $dhcp_source ( [ 'InvAreaDhcpLeases', 'lease', 'hostname' ],
		[ 'InvAreaDhcpReservations', 'reservation', 'name' ] )
	{
		my ( $source, $label, $name_column ) = @{$dhcp_source};
		foreach my $dhcp_row ( $schema->resultset($source)
			->search( { %scope, -or => [ $any_of->( 'ip', \%addresses ), $any_of->( 'mac', \%macs ) ] } )
			->all )
		{
			push(
				@rows,
				{
					role        => 'dhcp',
					instance_id => $dhcp_row->instance_id,
					address     => $dhcp_row->ip,
					mac         => defined( $dhcp_row->mac ) ? lc( $dhcp_row->mac ) : undef,
					detail      => join( ' ',
						grep { defined($_) } $dhcp_row->daemon, $label,
						$dhcp_row->get_column($name_column),    $dhcp_row->scope ),
					last_seen => $dhcp_row->get_column('last_seen'),
					present   => $dhcp_row->present ? 1 : 0,
				}
			);
		} ## end foreach my $dhcp_row ( $schema->resultset($source...))
	} ## end foreach my $dhcp_source ( [ 'InvAreaDhcpLeases'...])

	# Who sees it, and the MACs each address is seen with.
	my %seen_macs;
	foreach my $arp_row (
		$arp_rs->search( { %scope, -or => [ $any_of->( 'address', \%addresses ), $any_of->( 'mac', \%macs ) ] } )
		->all )
	{
		next if $is_own->($arp_row);
		my @flags = grep { $arp_row->get_column($_) } qw(permanent router);
		push(
			@rows,
			{
				role        => 'seen_by',
				instance_id => $arp_row->instance_id,
				interface   => $arp_row->interface,
				address     => $arp_row->address,
				mac         => $arp_row->mac,
				detail      => join( ',', @flags ) || undef,
				last_seen   => $arp_row->get_column('last_seen'),
				present     => $arp_row->present ? 1 : 0,
			}
		);
		$seen_macs{ lc( $arp_row->address ) }{ lc( $arp_row->mac ) } = 1
			if defined( $arp_row->address ) && defined( $arp_row->mac ) && $arp_row->present;
	} ## end foreach my $arp_row ( $arp_rs->search( { %scope...}))

	# The bridge ports the MACs are behind, saying when the port is a VM's
	# on that host, or physical, so the MAC is out beyond it.
	if (%macs) {
		my @bridge_rows
			= $schema->resultset('InvAreaBridgeFdb')->search( { %scope, -or => [ $any_of->( 'mac', \%macs ) ] } )->all;
		my @bridge_ids = map { $_->instance_id } @bridge_rows;
		my %vm_of;
		foreach my $vm_row (
			$schema->resultset('InvAreaVirtualMachines')->search(
				{
					%scope,
					instance_id => { -in => \@bridge_ids },
					-or         => [ $any_in_list->( 'mac_addresses', \%macs ) ]
				}
			)->all
			)
		{
			foreach my $vm_mac ( split( /,/, lc( $vm_row->mac_addresses // '' ) ) ) {
				$vm_of{ $vm_row->instance_id . '|' . $vm_mac }
					= 'vm ' . ( $vm_row->kind // 'unknown' ) . '/' . ( $vm_row->name // '' );
			}
		} ## end foreach my $vm_row ( $schema->resultset('InvAreaVirtualMachines'...))
		my %physical;
		foreach my $interface_row ( $schema->resultset('InvAreaNetworkInterfaces')
			->search( { %scope, instance_id => { -in => \@bridge_ids }, kind => 'physical' } )
			->all )
		{
			$physical{ $interface_row->instance_id . '|' . ( $interface_row->name // '' ) } = 1;
		}
		foreach my $bridge_row (@bridge_rows) {
			my $port_key = $bridge_row->instance_id . '|' . ( $bridge_row->port // '' );
			my @details  = ( 'on ' . ( $bridge_row->bridge // '?' ) );
			push( @details, 'vlan ' . $bridge_row->vlan_id ) if defined( $bridge_row->vlan_id );
			push( @details, 'permanent' )                    if $bridge_row->permanent;
			my $vm = $vm_of{ $bridge_row->instance_id . '|' . lc( $bridge_row->mac // '' ) };
			push( @details, $vm )             if defined($vm);
			push( @details, 'physical port' ) if $physical{$port_key};
			push(
				@rows,
				{
					role        => 'bridge_port',
					instance_id => $bridge_row->instance_id,
					interface   => $bridge_row->port,
					mac         => $bridge_row->mac,
					detail      => join( ', ', @details ),
					last_seen   => $bridge_row->get_column('last_seen'),
					present     => $bridge_row->present ? 1 : 0,
				}
			);
		} ## end foreach my $bridge_row (@bridge_rows)

		# The Wi-Fi access points the MACs are clients of, with the SSID of
		# the interface each is joined to.
		my @client_rows
			= $schema->resultset('InvAreaWirelessStations')
			->search( { %scope, -or => [ $any_of->( 'mac', \%macs ) ] } )
			->all;
		my %ssid_of;
		if (@client_rows) {
			my @ap_ids = map { $_->instance_id } @client_rows;
			foreach my $interface_row ( $schema->resultset('InvAreaWirelessInterfaces')
				->search( { instance_id => { -in => \@ap_ids }, present => 1 } )
				->all )
			{
				next if !defined( $interface_row->ssid );
				$ssid_of{ $interface_row->instance_id . '|' . ( $interface_row->name // '' ) } = $interface_row->ssid;
			}
		} ## end if (@client_rows)
		foreach my $client_row (@client_rows) {
			my @details;
			my $ssid = $ssid_of{ $client_row->instance_id . '|' . ( $client_row->interface // '' ) };
			if ( defined($ssid) ) {
				push( @details, 'ssid ' . $ssid );
			}
			if ( defined( $client_row->signal ) ) {
				push( @details, 'signal ' . $client_row->signal . ' dBm' );
			}
			my $detail;
			if (@details) {
				$detail = join( ', ', @details );
			}
			my $present = 0;
			if ( $client_row->present ) {
				$present = 1;
			}
			push(
				@rows,
				{
					role        => 'wifi_client',
					instance_id => $client_row->instance_id,
					interface   => $client_row->interface,
					mac         => $client_row->mac,
					detail      => $detail,
					last_seen   => $client_row->get_column('last_seen'),
					present     => $present,
				}
			);
		} ## end foreach my $client_row (@client_rows)
	} ## end if (%macs)

	# The switch ports of the owners, seers, and bridge ports, from LLDP and
	# CDP. Only a physical bridge port will have any.
	my %port_role_of;
	foreach my $row (@rows) {
		next if $row->{role} ne 'owner' && $row->{role} ne 'seen_by' && $row->{role} ne 'bridge_port';
		next if !defined( $row->{interface} ) || $row->{interface} eq '';
		my $port_key = $row->{instance_id} . '|' . $row->{interface};
		# A instance seeing itself as its own owner only needs the owner port.
		next if ( $port_role_of{$port_key} // '' ) eq 'owner_port';
		$port_role_of{$port_key} = $row->{role} eq 'owner' ? 'owner_port' : 'seer_port';
	}
	if (%port_role_of) {
		my @port_ids = map { ( split( /\|/, $_, 2 ) )[0] } keys(%port_role_of);
		foreach my $neighbor_row ( $schema->resultset('InvAreaNetworkNeighbors')
			->search( { instance_id => { -in => \@port_ids }, present => 1 } )
			->all )
		{
			my $port_role = $port_role_of{ $neighbor_row->instance_id . '|' . ( $neighbor_row->interface // '' ) };
			next if !defined($port_role);
			push(
				@rows,
				{
					role        => $port_role,
					instance_id => $neighbor_row->instance_id,
					interface   => $neighbor_row->interface,
					detail      => join( ' ',
						grep { defined($_) } $neighbor_row->system_name // $neighbor_row->chassis_id,
						$neighbor_row->port_id ),
					last_seen => $neighbor_row->get_column('last_seen'),
					present   => 1,
				}
			);
		} ## end foreach my $neighbor_row ( $schema->resultset('InvAreaNetworkNeighbors'...))
	} ## end if (%port_role_of)

	my %role_rank;
	foreach my $role_index ( 0 .. $#LOCATE_ROLES ) {
		$role_rank{ $LOCATE_ROLES[$role_index] } = $role_index;
	}
	foreach my $row (@rows) {
		$row->{$_} //= undef foreach qw(interface address mac detail last_seen present);
	}
	$result{rows} = [
		sort {
				   $role_rank{ $a->{role} } <=> $role_rank{ $b->{role} }
				|| $a->{instance_id} <=> $b->{instance_id}
				|| ( $a->{interface} // '' ) cmp( $b->{interface} // '' )
				|| ( $a->{address}   // '' ) cmp( $b->{address}   // '' )
		} @rows
	];
	$result{addresses} = [ sort( keys(%addresses) ) ];
	$result{macs}      = [ sort( keys(%macs) ) ];
	$result{unmanaged} = ( grep { $_->{role} eq 'owner' || $_->{role} eq 'guest' } @rows ) ? 0 : 1;
	$result{conflicts} = [
		map  { { address => $_, macs => [ sort( keys( %{ $seen_macs{$_} } ) ) ] } }
		grep { keys( %{ $seen_macs{$_} } ) > 1 } sort( keys(%seen_macs) )
	];

	return \%result;
} ## end sub locate

=head2 unmanaged

Lists what the ARP, NDP, and bridge forwarding tables, and the Wi-Fi
clients, of some instances have that no instance is, the devices on the
network outside DangerNoodle.
A MAC counts as managed if it is on a interface of any instance, or is a
VM's, or if any address it is seen with is a instance's or a OSLVM's.
That is checked against every instance, not only those looked in, so
something a instance the caller can not see owns is still left out.

- instance_ids :: Array ref of the IDs of the instances whose tables to
look in.

Returns a array ref of hash refs, one per MAC, sorted by MAC, of...

- mac :: The MAC.

- addresses :: The addresses the ARP and NDP tables have for it, sorted
and comma separated, or undef if only a bridge or access point has it.

- seen :: Array ref of hash refs of C<instance_id>, C<interface>, the
interface, bridge port, or access point interface, and C<via>, C<arp>,
C<bridge_fdb>, or C<wireless_stations>, sorted.

- first_seen, last_seen :: The earliest C<first_seen> and the latest
C<last_seen> of those rows.

- dhcp :: The daemon and hostname of a DHCP lease for the MAC on any
instance, such as C<kea desk1>, or undef.

    my $devices = $inventory->unmanaged( instance_ids => [ 4, 7 ] );
    # [ { mac => '00:00:5e:00:53:63', addresses => '192.0.2.99', dhcp => undef,
    #     seen => [ { instance_id => 4, interface => 'igb0', via => 'arp' } ], first_seen => '...', last_seen => '...' } ]

=cut

sub unmanaged {
	my ( $self, %opts ) = @_;

	my $schema = $self->{schema};
	my $index  = $self->_fleet_index( {} );
	# Guests count as managed too, VMs by MAC and OSLVMs by address.
	my %guest_macs;
	my $vms = $schema->resultset('InvAreaVirtualMachines')
		->search( { present => 1, mac_addresses => { '!=' => undef } }, { columns => ['mac_addresses'] } );
	while ( my $vm = $vms->next ) {
		$guest_macs{$_} = 1 foreach split( /,/, lc( $vm->mac_addresses ) );
	}
	my %guest_ips;
	my $oslvms = $schema->resultset('InvAreaOslvms')
		->search( { present => 1, ip_addresses => { '!=' => undef } }, { columns => ['ip_addresses'] } );
	while ( my $oslvm = $oslvms->next ) {
		$guest_ips{$_} = 1 foreach split( /,/, lc( $oslvm->ip_addresses ) );
	}
	# So do the addresses and MACs of the area sections with a table of their
	# own, such as a jail's.
	foreach my $area_field ( _area_address_fields() ) {
		my ( $definition, $field, $field_type ) = @{$area_field};
		my $values
			= $schema->resultset( $definition->{source} )
			->search( { present => 1, $field => { '!=' => undef } }, { columns => [$field] } )
			->get_column($field);
		my $into = $field_type eq 'inet' ? \%guest_ips : \%guest_macs;
		$into->{ lc($_) } = 1 foreach $values->all;
	}

	# Each MAC the seers have, with its addresses, where it was seen, and
	# when.
	my %found;
	my $note = sub {
		my ( $row, $interface, $via, $address ) = @_;
		my $mac    = lc( $row->mac );
		my $device = $found{$mac} //= { mac => $mac, addresses => {}, seen => {} };
		$device->{addresses}{ lc($address) } = 1 if defined($address);
		$device->{seen}{ join( '|', $row->instance_id, $interface // '', $via ) } = 1;
		my $first_seen = $row->get_column('first_seen');
		my $last_seen  = $row->get_column('last_seen');
		$device->{first_seen} = $first_seen
			if !defined( $device->{first_seen} ) || $first_seen lt $device->{first_seen};
		$device->{last_seen} = $last_seen if !defined( $device->{last_seen} ) || $last_seen gt $device->{last_seen};
	}; ## end $note = sub
	my %seers    = ( instance_id => { -in => $opts{instance_ids} }, present => 1, mac => { '!=' => undef } );
	my $arp_rows = $schema->resultset('InvAreaArp')->search( \%seers );
	while ( my $arp_row = $arp_rows->next ) {
		$note->( $arp_row, $arp_row->interface, 'arp', $arp_row->address );
	}
	my $fdb_rows = $schema->resultset('InvAreaBridgeFdb')->search( \%seers );
	while ( my $fdb_row = $fdb_rows->next ) {
		$note->( $fdb_row, $fdb_row->port, 'bridge_fdb', undef );
	}
	my $client_rows = $schema->resultset('InvAreaWirelessStations')->search( \%seers );
	while ( my $client_row = $client_rows->next ) {
		$note->( $client_row, $client_row->interface, 'wireless_stations', undef );
	}

	my %lease_of;
	my $leases = $schema->resultset('InvAreaDhcpLeases')->search( { present => 1, mac => { '!=' => undef } } );
	while ( my $lease = $leases->next ) {
		$lease_of{ lc( $lease->mac ) } = join( ' ', grep { defined($_) } $lease->daemon, $lease->hostname );
	}

	my @devices;
	foreach my $mac ( sort( keys(%found) ) ) {
		my $device = $found{$mac};
		next if $index->{macs}{$mac} || $guest_macs{$mac};
		next if grep { $index->{ips}{$_} || $guest_ips{$_} } keys( %{ $device->{addresses} } );
		my @seen;
		foreach my $seen_key ( sort( keys( %{ $device->{seen} } ) ) ) {
			my ( $instance_id, $interface, $via ) = split( /\|/, $seen_key, 3 );
			push( @seen,
				{ instance_id => $instance_id, interface => $interface eq '' ? undef : $interface, via => $via } );
		}
		push(
			@devices,
			{
				mac        => $mac,
				addresses  => join( ',', sort( keys( %{ $device->{addresses} } ) ) ) || undef,
				seen       => \@seen,
				first_seen => $device->{first_seen},
				last_seen  => $device->{last_seen},
				dhcp       => $lease_of{$mac},
			}
		);
	} ## end foreach my $mac ( sort( keys(%found) ) )

	return \@devices;
} ## end sub unmanaged

=head2 dhcp_check

Checks the DHCP servers of some instances against what the ARP and NDP
tables of those instances see on the wire. Each problem found is a row
of one of these checks...

- reservation_mac :: A reserved address is seen with a MAC other than
the reservation's, so the reservation is wrong, or something took the
address by hand.

- reservation_leased :: A reserved address is leased by the same server
to a MAC other than the reservation's.

- static_in_pool :: A address inside a scope's ranges is seen, but no
server has a lease or reservation for it, so a host set it by hand
inside the pool, where it will clash with the next client handed it.

- instance_ids :: Array ref of the IDs of the instances to look in, as
DHCP servers and as seers.

Returns a array ref of hash refs of C<check>, C<instance_id>, the DHCP
server, C<address>, C<mac>, what was seen or leased, C<expected_mac>,
the reservation's, or undef for static_in_pool, C<scope>, and C<seen>,
a sorted array ref of hash refs of C<instance_id> and C<interface> of
the seers, empty for reservation_leased. Sorted by check, then address.

    my $problems = $inventory->dhcp_check( instance_ids => [ 4, 7 ] );
    # [ { check => 'static_in_pool', instance_id => 7, address => '192.0.2.150', mac => '00:00:5e:00:53:70',
    #     expected_mac => undef, scope => '192.0.2.0/24', seen => [ { instance_id => 4, interface => 'igb0' } ] } ]

=cut

sub dhcp_check {
	my ( $self, %opts ) = @_;

	my $schema = $self->{schema};
	my %scope  = ( instance_id => { -in => $opts{instance_ids} }, present => 1 );

	# What is seen on the wire, by address, MAC to the seers, less the
	# entries a host has for its own addresses.
	my $own = $self->own_macs( $opts{instance_ids} );
	my %seen_at;
	my $arp_rows = $schema->resultset('InvAreaArp')->search( { %scope, mac => { '!=' => undef } } );
	while ( my $arp_row = $arp_rows->next ) {
		my $mac = lc( $arp_row->mac );
		next if $own->{ $arp_row->instance_id . '|' . $mac };
		my $seer = { instance_id => $arp_row->instance_id, interface => $arp_row->interface };
		push( @{ $seen_at{ lc( $arp_row->address ) }{$mac} }, $seer );
	}
	my $seers_of = sub {
		my ($seers) = @_;
		return [
			sort {
				$a->{instance_id} <=> $b->{instance_id} || ( $a->{interface} // '' ) cmp( $b->{interface} // '' )
			} @{$seers}
		];
	};

	my @problems;
	my %reserved;
	my %leased;
	my @leases = $schema->resultset('InvAreaDhcpLeases')->search( \%scope )->all;
	foreach my $lease (@leases) {
		$leased{ lc( $lease->ip // '' ) } = 1;
	}
	foreach my $reservation ( $schema->resultset('InvAreaDhcpReservations')->search( \%scope )->all ) {
		next if !defined( $reservation->ip ) || !defined( $reservation->mac );
		my $address  = lc( $reservation->ip );
		my $expected = lc( $reservation->mac );
		$reserved{$address} = 1;
		foreach my $seen_mac ( sort( keys( %{ $seen_at{$address} // {} } ) ) ) {
			next if $seen_mac eq $expected;
			push(
				@problems,
				{
					check        => 'reservation_mac',
					instance_id  => $reservation->instance_id,
					address      => $address,
					mac          => $seen_mac,
					expected_mac => $expected,
					scope        => $reservation->scope,
					seen         => $seers_of->( $seen_at{$address}{$seen_mac} ),
				}
			);
		} ## end foreach my $seen_mac ( sort( keys( %{ $seen_at{...}})))
		foreach my $lease ( grep { $_->instance_id == $reservation->instance_id } @leases ) {
			next if lc( $lease->ip // '' ) ne $address || !defined( $lease->mac ) || lc( $lease->mac ) eq $expected;
			push(
				@problems,
				{
					check        => 'reservation_leased',
					instance_id  => $reservation->instance_id,
					address      => $address,
					mac          => lc( $lease->mac ),
					expected_mac => $expected,
					scope        => $reservation->scope,
					seen         => [],
				}
			);
		} ## end foreach my $lease ( grep { $_->instance_id == $reservation...})
	} ## end foreach my $reservation ( $schema->resultset('InvAreaDhcpReservations'...))

	# Addresses seen inside a pool that nothing leased or reserved.
	foreach my $dhcp_scope ( $schema->resultset('InvAreaDhcpScopes')->search( \%scope )->all ) {
		foreach my $range ( split( /\s*,\s*/, $dhcp_scope->ranges // '' ) ) {
			my ( $first, $last ) = split( /\s*-\s*/, $range, 2 );
			next if !defined($last);
			my $family       = $first =~ /:/ ? Socket::AF_INET6() : Socket::AF_INET();
			my $first_packed = Socket::inet_pton( $family, $first );
			my $last_packed  = Socket::inet_pton( $family, $last );
			next if !defined($first_packed) || !defined($last_packed);
			foreach my $address ( sort( keys(%seen_at) ) ) {
				next if $leased{$address} || $reserved{$address};
				my $packed = Socket::inet_pton( $family, $address );
				next if !defined($packed) || $packed lt $first_packed || $packed gt $last_packed;
				foreach my $seen_mac ( sort( keys( %{ $seen_at{$address} } ) ) ) {
					push(
						@problems,
						{
							check        => 'static_in_pool',
							instance_id  => $dhcp_scope->instance_id,
							address      => $address,
							mac          => $seen_mac,
							expected_mac => undef,
							scope        => $dhcp_scope->subnet,
							seen         => $seers_of->( $seen_at{$address}{$seen_mac} ),
						}
					);
				} ## end foreach my $seen_mac ( sort( keys( %{ $seen_at{...}})))
			} ## end foreach my $address ( sort( keys(%seen_at) ) )
		} ## end foreach my $range ( split( /\s*,\s*/, $dhcp_scope...))
	} ## end foreach my $dhcp_scope ( $schema->resultset('InvAreaDhcpScopes'...))

	return [ sort { $a->{check} cmp $b->{check} || $a->{address} cmp $b->{address} || $a->{mac} cmp $b->{mac} }
			@problems ];
} ## end sub dhcp_check

=head2 neighbor_instance

Returns the ID of the instance a neighbor row is, or undef if it is
none, or more than one could be. Tried in turn, each only counting if
it gives exactly one instance, are its C<chassis_id>, if a MAC, against
the instances' interface MACs, its C<system_name>, with and without its
domain, against their names, see L</dependents>, and its
C<management_addresses> against their addresses. A MAC on more than one
instance, as VRRP's are, counts for none.

- neighbor :: Hash ref of C<chassis_id>, C<chassis_id_type>,
C<system_name>, and C<management_addresses>, as stored.

- cache :: Optional hash ref the fleet wide lookups are kept in.

    my $id = $inventory->neighbor_instance( { chassis_id => '52:54:00:aa:bb:01', chassis_id_type => 'mac' } );    # 7

=cut

sub neighbor_instance {
	my ( $self, $neighbor, $cache ) = @_;

	my $index = $self->_fleet_index( $cache // {} );
	my $one   = sub {
		my ( $kind, @keys ) = @_;
		my %ids = map { $_ => 1 } map { @{ $index->{$kind}{$_} // [] } } grep { defined($_) } @keys;
		return ( keys(%ids) == 1 ) ? ( keys(%ids) )[0] : undef;
	};
	if ( ( $neighbor->{chassis_id_type} // '' ) eq 'mac' && defined( $neighbor->{chassis_id} ) ) {
		my $id = $one->( 'macs', lc( $neighbor->{chassis_id} ) );
		return $id if defined($id);
	}
	if ( defined( $neighbor->{system_name} ) ) {
		( my $name  = lc( $neighbor->{system_name} ) ) =~ s/\.\z//;
		( my $short = $name )                          =~ s/\..*\z//;
		my $id = $one->( 'names', $name ) // $one->( 'names', $short );
		return $id if defined($id);
	}
	my @addresses = map { lc($_) } split( /,/, $neighbor->{management_addresses} // '' );

	return @addresses ? $one->( 'ips', @addresses ) : undef;
} ## end sub neighbor_instance

=head2 neighbors

Returns a array ref of the present neighbors of a instance, sorted by
interface, each a hash ref of C<interface>, C<protocol>,
C<system_name>, C<chassis_id>, C<port_id>, C<port_description>,
C<vlan_id>, and C<linked>, the full name of the instance it is, see
L</neighbor_instance>, or undef. Takes the instance ID and optionally a
cache hash ref.

    my $neighbors = $inventory->neighbors(4);
    # [ { interface => 'eth0', system_name => 'core-sw1', port_id => 'Ethernet12', vlan_id => 100, linked => undef, ... } ]

=cut

sub neighbors {
	my ( $self, $instance_id, $cache ) = @_;

	$cache //= {};
	my @neighbors;
	foreach my $neighbor ( grep { $_->{instance_id} == $instance_id } @{ $self->_fleet_neighbors($cache) } ) {
		push(
			@neighbors,
			{
				(
					map { $_ => $neighbor->{$_} }
						qw(interface protocol system_name chassis_id port_id port_description vlan_id)
				),
				linked => $self->linked_name( $neighbor, $instance_id, $cache ),
			}
		);
	} ## end foreach my $neighbor ( grep { $_->{instance_id}...})

	return [ sort { $a->{interface} cmp $b->{interface} || ( $a->{port_id} // '' ) cmp( $b->{port_id} // '' ) }
			@neighbors ];
} ## end sub neighbors

=head2 linked_name

Returns the full name of the instance a neighbor row is, see
L</neighbor_instance>, or undef if it is none, or is the instance that
heard it.

- neighbor :: Hash ref of the neighbor columns, as stored.

- instance_id :: The ID of the instance that heard it.

- cache :: Optional hash ref the fleet wide lookups are kept in.

    $inventory->linked_name( $row, 4 );    # 'www:web:nas'

=cut

sub linked_name {
	my ( $self, $neighbor, $instance_id, $cache ) = @_;

	$cache //= {};
	my $heard = $self->neighbor_instance( $neighbor, $cache );
	return undef if !defined($heard) || $heard == ( $instance_id // -1 );

	return $self->_fleet_names($cache)->{$heard}{full_name};
}

# _fleet_index
#
# Indexes every instance's interface MACs, names, and addresses, for
# matching neighbors to instances.
#
# Args...
#   - cache :: Hash ref to keep it in, under fleet_index.
#
# Returns a hash ref of macs, names, and ips, each a hash ref of the
# lower cased value to a array ref of the instance IDs with it.
#
# Example...
#   my $index = $self->_fleet_index($cache);
#   # { macs => { '52:54:00:aa:bb:01' => [7] }, names => { 'web-01' => [7] }, ips => { '192.0.2.10' => [7] } }
sub _fleet_index {
	my ( $self, $cache ) = @_;

	return $cache->{fleet_index} if defined( $cache->{fleet_index} );
	my %index = ( macs => {}, names => {}, ips => {} );
	my $add   = sub {
		my ( $kind, $value, $id ) = @_;
		return if !defined($value) || $value eq '';
		my $ids = $index{$kind}{$value} //= [];
		push( @{$ids}, $id ) if !grep { $_ == $id } @{$ids};
	};
	foreach my $instance ( values( %{ $self->_fleet_names($cache) } ) ) {
		$add->( 'names', $_, $instance->{id} ) foreach @{ $instance->{names} };
		$add->( 'ips',   $_, $instance->{id} ) foreach @{ $instance->{ips} };
	}
	my $interfaces = $self->{schema}->resultset('InvAreaNetworkInterfaces')
		->search( { present => 1, mac => { '!=' => undef } }, { columns => [ 'instance_id', 'mac' ] } );
	while ( my $interface = $interfaces->next ) {
		$add->( 'macs', lc( $interface->mac ), $interface->instance_id );
	}
	$cache->{fleet_index} = \%index;

	return \%index;
} ## end sub _fleet_index

# _fleet_neighbors
#
# Loads every instance's present neighbors, for linking instances.
#
# Args...
#   - cache :: Hash ref to keep it in, under fleet_neighbors.
#
# Returns a array ref of hash refs of instance_id and the neighbor
# columns.
#
# Example...
#   my $neighbors = $self->_fleet_neighbors($cache);
#   # [ { instance_id => 4, interface => 'eth0', chassis_id => '52:54:00:aa:bb:01', chassis_id_type => 'mac', ... } ]
sub _fleet_neighbors {
	my ( $self, $cache ) = @_;

	return $cache->{fleet_neighbors} if defined( $cache->{fleet_neighbors} );
	my @columns
		= qw(instance_id interface protocol chassis_id chassis_id_type system_name port_id port_description vlan_id
		management_addresses);
	my $rows
		= $self->{schema}->resultset('InvAreaNetworkNeighbors')->search( { present => 1 }, { columns => \@columns } );
	my @neighbors;
	while ( my $row = $rows->next ) {
		push( @neighbors, { map { $_ => $row->get_column($_) } @columns } );
	}
	$cache->{fleet_neighbors} = \@neighbors;

	return \@neighbors;
} ## end sub _fleet_neighbors

# _fleet_names
#
# Loads what every instance is called and its addresses, for matching
# mount sources and share clients to instances.
#
# Args...
#   - cache :: Hash ref to keep it in, under fleet_names.
#
# Returns a hash ref of instance IDs to hash refs of id, full_name,
# host_instance_id, host_kind, host_guest_name, names, a array ref of
# its instance name, poll hostname, and inventory hostname, lower cased,
# each with and without its domain, and ips, a array ref of its present
# addresses, lower cased.
#
# Example...
#   my $fleet = $self->_fleet_names($cache);
#   # { 4 => { id => 4, full_name => 'www:web:web-01', names => [ 'web-01', 'web-01.example.org' ], ips => ['192.0.2.10'], ... } }
sub _fleet_names {
	my ( $self, $cache ) = @_;

	return $cache->{fleet_names} if defined( $cache->{fleet_names} );
	my $schema = $self->{schema};
	my %fleet;
	my $rows = $schema->resultset('Instance')->search( {}, { prefetch => [ 'slug', 'group' ] } );
	while ( my $row = $rows->next ) {
		$fleet{ $row->id } = {
			id               => $row->id,
			full_name        => $row->slug->name . ':' . $row->group->name . ':' . $row->name,
			host_instance_id => $row->host_instance_id,
			host_kind        => $row->host_kind,
			host_guest_name  => $row->host_guest_name,
			names            => [ $row->name, $row->hostname ],
			ips              => [],
		};
	} ## end while ( my $row = $rows->next )
	my $systems = $schema->resultset('InvAreaSystem')->search( {}, { columns => [ 'instance_id', 'hostname' ] } );
	while ( my $system = $systems->next ) {
		next if !defined( $fleet{ $system->instance_id } );
		push( @{ $fleet{ $system->instance_id }{names} }, $system->hostname );
	}
	my $addresses
		= $schema->resultset('InvAreaIpAddresses')
		->search( { present => 1 }, { columns => [ 'instance_id', 'address' ] } );
	while ( my $address = $addresses->next ) {
		next if !defined( $fleet{ $address->instance_id } );
		push( @{ $fleet{ $address->instance_id }{ips} }, lc( $address->address ) );
	}
	foreach my $instance ( values(%fleet) ) {
		my %names;
		foreach my $name ( @{ $instance->{names} } ) {
			next if !defined($name) || $name eq '';
			$name = lc($name);
			$name =~ s/\.\z//;
			$names{$name} = 1;
			my $short = $name;
			$short =~ s/\..*\z//;
			$names{$short} = 1;
		}
		$instance->{names} = [ sort( keys(%names) ) ];
	} ## end foreach my $instance ( values(%fleet) )
	$cache->{fleet_names} = \%fleet;

	return \%fleet;
} ## end sub _fleet_names

# _fleet_uses
#
# Loads the nameservers, time servers, and gateways every instance uses,
# for finding those relying on a instance it does not serve files to.
# Loopback and link local addresses are left out, as they name no other
# instance.
#
# Args...
#   - cache :: Hash ref to keep it in, under fleet_uses.
#
# Returns a array ref of hash refs of instance_id, host, the address or
# name used, lower cased, without a trailing dot or a zone, and via, how
# it is used, such as "nameserver 192.0.2.53, 1 of 2", "nameserver
# 192.0.2.53, its only one", "ntp server ntp1.example.org", or "routes
# default via 192.0.2.1 on eth0".
#
# Example...
#   my $uses = $self->_fleet_uses($cache);
#   # [ { instance_id => 7, host => '192.0.2.53', via => 'nameserver 192.0.2.53, 1 of 2' } ]
sub _fleet_uses {
	my ( $self, $cache ) = @_;

	return $cache->{fleet_uses} if defined( $cache->{fleet_uses} );
	my $schema = $self->{schema};
	my $usable = sub {
		my ($host) = @_;
		return undef if !defined($host);
		$host = lc($host);
		$host                                =~ s/%.*\z//;
		$host                                =~ s/\.\z//;
		return undef if $host eq '' || $host =~ /\A(?:127\.|169\.254\.|::1\z|fe[89ab][0-9a-f]:)/;
		return $host;
	};
	my @uses;

	my %nameservers;
	my $dns = $schema->resultset('InvAreaDnsServers')->search( { present => 1 },
		{ columns => [qw(instance_id address position)], order_by => [ 'instance_id', 'position' ] } );
	while ( my $row = $dns->next ) {
		push( @{ $nameservers{ $row->instance_id } }, $row->address );
	}
	foreach my $instance_id ( keys(%nameservers) ) {
		my $total    = scalar( @{ $nameservers{$instance_id} } );
		my $position = 0;
		foreach my $address ( @{ $nameservers{$instance_id} } ) {
			$position++;
			my $host = $usable->($address) // next;
			my $how  = ( $total == 1 ) ? 'its only one' : $position . ' of ' . $total;
			push( @uses,
				{ instance_id => $instance_id, host => $host, via => 'nameserver ' . $address . ', ' . $how } );
		}
	} ## end foreach my $instance_id ( keys(%nameservers) )

	my $time = $schema->resultset('InvAreaTimeServers')
		->search( { present => 1 }, { columns => [qw(instance_id name kind)] } );
	while ( my $row = $time->next ) {
		my $host = $usable->( $row->name ) // next;
		push(
			@uses,
			{
				instance_id => $row->instance_id,
				host        => $host,
				via         => 'ntp ' . ( $row->kind // 'server' ) . ' ' . $row->name,
			}
		);
	} ## end while ( my $row = $time->next )

	my $routes = $schema->resultset('InvAreaRoutes')->search( { present => 1, gateway => { '!=' => undef } },
		{ columns => [qw(instance_id destination gateway interface)] } );
	while ( my $row = $routes->next ) {
		my $host = $usable->( $row->gateway ) // next;
		my $via  = 'routes ' . ( $row->destination // '?' ) . ' via ' . $row->gateway;
		$via .= ' on ' . $row->interface if defined( $row->interface );
		push( @uses, { instance_id => $row->instance_id, host => $host, via => $via } );
	}
	$cache->{fleet_uses} = \@uses;

	return \@uses;
} ## end sub _fleet_uses

# _iscsi_initiators
#
# Loads every iSCSI session in the fleet, the initiator side.
#
# Args...
#   - cache :: Hash ref to keep it in, under iscsi_initiators.
#
# Returns a array ref of hash refs of instance_id, target, the IQN lower
# cased, and initiator, lower cased, undef if not known.
#
# Example...
#   my $sessions = $self->_iscsi_initiators($cache);
#   # [ { instance_id => 7, target => 'iqn.2012-06.org.example:tank', initiator => 'iqn.1994-09.org.freebsd:db1' } ]
sub _iscsi_initiators {
	my ( $self, $cache ) = @_;

	return $cache->{iscsi_initiators} if defined( $cache->{iscsi_initiators} );
	my @sessions;
	my $rows = $self->{schema}->resultset('InvAreaIscsiSessions')
		->search( { present => 1 }, { columns => [qw(instance_id target initiator)] } );
	while ( my $row = $rows->next ) {
		next if !defined( $row->target );
		push(
			@sessions,
			{
				instance_id => $row->instance_id,
				target      => lc( $row->target ),
				initiator   => ( defined( $row->initiator ) ? lc( $row->initiator ) : undef ),
			}
		);
	} ## end while ( my $row = $rows->next )
	$cache->{iscsi_initiators} = \@sessions;

	return \@sessions;
} ## end sub _iscsi_initiators

# _network_mounts
#
# Loads every mounted or configured network filesystem in the fleet,
# and the CMDB mounts vars naming one.
#
# Args...
#   - cache :: Hash ref to keep it in, under network_mounts.
#
# Returns a array ref of hash refs of instance_id, how, "mounts" for a
# mounted filesystem, "fstab" for an fstab entry, or "CMDB mount of" for
# a mounts var, fstype, source, mountpoint, and host, from source_host,
# only those with a host.
#
# Example...
#   my $mounts = $self->_network_mounts($cache);
#   # [ { instance_id => 7, how => 'mounts', fstype => 'nfs', source => 'nas:/export/srv', mountpoint => '/srv', host => 'nas' } ]
sub _network_mounts {
	my ( $self, $cache ) = @_;

	return $cache->{network_mounts} if defined( $cache->{network_mounts} );
	my $schema = $self->{schema};
	my @mounts;
	my $filesystems = $schema->resultset('InvAreaFilesystems')
		->search( { present => 1 }, { columns => [qw(instance_id source fstype mountpoint)] } );
	while ( my $row = $filesystems->next ) {
		my $host = source_host( $row->source );
		next if !defined($host);
		push(
			@mounts,
			{
				instance_id => $row->instance_id,
				how         => 'mounts',
				fstype      => $row->fstype // '?',
				source      => $row->source,
				mountpoint  => $row->mountpoint // '?',
				host        => $host,
			}
		);
	} ## end while ( my $row = $filesystems->next )
	my $fstab = $schema->resultset('InvAreaFstab')
		->search( { present => 1, kind => 'mount' }, { columns => [qw(instance_id device fstype mountpoint)] } );
	while ( my $row = $fstab->next ) {
		my $host = source_host( $row->device );
		next if !defined($host);
		push(
			@mounts,
			{
				instance_id => $row->instance_id,
				how         => 'fstab',
				fstype      => $row->fstype // '?',
				source      => $row->device,
				mountpoint  => $row->mountpoint // '?',
				host        => $host,
			}
		);
	} ## end while ( my $row = $fstab->next )
	my $cmdb = $schema->resultset('CmdbSystem')
		->search( { instance_id => { '!=' => undef } }, { columns => [ 'instance_id', 'vars' ] } );
	while ( my $row = $cmdb->next ) {
		my $vars = $row->vars;
		next if ref($vars) ne 'HASH' || ref( $vars->{mounts} ) ne 'HASH' || ref( $vars->{mounts}{mounts} ) ne 'HASH';
		foreach my $mountpoint ( sort( keys( %{ $vars->{mounts}{mounts} } ) ) ) {
			my $entry = $vars->{mounts}{mounts}{$mountpoint};
			next if ref($entry) ne 'HASH' || ( $entry->{state} // '' ) eq 'absent';
			my $host = source_host( $entry->{device} );
			next if !defined($host);
			push(
				@mounts,
				{
					instance_id => $row->instance_id,
					how         => 'CMDB mount of',
					fstype      => $entry->{fstype} // '?',
					source      => $entry->{device},
					mountpoint  => $mountpoint,
					host        => $host,
				}
			);
		} ## end foreach my $mountpoint ( sort( keys( %{ $vars->...})))
	} ## end while ( my $row = $cmdb->next )
	$cache->{network_mounts} = \@mounts;

	return \@mounts;
} ## end sub _network_mounts

=head2 types

Returns a sorted list of the type names. Given the schema, the area
sections any instance has rows of are included, see L</AREAS>.

    my @types = types();           # ('agent_settings', 'audit', ...)
    my @all   = types($schema);    # (..., 'packages', 'poudriere_jails', ...)

=cut

sub types {
	my ($schema) = @_;

	# system, one row a instance, is not a type of rows
	my @types = grep { !$TYPES{$_}{single} } keys(%TYPES);
	if ( defined($schema) ) {
		push( @types,
			$schema->resultset('InventoryAreaRow')
				->search( {}, { columns => ['section'], distinct => 1 } )
				->get_column('section')
				->all );
	}

	@types = sort(@types);

	return @types;
} ## end sub types

=head2 is_area_section

Returns 1 if a name could be a area section, see L</AREAS>, else 0. It
is lower case letters, digits, and C<_>, starting with a letter, at
most 63 long, has a C<_> after its first letter, and is not C<system>
or a type of C<%TYPES>. Whether any instance has rows of it is not
checked, see L</types> for that.

    is_area_section('poudriere_jails');    # 1
    is_area_section('block_devices');      # 0

=cut

sub is_area_section {
	my ($name) = @_;

	return 0 if !defined($name) || ref($name) || length($name) > 63;
	return 0 if $name !~ /\A[a-z][a-z0-9_]*_[a-z0-9_]+\z/;
	return 0 if $name eq 'system' || exists( $TYPES{$name} );

	return 1;
}

=head2 scope

Returns a hash ref of the extra search conditions that keep a type to
its own rows, for the types with a host and OSLVM split, packages,
vulnerabilities, holds, repos, services, listening, users, groups, and
fstab, whose host rows share a table with those inside OSLVMs, and for
area sections, which share one table. Empty for every other type.

    scope('packages');           # { oslvm => undef }
    scope('oslvm_packages');     # { oslvm => { '!=' => undef } }
    scope('poudriere_jails');    # { section => 'poudriere_jails' }
    scope('cpus');               # {}

=cut

sub scope {
	my ($type) = @_;

	return { section => $type } if is_area_section($type);
	if ( !defined($type) || !exists( $TYPES{$type} ) ) {
		return {};
	}
	return { oslvm => undef }             if $TYPES{$type}{host};
	return { oslvm => { '!=' => undef } } if $TYPES{$type}{oslvm};

	return {};
} ## end sub scope

=head2 where_fields

Returns a hash ref of the fields of a type C<--where> may filter on, to
the type's field type, str, bigint, boolean, and so on, plus C<time> for
timestamps. Every
type has C<first_seen> and C<last_seen>, the device types also C<key>
and C<removed_at>, and the C<oslvm_> types C<oslvm>. Fields holding a
hash, such as a service's C<vars>, are left out, as they cannot be
filtered on. Undef for an unknown type.

An area section, see L</AREAS>, has only C<key>, C<first_seen>,
C<last_seen>, and C<removed_at> here, as its rows' fields are not known
ahead, but L</where_condition> takes any other field as one of its rows'.

    where_fields('listening')->{port};    # 'bigint'

=cut

sub where_fields {
	my ($type) = @_;

	return undef if !defined($type);
	if ( ( $TYPES{$type} // {} )->{single} ) {
		return { %{ $TYPES{$type}{fields} }, map { $_ => 'time' } qw(first_seen last_seen collected_at) };
	}
	if ( is_area_section($type) ) {
		return { key => 'text', map { $_ => 'time' } qw(first_seen last_seen removed_at) };
	}
	return undef if !exists( $TYPES{$type} );

	my %fields = %{ $TYPES{$type}{fields} };
	foreach my $field ( keys(%fields) ) {
		delete( $fields{$field} ) if $fields{$field} eq 'hash' || $fields{$field} eq 'json';
	}

	return { %fields, key => 'text', map { $_ => 'time' } qw(first_seen last_seen removed_at) };
} ## end sub where_fields

=head2 match_sql

Returns the SQL for a column as the lower case text that find and
C<--where> match a value against, by its field type: C<host()> for
C<inet>, which leaves out the prefix length, the column as text for
C<cidr> and C<macaddr>, which print lower case, and C<lower()> for the
rest. The find indexes are on the same, see
L<Monitoring::Sneck::DangerNoodle::InventoryTables>. The column goes in
as given, so it must be safe in SQL.

    match_sql( 'address', 'inet' );    # 'host(address)'
    match_sql( 'serial',  'str' );     # 'lower(serial)'

=cut

sub match_sql {
	my ( $column, $field_type ) = @_;

	return 'host(' . $column . ')'     if $field_type eq 'inet';
	return 'text(' . $column . ')'     if $field_type eq 'cidr';
	return '( ' . $column . '::text )' if $field_type eq 'macaddr';

	return 'lower(' . $column . ')';
}

=head2 parse_where

Parses a C<--where> filter, a field, an operator, and a value, such as
C<shell!=/bin/sh>. The field is lower case letters, digits, and C<_>,
starting with a letter, optionally after C<data.> for the row fields of
an area section, see L</where_condition>, and the operator the first of C<!!=>, C<!=>, C<E<gt>=>, C<E<lt>E<lt>=>,
C<E<lt>=>, C<=>, C<E<gt>>, or C<E<lt>> after it, so the value may hold any of them.
Returns a hash ref of C<field>, C<op>, and C<value>. Dies if it cannot
be read.

    parse_where('options=/maproot=0/');    # { field => 'options', op => '=', value => '/maproot=0/' }
    parse_where('data.key=builder');       # { field => 'data.key', op => '=', value => 'builder' }

=cut

sub parse_where {
	my ($where) = @_;

	if (  !defined($where)
		|| ref($where)
		|| $where !~ /\A((?:data\.)?[a-z][a-z0-9_]*)(!!=|!=|>=|<<=|<=|=|>|<)(.*)\z/s )
	{
		die(      'where "'
				. ( $where // '' )
				. '" is not a field, then one of =, !=, !!=, >, >=, <, <=, or <<=, then a value'
				. "\n" );
	}

	return { field => $1, op => $2, value => $3 };
} ## end sub parse_where

=head2 where_condition

Turns a C<--where> filter into a search condition for a type's rows.
Dies saying why if the field is not one of the type's, see
L</where_fields>, or the value does not suit it.

Takes the type and the filter, a string as for L</parse_where>.
Returns a SQL::Abstract literal, a ref to an array ref of the SQL and its
bind values.

The operators:

- = :: Matches. A plain value is an exact match ignoring case, one with
C<*> or C<?> a glob over the whole field, and C</re/> a case insensitive
PostgreSQL regex. An empty value matches unset or empty.

- != :: Does not match, unset rows included.

- !!= :: Does not match and is set. An empty value is set and not empty.

- E<gt>, E<gt>=, E<lt>, E<lt>= :: Compares, as numbers for numbers, as
times for C<first_seen> and the like, as addresses for IP addresses,
networks, and MACs, so C<10.0.0.9> sorts before C<10.0.0.10>, else as
text. Not for globs, regexes, or true or false fields.

- E<lt>E<lt>= :: For IP addresses and networks, is in the network
given, such as C<< address<<=192.0.2.0/24 >>.

Numbers must be whole numbers, other than Wi-Fi signals, bitrates,
and power, which may be negative or have a fraction, such as
C<signal<-70>. True or false fields must be C<1>, C<0>,
C<true>, C<false>, C<yes>, or C<no>, and times only take the comparison
operators. A IP address, network, or MAC compared with E<gt> and the
like, or a network given to E<lt>E<lt>=, must be a valid one. Matched
with C<=>, they are matched as the text they print as, a IP address
without its prefix length, so C<address=192.0.2.*> works.

For an area section, see L</AREAS>, a field other than C<key>,
C<first_seen>, C<last_seen>, and C<removed_at> is that field of its
rows, compared as text, such as C<true> for true, and as a number when
the value given is one and a comparison operator is used. A field a row
does not have is unset. A field after C<data.> is always that field of
its rows, so C<data.key> is a row's own C<key> field, not the row's key.
C<data.> is refused for any other type.

    where_condition( 'poudriere_jails', 'version>=14' );
    where_condition( 'poudriere_jails', 'data.last_seen=2026-10-01' );

    where_condition( 'users', 'shell!=/bin/sh' );
    # \[ '( shell IS NULL OR NOT ( lower(shell) = lower(?) ) )', '/bin/sh' ]

=cut

sub where_condition {
	my ( $type, $where ) = @_;

	my $parsed = parse_where($where);
	my $fields = where_fields($type) // die( 'unknown inventory type "' . ( $type // '' ) . '"' . "\n" );
	my ( $field, $op, $value ) = @{$parsed}{qw(field op value)};
	# data. always means a field of a area section's rows, even key and
	# the like, which are otherwise the row's own.
	my $data_prefixed = $field =~ s/\Adata\.//;
	if ( $data_prefixed && !is_area_section($type) ) {
		die(      'where field "data.'
				. $field
				. '": data. is only for the row fields of area sections, and '
				. $type
				. ' is a inventory type'
				. "\n" );
	}
	my $kind = $data_prefixed ? undef : $fields->{$field};
	# Any other field of a area section is one of its rows' data, as text.
	# The field is only lower case letters, digits, and _, from
	# parse_where, so is safe in the SQL.
	my $column = $field;
	if ( !defined($kind) && is_area_section($type) ) {
		$kind   = 'data';
		$column = q{( data->>'} . $field . q{' )};
	}
	if ( !defined($kind) ) {
		die(      'where field "'
				. $field
				. '" is not one of '
				. $type
				. '\'s, which are '
				. join( ', ', sort( keys( %{$fields} ) ) )
				. "\n" );
	}
	my $refuse  = sub { die( 'where "' . $where . '": ' . $_[0] . "\n" ) };
	my $compare = $op   =~ /\A[<>]=?\z/;
	my $network = $kind =~ /\A(?:inet|cidr|macaddr)\z/;

	if ( $op eq '<<=' ) {
		$refuse->( $field . ' is not a IP address or network, so can not be used with <<=' )
			if $kind ne 'inet' && $kind ne 'cidr';
		my $network_value = _clean_value( $value, 'cidr' )
			// $refuse->('not a network, such as 192.0.2.0/24, with its host bits zero');
		return \[ $column . ' <<= ?::cidr', $network_value ];
	}

	# Whether a field has a value, for the empty value and !=.
	my $typed    = $network || $kind =~ /\A(?:bigint|double precision|boolean|time)\z/;
	my $is_set   = $typed ? $column . ' IS NOT NULL' : "( $column IS NOT NULL AND $column <> '' )";
	my $is_unset = $typed ? $column . ' IS NULL'     : "( $column IS NULL OR $column = '' )";
	if ( $value eq '' ) {
		$refuse->('a empty value can only be used with =, !=, or !!=') if $compare;
		return \[$is_unset]                                            if $op eq '=';
		return \[$is_set];
	}

	# Compared as addresses, matched as the text they print as.
	if ( $network && $compare ) {
		my $address = _clean_value( $value, $kind )
			// $refuse->( $field . ' is a ' . $kind . ', so the value must be one' );
		return \[ $column . ' ' . $op . ' ?::' . $kind, $address ];
	}
	my $text_column = $network ? match_sql( $column, $kind ) : $column;

	my ( $match, @bind );
	if ( $kind eq 'time' ) {
		$refuse->( $field . ' is a time, so can only be compared with >, >=, <, or <=' ) if !$compare;
		$refuse->('not a time, such as 2026-10-01 or 2026-10-01T12:00:00Z')
			if $value !~ /\A\d{4}-\d\d-\d\d(?:[ T][\d:.]+(?:Z|[+\-]\d\d(?::?\d\d)?)?)?\z/;
		return \[ $column . ' ' . $op . ' ?::timestamptz', $value ];
	}
	# A row's data field compared with a number is compared as a number,
	# rows where it is not one never matching. The regex has {0,1}, not ?,
	# so it is not taken as a placeholder.
	if ( $kind eq 'data' && $compare && $value =~ /\A-?\d{1,18}(?:\.\d{1,18})?\z/ ) {
		my $is_number = $column . q{ ~ '^-{0,1}[0-9]+([.][0-9]+){0,1}$'};
		return \[ 'CASE WHEN ' . $is_number . ' THEN ' . $column . '::numeric END ' . $op . ' ?::numeric', $value ];
	}
	if ( $kind eq 'bigint' ) {
		$refuse->( $field . ' is a number, so the value must be a whole number' ) if $value !~ /\A-?\d{1,18}\z/;
		return \[ $column . ' ' . $op . ' ?', $value ]                            if $compare;
		( $match, @bind ) = ( $column . ' = ?', $value );
	} elsif ( $kind eq 'double precision' ) {
		$refuse->( $field . ' is a number, so the value must be one, such as -60 or 6.5' )
			if $value !~ /\A-?\d{1,15}(?:\.\d{1,6})?\z/;
		return \[ $column . ' ' . $op . ' ?', $value ] if $compare;
		( $match, @bind ) = ( $column . ' = ?', $value );
	} elsif ( $kind eq 'boolean' ) {
		$refuse->( $field . ' is true or false, so can not be compared with >, >=, <, or <=' ) if $compare;
		if ( $value !~ /\A(?:(1|true|yes)|0|false|no)\z/i ) {
			$refuse->( $field . ' is true or false, so the value must be 1, 0, true, false, yes, or no' );
		}
		( $match, @bind ) = ( $column . ' = ?', ( defined($1) ? 1 : 0 ) );
	} elsif ( length($value) >= 2 && $value =~ m{\A/(.*)/\z}s ) {
		$refuse->('a regex can only be used with =, !=, or !!=') if $compare;
		( $match, @bind ) = ( $text_column . ' ~* ?', $1 );
	} elsif ( $value =~ /[*?]/ ) {
		$refuse->('a glob can only be used with =, !=, or !!=') if $compare;
		( my $like = $value ) =~ s/([\\%_])/\\$1/g;
		$like =~ tr/*?/%_/;
		( $match, @bind ) = ( $text_column . ' ILIKE ?', $like );
	} else {
		return \[ $column . ' ' . $op . ' ?', $value ] if $compare;
		my $match_column = $network ? $text_column : 'lower(' . $column . ')';
		# a address written another way, such as a MAC with dashes, as stored
		my $match_value = $network ? ( _clean_value( $value, $kind ) // $value ) : $value;
		( $match, @bind ) = ( $match_column . ' = lower(?)', $match_value );
	}

	return \[ $match, @bind ] if $op eq '=';
	return \[ "( $column IS NULL OR NOT ( $match ) )", @bind ] if $op eq '!=';

	return \[ "( $column IS NOT NULL AND NOT ( $match ) )", @bind ];
} ## end sub where_condition

=head2 source_of

Returns the result class name of an inventory type, C<InvAreaSystem>
for C<system>, C<InventoryAreaRow> for anything L</is_area_section> takes,
or undef if it is not a type.

    source_of('cpus');               # 'InvAreaCpus'
    source_of('poudriere_jails');    # 'InventoryAreaRow'

=cut

sub source_of {
	my ($type) = @_;

	return undef                 if !defined($type);
	return $TYPES{$type}{source} if exists( $TYPES{$type} );
	return 'InventoryAreaRow'    if is_area_section($type);

	return undef;
}

=head2 parse_iwhere

Parses a C<--iwhere> filter, an inventory type, C<=>, then a C<--where>
filter on it, such as C<< block_devices=size>=1000000000000 >>. A leading
C<!> means instances with no row of that type passing it. The type is
everything before the first C<=>. Returns a hash ref of C<negate>, 1 or
0, C<type>, and C<filter>. Dies if it cannot be read, the type is not
one, or the filter is not usable, see L</where_condition>.
An area section is taken by its name alone, see L</is_area_section>, as
no instance may have sent it yet, such as for a template made ahead.

    parse_iwhere('!services=name=nginx');    # { negate => 1, type => 'services', filter => 'name=nginx' }

=cut

sub parse_iwhere {
	my ($iwhere) = @_;

	if ( !defined($iwhere) || ref($iwhere) || $iwhere !~ /\A(!?)([a-z][a-z0-9_]*)=(.+)\z/s ) {
		die(      'iwhere "'
				. ( $iwhere // '' )
				. '" is not a inventory type, =, then a filter such as size>=1000000000000, '
				. 'with a leading ! for none matching'
				. "\n" );
	}
	my %parsed = ( negate => ( $1 eq '!' ? 1 : 0 ), type => $2, filter => $3 );
	if ( !defined( source_of( $parsed{type} ) ) ) {
		die(      'iwhere "'
				. $iwhere
				. '": unknown inventory type "'
				. $parsed{type}
				. '", must be one of: '
				. join( ', ', 'system', types() )
				. "\n" );
	}
	where_condition( $parsed{type}, $parsed{filter} );

	return \%parsed;
} ## end sub parse_iwhere

=head2 validate_iwheres

Checks an array ref of C<--iwhere> filters, see L</parse_iwhere>. Undef
or empty is fine. Returns 1, or dies listing what is wrong.

    validate_iwheres( [ 'block_devices=size>=1000000000000', '!services=name=nginx' ] );

=cut

sub validate_iwheres {
	my ($iwheres) = @_;

	return 1                                            if !defined($iwheres);
	die( '"iwhere" must be a array of filters' . "\n" ) if ref($iwheres) ne 'ARRAY';
	my @errors;
	foreach my $iwhere ( @{$iwheres} ) {
		eval { parse_iwhere($iwhere) };
		if ($EVAL_ERROR) {
			( my $error = $EVAL_ERROR ) =~ s/\s+\z//;
			push( @errors, $error );
		}
	}
	die( join( "\n", @errors ) . "\n" ) if defined( $errors[0] );

	return 1;
} ## end sub validate_iwheres

=head2 iwhere_ids

Finds the instances matching every C<--iwhere> filter given. Filters on
the same type with the same negation must all match one row, so
C<listening=port=5432> and C<listening=commands=postgres> means
postgres on 5432. With C<!>, the instance has no such row, so one that
has sent no inventory matches. Rows no longer present do not count.

Takes the schema and an array ref of filters. Returns undef if none were
given, meaning every instance, else a hash ref of the matching
instance IDs to 1. Dies if a filter is bad.

    my $ids = iwhere_ids( $schema, ['block_devices=size>=1000000000000'] );    # { 3 => 1, 7 => 1 }

=cut

sub iwhere_ids {
	my ( $schema, $iwheres ) = @_;

	return undef if !defined($iwheres) || !defined( $iwheres->[0] );
	validate_iwheres($iwheres);

	my %groups;
	foreach my $iwhere ( @{$iwheres} ) {
		my $parsed = parse_iwhere($iwhere);
		push( @{ $groups{ $parsed->{negate} . ' ' . $parsed->{type} } }, $parsed->{filter} );
	}

	my %ids = map { $_ => 1 } $schema->resultset('Instance')->get_column('id')->all;
	foreach my $group ( sort( keys(%groups) ) ) {
		my ( $negate, $type ) = split( / /, $group, 2 );
		my %search = %{ scope($type) };
		$search{present} = 1 if $type ne 'system';
		$search{-and} = [ map { where_condition( $type, $_ ) } @{ $groups{$group} } ];
		my %found = map { $_ => 1 }
			$schema->resultset( source_of($type) )->search( \%search )->get_column('instance_id')->all;
		foreach my $id ( keys(%ids) ) {
			delete( $ids{$id} ) if $negate ? $found{$id} : !$found{$id};
		}
	} ## end foreach my $group ( sort( keys(%groups) ) )

	return \%ids;
} ## end sub iwhere_ids

1;
