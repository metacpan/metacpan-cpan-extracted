# Inventory Types

Each type is kept in its own table, each with a history table. `arp`,
`bridge_fdb`, `dhcp_leases`, and `network_neighbors` keep 30 days of
history, the rest as long as `prune_history` says, see
[Audit and History](audit-and-history.md#inventory-history-settings).

- `system` :: One row per instance.
  - General :: OS, OS release, distro and its version, kernel, arch,
    hostname, DMI system, board, chassis, and BIOS info, memory and swap
    totals, CPU counts, virtualization, boot time, machine ID, whether a
    reboot is needed, and whether swap is encrypted.
  - Access control :: `mac`, the mandatory access control framework in
    use (`selinux`, `apparmor`, `mac` for FreeBSD's, or `none`), with
    `mac_mode` (enforcing, permissive, or disabled) and `mac_profiles`,
    the AppArmor profiles or FreeBSD modules loaded.
  - Kernel, on Linux :: `kernel_taint`, the taint number,
    `kernel_taint_flags`, its flags decoded (such as
    `out_of_tree,proprietary,unsigned`), and `kernel_lockdown` (none,
    integrity, or confidentiality).
  - Identity :: `ssh_host_keys`, the SHA256 fingerprints of the SSH host
    keys as `ssh-keygen -l` gives them, comma separated with their case
    kept. `fqdn`, the hostname's canonical name, and
    `fqdn_reverse_match`, whether its address resolves back to it.
  - Updates :: The pending update count, and what checked for
    vulnerabilities and when. See [Vulnerabilities](vulnerabilities.md).
  - CPU power :: `cpu_governor`, `cpu_freq_driver`, `cpu_epp`,
    `cpu_turbo`, `cpu_idle_driver`, `cpu_cstate_limit`, `cpu_min_mhz`,
    and `cpu_max_mhz`.
  - VM hosting :: Whether it can host VMs: `virt_extensions` (`vmx` or
    `svm`), `virt_iommu`, `virt_nested`, and `virt_hypervisor`, the
    module loaded.
  - Crash dumps :: `crash_enabled`, whether a panic would leave one,
    `crash_requested`, `crash_reserved`, `crash_device`, `crash_target`,
    and `crash_collector`, plus `coredump_storage`, what
    systemd-coredump does with program cores.
  - Watchdog :: The hardware watchdog, with `watchdog_device`,
    `watchdog_driver`, `watchdog_timeout`, `watchdog_active`,
    `watchdog_nowayout`, and `watchdog_fed_by`.
- `packages`, `vulnerabilities` :: Installed packages and their known
  vulnerabilities. Each package has `update_version`, the
  version a pending update would bring, as the host's package database
  last knew, empty if none is pending, or null if that cannot be told.
  `package list --updates` shows those with one. `repo` is the repo it
  came from, as the package manager names it, and `automatic` whether
  it was only installed as a dependency, both null where that cannot be
  told, such as on Alpine. A package of a perl, python, or php module
  has `language`, `language_version`, the version in its name if any,
  and `module`, so `py311-requests` is python 3.11 `requests`.
- `oslvm_packages`, `oslvm_vulnerabilities` :: The same inside the
  instance's OSLVMs, jails and containers, kept in the same tables as
  the host's with the OSLVM in `oslvm`. Only jails have
  `update_version`. See
  [Vulnerabilities](vulnerabilities.md#inside-oslvms).
- `cpus` :: One row per CPU package, with its microcode revision and
  `flags`, its feature flags, such as `aes`, `avx2`, or `vmx`, lower
  cased and sorted.
- `numa_nodes` :: One row per NUMA node, with its CPUs, as a range such as
  `0-7,16-23`, their count, and its memory. A host without NUMA has one.
- `cpu_vulnerabilities` :: One row per CPU vulnerability the kernel
  knows of, named as Linux does, such as `meltdown` or `spectre_v2`,
  with `state` (`mitigated`, `vulnerable`, `not_affected`, or
  `unknown`) and `status`, the kernel's own text. FreeBSD's
  `machdep.mitigations` sysctls are mapped to the same names.
- `memory_arrays` :: One row per memory array of the board, from SMBIOS
  type 16, with `error_correction`, such as `None` or `Multi-bit ECC`,
  `max_capacity` in bytes, as the board says, and `slots` and
  `slots_used`, so free DIMM slots are `slots - slots_used`. Needs
  dmidecode on the agent.
- `memory_modules` :: One row per DIMM. Needs dmidecode on the agent.
- `hugepages` :: One row per hugepage size, with how many pages are set
  aside, free, reserved, and surplus. None on FreeBSD.
- `fru` :: One row per power supply, board, or other replaceable part,
  with vendor, product, part number, serial, and version, from `ipmitool
  fru`, else SMBIOS type 39, which also gives a power supply's wattage.
  Agents report these unless `host.fru` is in `inventory_skip`.
- `system_slots` :: One row per slot the board lists in SMBIOS type 9, of
  any kind, PCIe, M.2, media card, SIM, with its `designation`, `type`,
  such as `PCI Express 3 x16` or `Other`, `width`, such as `x8`,
  `in_use`, `length`, `slot_id`, `address`, the PCI address of what is
  in it or of the port above it, depending on the board, and
  `characteristics`, such as `Hot-plug devices are supported`. Shows
  which slots are free without opening the case. Needs dmidecode on the
  agent.
- `pci_devices` :: One row per PCI device, with, on Linux, its
  `iommu_group` and `physical_slot`, the firmware's name for the slot it
  is in, which for an NVMe drive is often its bay, and `held_by`, the VM
  it is passed through to, as `kind/name`. A driver of `vfio-pci` or
  `ppt` means it is set aside for a VM. Its PCIe link speed and width,
  now and the most it can do, show a card in the wrong slot or not
  seated right, though power saving also lowers them. A SR-IOV
  physical function has `sriov_total_vfs` and `sriov_vfs`, the most VFs
  it can have and how many are on, and a VF has `physical_function`, its
  physical function's address. `numa_node` is the NUMA node it is
  attached to, empty if it is tied to none.
- `pci_slots` :: One row per PCI slot the kernel knows of, Linux only,
  such as NVMe bays and other hot plug slots, by `name`, which is the
  `physical_slot` of the PCI devices in it, with `address`,
  `card_present`, `power`, `latch`, and `speed` and `speed_max` in GT/s,
  `speed` volatile.
- `usb_devices` :: One row per USB device, minus root hubs.
- `block_devices` :: One row per whole disk, with `controller`, the PCI
  address of the storage controller it is on, if any, and `enclosure`
  and `slot`, the enclosure slot it is in, if any. `trim` says if it takes
  TRIM, or UNMAP on SCSI, and `smart_supported` and `smart_enabled` if
  it has SMART and if it is on, null where the agent has no smartctl.
  `smart_passed`, `bad_sectors`, `wear`, `available_spare`,
  `power_on_hours`, and `data_written` are its health, the percent of
  its endurance used, and how much it has run and had written. They are
  volatile, so change without history, and null for a disk asleep when
  the agent looked. Alerting on them is left to monitoring.
- `enclosure_slots` :: One row per disk slot of a SES enclosure, empty
  ones too, by `enclosure`, its logical ID, usually its SAS address,
  and `slot`, with the slot's `description`, the disk in it, its
  `status`, and whether its `fault` or `locate` light is on. From
  `sesutil map` on FreeBSD and the enclosure class in sysfs on Linux.
  Which enclosure is the front one is up to you to note, such as in a
  CMDB var.
- `iscsi_sessions` :: One row per iSCSI session the host is logged
  into, by `target` and `portal`, with the `initiator`, `state`, and
  the disks it gives. Only the initiator side.
- `fc_ports` :: One row per Fibre Channel port, `local`, the host's
  own, with its WWPN, WWNN, state, speed, and fabric, or on Linux
  `remote`, ports the fabric makes visible to it, such as the array's
  target ports, with WWPN, WWNN, port ID, roles, and state. FreeBSD
  only has its local ports.
- `iscsi_targets` :: One row per iSCSI target the host serves, via ctld
  on FreeBSD or LIO on Linux, with its `portals`, `auth` (`none`,
  `chap`, `mutual`, or `deny`), the `initiators` allowed in (`*` for
  any), whether it is `enabled`, and whether it is `persisted` (in
  `/etc/ctl.conf` or targetcli's `saveconfig.json`), so it comes back
  after a reboot. CHAP secrets are never collected. On FreeBSD the
  portals, auth, and initiators are read from `/etc/ctl.conf`, so are
  empty if `/etc/ctl.conf` uses the UCL form.
- `iscsi_luns` :: One row per LUN of those targets, by `target` and
  `lun`, with the zvol, device, or file behind it, its size, serial,
  and backend.
- `iscsi_target_sessions` :: One row per initiator logged into those
  targets, with the address it connects from where the OS reports it.
- `multipath` :: One row per multipath device, dm-multipath or
  gmultipath, with its WWID, state (`ok`, `degraded`, or `failed`), its
  paths, how many are usable, and which are not.
- `network_interfaces` :: One row per network interface, physical or
  virtual, minus loopback and the veth and epair ends of containers and
  jails, with `kind`, such as `physical`, `bond`, `bridge`, `vlan`,
  `lagg`, or `wireguard`, `parent` for a VLAN and the like, `members`
  for a bond, bridge, or lagg, `members_down` for those of them whose
  link is down, `mode` for a bond's mode or a lagg's protocol, `stp`
  for a bridge, `vlan_id`, `description`, and `arp`, false where ARP is
  turned off.
  `mac` is a 48 bit MAC, so it is unset for a InfiniBand or other
  interface whose link address is longer.
- `ip_addresses` :: One row per IP address, on any interface, virtual
  ones included. Loopback, link local, and temporary IPv6 privacy
  addresses are left out. A CARP address has its `vhid` and
  `carp_state`. Each has its `origin` (`static`, `dhcp`, `slaac`,
  or `dhcpv6`), and a DHCP one the `dhcp_server` that leased it, which
  `find` can search.
- `vpn_tunnels` :: One row per configured WireGuard peer, IPsec
  connection, or OpenVPN tunnel, with its endpoint, the port it listens
  on, and the networks through it. Keys and secrets are never read.
- `dhcp_scopes` :: One row per subnet or range a DHCP server on the
  host hands out from, ISC dhcpd, Kea, or dnsmasq, libvirt's networks
  included, with its interface, ranges, routers, DNS servers, domain,
  lease times, and failover or HA peer.
- `dhcp_reservations` :: One row per static host of those servers,
  with its name, MAC or client ID, address, and the subnet it is in.
  `find` on a MAC from `network_interfaces` leads to its reservation.
- `dhcp_leases` :: One row per active lease of those servers, with its
  address, MAC, client ID, hostname, and subnet. Lease times are left
  out, as they change on every renewal, so a row only changes when a
  address goes to another client. `find` can search the MAC, address,
  and hostname.
- `routes` :: One row per route, minus loopback, link local, multicast,
  and the host routes to its own addresses, with `destination`,
  `gateway`, `interface`, `family`, `metric`, `kind`, `default`,
  `static`, `connected`, `dhcp`, or `dynamic`, and `source`, the
  protocol on Linux or the flags on FreeBSD.
- `link_settings` :: One row per setting ethtool, or `ifconfig -m` on
  FreeBSD, reports for a physical interface, by `interface`, `group`,
  and `name`, with `value` and `fixed`. The groups are `link`, `feature`,
  `ring` and `ring_max`, `channel` and `channel_max`, `coalesce`,
  `pause`, and `priv_flag`, the driver's private flags, on FreeBSD
  only `fw_lldp` of ixl and `fw_lldp_agent` of ice.
- `optics` :: One row per pluggable module, SFP, QSFP, and the like,
  by `interface`, with `form_factor`, `connector`, `type`, `vendor`,
  `part`, `revision`, `serial`, and `wavelength` in nm, from
  `ethtool -m` on Linux and `ifconfig -v` on FreeBSD, which shows
  neither the revision nor the wavelength. Light levels and
  temperatures are left to monitoring.
- `partitions` :: One row per partition, with its scheme, type, label,
  and UUID.
- `filesystems` :: One row per mounted filesystem, minus pseudo ones
  such as proc and tmpfs. Disks, partitions, and filesystems have
  `encrypted` and `encryption`, `luks1`, `luks2`, `dm-crypt`, `geli`, or
  `zfs`: a disk or partition when it is itself a LUKS or GELI container,
  a filesystem when anything under its source is encrypted, LVM on LUKS
  included. `system` has `swap_encrypted`.
  Filesystems also have `trim`, whether TRIM is sent for them, and
  `trim_by`, what sends it: the `discard` mount option, a fstrim timer
  or cron job, the UFS trim flag, or ZFS `autotrim`. Null for those it
  does not apply to, such as NFS. Disks whose `trim` is true under a
  filesystem whose `trim` is false take TRIM but get none.
- `storage_pools` :: One row per ZFS pool, mdraid array, LVM volume
  group, gmirror, gconcat, gstripe, or graid array, with its level and
  the devices it is built from, and for ZFS `trim`, whether `autotrim`
  is on.
- `storage_volumes` :: One row per LVM logical volume, ZFS zvol, or graid
  volume, with its pool as `kind/name`, device, size, type, such as
  `linear`, `thin`, `snapshot`, `zvol`, or `raid1`, whether it is thin, and its origin, the
  snapshot or clone source or a thin volume's pool. A filesystem's
  `source` leads to its volume, its `pool` to the pool, and the pool's
  `members` to its disks.
- `storage_controllers` :: One row per HBA, RAID controller, or SATA
  controller, with its kind, model, firmware, and for FC its WWPN and
  WWNN, and for SAS its SAS address. Its PCI device is in `pci_devices`
  too. Hardware RAID volumes and the disks behind them are in the
  `raid_` types.
- `raid_controllers` :: One row per hardware RAID controller read with
  its own tool, by PCI address, with its model, serial, firmware,
  status, `cache_status` (`ok`, `disabled`, `failed`, `absent`, or
  `other`), `cache_size`, and `battery_status`, for the battery or
  capacitor backing the cache (`ok`, `degraded`, `failed`, `absent`, or
  `other`). Charging and learn cycles count as `ok` in both, so they do
  not add history. The agent host needs the tool installed. Smart Array
  is read with `ssacli` or `cciss_vol_status`, MegaRAID and PERC with
  `storcli`, `perccli`, or `MegaCli`, or on FreeBSD `mfiutil` or
  `mrsasutil` from base, SAS4 and SAS5 MegaRAID and PERC 12 and 13 with
  `storcli2`, Adaptec with `arcconf`, Areca with `cli64`, 3ware with
  `tw_cli`, and IR mode volumes on LSI HBAs with `sas3ircu` or
  `sas2ircu`. HBAs with no IR volume, eHBAs, and Smart Arrays in HBA
  mode get no row.
- `raid_volumes` :: One row per volume on them, with its `name`, RAID
  `level`, `size`, the `device` the OS sees it as, a `state` (`optimal`,
  `degraded`, `rebuilding`, `failed`, or `other`), the tool's own
  `status`, `spare` (`none`, `designated`, or `active`), and
  `cache_policy` (`write_back` or `write_through`, as in effect). A
  volume that drops to write through on its own usually has a dead
  battery.
  One set to write back that is in write through while its battery is
  `ok`, as while it charges, is given as `write_back`.
- `raid_disks` :: One row per disk behind them, which the OS can not
  see, by `slot`, as the controller's own tools name it, such as
  `1I:1:3` or `32:0`, with vendor, model, serial, firmware, `size`,
  `media`, `interface`, `wwn`, `state` (`ok`, `failed`,
  `predictive_failure`, `rebuilding`, `spare`, `unconfigured`, `jbod`,
  or `other`), and the `volumes` it is in. Alerting on a failed disk is
  left to LibreNMS.
- `oslvms` :: One row per OS level virtualization machine, a jail or
  container sharing the instance's kernel (Docker, Podman, LXC, Incus,
  LXD, or nspawn), with its OS release, image and image digest, IPs,
  what manages it, such as bastille or a compose project, and whether it
  is running.
- `virtual_machines` :: One row per hosted VM (bhyve, libvirt, Incus, or
  LXD), with its hypervisor, UUID, vCPUs, memory, MACs, disks, the host
  PCI devices passed through to it, and whether it is running and
  starts on boot. Unlike
  an OSLVM, it has its own kernel. Incus
  and LXD instances go by their type, containers to `oslvms` and VMs here.
- `vm_disks` :: One row per disk of those VMs, with the device the guest
  sees, its source, format, bus, and size, CD-ROMs left out.
- `holds` :: One row per package held back from upgrades, such as by
  `pkg lock`, `apt-mark hold`, dnf versionlock, zypper locks, or Arch's
  `IgnorePkg`. Agents report these unless `packages` is in `inventory_skip`.
- `oslvm_holds` :: The same inside the instance's jails and system
  containers, kept in the same table with the OSLVM in `oslvm`.
- `repos` :: One row per package repo, enabled or not, with its URL as
  configured, whether signatures are checked, the key or keyring it is
  checked with if not the system's own, its priority, the file it is
  set up in, and whether a [repo job](jobs/repos.md) added it. On Debian,
  each file is one repo. Agents report these unless `packages`
  is in `inventory_skip`.
- `oslvm_repos` :: The same inside the instance's jails and system
  containers, kept in the same table with the OSLVM in `oslvm`.
- `interpreters` :: One row per `perl`, `python3`, `python`, and `php`
  in PATH, with the file it runs, symlinks followed, its version, and
  its `X.Y`, the version modules are installed for when the CMDB does
  not say. Agents report these unless `packages` is in `inventory_skip`.
- `language_modules` :: One row per perl, python, or php module no
  package installed, with its version and `source`, `manual` for cpan,
  pip, or pecl, `core` for php's compiled in extensions, or `unknown`
  where who installed it cannot be told. Agents report these unless
  `packages.language_modules` is in `inventory_skip`.
- `oslvm_interpreters`, `oslvm_language_modules` :: The same inside the
  instance's jails, kept in the same tables with the jail in `oslvm`.
- `package_proxies` :: One row per proxy a package tool is set to use, apt,
  dnf, yum, zypper, pkg, or `/etc/environment`, by scheme and the repo or
  host it is limited to, with any password left out. Agents report these
  unless `packages` is in `inventory_skip`.
- `auto_updates` :: One row, whether unattended-upgrades, dnf5-automatic,
  dnf-automatic, or yum-cron runs, taking security updates or all,
  whether it installs, downloads, or only notifies, and if it reboots.
  Null on FreeBSD. Agents report it unless `packages` is in `inventory_skip`.
- `services` :: One row per service that is enabled, running, or
  enabled by default. Each has whether it starts at boot, and whether
  it would on a fresh install, going by the vendor preset or
  `/etc/defaults/rc.conf`. On FreeBSD, `rcvar` is the rc.conf var that
  enables it, such as `zfs_enable`, which several services may share.
  It also has whether it is running, its description where the service
  manager has one, and `vars`: its rc.conf vars on FreeBSD, its
  `conf.d` file under OpenRC, or its unit's env files under systemd.
  Names matching the agent's `vars_hide` of `services` in `inventory_options` globs, by
  default anything with pass, secret, token, or key in it, are left out
  and listed in `hidden_vars`. On FreeBSD, only enabled ones
  are checked for running. `stale` is true if one of its processes runs
  a binary or library an upgrade replaced, with the files in
  `stale_files`, see [Stale Processes](jobs/services.md#stale-processes).
  Agents report these unless `services` is in `inventory_skip`, and the vars
  unless `vars` of `services` in `inventory_options` is.
- `oslvm_services` :: The same inside the instance's jails and systemd
  machines, kept in the same table with the OSLVM in `oslvm`. Off
  unless the agent has `services` in `inventory_oslvms`.
- `logging` :: One row, with the syslog daemon running, the rotator,
  what `logging_config` set up according to its drop-ins and whether
  each was changed by hand since, and journald's settings as journald
  reads them. See [Logging From the CMDB](cmdb/logging.md). Agents
  report it unless `logging` is in `inventory_skip`.
- `audit` :: One row, whether auditd runs, if the kernel is auditing, if
  its rules are locked, what it does on failure, how many rules are
  loaded, and a SHA256 of them, and on FreeBSD the `audit_control`
  flags. Agents report it unless `audit` is in `inventory_skip`.
- `locale` :: One row, the default locale, `LANG` in `lang` and every
  variable it sets in `vars`, and the file it is set in, in `source`.
  See [Locale From the CMDB](cmdb/locale.md). Agents report it unless
  `locale` is in `inventory_skip`.
- `locales` :: One row per locale there, by `name`, glibc's written as
  `en_US.UTF-8`. Agents report these unless `locale` or
  `locale.available` is in `inventory_skip`.
- `oslvm_locale`, `oslvm_locales` :: The same for running FreeBSD jails,
  read from the host via each jail's root, kept in the same tables with
  the jail in `oslvm`.
- `stale_processes` :: One row per process running a binary or library
  an upgrade replaced or removed, with its pid, command, user, the
  deleted files, its service if any, and for one in a FreeBSD jail, the
  jail in `oslvm`. Agents report these unless `services.stale_processes` is in `inventory_skip`.
- `resource_limits` :: One row per resource limit set on a service,
  jail, user, login class, or process, `MemoryMax`, `CPUQuota`, and
  `TasksMax` per systemd unit as `memory`, `cpu`, and `tasks`, and every
  rctl rule on FreeBSD, with the subject, resource, action, amount, and
  source. Limits at the defaults are not listed.
- `network_neighbors` :: One row per neighbor heard on an interface by
  LLDP, CDP, and the like, by interface, chassis ID, and port ID: the
  switch or host on the other end, its `system_name` and description,
  its port and the port's description, the port's `vlan_id`, its
  `management_addresses` and `capabilities`, and which `source` said
  so, lldpd, networkd, or NetworkManager. A neighbor that is an
  instance is linked to it in `instance show` and blast radius, by its
  MAC, name, or management address. Skipped where no source runs.
- `arp` :: One row per ARP or NDP entry, by interface, family, and
  address, with its `mac`, `permanent` for a static entry, and `router`
  for a IPv6 neighbor that says it is one. The kernel's state for each
  is left out, as it changes by the minute. Dynamic entries come and go,
  so this is as of the last report, and agents do not send a new one
  just for them. `find` can search the MAC and address. Agents report
  these unless `network.arp` is in `inventory_skip`.
- `bridge_fdb` :: One row per MAC behind a port of a bridge, by bridge,
  VLAN, and MAC, with the `port` it is behind, its `vlan_id` on a bridge
  that filters VLANs, and `permanent` for a static entry. On a host with
  VMs or containers that is each guest's tap, vnet, veth, or epair, and
  for a bridge with a physical port, what is out on the network beyond
  it. Learned entries age out after minutes, so this is as of the last
  report, and agents do not send a new one just for them. `find` can
  search the MAC. Agents report these unless `network.bridge_fdb` is
  in `inventory_skip`.
- `wireless_radios` :: One row per Wi-Fi radio, by name, such as
  `phy0`, with its `driver`, `device`, `mac`, `bands`, 802.11
  `standards`, supported `modes`, regulatory `country`, and on OpenWrt
  its `config_name`, such as `radio0`, and if it is `disabled`.
- `wireless_interfaces` :: One row per interface on those radios, by
  name, with its `radio`, `mode`, such as `ap` or `station`, `ssid`,
  `bssid`, `frequency`, `channel`, `band`, `width`, `txpower`, and how
  it is secured: `auth` (`psk`, `sae`, `eap`, `owe`, `wep`, or
  `none`), `wpa`, the WPA versions, and `ciphers`. Also the `bridge` it is
  in, and for a station whether it is `connected`, its `signal`, and
  `tx_bitrate`, those two making no history as they change on every
  report. On OpenWrt, also its `config_name`, `network`, and whether a
  access point is `hidden`. `find` can search the MAC, BSSID, and SSID.
- `wireless_stations` :: One row per client of the access points, by
  interface and MAC, with its `signal`, `tx_bitrate`, `rx_bitrate`,
  `connected_time`, `inactive_ms`, and `authorized`. Clients come and
  go, so this is as of the last report, agents do not send a new one
  just for them, and only their coming and going makes history. `find`
  can search the MAC, and `inventory locate` shows the access point a
  MAC is joined to.
- `wireless_seen` :: One row per access point the instance can see, by
  BSSID, with its `ssid`, `hidden`, `frequency`, `channel`, `band`,
  `signal`, `auth`, `wpa`, `ciphers`, the `interface` that saw it,
  whether that one is `associated` to it, and whether it is the
  instance's `own`. As with clients, agents do not send a new one just
  for these. `find` can search the BSSID and SSID. Agents report these
  unless `seen` of `network.wireless` in `inventory_options` is off. All four wireless types are
  skipped when `network.wireless` is in `inventory_skip`.
- `listening` :: One row per listening TCP, UDP, or SCTP socket, by
  protocol, address, and port, with the commands and users holding it,
  and `packages`, those its processes run, their binaries and loaded
  libraries.
  A port open on many file descriptors, or shared by forked workers, is
  one row. The address `0.0.0.0` is any IPv4 address, `::` any IPv6
  one, and `*` both. UDP on a wildcard address with a port in the
  ephemeral range is left out, as most of that is client sockets on
  random ports. Agents report these unless `network.listening` is in `inventory_skip`.
- `oslvm_listening` :: The same inside the instance's jails and LXC,
  Incus, LXD, and nspawn containers, kept in the same table with the
  OSLVM in `oslvm`. Off unless the agent has `network.listening`
  in `inventory_oslvms`.
- `running_packages` :: One row per package something on the host is
  running, its binary or a library it has loaded, with the commands and
  services using it. With `packages` on `listening`, this is what gives
  each vulnerability its exposure in `vuln list`. Agents report these
  unless `packages.running` is in `inventory_skip`.
- `oslvm_running_packages` :: The same inside the instance's jails and
  containers, with the OSLVM in `oslvm`, if `packages.running` is in
  the agent's `inventory_oslvms`, which it is unless that is set.
- `users` :: One row per local user, read from the passwd and shadow
  files, never NSS, with its UID, GID, primary and supplementary groups,
  home, shell, comment, expire date, login class on FreeBSD, whether a
  password is set and locked, and the SHA256 fingerprints of its
  authorized keys. Hashes are never reported. Agents report these unless
  `users` is in `inventory_skip`.
- `groups` :: One row per local group, with its GID and members.
- `oslvm_users`, `oslvm_groups` :: The same inside the instance's
  jails, kept in the same tables with the jail in `oslvm`. Off unless
  the agent has `users` in `inventory_oslvms`.
- `sysctls` :: One row per sysctl kept for the next boot, the hardening
  ones every agent reads, such as `kernel.kptr_restrict`,
  `fs.protected_hardlinks`, `kern.securelevel`, and
  `security.bsd.see_other_uids`, plus those matching the agent's
  `globs` of `kernel.sysctls` in `inventory_options` globs, with its value now and the one kept. Agents
  report these unless `kernel` is in `inventory_skip`.
- `kernel_modules` :: One row per kernel module loaded or built in, plus
  those in the files `kernel_config` jobs manage, with whether each is
  loaded, built in, loaded at boot, and blacklisted, and `taint`, the
  flags it brought in, or `out_of_tree` for a FreeBSD port module.
- `fstab`, `oslvm_fstab` :: One row per fstab line, swap included, on the
  host, and in each running jail with a `mount.fstab`, its mount points as
  seen inside the jail, with whether each is mounted, or for swap,
  active. Agents report these unless `storage.mounts` is in `inventory_skip`.
- `zfs_datasets` :: One row per ZFS dataset, with its properties set on
  it or inherited, and where each was set. Agents report these unless
  `storage.zfs` is in `inventory_skip`, and leave out those matching
  `ignore` of `storage.zfs` in `inventory_options`.
- `bmc` :: The BMC, one row, or none without one, with its firmware
  revision, IPMI version, manufacturer, product, and interface, or why it
  could not be read, such as its driver not being loaded. Read in band
  via ipmitool. Agents report it unless `bmc` is in `inventory_skip`.
- `bmc_lan` :: One row per BMC LAN channel, with its IP, where it came
  from, static or DHCP, netmask, gateway, MAC, and VLAN.
- `bmc_users` :: One row per BMC user on each LAN channel, with whether
  it is enabled, its privilege, and if it can use IPMI messaging.
  Passwords are never reported.
- `time` :: How it keeps time, one row, with its timezone, whether the
  hardware clock keeps local time, which NTP daemon is in use, whether
  it is running, enabled, and says it is in sync, its stratum, the server
  it is synced to, and other time daemons running too. Agents report it
  unless `time` is in `inventory_skip`.
- `time_servers` :: One row per server of the NTP daemon in use, with
  its kind, such as pool, whether it is configured, in use, and the one
  synced to.
- `resolver` :: How it resolves names, one row, with what writes
  `/etc/resolv.conf`, whether it points at systemd-resolved's stub, the
  search domains and options in order, and the `hosts:` line of
  `/etc/nsswitch.conf`. Agents report it unless `network.resolver` is
  in `inventory_skip`.
- `dns_servers` :: One row per nameserver, in the order used, with the
  link systemd-resolved has it for. Behind the stub, those it forwards
  to.
- `hosts_entries` :: One row per `/etc/hosts` address, with its names,
  leaving out the localhost names, Debian's `ip6-*` ones, and the host's
  own short name and FQDNs.
- `boot` :: How it boots, one row, with UEFI or BIOS, whether Secure
  Boot is on, whether there is a TPM and its version, the boot loader,
  and on Linux the kernel command line and its params without
  `BOOT_IMAGE` and `initrd`. Agents report it unless `boot` is
  in `inventory_skip`, and not at all in jails or containers.
- `boot_settings` :: One row per boot loader setting, by file and name,
  such as GRUB's variables or FreeBSD's `loader.conf`, minus its
  `*_load` lines, which are kernel modules.
- `boot_environments` :: One row per FreeBSD boot environment, with
  whether it is booted from now, next, or only once. Only when `/` is on
  ZFS.
- `firmware` :: One row per physical NIC, GPU, and storage controller,
  and for the BIOS, BMC, TPM, and Intel ME, with its kind, PCI address,
  vendor, model, driver, driver version unless it is just the kernel's,
  and firmware. A storage controller's firmware is the RAID tool's
  where it has one, else the driver's. SR-IOV VFs are left out, as is
  anything with neither a firmware nor a driver version, but for a BMC
  that can not be read. Agents report these unless `firmware`
  is in `inventory_skip`, and the BMC unless `bmc` is too. Disk firmware is in
  `block_devices` and `raid_disks`.
- `ups` :: One row per UPS that NUT or apcupsd watches or drives, with
  the server it is watched on, null when local, its driver and port,
  NUT's role, whether it shuts the host down, and whether the daemon
  runs.
  Agents report these unless `power` is in `inventory_skip`.
- `certificates` :: One row per TLS certificate file ACME clients keep or
  services such as nginx, haproxy, and postfix use, keyed by path, with
  where it was found, its subject, common name, alt names, issuer,
  serial, validity in UTC, key type and size, signature algorithm,
  SHA256 fingerprint, whether it is self signed or a CA, and how many
  certificates the file has. A file a service names that is missing or
  holds no certificate has `error` set. `not_after` is ISO 8601 text,
  so it sorts and compares by time. Agents report these unless
  `tls.certificates` is in `inventory_skip`.
- `shares` :: One row per NFS export and Samba share, keyed by protocol
  and name, the export path for NFS or the share name for Samba, with
  its path, the file it is from, for NFS the filesystem it is on, and
  for Samba whether it is read only or open to guests. Its options are
  in `raw`. Agents report these unless `shares` is in `inventory_skip`.
- `share_clients` :: One row per client of each share. For NFS, a host,
  netgroup, network as CIDR, or `*`, with its options and the other
  paths on its line. For Samba, the users, groups, and hosts its options
  name, such as `valid users` and `hosts allow`.
- `share_settings` :: One row per Samba `[global]` setting not left at
  its default.
- `managed_files` :: One row per plain file under the agent's
  `file_paths`, the paths `files_deploy` jobs may change, with its
  sha256, size, mode, owner, and group, so `cmdb drift` can compare them
  with the CMDB. Symlinks are left out. Agents with no `file_paths`
  report none. See [Managed Files](files.md#drift).
- `trust_keys` :: One row per key the agent trusts for signed jobs, from
  its `allowed_signers` and its keyring, with the fingerprint,
  principals, namespaces, `valid_before`, and `active`, false for the
  keys of a keyring that ran out. `trust list` reads from this. Agents
  report these unless `inventory_trust` is off.
- `agent_settings` :: One row, the agent's own settings, whether signing
  is enforced, `required_signatures`, `unsigned_job_types`, `job_types`,
  `file_paths`, `file_checks`, `signing_name`, its keyring, its
  inventory settings, and `versions`, the System::InvAndConf it runs,
  with its areas and a digest of each section. `cmdb drift` uses these
  to say why something is unknown, and `job create` to warn of files an
  agent would refuse. When a section's digest is not the server's own,
  the two disagree on its fields, and the server logs which sections
  with each report till both run the same.

How full a filesystem or pool is, and whether it is healthy, is left to
LibreNMS.

Each row also has `raw`, a hash of OS specific extras, and when it was
first and last seen.
