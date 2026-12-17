# Support matrix

What each part of the report is collected on, what it reads or runs,
and where root matters. Only Linux and FreeBSD are supported:
`System::InvAndConf->collect` dies on any other OS.

How to read it:

- Linux, FreeBSD :: `yes` or `no`. For Linux, a list of distros means
  those distros have a backend of their own, as they differ from the
  generic Linux one.
- Uses :: The main tools run, or what is read when no tool is. A missing
  tool usually means the path is skipped, not that collecting fails.
- Root :: `yes` where data is missing without it, `no` where the code
  makes no such claim. Planning anything other than a dry run always
  needs root.

On a host where a part returns nothing to go by, its path is in the
report's `skipped`. A few parts give an empty result instead on the OS
they don't cover. Those are noted.

## host

| Path | Linux | FreeBSD | Uses | Root |
|---|---|---|---|---|
| host.system | Debian, RHEL, SUSE | yes | `/sys/class/dmi/id`, `kenv`, `systemd-detect-virt`, `needs-restarting` on RHEL | SMBIOS serials |
| host.fru | yes | yes | `ipmitool fru print` if a BMC device exists, else `dmidecode -t 39` | yes |
| host.watchdog | yes | yes | `/sys/class/watchdog`, `systemctl show`; `/dev/fido` and sysctls | no |
| host.slots | yes | yes | `dmidecode -t 9` | yes |

## cpu

| Path | Linux | FreeBSD | Uses | Root |
|---|---|---|---|---|
| cpu.packages, cpu.totals | yes | yes | `/proc/cpuinfo`, `lscpu`; sysctls, `dmidecode`, CPUID via `cpucontrol` | CPUID on FreeBSD |
| cpu.vulnerabilities | yes | yes | `/sys/devices/system/cpu/vulnerabilities`; `machdep.mitigations` sysctls | no |
| cpu.numa | yes | yes | `/sys/devices/system/node`; `vm.ndomains` and related sysctls | no |
| cpu.power | yes | yes | cpufreq and cpuidle in `/sys`; `dev.cpufreq`, `hw.acpi.cpu` sysctls | no |
| cpu.virtualization | yes | yes | CPU flags, `/sys/class/iommu`, kvm module params; `hw.vmm`, `/dev/vmm` | no |

## memory

| Path | Linux | FreeBSD | Uses | Root |
|---|---|---|---|---|
| memory.totals | yes | yes | `/proc/meminfo`; `hw.physmem`, `vm.swap_total` | no |
| memory.arrays | yes | yes | `dmidecode -t 16,17` | yes |
| memory.modules | yes | yes | `dmidecode -t 17` | yes |
| memory.hugepages | yes | no | `/sys/kernel/mm/hugepages` | no |

## pci, usb

| Path | Linux | FreeBSD | Uses | Root |
|---|---|---|---|---|
| pci.devices | yes | yes | `/sys/bus/pci`, `pci.ids`; `pciconf -lvc` | no |
| pci.slots | yes | no | `/sys/bus/pci/slots` | no |
| usb.devices | yes | yes | `/sys/bus/usb`; `usbconfig` | descriptors |

Inside a FreeBSD jail, where the devices are hidden, pci.devices and
usb.devices give an empty list.

## network

| Path | Linux | FreeBSD | Uses | Root |
|---|---|---|---|---|
| network.interfaces, .addresses, .routes, .link_settings, .optics | yes | yes | `ip`, `ethtool`; `ifconfig`, `netstat` | no |
| network.listening | yes | yes | `ss`; `sockstat` | processes, on Linux |
| network.arp | yes | yes | `ip neigh`; `arp`, `ndp` | no |
| network.bridge_fdb | yes | yes | `bridge`; `ifconfig` | no |
| network.neighbors | yes | yes | `lldpcli`, else `networkctl lldp`, else `nmcli` | lldpd's socket |
| network.resolver | yes | yes | `/etc/resolv.conf`, `nsswitch.conf`, `hosts`, `resolvectl` | no |
| network.vpn | yes | yes | WireGuard, IPsec, and OpenVPN configs, `wg show`, `swanctl` | `wg`, `swanctl` |
| network.dhcp_server | yes | yes | ISC dhcpd, Kea, and dnsmasq configs and leases | configs and leases only root can read |
| network.wireless | OpenWrt | no | `iw`, `hostapd_cli`, `wpa_cli`; `ubus` on OpenWrt | security info |

Without root, `network.vpn` only sees tunnels defined in files.

## storage

| Path | Linux | FreeBSD | Uses | Root |
|---|---|---|---|---|
| storage.block_devices | yes | yes | `/sys/block`, `lsblk`, `smartctl`; `geom`, `diskinfo`, `nvmecontrol` | SMART |
| storage.partitions | yes | yes | `/sys/block`; `gpart` | no |
| storage.filesystems | yes | yes | `df`, `mount`, `zpool` | no |
| storage.pools | yes | yes | `mdadm`, `vgs`; graid | no |
| storage.volumes | yes | yes | `lvs`, `zfs`; `graid` | no |
| storage.controllers | yes | yes | `/sys`; CAM | no |
| storage.raid | yes | yes | the vendor tool for each controller, see below | yes, for most vendor tools |
| storage.enclosures | yes | yes | `/sys/class/enclosure`; `sesutil` | no |
| storage.san | yes | yes | iSCSI and Fibre Channel in `/sys`; `iscsictl`, `ctladm` | no |
| storage.multipath | yes | yes | `multipathd`, else `dmsetup`; `gmultipath` | no |
| storage.mounts | yes | yes | `/proc/mounts`, fstab; `mount`, `swapctl`, `jls` | no |
| storage.swap | yes | yes | `/proc/swaps`; `swapctl -l`, `geli status`; ZFS encryption | no |
| storage.zfs | yes | yes | `zpool list`, `zfs list`, `zfs get` | no |

`storage.zfs` gives `{ loaded => 0 }` when ZFS isn't loaded.

`storage.block_devices` reads SMART with `smartctl -j -a -l devstat -n
standby`, so disks asleep are left asleep and have no health that time.
SSD wear is the standard ATA Device Statistics figure where there is
one, else a named wear attribute from smartctl's drive database. Disks
behind hardware RAID controllers are not read.

### RAID tools

`storage.raid` matches each controller in `storage.controllers` by
driver and tries its tools in turn until one reads it. A controller
none of them can read, as they are not installed, can't see it, or
fail, is listed in `unread`, with why in `unread_errors`, and the rest
are still read. The path is only skipped when the storage controllers
can't be found.

- SSACLI :: `ssacli`, `hpssacli`, or `hpacucli`. HP and HPE Smart
  Array. Linux only.
- SmartArray :: `cciss_vol_status`. Smart Array where ssacli isn't
  installed.
- MFI :: `mfiutil`, `mrsasutil`. MegaRAID. FreeBSD only, tried before
  StorCLI there.
- StorCLI :: `storcli64`, `perccli`. Broadcom, LSI, and Dell PERC
  MegaRAID.
- MegaCli :: Older MegaRAID.
- StorCLI2 :: `storcli2`. MegaRAID on `mpi3mr`.
- Arcconf :: `arcconf`. Adaptec and Microchip SmartRAID.
- Areca :: `cli64`. Areca ARC cards.
- TWCLI :: `tw_cli`. 3ware cards.
- SASIRCU :: `sas3ircu`, `sas2ircu`. IR volumes on LSI and Broadcom SAS
  HBAs.

## virtualization, firmware, bmc, power

| Path | Linux | FreeBSD | Uses | Root |
|---|---|---|---|---|
| virtualization.oslvms | yes | yes | `machinectl`, LXC tools; `jls` | no |
| virtualization.virtual_machines, .vm_disks | yes | yes | `virsh`; bhyve via `sysrc`, `zfs` | no |
| firmware.devices | yes | yes | `ethtool -i`, `devlink`, `/sys` vbios, `nvidia-smi`, `/sys/class/dmi/id`, `/sys/class/mei`, `/sys/class/tpm`; `dev.*` sysctls, `kenv`; `ipmitool mc info`, `tpm2_getcap` | no |
| bmc | yes | yes | `ipmitool` | yes |
| power.ups | yes | yes | NUT and apcupsd configs and pid files | no |

`firmware.devices` gives undef inside a jail or container, and `bmc`
inside a FreeBSD jail. `bmc` dies if a BMC is found but `ipmitool`
isn't installed.

`firmware.devices` takes storage controller firmware from
`storage.raid` where collected, else from the driver, and the BMC's from
`bmc` where collected, else reads `ipmitool mc info` itself, which needs
root. A device with neither a firmware nor a driver version is left
out, but a BMC that can't be read is still listed, with no firmware.
A TPM 2.0 is only listed if `tpm2_getcap`, from tpm2-tools, is installed
and can open it, which needs root or the `tss` group. The Intel ME is
Linux only, and not there on servers whose firmware hides it. SR-IOV VFs
are left out, as they share their physical function's firmware.

## boot

The whole area gives undef inside a jail or container.

| Path | Linux | FreeBSD | Uses | Root |
|---|---|---|---|---|
| boot.firmware | yes | yes | `/sys/firmware/efi`, Secure Boot efivar, TPM; `machdep.bootmethod` | no |
| boot.loader | yes | yes | `efibootmgr`; GRUB files and `grubby`, or `bootctl`; `loader.conf` | no |
| boot.cmdline | yes | empty | `/proc/cmdline` | no |
| boot.environments | no | yes | `bectl list` | no |
| boot.summary | yes | yes | `boot.firmware`, `boot.loader`, and `boot.cmdline` | no |

## kernel

| Path | Linux | FreeBSD | Uses | Root |
|---|---|---|---|---|
| kernel.sysctls | yes | yes | `/proc/sys`, `sysctl` | no |
| kernel.modules | yes | yes | `/proc/modules`, drivers in `/sys/bus`; `kldstat`, `devinfo`, `loader.conf` | no |
| kernel.taint | yes | no | `/proc/sys/kernel/tainted`, lockdown, module taints | no |
| kernel.crash_dumps | yes | yes | kexec in `/sys`, kdump and coredump configs; `dumpdev` sysctls, `sysrc` | no |

## locale, logging, audit

| Path | Linux | FreeBSD | Uses | Root |
|---|---|---|---|---|
| locale.default | Debian, Gentoo, Alpine | yes | the distro's locale file; `login.conf` | no |
| locale.available | yes | yes | `locale -a`; the locales dir | no |
| logging | yes | yes | process list, logrotate or newsyslog, `systemd-analyze cat-config` | no |
| audit | yes | yes | `auditctl -s`, `auditctl -l`; `audit_control` | on Linux |

## packages

| Path | Linux | FreeBSD | Uses | Root |
|---|---|---|---|---|
| packages.installed | Alpine, Arch, Debian, Gentoo, OpenWrt, RHEL, SUSE | yes | the package database | no |
| packages.updates | Alpine, Arch, Debian, OpenWrt, RHEL, SUSE | yes | `apt-get`, `dnf`, `zypper`, `checkupdates`, `apk`; `pkg` | no |
| packages.holds | Arch, Debian, RHEL, SUSE | yes | `apt-mark` and the like; `pkg` | no |
| packages.repos | Alpine, Arch, Debian, Gentoo, OpenWrt, RHEL, SUSE | yes | repo configs; `pkg` | no |
| packages.security | Arch, Debian, Gentoo, RHEL, SUSE | yes | `debsecan`, `arch-audit`, `glsa-check`, `dnf`, `zypper`; `pkg audit`; Trivy | no |
| packages.auto_updates | Debian, RHEL | yes | `apt-config`, `dnf-automatic` and `yum-cron` configs | no |
| packages.interpreters | yes | yes | perl, python, and php in `PATH` | no |
| packages.language_modules | yes | yes | the interpreters themselves | no |
| packages.proxy | yes | yes | `apt-config`, dnf, yum, zypper, and pkg configs, `/etc/environment` | no |
| packages.totals | Alpine, Arch, Debian, OpenWrt, RHEL, SUSE | yes | `packages.updates` | no |

Jails are reached via `jexec` on FreeBSD. Pointing the interpreter
parts at a jail on Linux gives undef. Updates on OpenWrt aren't known
after a reboot until `apk update` is run, as it keeps its indexes in
`/tmp`.

## services, shares, time, tls, users

| Path | Linux | FreeBSD | Uses | Root |
|---|---|---|---|---|
| services | systemd, OpenRC, procd | yes | `systemctl`, `rc-service` and `rc-update`, `ubus`; `service`, `sysrc` | no |
| shares.nfs | yes | yes | exports files, `exportfs -v`, `zfs get sharenfs` | no |
| shares.smb | yes | yes | `testparm -s`, `net usershare info`, `zfs get sharesmb` | no |
| shares.all | yes | yes | `shares.nfs` and `shares.smb` | no |
| time.zone | yes | yes | `timedatectl`, `/etc/localtime`, distro files, UCI on OpenWrt; `/var/db/zoneinfo` | no |
| time.sync | yes | yes | `chronyc`, `ntpq`, `ntpctl`, `timedatectl show-timesync`, UCI | no |
| time.summary | yes | yes | `time.zone` and `time.sync` | no |
| tls.certificates | yes | yes | certificate files known for each ACME client and service | certificates only root can read |
| users | yes | yes | `/etc/passwd`, `group`, `shadow`; `master.passwd`, `jexec pw` | password fields |

Services on Linux are picked by init system, not distro. On an init it
doesn't know, the path is skipped. `shares.smb` is empty without
`smbd`.

Users are read from the files, never via NSS, so users from LDAP or
NIS are not reported as local.

## Late parts

Collected last, from the rest of the report, see Late parts in
System::InvAndConf's POD.

| Path | Linux | FreeBSD | Uses | Root |
|---|---|---|---|---|
| packages.oslvm_scans | yes | yes | `trivy rootfs` on container roots, `trivy image` on Docker and Podman images | container roots |
| packages.running | yes | yes | `/proc/PID/exe` and `maps`; `procstat -b -v`; the package database | other users' processes |
| services.stale_processes | yes | yes | `/proc/PID/exe`, `maps`, and `cgroup`; `procstat -b -v`, `services.rows` | other users' processes |
| services.resource_limits | systemd | yes | `systemctl show` for the services in `services.rows`; `rctl` | `rctl` |

`packages.oslvm_scans` only runs with `packages.security` asked for
inside OSLVMs. Without Trivy or a `state_dir`, what it would scan is
skipped. `services.resource_limits` is empty on Linux without systemd,
and on FreeBSD `rctl` fails unless `kern.racct.enable=1`.
