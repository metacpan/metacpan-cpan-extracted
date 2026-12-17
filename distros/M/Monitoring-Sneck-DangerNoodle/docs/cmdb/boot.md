# Boot From the CMDB

A system's `boot` var says how the instance's boot loader should be set
up. `boot_config` jobs apply it and `cmdb drift` checks it. Nothing
takes effect until the next boot. On the agent side, see the agent's
[Boot Jobs](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle-Agent/blob/main/docs/boot.md).

```json
{ "boot": {
    "kernel_params": { "set": { "mitigations": "off", "iommu": "pt" }, "flags": [ "quiet" ], "absent": [ "splash" ] },
    "grub": { "GRUB_TIMEOUT": "3" } } }
```

```json
{ "boot": {
    "kernel_params": { "flags": [ "quiet" ] },
    "systemd_boot": { "timeout": "3", "editor": "no" } } }
```

```json
{ "boot": {
    "loader": { "set": { "autoboot_delay": "3" }, "absent": [ "beastie_disable" ] } } }
```

- `kernel_params` :: Linux only.
  - `set` :: Names to values, such as `mitigations=off`.
  - `flags` :: Params without a value, such as `quiet`.
  - `absent` :: Names taken out, with or without a value.
- `grub` :: Linux only, GRUB settings to values, such as
  `GRUB_TIMEOUT`. The kernel command line is set via `kernel_params`.
- `systemd_boot` :: Linux only, systemd-boot `loader.conf` keys to
  values, such as `timeout` or `console-mode`.
- `loader` :: FreeBSD only. `*_load` names are kernel modules, set via
  the [kernel](kernel.md) var.
  - `set` :: `/boot/loader.conf` names to values.
  - `absent` :: Names taken out.

Params and settings not given are left alone. `grub` on a systemd-boot
host, or `systemd_boot` on a GRUB one, is refused.

## Where It Goes

- GRUB :: `/etc/default/grub` is edited a setting at a time, the rest
  left alone, then `grub.cfg` is regenerated via `update-grub`, else
  `grub2-mkconfig` or `grub-mkconfig`, which only replace it once the
  new one checks out. Kernel params go in `GRUB_CMDLINE_LINUX_DEFAULT`,
  and any the var names are taken out of `GRUB_CMDLINE_LINUX`.
  Where boot loader spec entries hold the kernel args, as on RHEL,
  `grubby --update-kernel=ALL` changes those of the kernels already
  there as well.
- systemd-boot :: Kernel params go in the `options` line of each Type #1
  entry in `loader/entries`, on the EFI system partition and the
  extended boot loader partition if there is one, and in
  `/etc/kernel/cmdline`, which kernel-install uses for kernels installed
  later. Several `options` lines in an entry are joined into one. If
  `/etc/kernel/cmdline` is not there, it is made from `/proc/cmdline`
  when something changes. Where entries are named after
  `/etc/machine-id`, only those are touched, as the rest belong to other
  installs sharing the partition. `systemd_boot` keys are set in
  `loader/loader.conf`. Nothing needs regenerating.
- FreeBSD :: `/boot/loader.conf` is edited a name at a time, the rest
  left alone.

Debian also reads `/etc/default/grub.d/*.cfg` after `/etc/default/grub`,
and FreeBSD reads `/boot/loader.conf.d` and `/boot/loader.conf.local`
after `/boot/loader.conf`, so a setting that one of those files also
sets is refused, as the edit would not take effect. Move it into the
CMDB, or out of that file. The same goes for a systemd-boot `timeout`
or `default` set by `bootctl set-timeout` or `set-default`, as the EFI
variable wins over `loader.conf`. `bootctl set-timeout ""` clears it.

On systemd-boot, kernel params are refused if the host boots unified
kernel images, as those would need rebuilding and signing for Secure
Boot, which is not done yet. They are also refused if the EFI system
partition is not mounted, there are no entries, or an entry has no
`options` line.

## Setting It Up

```
dangernoodle job create -t boot_config -g web --simulate
dangernoodle job create -t boot_config -g web
dangernoodle job create -t reboot -g web
```

- `--allow-boot-params` :: Needed to change settings that can keep a
  host from booting. Without it, they are refused and fail the task,
  the rest still being done. They are:
  - Kernel params :: `root`, `rootflags`, `rootfstype`, `init`,
    `resume`, `BOOT_IMAGE`, `initrd`, and `rd.break`.
  - GRUB :: The `GRUB_DEVICE` settings.
  - FreeBSD :: `vfs.root.mountfrom`, `kernel`, `currdev`, `rootdev`,
    `init_path`, `module_path`, and `bootfile`.
  - systemd-boot :: Turning `editor` on, which lets anyone at the
    console change the kernel params.

The task says a reboot is needed when it changed anything. A
[chain](../jobs/chains.md) of `boot_config` then `reboot` does both.
The flags every config job takes, such as `--simulate`, and what an
invalid var does, are on [Config Jobs](config-jobs.md).

## Drift

Each kernel param is compared with what the kernel was booted with,
and with what the next boot will give it: the GRUB settings (and
`grubby` where used), or every systemd-boot entry and
`/etc/kernel/cmdline`. One set as wanted but not booted with yet is
`pending`, as it waits on a reboot. GRUB settings, systemd-boot keys, and loader names are compared
with their files, FreeBSD's read as `loader.conf`, then
`loader.conf.d`, then `loader.conf.local`, the last read winning, and
an EFI variable set by `bootctl` winning over systemd-boot's
`loader.conf`.

## Capture

`cmdb capture` gives the kernel params every configured command line
has, less those naming the host's disks such as `root` and `resume`,
and the GRUB, systemd-boot, and loader.conf settings. See
[Capture](capture.md).
