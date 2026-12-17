# Services From the CMDB

A system's `services` var says how the instance's services should be
set up. `service_config` jobs apply it and `cmdb drift` checks it.
Only the host's services are set up, not those inside jails or
containers. On the agent side, see the agent's
[Service Jobs](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle-Agent/blob/main/docs/services.md).

```json
{ "services": {
    "vars":  { "nginx": { "nginx_flags": "-c /usr/local/etc/nginx/alt.conf", "nginx_profiles": null } },
    "state": { "nginx": "enabled_started", "telnetd": "disabled_stopped" },
    "any_var": { "mongod": true } } }
```

- `vars` :: Each service's vars, such as rc.conf vars on FreeBSD, env
  file vars under systemd, or `conf.d` vars under OpenRC, to strings or
  numbers. A var set to `null` is unset. A var not given is left alone.
  JSON true and false are refused, as rc.conf and env files spell them
  differently. Values may not have newlines, `"`, `\`, `$`, or
  backticks, and are at most 4096 characters. On FreeBSD, only the
  service's own vars are taken: those starting with its rc name, such
  as `mysql_` for `mysql-server`, those of its rcvar, such as
  `firewall_` for `ipfw`, and those its rc.d script reads, unless
  `any_var` says otherwise.
- `any_var` :: FreeBSD only. Each service to `true` to let its `vars`
  be any rc.conf var, such as `foo` for `mongod`. Anyone who can write
  the CMDB can set this, as they can every other var.
- `state` :: Each service to `enabled`, `enabled_started`, `started`,
  `stopped`, `disabled`, or `disabled_stopped`. `null` leaves it alone.
- `resources`, `jails` :: Resource limits on services and jails, see
  [Resource Limits](#resource-limits).

Services not given are left alone. A time daemon's state belongs to
the [time var](time.md#the-services-var) where that sets `daemon`, and
a syslog daemon's to the [logging var](logging.md) where that sets
`remote` or `journald`, so setting those here as well is refused.

## Resource Limits

```json
{ "services": {
    "resources": { "nginx": { "memory": "2g", "cpu": "50%", "tasks": 512 } },
    "jails":     { "www":   { "resources": { "memoryuse": "4g", "maxproc": 200, "pcpu": 100 } } } } }
```

- `resources` :: Each service's systemd limits. `null` lifts a limit.
  Set with `systemctl set-property`, which applies at once and
  persists. Needs systemd, so a FreeBSD or OpenRC host fails that
  service.
  - `memory` :: `MemoryMax`, bytes or a size such as `2g`.
  - `cpu` :: `CPUQuota`, a percent of one CPU, so `150` is one and a
    half.
  - `tasks` :: `TasksMax`, a count.
- `jails` :: FreeBSD only. Jail names to `resources`, which maps rctl
  resources, such as `memoryuse`, `maxproc`, `openfiles`, `swapuse`, or
  `pcpu`, to amounts, each a `deny` rule. Applied with `rctl` and kept in
  `/etc/rctl.conf`, the jail's lines replaced and the rest of the file
  left alone. Rules of a named jail that the var does not have are
  removed, as nothing else is meant to manage rctl. Needs
  `kern.racct.enable=1`.

Drift has a `service_resource` or `jail_resource` row per resource
named, `nginx|memory` and the like, `ok` when the inventory has that
limit, `drift` saying what it is instead, and `unknown` when the
instance reports no resource limits, such as with
`services.resource_limits` in its `inventory_skip`.

## Setting It Up

```
dangernoodle job create -t service_config -g web --simulate
dangernoodle job create -t service_config -g web --on-change reload
dangernoodle cron create services -c '*/30 * * * *' -t service_config -s '*'
```

Each service is done in turn: its vars are set and unset, then its
state is reached, such as enable then start for `enabled_started`, or
stop then disable for `disabled_stopped`. Anything already in that state
is skipped, so a run that changes nothing says `nothing changed`.

- `--on-change` :: What is done to a service whose vars changed, if it
  was running and is not meant to be stopped. `restart`, the default,
  `reload`, or `none`. A service just started already has its new vars.
- A var that is not the service's own fails that service, unless its
  `any_var` lets it.
- `--force` :: Allows stopping, disabling, or changing the vars of `ssh`
  or `sshd`. The agent's own service is never changed.

A service that fails does not stop the rest, but the task fails. The
flags every config job takes, such as `--simulate`, and what an invalid
var does, are on [Config Jobs](config-jobs.md).

## Drift

Each service with a state is `ok`, `drift`, or `unknown`, with the
reason, such as `not running`. The inventory only lists services that
are enabled, running, or enabled by default, so one not in it is taken
as disabled and stopped. Running is not checked for FreeBSD rc.d
services that are not enabled, so one of those disabled is taken as
stopped, and one wanted `started` is `unknown`. Every service of an
instance whose inventory has no services, such as with
`services` in its `inventory_skip`, is `unknown` too.

Each var is a `service_var` row, named `service|var`. A var with a
value is `ok` when the inventory has that value, a var set to `null`
when the inventory does not have it, and `drift` otherwise, saying what
it is. It is `unknown` when the service is not in the inventory, as
only enabled, running, or enabled by default services are, when the
agent reports no vars for it, such as with `vars` of `services` false
in its `inventory_options`, or when the agent hid the var as looking
like a secret. A var
set through `any_var` is only reported by agents keeping their CMDB
config, see [Each Instance's Own Copy](jobs.md#each-instances-own-copy),
as that is how they know to read it.

## Capture

`cmdb capture` takes only the services not at their default: enabled
but not by default, or the other way around, as the vendor preset or
`/etc/defaults/rc.conf` says. Where there is no default, as under
OpenRC, it takes the enabled ones. Services sharing an rcvar, such as
`zfs`, `zvol`, and `zpool` all on `zfs_enable`, get one state, the one
the rcvar is named after. It takes every var of every service, less those
the agent hid and the var enabling it, unless that is set to something
other than yes or no, such as `sendmail_enable="NONE"`. A service with
vars the agent read through `any_var` gets `any_var` too. See
[Capture](capture.md).
