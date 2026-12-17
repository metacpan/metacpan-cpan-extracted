# OSLVMs and Virtual Machines

## OSLVMs

`oslvms` are the OS level virtualization machines, the jails and
containers that share the system's kernel. Hosted VMs are not OSLVMs,
see [Virtual Machines](#virtual-machines). How busy they are is left
to OSLV::Monitor and LibreNMS.

Each source is only used if its tool is installed, and for those with
a daemon, if its socket is there, so a stopped Docker means no
containers rather than a failure. One that is there but fails has the
whole section skipped.

| Kind | Source | Notes |
|---|---|---|
| `jail` | `jls`, `freebsd-version -j`, `ifconfig -j` for VNET | Running ones only, as jls knows no others |
| `docker`, `podman` | `ps -a`, `inspect`, `image inspect` | Podman on FreeBSD too |
| `lxc` | `lxc-ls -1`, `lxc-info` | |
| `incus`, `lxd` | `incus list` or `lxc list`, as JSON | Instances of type `container` only |
| `nspawn` | `machinectl list` | Running ones only |

- The OS release of a running container is read through
  `/proc/$pid/root`, and of an Incus or LXD one from its image.
- `managed_by` is `compose:$project` for Compose and podman-compose
  containers, and for jails, `bastille`, `iocage`, `pot`, `appjail`, or
  `ezjail`, going by where their roots are or ezjail's config.
- Only root's Podman containers are seen, not rootless ones of other
  users.

## Virtual Machines

`virtual_machines` are the VMs hosted on the system, each with its own
kernel. The same rules apply as for OSLVMs, each source only used if
installed and its socket is there, and a failing one skipping the
section.

| Kind | Source | Notes |
|---|---|---|
| `bhyve` | vm-bhyve configs under `vm_dir`, `/dev/vmm` | Others running are listed by name only |
| `libvirt` | `virsh -r list` and `virsh -r dumpxml` on `qemu:///system` | Read only, so no polkit rule is needed |
| `incus`, `lxd` | `incus list` or `lxc list`, as JSON | Instances of type `virtual-machine` only |

Incus and LXD run both containers and VMs, from the one list. Each
instance goes by its `type`, a `container` to `oslvms` and a
`virtual-machine` here, so none is in both. One with no type, as from
LXD before 4.0, which had no VMs, is a container, and any other type is
in neither.
