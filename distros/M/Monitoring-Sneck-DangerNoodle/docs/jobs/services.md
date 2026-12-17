# Service Jobs

`service` jobs start, stop, restart, reload, enable, disable, mask, or
unmask services with each system's own service manager: `service` on
FreeBSD, `systemctl` under systemd, and `rc-service` and `rc-update`
under OpenRC. The agent runs them directly, without a shell, and nothing
prompts.

```
dangernoodle job create -t service --action restart --service nginx -g web
dangernoodle job create -t service --action enable --service nginx -g web --simulate
dangernoodle job create -t service --action stop --service sshd -i web-01 --force
dangernoodle job create -t service --action restart --jail-service www=nginx -i host-01
dangernoodle job create -t service --action mask --machine-service web=cups -i host-02
dangernoodle job create -t service --action set --service nginx \
    --service-var 'nginx_flags=-c /usr/local/etc/nginx/alt.conf' --then restart -g web
dangernoodle job create -t service --action set --jail-service www=nginx --service-var nginx_enable=YES -i host-01
dangernoodle job create -t service --action unset --service nginx --service-var nginx_flags -g web --simulate
dangernoodle job create -t service --action restart --only-stale -g web
```

- `--action` :: What to do. Required.
  - `start`, `stop` :: Starts or stops the services. Any already in that
    state are skipped.
  - `restart` :: Restarts the services, starting any that are stopped.
  - `reload` :: Has the services reload their config. Any not running
    are skipped.
  - `enable`, `disable` :: Sets whether the services start at boot. Any
    already so are skipped.
  - `mask`, `unmask` :: systemd only. A masked unit cannot be started at
    all, by hand or as a dependency, until it is unmasked. Elsewhere the
    task errors.
  - `set`, `unset` :: Sets or removes vars of one service, on the host
    and in each jail. See [Service Vars](#service-vars).
- `--service` :: The services on the host to act on, given more than
  once or comma separated. Names are passed to the service manager
  exactly as written, so use the name that system uses, such as `ssh`
  on Debian and `sshd` on FreeBSD. Services that do not exist are
  skipped.
- `--jail-service` :: FreeBSD only. `JAIL=names` acts inside that jail
  through `service -j`. Give it more than once for more jails. A jail
  that is not running is skipped. If only jails are given, the host is
  left alone.
- `--machine-service` :: systemd only. `MACHINE=names` acts inside that
  machine, such as an nspawn container, through `systemctl -M`. A machine
  that cannot be reached is skipped.
- `--force` :: Allows stopping, restarting, disabling, or masking `ssh`
  or `sshd`, which are refused without it, as they can cut off the only
  way in.
- `--only-stale` :: For `restart` and `reload`, acts only on the
  services still running a binary or library an upgrade replaced or
  removed, as the agent finds right before acting. Named services that
  are not stale are skipped. With no `--service`, it acts on every stale
  service on the host, and with `--jail-service JAIL=`, on every stale
  service in that jail. It does not work with `--machine-service`. See
  [Stale Processes](#stale-processes).
- `--simulate` :: Changes nothing. The task output lists the commands it
  would have run. Service managers have no way to show what a start or
  stop would do, so that is as close as it gets. This is different from
  `--dry-run`, which checks the job without creating it.

On FreeBSD, `start` and the rest use `onestart` and the like, so they
work whether or not the service is enabled, and `enable` and `disable`
set its rc.conf var, such as `nginx_enable`. Under OpenRC, `enable` adds
the service to the `default` runlevel, and `disable` removes it from
every runlevel it is in. Other Linux init systems are not managed.

A failing service does not stop the rest, but the task fails if any do.
After a real run, the agent checks each service again, so the output
says if one died right after starting. The agent never stops, restarts,
disables, or masks its own service, `agent_dangernoodle`, even with
`--force`, as that would kill the task. The agent pushes its inventory
after, other than for simulated runs.

Each action needs its own permission, such as
`job.create.service.stop`. See [ACL](../acl.md). Agents only run `service`
jobs if their `job_types` allows it, and the jobs need signing like any
other job.

## Stale Processes

After an upgrade, processes started before it keep running the old
binary or library until restarted. The agent finds them, on Linux as the
executables and executable mappings `/proc` marks `(deleted)`, and on
FreeBSD as the binaries and executable mappings `procstat` has no path
for. Each service in the inventory has `stale`, true if one of its
processes is stale, and `stale_files`, listing those files.
`stale_processes` lists every stale process, with its service if it has
one.

On Linux, a process's service is the systemd unit, or OpenRC service,
its cgroup is in. On FreeBSD it is the service whose rc.d status pid is
the process or one of its ancestors. Container processes are left out on
Linux. FreeBSD does not keep the names of deleted files, so the files
are `(deleted binary)` and `(deleted library)`. A file whose name fell
out of the kernel's name cache also looks deleted, so a long-running
process may be listed when nothing changed.

```
dangernoodle inventory list --iwhere services=stale=1
dangernoodle job create -t service --action restart --only-stale -g web
```

`services.stale_processes` in the agent's `inventory_skip` turns it off,
and `ignore` of `services.stale_processes` in its `inventory_options`
sets the globs of the deleted files not counted on Linux, by default
those under
`/tmp`, `/var/tmp`, `/dev`, `/run`, `/proc`, and `/sys`, memfd and SysV
shared memory, and `.cache` dirs.

## Service Vars

`set` and `unset` change a service's settings where the system keeps
them:

| System | Where | How |
|---|---|---|
| FreeBSD | rc.conf | `sysrc`, and `sysrc -j` for jails |
| systemd | the unit's own `/etc/default` or `/etc/sysconfig` env file, if it reads one | edited |
| systemd, any other unit | `/etc/systemd/system/UNIT.d/dangernoodle-vars.conf` | `Environment=` lines, then `systemctl daemon-reload` |
| OpenRC | `/etc/conf.d/NAME` | edited |

- `--service-var` :: A var to set, as `NAME=value`, or for `unset`,
  `NAME`, given more than once. Names are shell var names. Values may
  not have newlines, `"`, `\`, `$`, or backticks, and are at most 4096
  characters. For `set`, `NAME+=words` appends words to the var, such as
  `kld_list+=if_bridge`, and `NAME-=words` removes them. The words may
  not be empty. See below.
- `--then` :: `restart` or `reload` the service after, if anything
  changed. A reload is left out for a service not running.
- `--any-var` :: FreeBSD only. Without it, only vars starting with the
  service's name are allowed, such as `nginx_flags` for nginx, as other
  rc.conf vars, such as `hostname` or `ifconfig_em0`, are the whole
  system's. With it, any rc.conf var, which needs
  `job.create.service.set_any`.

Appending and removing treat the var as a list of words split on
whitespace. Appending adds each word not already there, at the end, and
sets the var if it is not set. Removing takes each word out, leaving the
var set, even if empty. The new value is worked out from the current
one and written whole, so `--simulate` shows it. A var may only be set,
appended to, or removed from once in a job. Lists like `kld_list` and
`cloned_interfaces` are the whole system's, so they need `--any-var`, and
take effect on their own schedule, `kld_list` at boot.

```
dangernoodle job create -t service --action set --service kld \
    --service-var 'kld_list+=if_bridge vmm' --any-var -i host-01
dangernoodle job create -t service --action set --service nginx --service-var 'nginx_flags-=-q' -g web
```

`set` and `unset` take one service per job, as the same vars go to every
target. Vars already set that way are skipped. Files are edited a line
at a time, keeping comments, and written atomically. An edit is refused
if the file changed since planning, and the service is then neither
restarted nor reloaded. A drop-in left empty by `unset` is deleted, and
only vars in it can be unset, not those in the unit itself. `ssh` and
`sshd` vars need `--force`, and the agent's own are never changed.
`--simulate` shows the edits as well as the commands. `set` and `unset`
each need their own permission, `job.create.service.set` and
`job.create.service.unset`.
