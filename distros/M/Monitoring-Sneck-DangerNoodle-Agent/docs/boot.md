# Boot Jobs

`boot_config` tasks set up the host's boot loader as the `boot` var of
the instance's CMDB system says, which the server hands out as
`config.json`. The work is done by
[System::InvAndConf::Boot](https://github.com/VVelox/System-InvAndConf). Nothing takes
effect until the next boot, which the task's output says when it
changed anything.

## The Config

```json
{ "kernel_params": { "set": { "mitigations": "off" }, "flags": [ "quiet" ], "absent": [ "splash" ] },
  "grub": { "GRUB_TIMEOUT": "3" } }
```

- kernel_params :: Linux only, params to `set` with a value, `flags`
  without one, and those `absent`.
- grub :: Linux only, GRUB settings, other than the kernel command line.
- systemd_boot :: Linux only, systemd-boot `loader.conf` keys to values.
- loader :: FreeBSD only, `/boot/loader.conf` names to `set` and those
  `absent`, other than `*_load` ones, which are kernel modules.

See the server's
[Boot From the CMDB](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle/blob/main/docs/cmdb/boot.md)
for more.

## What Is Done

- GRUB :: `/etc/default/grub` is edited a setting at a time, then
  `grub.cfg` made again via `update-grub`, `grub2-mkconfig`, or
  `grub-mkconfig`, which is not done if the edit failed. Where boot
  loader spec entries hold the kernel args, as on RHEL, `grubby
  --update-kernel=ALL` changes those too.
- systemd-boot :: The `options` line of each Type #1 entry of this
  install is edited, as is `/etc/kernel/cmdline`, for kernels installed
  later. `systemd_boot` keys go in `loader/loader.conf` on the EFI
  system partition, whose files are not chmod or chowned, as it is FAT.
- FreeBSD :: `/boot/loader.conf` is edited a name at a time.

Edits are atomic, and refused if the file changed since the plan was
made.

## Refused

These fail the task, the rest of it still being done:

- Params that can keep the host from booting, such as `root` and
  `init`, or FreeBSD's `vfs.root.mountfrom`, without
  `allow_boot_params`, as is turning systemd-boot's `editor` on.
- A setting a file read after the one edited also sets, such as a
  Debian `/etc/default/grub.d/*.cfg` or FreeBSD's
  `/boot/loader.conf.local`, or a systemd-boot `timeout` or `default`
  set via `bootctl`, as the edit would not take.
- `grub` on systemd-boot, or `systemd_boot` on GRUB.
- systemd-boot kernel params where it boots unified kernel images, as
  rebuilding and signing those is not done yet, or where the EFI system
  partition is not mounted or a entry has no `options` line.
- A kernel command line built from a command or a variable set
  elsewhere, as what it ends up as can not be told.
