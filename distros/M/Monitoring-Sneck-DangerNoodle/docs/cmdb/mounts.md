# Mounts From the CMDB

A system's `mounts` var says which mounts and swap the instance should
have. `mount_config` jobs apply it and `cmdb drift` checks it. It is
for what should be the same across the fleet, such as NFS shares, not
every mount a machine has. Everything it does not name is left alone,
the other lines of fstab included. On the agent side, see the agent's
[Storage Jobs](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle-Agent/blob/main/docs/storage.md).

```json
{ "mounts": {
    "mounts": {
      "/srv/nfs": { "device": "nas:/export/srv", "fstype": "nfs", "options": "ro,soft,_netdev" },
      "/scratch": { "device": "tmpfs", "fstype": "tmpfs", "options": "size=2g" },
      "/old":     { "state": "absent" } },
    "swap":  { "/dev/ada0p3.eli": {} },
    "jails": {
      "www": { "mounts": { "/srv/data": { "device": "/data/www", "fstype": "nullfs" } } } } } }
```

- `mounts` :: Mount points to a state, each with `device`, `fstype`,
  `options`, `dump`, and `pass`.
  - `mounted` :: The default. In fstab and mounted.
  - `unmounted` :: In fstab with `noauto`, and not mounted.
  - `absent` :: Removed.
- `swap` :: Devices to a `state` (`present`, the default, or `absent`)
  and `options`.
- `jails` :: FreeBSD only. Mounts for a running jail's fstab, the file
  its `mount.fstab` in jail.conf names. The host mounts them under the
  jail's path, and mount points are as seen inside the jail.

On Linux, `x-systemd.automount`, `x-systemd.requires=`, `_netdev`,
`nofail`, and the like are ordinary options and pass through unchanged.
A mount point a systemd `.mount` unit already owns is refused.

## Setting It Up

```
dangernoodle job create -t mount_config -g web --simulate
dangernoodle job create -t mount_config -g web --allow-remove
```

In order:

1. Each named line of fstab is replaced, added, or removed.
2. On Linux with systemd, the units are reloaded.
3. Mounts are unmounted and swap turned off.
4. Mount points are made.
5. Mounts are mounted, or remounted if their line changed.
6. Swap is turned on.

- `--allow-remove` :: Needed to unmount and remove mounts and swap
  wanted `absent`.
- `--force` :: Allows unmounting `/`, `/usr`, `/var`, `/home`, and the
  like, or what holds them or the agent's own dir. Also allows turning off
  the last swap, mounting a device that is not found, and remounting a
  mount from another device.

A busy mount is never forced off, so that step fails. The flags every
config job takes, such as `--simulate`, and what an invalid var does,
are on [Config Jobs](config-jobs.md).

## Drift

Each mount and swap is compared with the fstab entries in the
inventory, those in jails named as `jail/www|/srv/data`. A mount drifts
if it is missing from fstab, its device, type, or options differ, or it
is not mounted. An `unmounted` one drifts if mounted or missing
`noauto`. Options are only compared where given, in any order. The
source device is only compared when given directly, not as `UUID=` and
the like.

## Capture

`cmdb capture` gives the fstab entries, less pseudo filesystems such
as `tmpfs` and `devfs`, on the host and in jails. See
[Capture](capture.md).
