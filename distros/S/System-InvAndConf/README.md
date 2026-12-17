# System::InvAndConf

Inventory and configuration of Linux and FreeBSD systems: what a host
is made of and what runs on it, and setting it up. It uses kernel
interfaces where it can and tools only where it has to.

It is split into areas. Each has an entry point that can be used on its
own, and inside each, what reads is kept apart from what changes:

- `System::InvAndConf::AREA` :: The area's entry point, collecting its
  inventory.
- `System::InvAndConf::AREA::Inventory::*` :: What reads.
- `System::InvAndConf::AREA::Config::*` :: What changes.
- `System::InvAndConf::AREA::*` :: Parsers and helpers both use.

The areas are:

- Audit :: The audit daemon, auditd, if auditing is on, and how many
  rules are loaded, with a hash of them.
- BMC :: The BMC's firmware, network settings, and users, read in band
  via IPMI, and setting them up.
- Boot :: UEFI or BIOS, Secure Boot, the TPM, the boot loader and its
  settings, the kernel command line, and FreeBSD boot environments, and
  setting the loader up.
- CPU :: CPU packages, their cores, threads, and flags, NUMA nodes,
  power settings such as the governor and turbo, whether it can host
  VMs, and the CPU vulnerabilities the kernel knows of and whether each
  is mitigated.
- Firmware :: NIC, GPU, and storage controller firmware and driver
  versions, and the BIOS, BMC, TPM, and Intel ME firmware, in one place.
- Host :: The OS, SMBIOS, the FQDN and if its reverse lookup matches,
  virtualization, if a reboot is needed, FRU data, such as power
  supplies, from the BMC or SMBIOS, the hardware watchdog and what
  feeds it, and every slot the board lists, PCIe, M.2, SIM, and the
  like, with which are in use.
- Kernel :: Sysctls and kernel modules, now and for the next boot, the
  kernel's taint and lockdown mode, whether a panic would leave a
  crash dump and where, and setting them.
- Locale :: The default locale and the locales there, jails included,
  and setting them up via locale.gen, localectl, or login.conf.
- Logging :: The syslog daemon, log rotation, and journald's settings,
  and setting up remote syslog, journald retention, and rotation via
  drop-ins.
- Memory :: Memory modules, the memory arrays with their ECC, most
  memory, and slots used and free, and hugepages.
- Network :: Interfaces, physical and virtual, addresses, static or
  from DHCP or SLAAC, routes, listening sockets, the ARP and NDP
  tables, bridge forwarding tables, name resolution,
  WireGuard, IPsec, and OpenVPN tunnels, the scopes, reservations, and
  leases of ISC dhcpd, Kea, and dnsmasq, and what is on the other end of
  each interface by LLDP or CDP, and setting them up via rc.conf,
  netplan, NetworkManager, or ifupdown, LLDP via lldpd, and the scopes
  and reservations of Kea or dnsmasq. Also Wi-Fi radios, their
  interfaces and clients, and the networks seen, on Linux.
- Packages :: Installed packages, pending updates, holds, repos, known
  vulnerabilities, automatic updates, and the proxies the package tools
  use, and installing, removing, upgrading, holding, and managing repos.
- PCI :: PCI devices, their IOMMU group, slot, PCIe link speed and
  width, now and the most each can do, and SR-IOV VFs, and the PCI hot
  plug slots, and if a card is in each.
- Power :: The UPSes NUT or apcupsd watch, and if they shut the host
  down.
- Services :: Services and their vars, listed and changed via the
  system's own service manager.
- Shares :: NFS exports and Samba shares, who they are shared with, and
  setting them up.
- Storage :: Disks, with TRIM, SMART health, and SSD wear, partitions,
  filesystems, with whether TRIM is sent for them, pools, LVM logical
  volumes, ZFS zvols, and graid volumes, storage controllers, hardware
  RAID, enclosures, iSCSI and Fibre Channel, multipath, mounts, swap,
  and ZFS datasets, and setting mounts and datasets up.
- Time :: The timezone and NTP daemon, its servers, and if it is in
  sync, and setting them up.
- TLS :: The TLS certificates ACME clients and tools such as Proxmox and
  Kubernetes keep, and services such as nginx, haproxy, postfix,
  PostgreSQL, and OpenVPN use, with their names, issuer, and expiry.
- USB :: USB devices.
- Users :: Local users, groups, and SSH keys, jails included, and
  changing them.
- Virtualization :: Jails, containers, and hosted VMs, their disks, and
  if they start on boot.

DangerNoodle, the config management tool this is built for, is the name
in the marks the Config modules leave on what they write: file names
starting `dangernoodle-`, marker lines such as `# dangernoodle NAME`, and
`Managed by DangerNoodle` headers. They tell what it manages apart from
what was there before. Another tool can set its own names in
`$System::InvAndConf::Util::TOOL_NAME`, used in file names and markers,
and `$System::InvAndConf::Util::TOOL_DISPLAY_NAME`, used in headers.
Set them once for a host and leave them, as what was written under the
old names is no longer seen as managed.

```perl
use System::InvAndConf;

# everything, as a tree, such as storage.san and cpu.vulnerabilities
my $report = System::InvAndConf->collect;

# some of it, with options for an area and one of its parts
my $report = System::InvAndConf->collect(
    want     => [qw(cpu storage.raid storage.zfs packages)],
    storage  => { zfs => { ignore => ['zroot/iocage/**'] } },
    packages => { unfixed => 1 },
);

# an area, or one part, directly
use System::InvAndConf::Storage::Inventory::RAID;
my $raid = System::InvAndConf::Storage::Inventory::RAID->collect;

# changes are planned first, so the steps can be checked, then applied,
# each config unit in turn, those needing one that failed left alone
my $plan = System::InvAndConf->plan(
    config => {
        zfs  => { datasets => { 'zroot/srv' => { properties => { compression => 'zstd' } } } },
        time => { timezone => 'UTC', daemon => 'chrony', allow_daemon_change => 1 },
    },
);
my $result = System::InvAndConf->apply($plan);

# or one unit directly
use System::InvAndConf::Packages::Config;
my $plan   = System::InvAndConf::Packages::Config->plan( action => 'install', packages => ['curl'] );
my $result = System::InvAndConf::Packages::Config->apply($plan);
```

Each module's POD lists what it gives and takes. How it all fits
together, extending it, testing it, and what runs where are covered in
[docs/](docs/README.md).

## Extending

Another distro can add an area, such as System::InvAndConf::Poudriere.
It is named for its module, here `poudriere`. Its entry point has a
`%AREA` saying where it goes and its config units, and a `%SECTIONS`
of what of its inventory an agent reports, and once registered it is
collected, planned, and applied along with the rest:

```perl
package System::InvAndConf::Poudriere;

our %AREA = (
    configs => [
        { key => 'poudriere', module => 'System::InvAndConf::Poudriere::Config', needs => ['zfs'], before => ['services'] },
    ],
);

our %SECTIONS = ( poudriere_jails => { path => 'poudriere.jails', key => ['name'] } );

# elsewhere, that one
System::InvAndConf->register_area('System::InvAndConf::Poudriere');
# or every one installed
System::InvAndConf->register_installed;
```

An area's entry point goes directly under System::InvAndConf, as
`System::InvAndConf::NAME`, in a distro named `System-InvAndConf-NAME`,
with a line starting `our %AREA`. That is what `register_installed`
looks for, loading only those modules, and what makes it findable on
CPAN. Nothing is registered until it is called. `areas` and
`config_units` list what is registered, in order.

Each unit's planning is given `planned`, the plans of those before it,
so it can count on what they will do. A unit makes its plan via
System::InvAndConf::Steps' `start_plan`, `add_steps`, and `skip`, and
applies it via its `apply`, as those here do. Its tests can check the
area, its parts, its units, their plans, and the rows of its sections
are as expected via System::InvAndConf::Test's `area_ok`, `part_ok`,
`unit_ok`, `plan_ok`, and `section_ok`. See the Extending section of System::InvAndConf's POD for
the details.

## Install

### From source

```
git clone https://github.com/VVelox/System-InvAndConf.git
cd System-InvAndConf
cpanm --installdeps .
perl Makefile.PL
make
make test
make install
```

### FreeBSD

```
pkg install p5-JSON p5-JSON-XS p5-File-Slurp p5-XML-LibXML p5-Config-Tiny p5-Algorithm-Diff p5-Net-SSLeay p5-App-cpanminus dmidecode
cpanm System::InvAndConf
```

### Debian

```
apt-get install libjson-perl libjson-xs-perl libfile-slurp-perl libxml-libxml-perl libconfig-tiny-perl \
    libalgorithm-diff-perl libnet-ssleay-perl cpanminus dmidecode pci.ids
cpanm System::InvAndConf
```

### OpenWrt

OpenWrt 25.12 and later, which use apk. Only inventory works so far.
Nothing can be changed yet.

Several of the CPAN modules needed are not packaged for OpenWrt, so it
is used via a fatpacked build, such as the DangerNoodle agent's, whose
docs list the Perl packages needed. The busybox `ip` and the like can
not give the JSON read here, so install the full ones.

```
apk update
apk add ip-full ip-bridge ss lsblk lscpu pciutils usbutils ethtool iw
```

- dmidecode :: Also worth adding on x86. Most routers have no SMBIOS,
  so the board comes from the device tree instead.
- Services :: Listed via procd, from `/etc/init.d`, `/etc/rc.d`, and
  `ubus`.
- Time :: busybox ntpd's servers and the zone come from
  `/etc/config/system`.
- Updates :: OpenWrt keeps the package indexes in `/tmp`, so pending
  updates are not known after a reboot until `apk update` is run.
- Wi-Fi :: Needs `iw`. Radio and interface names in
  `/etc/config/wireless`, and how each is secured, come from ubus.

### Optional Tools

Each adds to what is reported or what can be set up.

- dmidecode :: Memory modules and arrays, the slots on the board,
  power supplies where there is no BMC, and CPU details on FreeBSD.
- smartctl :: Disk health, bad sectors, and SSD wear, 7.0 or newer for
  all of it. `smartmontools` on Debian and FreeBSD.
- multipathd :: Path states of dm-multipath devices, else dmsetup.
- wg, swanctl :: WireGuard tunnels with no config file, and strongSwan
  connections set up in swanctl rather than ipsec.conf. Both need root.
- lsblk, lscpu, pci.ids :: Fuller disk, CPU, and PCI names on Linux.
- systemd-detect-virt :: Virtualization on Linux.
- needs-restarting :: Reboots needed on RHEL.
- ipmitool :: The BMC, and FRU data.
- efibootmgr :: UEFI boot entries.
- lldpd :: Neighbors on Linux and FreeBSD, by LLDP, CDP, and the like,
  and setting LLDP up. `lldpd` on Debian, `net-mgmt/lldpd` on FreeBSD.
  systemd-networkd and NetworkManager are read where it is not, if they
  have LLDP on. Intel i40e and ice NICs need their firmware LLDP agent
  turned off before anything is heard on them, which `firmware_agent`
  in the `lldp` key does, via `ethtool --set-priv-flags` on Linux and
  sysctl on FreeBSD. That agent also does DCBX, so leave it on where
  DCB is used.
- ethtool :: NIC firmware and driver versions on Linux, beyond the
  drivers that answer devlink, and NIC link settings.
- iw :: Wi-Fi radios, interfaces, clients, and the networks seen, on
  Linux. Needed where there are radios.
- hostapd_cli, wpa_cli :: How Wi-Fi access points and stations are
  secured, on Linux. `hostapd` and `wpasupplicant` on Debian.
- nvidia-smi :: NVIDIA GPU video BIOS and driver versions where
  `/proc/driver/nvidia` lacks them, as on FreeBSD.
- ssacli :: HP and HPE Smart Array volumes, disks, cache, and battery,
  Gen10 and later included, on Linux. From HPE.
- cciss_vol_status :: The same for Smart Array where ssacli is not
  installed. `cciss-vol-status` on Debian.
- storcli, perccli, or MegaCli :: The same for Broadcom, LSI, and Dell
  PERC MegaRAID. From Broadcom or Dell. On FreeBSD, mfiutil and
  mrsasutil from the base system are used first.
- storcli2 :: The same for Broadcom's SAS4 and SAS5 MegaRAID and Dell
  PERC 12 and 13, on `mpi3mr`. From Broadcom, or `sysutils/storcli2` on
  FreeBSD. Not needed for the eHBAs on the same driver.
- arcconf :: The same for Adaptec and Microchip SmartRAID. From
  Microchip, or `sysutils/arcconf` on FreeBSD.
- cli64 :: The same for Areca ARC cards. From Areca, or
  `sysutils/areca-cli` on FreeBSD.
- tw_cli :: The same for 3ware cards. From old LSI or Avago archives.
- sas3ircu, sas2ircu :: IR mode volumes on LSI and Broadcom SAS HBAs.
  From Broadcom. Only needed where the OS shows such a volume.
- debsecan :: Package vulnerabilities on Debian and Ubuntu.
- arch-audit, pacman-contrib :: Package vulnerabilities and pending
  updates on Arch.
- gentoolkit :: Package vulnerabilities on Gentoo, via `glsa-check`.
- [Trivy](https://trivy.dev/) :: Vulnerabilities in language packages,
  and OS packages with no native check.

## License

LGPL 2.1
