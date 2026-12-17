# Kernel From the CMDB

A system's `kernel` var says how the instance's sysctls and kernel
modules should be. `kernel_config` jobs apply it and `cmdb drift`
checks it. Only the host is set up, as most sysctls are the same for its
jails, and modules are the host's. On the agent side, see the agent's
[Kernel Jobs](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle-Agent/blob/main/docs/kernel.md).

```json
{ "kernel": {
    "sysctl": {
      "set":    { "kern.ipc.somaxconn": "4096", "net.inet.tcp.msl": "7500" },
      "absent": [ "vm.swappiness" ] },
    "modules": { "if_wg": "present", "cuse": "absent", "usb_storage": "blacklisted" } } }
```

- `sysctl` :: Takes two keys:
  - `set` :: Names to values, set now and kept for the next boot.
    Values may not have `#` or `;`.
  - `absent` :: Names no longer kept for the next boot. Their current
    values are left alone, as the old ones are unknown.
- `modules` :: Names to a state:
  - `present` :: Loaded now and at boot.
  - `absent` :: Unloaded and no longer loaded at boot.
  - `blacklisted` :: Linux only. Absent and blacklisted, so it never
    loads for a device or on demand.

Sysctls and modules not given are left alone, and a var without
`sysctl` or `modules` leaves their files alone. FreeBSD's `*_load`
lines are modules, so they go here and not in the
[boot var](boot.md)'s `loader`.

## Where It Goes

- FreeBSD :: `/etc/sysctl.conf`, and `NAME_load="YES"` lines in
  `/boot/loader.conf`, edited a name at a time, leaving the rest alone.
- Linux :: `/etc/sysctl.d/zz-dangernoodle.conf`, which sorts after the
  others so what it sets wins, `/etc/modules-load.d/dangernoodle.conf`,
  and `/etc/modprobe.d/dangernoodle.conf`, each owned whole, so a name
  dropped from the var is dropped from them too.

## Setting It Up

```
dangernoodle job create -t kernel_config -g web --simulate
dangernoodle job create -t kernel_config -g web --allow-remove
```

In order: module files are written, modules loaded, the sysctl file
written, sysctls set (after loading, so a module's sysctls exist), then
modules unloaded. A step failing does not stop the rest, but fails the
task.

- `--allow-remove` :: Needed to unload modules wanted `absent` or
  `blacklisted`.
- `--force` :: Allows changing `kern.securelevel`,
  `kernel.modules_disabled`, `kernel.kexec_load_disabled`, or IP
  forwarding, which cannot be undone without a reboot or can cut a
  host off. Also allows unloading or blacklisting a module that is in
  use, depended on, bound to a device, or backing a mounted filesystem.

These fail the task: a sysctl that does not exist (unless a module being
loaded may add it), a read-only sysctl, a FreeBSD boot-time tunable, and
a built-in module wanted absent or blacklisted. The flags every config
job takes, such as `--simulate`, and what an invalid var does, are on
[Config Jobs](config-jobs.md).

## Drift

Each sysctl and module the `kernel` var gives is compared with the
sysctls and kernel modules in the inventory, a sysctl by its value now
and the one kept for the next boot, and a module by whether it is
loaded, loaded at boot, built in, and blacklisted. Agents only report
the sysctls kept for the next boot and those matching their
`globs` of `kernel.sysctls` in its `inventory_options`, so one never set and not matched is
`unknown`. An instance whose inventory has no kernel modules, such as
from an older agent, is `unknown` throughout.

## Capture

`cmdb capture` gives the sysctls kept for the next boot, and the
modules loaded at boot or blacklisted. See [Capture](capture.md).
