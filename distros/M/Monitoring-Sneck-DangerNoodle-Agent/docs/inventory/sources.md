# Where It Comes From

## Linux

- `system` :: `/etc/os-release`, `/sys/class/dmi/id/*`,
  `/proc/meminfo`, `/proc/stat` for the boot time, `/etc/machine-id`,
  `/proc/swaps` for whether swap is encrypted, and for the MAC
  framework `/sys/fs/selinux/enforce` and `/etc/selinux/config`, or
  `/sys/module/apparmor/parameters/enabled` and
  `/sys/kernel/security/apparmor/profiles`.
- `cpus` :: `/sys/devices/system/cpu/cpu*/topology` and `/proc/cpuinfo`,
  which also has the microcode revision, with vendor and model names
  from `lscpu` where cpuinfo lacks them, as on ARM.
- `cpu_vulnerabilities` :: `/sys/devices/system/cpu/vulnerabilities/*`.
- `memory_arrays` :: `dmidecode -t 16,17`, if installed.
- `memory_modules` :: `dmidecode -t 17`, if installed.
- `pci_devices` :: `/sys/bus/pci/devices/*`, with names from `pci.ids`
  if found. `numa_node` of `-1` means none.
- `pci_slots` :: `/sys/bus/pci/slots/*`.
- `system_slots` :: `dmidecode -t 9`, if installed.
- `usb_devices` :: `/sys/bus/usb/devices/*`.
- `block_devices` :: `/sys/block/*`, filled in by `lsblk` if installed,
  minus loop, ram, zram, device mapper, md, nbd, floppy, and ZFS zvols.
  SMART is from `smartctl -j -a -l devstat -n standby`, which leaves
  disks asleep, with SSD wear from ATA Device Statistics where there,
  else a named wear attribute.
- `network_interfaces` :: `/sys/class/net/*`, minus loopback and veth
  ends. One with a `device` link is physical, otherwise its kind is the
  `DEVTYPE` in its `uevent` or its `bonding` or `bridge` dir, with
  members from `bonding/slaves` and `brif/*`, VLAN IDs and parents from
  `/proc/net/vlan/config`, and parents otherwise from `iflink`. What
  sysfs does not say, such as macvlan and ipvlan, is asked of
  `ip -d -j link`.
- `ip_addresses` :: `ip -j addr show`.
- `storage_controllers` :: `/sys/class/scsi_host/*`, one per PCI device,
  with the model, firmware, and SAS address from the driver's host attrs
  where it has them, such as mpt3sas, and FC WWNs from
  `/sys/class/fc_host/*`. A disk's controller is the PCI device above
  its SCSI host in its sysfs path. USB storage and hosts without a PCI
  device, such as iSCSI, are left out.
- `partitions` :: `/sys/block/*/*/partition`, filled in by `lsblk` if
  installed.
- `filesystems` :: `/proc/self/mounts` and `df -P -k -l`.
- Encryption, in `block_devices`, `partitions`, and `filesystems` ::
  `/sys/block/dm-*`, whose `dm/uuid` and `slaves` say what each mapper
  is and sits on, `lsblk -J -o NAME,TYPE,FSTYPE,FSVER,PKNAME`, and if
  the zfs module is loaded, `zfs get encryption` and `zpool status`.
- `storage_pools` :: `zpool` if the zfs module is loaded,
  `/proc/mdstat` with UUIDs from `mdadm` if installed, and `vgs`, `pvs`,
  and `lvs` if installed.
- Virtualization :: `systemd-detect-virt`. Without it, containers are
  found by PID 1's `container` env var, `/.dockerenv`,
  `/run/.containerenv`, WSL's kernel release, and `/proc/vz`, and VMs by
  `/sys/hypervisor/type`, the DMI vendor, and the CPU's hypervisor flag.

## FreeBSD

- `system` :: `freebsd-version -u`, falling back to `/etc/os-release`,
  `kenv` for the SMBIOS values, `sysctl` for `hw.physmem`,
  `vm.swap_total`, `kern.boottime`, and `kern.hostuuid`, `swapctl -l`
  for whether swap is encrypted, and `kldstat -v` for the `mac_*`
  modules loaded.
- `cpus` :: `dmidecode -t 4` if installed, otherwise CPUID via
  `cpucontrol` if the cpuctl module is already loaded, which also counts
  the packages, otherwise one package from `sysctl`. dmesg is never used,
  as the boot messages can be gone by the time it is read. The microcode
  revision is MSR `0x8b` via `cpucontrol -m`, if cpuctl is loaded.
- `cpu_vulnerabilities` :: The `machdep.mitigations` sysctls, or on an
  older FreeBSD `vm.pmap.pti`, `hw.ibrs_active`,
  `hw.spec_store_bypass_disable_active`, and `hw.mds_disable_state`.
- `memory_arrays` :: `dmidecode -t 16,17`, if installed.
- `memory_modules` :: `dmidecode -t 17`, if installed.
- `pci_devices` :: `pciconf -lvc`. A VF's physical function is worked out
  from the physical function's SR-IOV RID offset and stride. The NUMA
  node is the `dev.DRIVER.UNIT.%domain` sysctl, so a device without a
  driver has none.
- `pci_slots` :: Not collected on FreeBSD yet.
- `system_slots` :: `dmidecode -t 9`, if installed.
- `usb_devices` :: `usbconfig` and `usbconfig dump_device_desc`. FreeBSD
  has no stable port path, so devices without a serial are keyed by
  their ugen name.
- `block_devices` :: `geom disk list`, with SMART as on Linux, nvd disks
  through their nvme controller.
- `network_interfaces` :: `ifconfig`, for every interface but loopback
  and epairs, with the kind from its `groups:` line, a VLAN's ID and
  parent from its `vlan:` line, lagg and bridge members from its
  `laggport:` and `member:` lines, a wlan's parent from
  `net.wlan.N.%parent`, and one with no group being physical if it has
  a `dev.` sysctl tree.
- `ip_addresses` :: `ifconfig`, for every interface.
- `storage_controllers` :: `camcontrol devlist -v`, each bus followed up
  its `dev.` sysctl tree to the PCI device, with the model from `%desc`,
  and the firmware and FC WWNs from the driver's sysctls where it has
  them, such as mpr and isp. The same list maps disks to controllers.
  USB, NVMe, and iSCSI are left out.
- `partitions` :: `gpart list`.
- `filesystems` :: `mount -p` and `df -P -k -l`.
- Encryption, in `block_devices`, `partitions`, and `filesystems` ::
  `geli status` if `kern.geom.eli.version` says GELI is loaded, and if
  ZFS is, `zfs get encryption` and `zpool status`.
- `storage_pools` :: `zpool` if ZFS is loaded, and `gmirror list` if
  gmirror is. Neither is run otherwise, as that would load the module.
- Virtualization :: A jail if `security.jail.jailed` is 1, otherwise
  `kern.vm_guest`, with `hv` and `vbox` named `microsoft` and `oracle`
  to match Linux.
