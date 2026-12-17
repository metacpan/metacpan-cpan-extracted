# Time From the CMDB

A system's `time` var says how the instance should keep time.
`time_config` jobs apply it and `cmdb drift` checks it. Only the host
is set up, not its jails or containers. On the agent side, see the
agent's
[Time Jobs](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle-Agent/blob/main/docs/time.md).

```json
{ "time": {
    "timezone":  "America/Chicago",
    "rtc_local": false,
    "daemon":    "chrony",
    "servers":   [ "ntp1.example.com", "ntp2.example.com" ],
    "pools":     [ "pool.ntp.org" ] } }
```

- `timezone` :: Such as `America/Chicago`, as in `/usr/share/zoneinfo`.
- `rtc_local` :: True if the hardware clock keeps local time, false for
  UTC.
- `daemon` :: `chrony`, `ntpd`, `ntpsec`, `openntpd`, or `timesyncd`.
- `servers`, `pools` :: Names or addresses. If either is given, they
  become the daemon's only sources, and the other, if not given, counts
  as empty.

Anything left out is left alone. It is usually the slug's, so it
belongs in `default.yaml`, see [Which File](vars.md#which-file).

## Where It Goes

- Timezone :: `timedatectl set-timezone` where systemd runs, else
  `/etc/localtime` linked to the zone. On FreeBSD, the zone copied to
  `/etc/localtime` and noted in `/var/db/zoneinfo`, as tzsetup does.
- Hardware clock :: `timedatectl set-local-rtc`, else `/etc/adjtime`. On
  FreeBSD, `/etc/wall_cmos_clock`.
- Daemon :: The one wanted enabled and started, the other time daemons
  stopped and disabled, via `systemctl` or FreeBSD's `sysrc` and
  `service`.
- Servers :: For chrony, ntpd, ntpsec, and OpenNTPD, the `server`,
  `servers`, `pool`, and `peer` lines of the daemon's config are
  replaced by a marked block, then it is restarted. Servers in files it
  includes, such as chrony's `sourcedir`, are left alone. For
  timesyncd, its own drop-in,
  `/etc/systemd/timesyncd.conf.d/dangernoodle.conf`.

## The Services Var

A system whose `time` var sets `daemon` may not also have its
`services` var set the state of a time daemon's service, `chronyd`,
`chrony`, `ntpd`, `ntp`, `ntpsec`, `openntpd`, or `systemd-timesyncd`,
as each job would undo the other. Its vars, such as `chronyd_flags`,
are fine.

Such a system is refused with the same message everywhere:

```
time daemon is chrony, but services also sets chronyd, set it in one of them
```

- `cmdb sync` :: Lists it as `invalid time`.
- `job create` :: Refuses, naming each instance, a `time_config` job
  for it, or a `multi` or `ensure` job that sets time up, even with
  `--simulate`.
- Pickup :: Its tasks are not handed out, and stay pending, should the
  vars change after the job was made.
- `cmdb drift` :: Shows one `unknown` row with it.

## Setting It Up

```
dangernoodle job create -t time_config -g web --simulate
dangernoodle job create -t time_config -g web --allow-daemon-change
```

- `--allow-daemon-change` :: Needed to change which daemon runs.
  Without it, a change is refused and fails the task, the rest still
  being done.

A daemon not installed is refused, as installing it is for the
[packages](packages.md) var, which [ensure](ensure.md) sets up first. A
timezone not in `/usr/share/zoneinfo` is refused, as is leaving no
servers or pools. The flags every config job takes, such as
`--simulate`, and what an invalid var does, are on
[Config Jobs](config-jobs.md).

## Drift

The timezone, hardware clock, and daemon are compared with the
inventory. When `daemon` is given, other time daemons also running
count as drift. When servers or pools are given, each is compared with
those the daemon is configured with, and each one configured but not
wanted is drift.
Servers from DHCP, fallbacks, and reference clocks are left out.
Whether it is in sync is left to monitoring.

## Capture

`cmdb capture` gives the timezone, hardware clock, daemon, and servers
and pools. See [Capture](capture.md).
