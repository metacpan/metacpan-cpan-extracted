# Storage Jobs

`mount_config` and `zfs_config` tasks set up the mounts, swap, and ZFS
datasets the instance's CMDB system names, handed out as
`config.json`. The work is done by
[System::InvAndConf::Storage](https://github.com/VVelox/System-InvAndConf). These are
for what is meant to be the same across the fleet, such as NFS shares.
Everything not named is left alone.

## Mounts

```json
{ "mounts": {
    "/srv/nfs": { "device": "nas:/export/srv", "fstype": "nfs", "options": "ro,soft,_netdev" },
    "/scratch": { "device": "tmpfs", "fstype": "tmpfs", "options": "size=2g" },
    "/old":     { "state": "absent" } },
  "swap":  { "/dev/ada0p3.eli": {} },
  "jails": { "www": { "mounts": { "/srv/data": { "device": "/data/www", "fstype": "nullfs" } } } } }
```

- mounts :: Mount points to `mounted`, the default, `unmounted`, in
  fstab with `noauto`, or `absent`, with `device`, `fstype`, `options`,
  `dump`, and `pass`.
- swap :: Devices to `present`, the default, or `absent`.
- jails :: FreeBSD only. Mounts in the fstab a running jail's
  `mount.fstab` in jail.conf names, under the jail's path, mount points
  given as seen inside the jail.

Each named line of fstab is replaced, added, or removed, the rest left
as it is. Then, in order:

1. On Linux with systemd, `systemctl daemon-reload`, so its units match.
2. Mounts wanted unmounted or absent are unmounted, and swap turned off.
3. Missing mount points are made.
4. Mounts are mounted, or remounted if their line changed, and swap
   turned on.

`x-systemd.automount`, `x-systemd.requires=`, `_netdev`, `nofail`, and
the like are plain options and pass through. A mount point a systemd
`.mount` unit already owns is refused, as is swap a `.swap` unit does.

## ZFS

```json
{ "datasets": {
    "zroot/srv":      { "properties": { "compression": "zstd", "atime": "off" } },
    "zroot/srv/pg":   { "properties": { "recordsize": "16K", "mountpoint": "/var/db/postgres" } },
    "zroot/vm/web01": { "type": "volume", "properties": { "volsize": "40G" } },
    "zroot/srv/b":    { "inherit": [ "compression" ] },
    "zroot/srv/old":  { "state": "absent" } } }
```

Datasets only, never pools. Missing ones are made, parents first.
Differing properties are set, `inherit` ones reset, then absent ones
destroyed, deepest first. Nothing is done
unless ZFS is loaded and the pool imported. Encrypted datasets are not
handled yet.

## Flags

- allow_remove :: Remove mounts and swap wanted absent, and destroy
  datasets. Otherwise each is skipped, saying so, without failing.
- force :: Do what is otherwise refused, below.
- dry_run :: Lists what would be done, changing nothing.

## Refused

These fail the task...

- Without `force`, unmounting `/`, `/usr`, `/var`, `/home`, and the like,
  or what holds them or the agent's own dir, turning off the last swap,
  mounting a device not found, changing a mounted mount's device, and
  shrinking a volume.
- Without `force`, destroying a dataset with children or snapshots,
  then done with `zfs destroy -r`.
- Always, destroying a pool's root dataset, a boot environment, or a
  dataset holding a system path or the agent's dir.
- Changing a property only settable when a dataset is made, such as
  `casesensitivity`.
- A jail not running, or without a `mount.fstab`.

A busy mount is never forced off, so that step fails instead. A step
failing skips the later steps of its mount or dataset, but not the rest.
