# Inventory

The agent collects its inventory every 6 hours, but only sends it if
something changed or a day has passed. An `inventory` job, or
`agent_dangernoodle inventory -p`, sends it right away, and it is also
sent straight after a `package_upgrade` task, or a `package` or
`service` task that was not a dry run. `agent_dangernoodle inventory`
prints it as JSON without sending.

It should run as root, as DMI serials, DIMM info, and USB descriptors
are usually root only.

The host is collected in one go by
[System::InvAndConf](https://github.com/VVelox/System-InvAndConf), whose
docs have the details of each source, and the tree it gives is laid out
as the sections below. What is inside jails and containers is collected
separately, per OSLVM.

## What Is Reported

- `system` :: OS, distro and its version, kernel, hostname, DMI system,
  board, chassis, and BIOS info, memory and swap totals, CPU counts, virtualization, boot time,
  machine ID, how many updates are pending, if a reboot is needed,
  whether swap is encrypted, and the MAC framework in use, SELinux,
  AppArmor, or FreeBSD's MAC, with its mode and how many profiles or
  modules it has, and on Linux the kernel's taint flags decoded, such as
  `proprietary` or `out_of_tree`, and its lockdown mode. Also the SHA256
  fingerprints of the SSH host keys in `/etc/ssh`, as `ssh-keygen -l`
  gives them, which the server uses to find cloned machines. Only the
  `.pub` files are read. With them, `fqdn`, the hostname's canonical name, and
  `fqdn_reverse_match`, whether its address resolves back to it. And the
  CPU power settings, the governor, frequency driver, energy
  performance preference, turbo, idle driver, C-state limit, and
  frequency limits, and whether it can host VMs, `vmx` or `svm`, the
  IOMMU, nested virtualization, and the hypervisor module loaded. The
  hardware watchdog, its driver, timeout, whether it has been started,
  and what feeds it, systemd, watchdog, or watchdogd. Whether a kernel
  panic would leave a crash dump, the crash kernel being loaded with
  memory reserved for it on Linux, or a dump device set on FreeBSD,
  where it would be written, and what systemd-coredump does with
  program cores.
- `cpus` :: CPU packages, with their microcode revision and feature
  flags, such as `aes`, `avx2`, or `vmx`.
- `numa_nodes` :: The NUMA nodes, with their CPUs and memory.
- `cpu_vulnerabilities` :: The CPU vulnerabilities the kernel knows of,
  such as `meltdown` and `spectre_v2`, with whether each is mitigated,
  vulnerable, or not affected, and the kernel's own status text.
- `memory_arrays` :: The board's memory arrays, with their ECC, the
  most memory each takes, and their slots and how many are used. Needs
  dmidecode.
- `memory_modules` :: DIMMs.
- `hugepages` :: The hugepages of each size, how many are set aside, free,
  reserved, and surplus.
- `fru` :: Power supplies, boards, and other replaceable parts, with
  vendor, part number, and serial, from `ipmitool fru`, else SMBIOS
  type 39, which also gives a power supply's wattage. Unless
  `host.fru` is in `inventory_skip`.
- `pci_devices` :: PCI devices, with their IOMMU group and the
  firmware's name for the slot each is in on Linux, `held_by`, the VM one
  passed through is given to, as `kind/name`, the PCIe link's speed
  and width, now and the most each can do, and for SR-IOV, how many VFs
  a physical function has on and can have, the physical function of a
  VF, and the NUMA node each is attached to.
- `pci_slots` :: The PCI slots the kernel knows of, Linux only, such as
  NVMe bays and other hot plug slots, with if a card is in each, its
  power and latch, and its bus speed. The `physical_slot` of a PCI device
  is its slot's `name`.
- `system_slots` :: Every slot the board lists, from SMBIOS type 9, PCIe,
  M.2, media card, SIM, and so on, with type, width, which are in use,
  characteristics such as hot plug, and PCI address. Needs dmidecode.
- `usb_devices` :: USB devices, minus root hubs.
- `block_devices` :: Whole disks, with the storage controller each is
  on, whether each is a LUKS or GELI container, and the `enclosure` and
  `slot` it is in, if it is in one, `trim`, whether it takes
  TRIM, or UNMAP on SCSI, `smart_supported` and `smart_enabled`, and its
  SMART health, bad sectors, SSD wear, spare blocks left, hours on, and
  bytes written, null without smartctl or for a disk asleep.
- `enclosure_slots` :: The disk slots of SES enclosures, empty ones
  too, by enclosure ID and slot number, with the disk in each, its
  status, and whether its fault or locate light is on, from `sesutil
  map` on FreeBSD and the enclosure class in sysfs on Linux.
- `iscsi_sessions` :: The iSCSI sessions the host is logged into, with
  the target, portal, initiator, state, and the disks each gives.
- `fc_ports` :: Fibre Channel ports, the host's own, and on Linux the
  remote ones it sees, such as the array's, with WWPN, WWNN, roles,
  state, and speed.
- `iscsi_targets` :: The iSCSI targets the host serves, via ctld on
  FreeBSD or LIO on Linux, with portals, auth type, allowed initiators,
  whether each is enabled, and whether it is in the saved config,
  `/etc/ctl.conf` or targetcli's `saveconfig.json`. CHAP secrets are
  never read. On FreeBSD the portals, auth, and initiators come from
  `/etc/ctl.conf` in its classic form, so are empty for the UCL form.
- `iscsi_luns` :: The LUNs of each target, with the zvol, device, or
  file behind it, its size, and serial.
- `iscsi_target_sessions` :: The initiators logged into each target,
  and where from.
- `multipath` :: Multipath devices, dm-multipath or gmultipath, with
  their paths, how many are usable, and which are not.
- `network_interfaces` :: Network interfaces, physical and virtual,
  minus loopback and the veth and epair ends of containers and jails,
  each with its `kind`, such as `physical`, `bond`, `bridge`, `vlan`,
  `lagg`, or `wireguard`, the `parent` a VLAN or wlan sits on, the
  `members` of a bond, bridge, or lagg, `members_down` for those of them
  whose link is down, a bond's `mode` or a lagg's protocol, a bridge's
  `stp`, a VLAN's `vlan_id`, its `description`, and `arp`, 0 where ARP
  is off.
- `ip_addresses` :: IP addresses on any interface, minus loopback, link
  local, and temporary IPv6 privacy addresses, a CARP address with its
  `vhid` and `carp_state`, each with its `origin`, `static`,
  `dhcp`, `slaac`, or `dhcpv6`, and for DHCP the `dhcp_server` that
  leased it, from the client's lease file.
- `vpn_tunnels` :: Configured WireGuard peers, IPsec connections, and
  OpenVPN tunnels, with their endpoints and the networks through them.
  Keys and secrets are never read.
- `dhcp_scopes`, `dhcp_reservations`, `dhcp_leases` :: What the DHCP
  servers on the host hand out, ISC dhcpd, Kea, and dnsmasq, libvirt's
  networks included, read from their config and lease files. Each scope
  with its subnet, interface, ranges, routers, DNS servers, domain, lease
  times, and failover or HA peer. Each reservation with its name, MAC or
  client ID, address, and scope. Each active lease with its address, MAC,
  client ID, and hostname, for telling which device has which address.
  Lease times are left out, as they change on every renewal. DDNS keys
  and database passwords are never kept. Unless `network.dhcp_server`
  is in `inventory_skip`.
- `wireless_radios` :: Wi-Fi radios on Linux, with their driver, MAC,
  bands, 802.11 standards, modes, and regulatory country, and on OpenWrt
  their name in `/etc/config/wireless` and if they are disabled.
- `wireless_interfaces` :: The interfaces on those radios, their mode,
  SSID, BSSID, channel, width, power, bridge, and how each is secured,
  as the ways in (`psk`, `sae`, `eap`, `owe`, `wep`, or `none`), WPA
  versions, and ciphers. A station also has whether it is joined, its
  signal, and bitrate, those two not counting when checking if the
  inventory changed. On OpenWrt, also the `wifi-iface` section, its
  networks, and if a access point hides its SSID. Keys are never read.
- `wireless_stations` :: The clients of the access points, with their
  MAC, signal, bitrates, and how long they have been joined. They come
  and go, so they do not count when checking if the inventory changed.
- `wireless_seen` :: The access points around, with their SSID, BSSID,
  channel, signal, and how each is secured, and whether it is one of
  the host's own. A radio with a station interface scans from it. One
  only serving access points gives what it last saw, as scanning would
  cut off its clients. These do not count when checking if the inventory
  changed. Unless `seen` of `network.wireless` in `inventory_options` is off.

  All four need `iw`, and are skipped if `network.wireless` is in `inventory_skip`.
- `routes` :: The routing table, minus loopback, link local, multicast,
  and the host routes to its own addresses, each a `default`, `static`,
  `connected`, `dhcp`, or `dynamic` route with its gateway, interface,
  and metric.
- `link_settings` :: What ethtool says of each physical interface,
  speed, duplex, and autonegotiation, the offload features, ring sizes,
  channel counts, coalescing, pause frames, and the driver's private
  flags, or on FreeBSD the capabilities and media from `ifconfig -m`,
  and the `fw_lldp` and `fw_lldp_agent` sysctls of ixl and ice.
- `optics` :: The SFP, QSFP, or other module in each physical
  interface, with form factor, connector, type, vendor, part number,
  revision, serial, and wavelength, from `ethtool -m`, or `ifconfig -v`
  on FreeBSD, which does not show the revision or wavelength.
- `partitions` :: Partitions, and whether each is a LUKS or GELI
  container.
- `filesystems` :: Mounted filesystems, minus pseudo ones such as proc
  and tmpfs, with whether each sits on encryption, LUKS, GELI, or ZFS,
  directly or through LVM or a pool, and `trim`, whether TRIM is sent for
  it, with `trim_by`, what sends it, the `discard` mount option, a
  fstrim timer or cron job, the UFS trim flag, or ZFS `autotrim`.
- `storage_pools` :: ZFS pools, mdraid arrays, LVM volume groups,
  gmirrors, gconcats, gstripes, and graid arrays, a ZFS pool with `trim`,
  whether `autotrim` is on.
- `storage_volumes` :: LVM logical volumes, ZFS zvols, and graid volumes,
  with their pool, device, size, type, whether thin, and origin.
- `storage_controllers` :: HBAs, RAID controllers, and SATA controllers,
  with FC WWNs and SAS addresses.
- `raid_controllers` :: Hardware RAID controllers read with their own
  tool, with model, serial, firmware, status, and the cache's status and
  size and its battery or capacitor's status. The tool needs
  installing: `ssacli` or `cciss_vol_status` for Smart Array,
  `storcli`, `perccli`, or `MegaCli` for MegaRAID and PERC, which on
  FreeBSD can instead use `mfiutil` or `mrsasutil` from base,
  `storcli2` for SAS4 and SAS5 MegaRAID and PERC 12 and 13, `arcconf`
  for Adaptec, `cli64` for Areca, `tw_cli` for 3ware, and `sas3ircu` or `sas2ircu` for IR mode volumes on LSI
  HBAs, only where the OS shows one.
- `raid_volumes` :: Their volumes, with the name, RAID level, size, the
  disk the OS sees it as, a `state` of `optimal`, `degraded`,
  `rebuilding`, `failed`, or `other`, the tool's own status, whether a
  spare is set aside or in use, and whether it is writing back or
  through.
- `raid_disks` :: The disks behind them, which the OS can not see, by
  the controller's slot name, such as `1I:1:3` or `32:0`, with vendor,
  model, serial, firmware, size, media, interface, WWN, state, and the
  volumes each is in.
- `oslvms` :: OS level virtualization machines, jails and containers.
- `virtual_machines` :: Hosted VMs, each with its own kernel, so not
  OSLVMs, with the host PCI devices passed through to each, and
  `autostart`, whether it starts on boot.
- `vm_disks` :: The disks of those VMs, with the target the guest sees,
  the source, format, bus, and size as the guest sees it.
- `packages` :: Installed packages.
- `vulnerabilities` :: Known vulnerabilities of them.
- `holds` :: Held, locked, or version locked packages, by name.
- `repos` :: Package repos, enabled or not, with their URLs and whether
  signatures are checked.
- `auto_updates` :: Whether unattended-upgrades, dnf-automatic, or
  yum-cron runs, taking security updates or all, and what it does with
  them. See [Packages and Vulnerabilities](inventory/packages.md).
- `oslvm_packages`, `oslvm_vulnerabilities`, `oslvm_holds`,
  `oslvm_repos` :: The same inside running jails on FreeBSD, and running
  LXC, Incus, LXD, and nspawn containers on Linux.
- `interpreters` :: What `perl`, `python3`, `python`, and `php` point
  to, the file each runs and its version. See
  [Language Modules](inventory/packages.md#language-modules).
- `language_modules` :: The perl, python, and php modules no package
  installed, from cpan, pip, or pecl, and php's compiled in extensions,
  unless `packages.language_modules` is in `inventory_skip`.
- `package_proxies` :: The proxies apt, dnf, yum, zypper, and pkg are set
  to use, and those in `/etc/environment`, with any password left out.
- `oslvm_interpreters`, `oslvm_language_modules` :: The same inside
  running jails.
- `services` :: Services that are enabled or running, each with its
  vars, the rc.conf vars with its prefix on FreeBSD, `/etc/conf.d/NAME`
  under OpenRC, and the unit's env files under `/etc/default` or
  `/etc/sysconfig` under systemd, less those whose names match
  `vars_hide` of `services` in `inventory_options`, which are only named in `hidden_vars`.
- `oslvm_services` :: The same inside running jails and nspawn
  containers, if `services` is in `inventory_oslvms`. Vars are read for
  jails, via `sysrc -j`, not for nspawn containers.
- `resource_limits` :: The resource limits set, `MemoryMax`, `CPUQuota`,
  and `TasksMax` per systemd unit, and every rctl rule on FreeBSD, for
  jails, users, login classes, and processes.
- `listening` :: TCP, UDP, and SCTP sockets listening on the host, with
  the commands and users holding them, and the packages those
  use. See [Exposure](#exposure).
- `arp` :: The ARP and NDP tables, IPv4 and IPv6 neighbors, with the
  interface, family, address, MAC, and whether each is permanent or a
  router. Dynamic entries come and go as the host talks to its
  neighbors, so they are left out when checking if the inventory
  changed, but sent along whenever it is. Unless `network.arp` is in `inventory_skip`.
- `bridge_fdb` :: The forwarding tables of bridges, which member port
  each MAC is behind, with its VLAN on a bridge that filters them, and
  whether it is static. On a host with VMs or containers that is the
  tap, vnet, veth, or epair of each guest, and for a bridge with a
  physical port, what is out on the network beyond it. As with `arp`,
  learned entries do not count when checking if the inventory changed.
  Unless `network.bridge_fdb` is in `inventory_skip`, and less the bridges
  `skip` of `network.bridge_fdb` in `inventory_options` names.
- `network_neighbors` :: What is on the other end of each interface,
  by LLDP, CDP, and the like, the switch or host, its port, the port's
  VLAN, and its management addresses, from lldpd, else systemd-networkd
  or NetworkManager where they have LLDP on. Skipped if none can be
  read. Intel i40e and ice NICs hear nothing until their firmware LLDP
  agent is turned off, which `firmware_agent` of the `lldp` key in the
  network var does.
- `oslvm_listening` :: The same inside running jails, and LXC, Incus,
  LXD, and nspawn containers, if `network.listening` is in `inventory_oslvms`.
- `running_packages`, `oslvm_running_packages` :: Each package something
  is running, on the host and inside OSLVMs, with the commands and
  services using it. See [Exposure](#exposure).
- `managed_files` :: The plain files under `file_paths`, with their
  hashes, modes, and owners.
- `users`, `groups` :: Local users and groups, with each user's groups,
  whether its password is set and locked, and its SSH key fingerprints.
- `oslvm_users`, `oslvm_groups` :: The same inside running jails, if
  `users` is in `inventory_oslvms`.
- `sysctls` :: Sysctls kept for the next boot, the hardening ones read
  on every host, plus those matching the `globs` of `kernel.sysctls` in `inventory_options` globs, with
  the value now and the one kept.
- `kernel_modules` :: Kernel modules loaded or built in, plus those in
  the files `kernel_config` tasks manage, with whether each is loaded,
  built in, loaded at boot, and blacklisted, and the taint it brought in.
- `bmc`, `bmc_lan`, `bmc_users` :: The BMC's firmware, its LAN channels
  with their IP and MAC, and its users on each, via ipmitool. See
  [BMC](#bmc).
- `resolver`, `dns_servers`, `hosts_entries` :: The nameservers, search
  domains, nsswitch `hosts:` line, and `/etc/hosts` entries. See [Name
  Resolution](#name-resolution).
- `time`, `time_servers` :: The timezone, which NTP daemon is in use, if
  it says it is in sync, and its servers. See [Time](#time).
- `locale`, `locales`, `oslvm_locale`, `oslvm_locales` :: The default
  locale and the locales there, the host's and its jails'. See
  [Locale](#locale).
- `boot`, `boot_settings`, `boot_environments` :: UEFI or BIOS, Secure
  Boot, the TPM, the boot loader and its settings, the kernel command
  line, and FreeBSD boot environments. See [Boot](#boot).
- `shares`, `share_clients`, `share_settings` :: NFS exports and Samba
  shares, who each is shared with, and Samba's global settings. See
  [Shares](#shares).
- `firmware` :: The firmware and driver versions of NICs, GPUs, and
  storage controllers, and the BIOS, BMC, TPM, and Intel ME firmware. See
  [Firmware](#firmware).
- `ups` :: The UPSes NUT or apcupsd watch, local or on another host, and
  whether each shuts the host down. Unless `power` is in `inventory_skip`.
- `certificates` :: The TLS certificates ACME clients keep and services
  use, with their names, issuer, expiry, key, and fingerprint. Unless
  `tls.certificates` is in `inventory_skip`. See [TLS Certificates](#tls-certificates).
- `audit` :: Whether auditd runs, if auditing is on, how many rules are
  loaded and a hash of them, and on FreeBSD the `audit_control` flags.
  Unless `audit` is in `inventory_skip`.
- `fstab`, `oslvm_fstab` :: The fstab entries of the host and of running
  jails with a `mount.fstab`, with whether each is mounted or swapped on
  now.
- `zfs_datasets` :: ZFS datasets, with the properties set on them.
- `trust_keys`, `agent_settings` :: The keys the agent trusts for signed
  jobs, and its own settings. See [Trust](#trust).

A section whose source is missing or fails, such as DIMMs without
dmidecode, is listed as skipped, so the server leaves what it has alone
instead of marking it all removed. Vulnerabilities without a way to
check are left out, not reported as none.

## Services

Services that are enabled or running are reported, with whether each starts
at boot, is running, and its description where the service
manager has one, via
[System::InvAndConf::Services](https://github.com/VVelox/System-InvAndConf).

- FreeBSD :: `service -e` for enabled, and `service $name onestatus`
  for running, asked only of enabled ones, as rc.d keeps no record of
  what is running. A service started by hand but not enabled is not
  seen.
- systemd :: `systemctl list-unit-files` and `systemctl list-units`.
- OpenRC :: `rc-update show` and `/run/openrc/started`.

Under any other init system, the section is skipped. With
`services` in `inventory_oslvms`, running jails are read via `service -j`,
and nspawn containers via `systemctl -M`. Other containers, such as
Docker or LXC, are not. One that cannot be read is listed in
`skipped_oslvm_services`, so what the server has for it is left alone.

## Listening

Listening sockets are reported one per protocol, address, and port, via
[System::InvAndConf](https://github.com/VVelox/System-InvAndConf). A
program with a port open on many file descriptors, or forked workers
sharing one, is a single entry listing every command and user holding
it. PIDs are left out, as they change on every restart.

- FreeBSD :: `sockstat -4 -6 -l`. Sockets of jailed processes are left
  out of the host's, going by the jail ID `ps` gives each process.
- Linux :: `ss -l -n -p -e`, with SCTP only if its module is already
  loaded, as asking about it can load it.

A wildcard address is `0.0.0.0` for any IPv4 address, `::` for any IPv6
one, and `*` for both.

UDP has no listening state, so every bound socket that is not connected
counts, including client sockets on random ports. To keep those from
changing the inventory on every restart, UDP on a wildcard address with
a port in the ephemeral range is left out. That is 32768 to 60999 by
default on Linux, and 10000 to 65535 on FreeBSD, so a UDP server on a
wildcard address in that range, such as WireGuard on 51820, is missed.

With `network.listening` in `inventory_oslvms`, running jails are read via
`sockstat -j`, and LXC, Incus, LXD, and nspawn containers via `nsenter`
into their network namespace. A container sharing the host's network
has nothing of its own, as its sockets are the host's. Docker and
Podman containers are not read, though ports they publish via a proxy
show up on the host. One that cannot be read is listed in
`skipped_oslvm_listening`, so what the server has for it is left alone.

## Exposure

So the server can tell which vulnerable packages are reachable, each
listening socket has `packages`, those its processes run, and
`running_packages` has each package anything is running, with the
commands and services using it. A process's files are its binary and the
libraries it has loaded, so a OpenSSL hole shows up on nginx's port.
Those are looked up by the package database, `dpkg-query -S`, `rpm
-qf`, `pacman -Qo`, `apk info -W`, or `pkg which`. Gentoo has no way
known, so gets none.

- FreeBSD :: `procstat -b` and `procstat -v`. A jailed process is looked
  up in its jail, with the jail's path taken off its files. Files of the
  base system have no package, unless installed with pkgbase.
- Linux :: `/proc/PID/exe` and `/proc/PID/maps`. A process in another
  mount namespace, such as a container's, is looked up under its
  `/proc/PID/root`, with that root's own package database. On a merged
  `/usr`, a file not found is tried by its other name, such as `/lib`
  for `/usr/lib`.

`oslvm_running_packages` covers running jails, and the containers whose
pid is known, going by their mount namespace. `libraries` of
`packages.running` in `inventory_options` set to false counts only
binaries. `inventory_oslvms` without `packages.running` leaves OSLVMs
out, and `packages.running` in `inventory_skip` turns it all off.

## Managed Files

The plain files matching `file_paths`, the paths `files_deploy` tasks
may change, are reported with their sha256, size, mode, owner, and
group, so the server can tell which declared files differ via `cmdb
drift`. Each glob is walked from its last dir before a wildcard, so
`/usr/local/etc/nginx/**` walks `/usr/local/etc/nginx`, never into `/proc`
or `/sys`. Symlinks are not followed or reported. A file is opened without
blocking and checked to be a plain file once open, so a FIFO or a file
like `/proc/kmsg` is left out rather than hanging the inventory.

No more than 50000 files are reported. If more match, the section is
skipped, saying why, so `cmdb drift` shows the files as unknown rather
than taking the ones left out as missing. With no `file_paths`, the
section is skipped too. See [Files Jobs](files.md).

## Users

Local users and groups are read from the files themselves, never via
NSS, so users from LDAP or NIS are not reported. On Linux that is
`/etc/passwd`, `/etc/shadow`, and `/etc/group`, and on FreeBSD
`/etc/master.passwd` and `/etc/group`.

Each user has its UID, GID, primary and supplementary groups, home,
shell, comment, expire date, login class on FreeBSD, whether a password
is set, whether it is locked, and the SHA256 fingerprints of the keys in
its `~/.ssh/authorized_keys`, as `ssh-keygen -l` shows them. Password
hashes are never sent. Each group has its GID and members.

With `users` in `inventory_oslvms`, running jails are read from inside
via `jexec`, with `pw usershow -a` and `pw groupshow -a`. A jail that
cannot be read is listed in `skipped_oslvm_users`, so what the server
has for it is left alone.

## Kernel

The sysctls reported are those kept for the next boot, in
`/etc/sysctl.conf` on FreeBSD or `/etc/sysctl.d/zz-dangernoodle.conf`
on Linux, a set of hardening ones read on every host, `kern.securelevel`,
the ASLR and `security.bsd.*` ones, and the forwarding and redirect ones
on FreeBSD, and `kernel.kptr_restrict`, `kernel.dmesg_restrict`,
`fs.protected_*`, the ptrace, BPF, and user namespace ones, and the
forwarding and redirect ones on Linux, plus any matching the
`globs` of `kernel.sysctls` in `inventory_options` globs, as there are thousands. Each has its value now
and the one kept for the next boot, if any, with whitespace collapsed.
The hardening ones are there so assertions about a host's posture have
data without per agent globs, and are facts, not recommendations. A sysctl that changes on its own, such
as a counter, changes the inventory each time, so leave those out of the
globs.

The kernel modules are those loaded, via `kldstat -v` or
`/proc/modules`, those built into the kernel, and those named in the
files `kernel_config` tasks manage, with whether each is loaded, built
in, loaded at boot from those files, and blacklisted, and how many hold
it. On FreeBSD a module is named by its file without `.ko`, and those
built in by the module names the kernel holds.

On Linux the kernel's taint number is decoded into flag names, such as
`proprietary`, `out_of_tree`, `unsigned`, `forced_load`, or `died`, on
the system row with the lockdown mode, `none`, `integrity`, or
`confidentiality`, and each module carries the flags it brought in from
`/sys/module/NAME/taint`. FreeBSD has neither, but a module loaded from
outside `/boot/kernel`, a port, is `out_of_tree`.

## BMC

The BMC is read in band, via `/dev/ipmi0` and ipmitool, so no BMC login
is needed. `bmc` has its firmware revision, IPMI version, manufacturer,
and product, from `ipmitool mc info`. `bmc_lan` has each LAN channel,
with its IP, where it came from, static or DHCP, netmask, gateway, MAC,
and VLAN. `bmc_users` has the users on each LAN channel, with whether
each is enabled and its privilege. Passwords are never read. Sensors and
the event log are left to monitoring.

With no BMC, `bmc` is empty. If SMBIOS lists one but there is no IPMI
device, its driver is not loaded, `ipmi(4)` on FreeBSD or `ipmi_si` and
`ipmi_devintf` on Linux, and `bmc` only has the reason. In a container,
or a jail without the device, or if ipmitool is missing or fails, all
three are skipped. `bmc` in `inventory_skip` turns it off.

## Time

`time` has the timezone, if the hardware clock keeps local time, which
of chrony, ntpd, ntpsec, OpenNTPD, or systemd-timesyncd is in use,
whether it is running, enabled, and says it is in sync, its stratum, the
server it is synced to, and any other time daemons running too, as two
fighting over the clock is worth knowing about. `time_servers` has its
servers, from its config and what it is using, with whether each is in
use and the one synced to.

Offsets, jitter, and reach are left out, as they change every time and
would make every report a change. They are for monitoring.
`time` in `inventory_skip` turns it off.

## Locale

`locale` has the default locale, `LANG` and every `LC_*` and `LANGUAGE`
it sets, and the file it is set in: `/etc/default/locale` on Debian,
`/etc/locale.conf` on most others, `/etc/env.d/02locale` on Gentoo
without systemd, `/etc/profile.d/locale.sh` on Alpine, and the `default`
class of `/etc/login.conf` on FreeBSD. `locales` has the locales there,
from `locale -a` on Linux, as `en_US.UTF-8` rather than `en_US.utf8`, and
`/usr/share/locale` on FreeBSD.

Running jails have the same as `oslvm_locale` and `oslvm_locales`, read
from the host via each jail's root, so nothing is run inside it. Linux
containers are not done. `locale` in `inventory_skip` turns it all off,
and `locale.available` just the list of locales.

## Name Resolution

`resolver` has what writes `/etc/resolv.conf`, systemd-resolved,
resolvconf, NetworkManager, or netconfig, whether it points at
systemd-resolved's stub, the search domains and options, and the
`hosts:` line of `/etc/nsswitch.conf`. `dns_servers` has the nameservers
in the order used. Behind the stub, those are the servers it forwards
to, from `resolvectl dns` with the link each is for, or failing that
`/run/systemd/resolve/resolv.conf`.

`hosts_entries` has the `/etc/hosts` entries other than those it comes
with, the localhost names and Debian's `ip6-*` ones, and the host's own
names, its short name and any FQDN starting with it. A entry with no
names left is dropped. `network.resolver` in `inventory_skip` turns it off.

## Trust

`trust_keys` has each key that counts when checking signed jobs, those in
`allowed_signers` and those of the installed keyring, with its SHA256
fingerprint, as `ssh-keygen -l` gives it, its principals, namespaces,
and `valid-before`. A keyring that has run out has its keys reported
with `active` false. Without `allowed_signers` nothing is checked, so
there are none.

`agent_settings` has whether signing is enforced, `required_signatures`,
`unsigned_job_types`, `job_types`, `file_paths`, `file_checks`,
`signing_name`, the keyring's job ID and when it runs out, every
inventory setting as the agent took them, defaults filled in, and
`versions`. With it, `trust list` on the server can say which agents
still trust a removed key, and `cmdb drift` can say a section is
unknown because its setting is off.

`versions` is what made the report: the version of System::InvAndConf,
that of each of its areas, and a digest of what each section's rows are
made of. A server whose own differ warns of it, naming the sections, as
fields one has and the other lacks are dropped or left empty.

This is only what the agent says of itself. Trust still only comes from
`allowed_signers`. `inventory_trust` turns it off.

## Boot

`boot` has whether the host booted via UEFI or BIOS, whether Secure Boot
is on, whether there is a TPM and its version, the boot loader, GRUB,
systemd-boot, or FreeBSD's, and on Linux the kernel command line, plus
it without `BOOT_IMAGE` and `initrd` as `kernel_params`, so a param can
be found across kernel versions. `boot_settings` has the boot loader's
settings, GRUB's `/etc/default/grub` and its drop-ins, systemd-boot's
`loader.conf` and `/etc/kernel/cmdline`, or FreeBSD's `loader.conf`
files minus the `*_load` lines, which are reported as kernel modules.

`boot_environments` has FreeBSD's boot environments, via `bectl`, only
when `/` is on ZFS, and is empty otherwise. Linux does not report them.
Jails and containers boot with their host, so report none of this.
`boot` in `inventory_skip` turns it off.

## Shares

`shares` has each NFS export and Samba share, via
[System::InvAndConf::Shares](https://github.com/VVelox/System-InvAndConf), with its
`protocol`, `nfs` or `smb`, `name`, the path or share name, `path`,
`source`, the file, `exportfs`, `testparm`, `usershare`, or
`zfs:DATASET`, and for NFS the `filesystem` the path is on. Samba
shares also have `read_only`, `guest_ok`, and `comment`. Each share's
options are in `raw`.

`share_clients` has who each is shared with. For NFS, each host,
netgroup, network as CIDR, or `*` for anyone, with its options, as
FreeBSD may give a path different options per line, the other paths on
its line as `exported_with`, and the file and line. For Samba, the
users, groups, and hosts in `valid users`, `write list`, `hosts allow`,
and the like, the option being which, or a usershare's ACL entries.

`share_settings` has Samba's `[global]` settings, as `testparm -s`
gives them. Only the host's shares are reported. Errors found reading
them, such as a host exported twice on one filesystem, go in
`system.raw.errors.shares`. `shares` in `inventory_skip` turns it off.

## Firmware

`firmware` puts the host's firmware versions in one place. Each row
has a `kind`, `nic`, `gpu`, `storage`, `bios`, `bmc`, `tpm`, or `me`,
and its device, PCI address, vendor, model, driver, driver version,
and firmware.

- nic :: Via `ethtool -i`, else `devlink`, on Linux, and the driver's
  sysctls on FreeBSD.
- gpu :: Via sysfs for AMD, and `/proc/driver/nvidia` or `nvidia-smi`
  for NVIDIA. Intel and nouveau GPUs give no video BIOS version.
- storage :: RAID cards and HBAs, by PCI address. The firmware is the
  RAID tool's from `raid_controllers` where there is one, such as the
  MegaRAID package build, else the driver's from `storage_controllers`.
- bios :: From SMBIOS, the same as `bios_version` in `system`.
- bmc :: From `bmc`. With `bmc` in `inventory_skip`, it is left out here too.
- tpm :: Its maker, model, and firmware, a TPM 1.2 from sysfs on Linux,
  and a TPM 2.0 via `tpm2_getcap`, so only with tpm2-tools installed.
- me :: The Intel Management Engine's firmware, on Linux, from
  `/sys/class/mei`. Many servers hide it from the OS.

A driver version that is just the kernel release, as in-tree Linux
drivers give, is left out, and then anything with neither a firmware
nor a driver version, but for a BMC that can not be read. SR-IOV VFs
are left out too, as they share their physical function's firmware.
It comes from System::InvAndConf. Disk firmware stays in
`block_devices` and `raid_disks`. `firmware` in `inventory_skip` turns it off.

## TLS Certificates

The certificates something serves or renews are reported, not the CA
certificates of the trust store. They are found in three ways.

- Where tools keep them :: The ACME clients certbot, `live/*/cert.pem`
  under `/etc/letsencrypt`, or `/usr/local/etc/letsencrypt` on FreeBSD,
  dehydrated, acme.sh, lego, uacme, and Caddy's own. Also Proxmox,
  Cockpit, Kubernetes' PKI and kubelet, strongSwan, Webmin, FreeRADIUS's
  default `certs/server.pem`, and OpenWrt's `/etc/uhttpd.crt`.
- Service configs :: The certificate lines of nginx, Apache, haproxy,
  lighttpd, stunnel, hitch, Squid, uhttpd, postfix, dovecot, exim,
  OpenSMTPD, OpenLDAP, FreeRADIUS, PostgreSQL, MySQL and MariaDB, Redis,
  Mosquitto, OpenVPN, Grafana, Vault, Consul, Nomad, Zabbix, Docker,
  rsyslog, syslog-ng, and Unbound. Every file under their config dirs is
  read, so a site that is not enabled counts too. Paths with variables
  or macros, such as exim's `MAIN_TLS_CERTIFICATE`, are left out.
  PostgreSQL's relative paths are under its `data_directory`, and
  OpenVPN's under the config's own dir. A OpenVPN config with the
  certificate inline is reported as the config file.
- `paths` of `tls.certificates` in `inventory_options` :: Globs of more, such as
  `/srv/certs/*.pem`.

Each file is reported once, with `sources` listing every way it was
found, such as `certbot,nginx`. Only its first certificate is read, the
server's own in a full chain, with `chain` counting the rest. Each has
its `subject`, `common_name`, `sans`, `issuer`, `serial`, `not_before`
and `not_after` in UTC, `key_type` and `key_bits`,
`signature_algorithm`, `sha256` fingerprint, and whether it is
`self_signed` or a `ca`. A file a service config names that is missing
or holds no certificate is reported with `error` saying so, as that
service is set up to use what is not there. Private keys are never
read. Up to 1024 are reported.

## Storage

The fstab entries reported are every line of `/etc/fstab`, swap
included, and for each running jail with a `mount.fstab` in jail.conf,
that file's, with its mount points as seen inside the jail. Each says
whether it is mounted, or for swap, on, and what is mounted there now.
`storage.mounts` in `inventory_skip` turns them off.

The ZFS datasets reported are every filesystem and volume, with the
properties set on them or inherited from a parent, and where each was
set. Defaults and space used are left out, as are snapshots. Nothing is run unless ZFS is loaded. `ignore` of `storage.zfs` in `inventory_options`
leaves out busy trees, such as `["zroot/iocage/**", "zroot/docker/*"]`,
and `storage.zfs` in `inventory_skip` turns them off.

## Areas From Other Distros

A System::InvAndConf area from another distro, such as a
System-InvAndConf-Poudriere, is reported by the sections its `%SECTIONS` names. Each goes under
`areas` in the report, by its name, which starts with the area's key,
such as `poudriere_jails`:

```json
"areas": {
    "poudriere_jails": { "area": "poudriere", "key": ["name"], "rows": [ { "name": "builder", ... } ] }
}
```

- area :: The area's key.
- key :: The fields that tell one row from another.
- rows :: The part's list, or for a part holding a hash, it as the one
  row.

The report also has `config_units`, each config unit the agent can set
up, with its `unit`, `job_type`, and `module`, so the server knows the
job types of those from other distros. See
[Config Units](config-units.md).

A section that could not be collected is in `skipped`, with the error in
`system.raw.errors`. `inventory_areas` turns them all off, and the key
of one in `inventory_skip` just it, see
[Configuration](configuration.md). The server has to know
how to keep these too, which older ones do not, as they leave out what
they do not know.

## Reboot Required

`reboot_required` in `system` is 1 if a reboot is needed to finish
updates, 0 if not, or null if it could not be told.

- FreeBSD :: The installed and running kernels, `freebsd-version -k` and
  `-r`, differ.
- Debian and derivatives :: `/run/reboot-required` exists. Ubuntu always
  makes it, so its absence means no. Plain Debian only does with some
  packages installed, so the kernel check below is used when it is
  missing.
- RHEL and derivatives :: `needs-restarting -r`, or `dnf
  needs-restarting -r`.
- SUSE and openSUSE :: `zypper needs-rebooting`.
- Other Linux :: The kernel check below.

The kernel check, Linux only, says a reboot is needed if the running
kernel's dir in `/lib/modules` is gone, as when its package was upgraded
in place, or a newer kernel of the same flavor is installed, as when old
kernels are kept. Flavors are compared by the release with its digits
removed, so `6.12.57+deb13-amd64` is newer than a running
`6.12.48+deb13-amd64`, while `6.6.52-1-lts` is never compared with
`6.11.1-arch1-1`.

## More

- [Where It Comes From](inventory/sources.md) :: The files and tools
  read on Linux and FreeBSD.
- [OSLVMs and Virtual Machines](inventory/oslvms.md) :: Jails,
  containers, and hosted VMs.
- [Packages and Vulnerabilities](inventory/packages.md) :: Packages,
  repos, and vulnerabilities, on the host and inside OSLVMs, and Trivy.

The settings for what is reported are under
[Configuration](configuration.md#inventory).
