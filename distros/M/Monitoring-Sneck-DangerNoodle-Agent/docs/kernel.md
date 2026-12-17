# Kernel Jobs

`kernel_config` tasks set up the host's sysctls and kernel modules as
the `kernel` var of the instance's CMDB system says, which the server
hands out as `config.json`. The work is done by
[System::InvAndConf::Kernel](https://github.com/VVelox/System-InvAndConf). Only the host
is managed, as most sysctls are the same for its jails and containers,
and modules are the host's.

## The Config

```json
{ "sysctl":  { "set": { "kern.ipc.somaxconn": "4096" }, "absent": [ "vm.swappiness" ] },
  "modules": { "if_wg": "present", "cuse": "absent", "usb_storage": "blacklisted" } }
```

- sysctl :: `set`, names to values set now and kept for the next boot,
  and `absent`, names no longer kept for the next boot, their values now
  left alone.
- modules :: Names to `present`, loaded now and at boot, `absent`,
  unloaded and no longer loaded at boot, or on Linux `blacklisted`, which
  is absent plus blacklisted.

A config without `sysctl` or `modules` leaves their files alone. See the server's
[Kernel From the CMDB](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle/blob/main/docs/cmdb/kernel.md)
for more.

## Where Things Are Kept

- FreeBSD :: Sysctls in `/etc/sysctl.conf`, and modules via
  `NAME_load="YES"` lines in `/boot/loader.conf`, both edited a name at
  a time, leaving the rest alone.
- Linux :: Sysctls in `/etc/sysctl.d/zz-dangernoodle.conf`, modules in
  `/etc/modules-load.d/dangernoodle.conf`, and blacklisted modules in
  `/etc/modprobe.d/dangernoodle.conf`, each owned whole and removed when
  empty. The sysctl file's name sorts after the numbered ones and
  `99-sysctl.conf`, so what it sets wins. A blacklisted module gets
  `blacklist NAME` and `install NAME /bin/false`, so it is loaded
  neither for a device nor on demand.

Files are written by the agent itself, to a temp file renamed into
place, and an edited file is refused if it changed since planning.

## What Is Done

In this order...

1. module files :: Written.
2. loading :: Modules wanted present that are not loaded, via `kldload`
   or `modprobe`.
3. sysctl file :: Written.
4. sysctls :: Set via `sysctl`, or `sysctl -w` on Linux, where they
   differ, after loading so those a module adds can be set.
5. unloading :: Modules wanted absent or blacklisted that are loaded,
   via `kldunload` or `modprobe -r`, only with the job's
   `allow_remove`. Otherwise each is skipped, saying so, without failing
   the task.

A step failing does not stop the rest, as each sysctl and module is its
own, but fails the task.

## Refused

These fail the task...

- A sysctl that does not exist, unless a module being loaded may add it.
- A read-only sysctl, or on FreeBSD a boot-time tunable, which goes in
  `/boot/loader.conf`.
- Without `force`, changing `kern.securelevel`, `kernel.modules_disabled`,
  `kernel.kexec_load_disabled`, or IP forwarding, which go one way or can
  cut a host off.
- Without `force`, unloading or blacklisting a module in use, one others
  depend on, a device is bound to, or whose filesystem is mounted.
- Unloading or blacklisting a module built into the kernel.
- Blacklisting on FreeBSD, which has none.

## Dry Runs

With `dry_run`, the output lists what would be done, and nothing is
changed. Dry runs do not change the inventory, so it is not pushed
after.
