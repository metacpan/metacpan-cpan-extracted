# Service Jobs

`service` tasks start, stop, restart, reload, enable, disable, mask, or
unmask services with the system's own service manager, via
[System::InvAndConf::Services](https://github.com/VVelox/System-InvAndConf). Commands
run without a shell and never prompt, the run timeout covers every
step, and the output says what changed. Anything but a dry run needs
the agent to run as root.

Service names are used as given, such as `ssh` on Debian and `sshd` on
FreeBSD, so for a fleet of mixed OSes, target each kind with its own
job, such as by group.

## Job Details

- `action` :: What to do. Required.
  - `start`, `stop` :: Skipped for services already in that state.
  - `restart` :: Always done, starting a stopped service.
  - `reload` :: Has the service reload its config. Skipped for services
    not running.
  - `enable`, `disable` :: Whether it starts at boot. Skipped for
    services already so.
  - `mask`, `unmask` :: systemd only. A masked unit cannot be started
    at all, by hand or as a dependency, until unmasked.
  - `set`, `unset` :: Sets or removes vars of one service per target. See
    [Vars](#vars).
- `services` :: Array of services on the host to act on.
- `jails` :: FreeBSD only. A hash of jail names to arrays of services to
  act on inside each, via `service -j`. A jail that is not running has
  its services skipped.
- `machines` :: systemd only. A hash of machine names, such as nspawn
  containers, to arrays of services to act on inside each, via
  `systemctl -M`. A machine that cannot be reached has its services
  skipped.
- `force` :: If true, `ssh` and `sshd` may be stopped, restarted,
  disabled, or masked. Without it those are refused, as they can cut off
  the only way in.
- `vars` :: For `set`, a hash of var names to values. For `unset`, an
  array of var names.
- `append`, `remove` :: For `set`, hashes of var names to space-
  separated words to add to the var, or take out of it, such as
  `kld_list`. See [Vars](#vars).
- `then` :: For `set` and `unset`, `restart` or `reload` after, if
  anything changed.
- `any_var` :: For `set` and `unset` on FreeBSD, allow any rc.conf var.
- `dry_run` :: If true, nothing is run, and the output lists the
  commands it would have run. Service managers have no way to show what
  a start or stop would do, so that is as close as it gets. For `set`
  and `unset`, it shows the files that would be written and the lines
  that would be edited.

Services that do not exist are skipped. A failing service does not stop
the rest, as each is its own, but the task fails if any did. After a
real run, each service is checked again, so one that died right after
starting says so.
The inventory is pushed after, other than for dry runs, so the server
sees what changed.

## The Agent's Own Service

`agent_dangernoodle` on the host is never stopped, restarted, disabled,
or masked, even with `force`, as that would kill the task doing it. Do
that through config management, or by hand.

## Vars

`set` and `unset` change a service's settings, via
[System::InvAndConf::Services](https://github.com/VVelox/System-InvAndConf), where the
system keeps them:

- FreeBSD :: rc.conf vars, via `sysrc`, and `sysrc -j` inside jails.
  Only vars starting with the service's name plus `_`, non-word
  characters made `_`, such as `nginx_` or `php_fpm_`, unless `any_var`
  is set, as the rest, such as `hostname`, are the whole system's.
- systemd :: The unit's own env file if one of its `EnvironmentFiles` is
  under `/etc/default` or `/etc/sysconfig`, such as `/etc/default/ssh`.
  Otherwise a drop-in, `/etc/systemd/system/UNIT.d/dangernoodle-vars.conf`,
  an `Environment=` line each, followed by `systemctl daemon-reload`. A
  drop-in left empty is deleted. Only vars in the drop-in can be unset.
  Machines are not supported.
- OpenRC :: `/etc/conf.d/NAME`.

`append` and `remove` treat a var as a list of words split on
whitespace. Appending adds each word not already there, at the end,
setting the var if not set, and removing takes each word out, leaving
the var set even if empty. The new value is written whole.

Each target takes one service. Vars already so are skipped. Var names
are shell var names, and values may not have newlines, `"`, `\`, `$`, or
backticks. Files are edited a line at a time, keeping comments, written
to a temp file and renamed into place, and if a file changed between
planning and writing, the task fails without writing it, and the
service is neither restarted nor reloaded. After, the vars are read
again, so one that did not take says so. `ssh` and `sshd` vars need
`force`, and `agent_dangernoodle`'s own are never changed.

## Service Config

`service_config` tasks set up the host's services as the `services`
var of its CMDB system says, which the server hands out as
`config.json`, pinned like any other CMDB config when signed. See
[Services From the CMDB](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle/blob/main/docs/cmdb/services.md)
for the config.

Each service is done in turn: its vars are set, and those `null` unset,
in one edit, then its state is reached, such as enable then start for
`enabled_started`, or stop then disable for `disabled_stopped`. If any
of its vars changed and it was running and is not meant to be stopped,
it is then restarted or reloaded as `on_change` says. A service just
started already has its new vars. Anything already so is skipped, and
only changes and real problems, such as a service not found, are
listed, so a run that changes nothing says `nothing changed`.

- `on_change` :: `restart`, the default, `reload`, or `none`.
- `any_var` :: On FreeBSD, allow any rc.conf var, not only those
  starting with each service's name.
- `force` :: Allow stopping, disabling, or changing the vars of `ssh` or
  `sshd`.
- `dry_run` :: Shows the edits and commands, changing nothing.

A service that cannot be planned, such as the agent's own,
`agent_dangernoodle`, which is never changed, or one whose step fails,
is left as is, but the rest go on and the task fails. A config that is
not valid errors the task before anything is changed. Only the host's
services are set up. The inventory is pushed after, other than for dry
runs.

## Resources

`resources` in the config limits a service, and `jails` a jail, see
[Resource Limits](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle/blob/main/docs/cmdb/services.md#resource-limits)
for the config.

- Services :: `memory`, `cpu`, and `tasks` become `MemoryMax`,
  `CPUQuota`, and `TasksMax`, set with `systemctl set-property`, which
  applies at once and persists under `/etc/systemd/system.control`.
  Only what differs from `systemctl show` is set, and `null` sets a
  limit back to infinity. Needs systemd, so the service fails elsewhere.
- Jails :: Each resource becomes a `deny` rule, `rctl -a` for those
  missing or different and `rctl -r` for rules of the jail the config
  does not have, then the jail's lines in `/etc/rctl.conf` are replaced
  so they come back at boot, the rest of the file left alone. Needs
  FreeBSD with `kern.racct.enable=1`, set in `/boot/loader.conf`.

Dry runs list the commands and the `rctl.conf` edit without running
them.


## Per System

| System | Start, stop, restart, reload | Enable, disable | Mask |
|---|---|---|---|
| FreeBSD | `service $name onestart` and the like | `service $name enable` | none |
| systemd | `systemctl start` and the like | `systemctl enable` | `systemctl mask` |
| OpenRC | `rc-service $name start` and the like | `rc-update add`, to `default` | none |

- FreeBSD :: `onestart` and the rest work whether or not the service is
  enabled. `enable` and `disable` set its rc.conf var, such as
  `sshd_enable`.
- systemd :: `--no-ask-password` is given, so polkit never prompts.
- OpenRC :: `disable` removes it from every runlevel it is in.
- Other Linux init systems :: Not managed, so tasks error saying so.

The init system decides which is used, not the distro.
