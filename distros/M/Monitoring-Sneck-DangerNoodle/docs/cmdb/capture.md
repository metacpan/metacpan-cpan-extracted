# Capture

`cmdb capture` goes the other way from drift, printing as YAML the
vars that would describe an instance as it is, such as a golden host,
for writing into the CMDB. It is read only and changes nothing, the
CMDB included, and needs `inventory.list`.

```
dangernoodle cmdb capture -i web-01
dangernoodle cmdb capture -g web --area services,packages,kernel --disagree
```

Given filters matching more than one instance, it prints what they all
have in common, so a role can be started from the hosts that will get
it. It takes the [instance filter](../concepts.md#the-instance-filter).

- `--area` :: Only these vars, comma separated or given more than
  once. Without it, all the vars below.
- `--disagree` :: Also list, as comments after the YAML, what differs
  between the instances, each instance's value as JSON.

## What It Takes

It covers `services`, `packages`, `kernel`, `mounts`, `zfs`, `time`,
`boot`, `shares`, `bmc`, and `logging`. Users, repos, locale, files,
network, and cabling are not captured.

- services :: Only those not at their default, enabled but not by
  default or the other way around, as the vendor preset or
  `/etc/defaults/rc.conf` says. Where there is no default, as under
  OpenRC, enabled ones are taken. Every var of every service, less
  those the agent hid and the `_enable` var.
- packages :: `held` for those held, else `present` for those not
  installed only as a dependency, on the host and in jails.
- kernel :: The sysctls kept for the next boot, and modules loaded at
  boot or blacklisted.
- mounts :: The fstab entries, less pseudo filesystems such as `tmpfs`
  and `devfs`, on the host and in jails.
- zfs :: The datasets with properties set on them, only those
  properties whose source is local.
- time :: The timezone, hardware clock, daemon, and servers and pools.
- boot :: The kernel params every configured command line has, less
  those naming the host's disks such as `root` and `resume`, and the
  GRUB, systemd-boot, and loader.conf settings.
- shares :: The NFS clients in `/etc/exports`. Where a Samba service
  (`samba_server`, `samba`, `smbd`, or `smb`) is enabled or running,
  also the shares `testparm` lists and the `[global]` settings not at
  their default.
- bmc :: The users' state and privilege, the anonymous user if off,
  cipher suites, and LAN settings. Never passwords.
- logging :: The remote syslog targets, journald settings, and rotated
  logs that `logging_config` set up, read from the agent's drop-ins.
  Drop-ins changed by hand since are left out.

Comments before the YAML say which instances it is from and what was
left out and why, such as a mount in fstab but not mounted, or a value
the var does not take. For a group, a hash of names to values, such as
the sysctls, is compared a name at a time, as are time servers and
kernel flags, while a mount, a Samba share, a BMC user, or a LAN
channel must be the same as a whole. The vars it gives are ones
`cmdb drift` would report as ok.

## Into the CMDB

The output is in the shape of a host file, so it can go into
`cmdb/$instance.yaml` as it is. Better, split it (see
[Which File](vars.md#which-file)):

- What every host of the kind has, such as the `services` and
  `packages` a capture of the whole group agrees on, goes in the role.
- What `--disagree` lists as differing stays out of the role. Where a
  host should have it, it goes in that host's file. Where it should
  not, it is drift to fix.
- What is the slug's, such as `time` and `logging`, goes in
  `default.yaml`.

Then generate and sync, and `cmdb drift` on those hosts should be all
ok, as capture only gives what drift would report as ok. From there,
changes are made in the CMDB and pushed by [ensure](ensure.md), not on
the host.
