# Time Jobs

`time_config` tasks set up how the host keeps time as the `time` var of
the instance's CMDB system says, which the server hands out as
`config.json`. The work is done by
[System::InvAndConf::Time](https://github.com/VVelox/System-InvAndConf). Only the host is
set up, not its jails or containers.

## The Config

```json
{ "timezone": "America/Chicago",
  "rtc_local": false,
  "daemon": "chrony",
  "servers": [ "ntp1.example.com" ],
  "pools": [ "pool.ntp.org" ] }
```

- timezone :: As in `/usr/share/zoneinfo`.
- rtc_local :: If the hardware clock keeps local time.
- daemon :: chrony, ntpd, ntpsec, openntpd, or timesyncd.
- servers, pools :: Given either, the daemon's only sources.

See the server's
[Time From the CMDB](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle/blob/main/docs/cmdb/time.md)
for more.

## What Is Done

- Timezone :: `timedatectl set-timezone`, else `/etc/localtime` linked
  to the zone. On FreeBSD, the zone copied to `/etc/localtime` and
  noted in `/var/db/zoneinfo`.
- Hardware clock :: `timedatectl set-local-rtc`, else `/etc/adjtime`, or
  on FreeBSD, `/etc/wall_cmos_clock`.
- Servers :: The `server`, `servers`, `pool`, and `peer` lines of
  chrony's, ntpd's, or OpenNTPD's config replaced by a marked block, or
  for timesyncd, `/etc/systemd/timesyncd.conf.d/dangernoodle.conf`, then
  the daemon restarted, which is not done if writing the config failed.
- Daemon :: The one wanted enabled and started, the others stopped and
  disabled.

## Refused

These fail the task, the rest of it still being done:

- Changing which daemon runs, without `allow_daemon_change`.
- A daemon not installed, as installing it is for the packages var.
- A timezone not in `/usr/share/zoneinfo`.
- Services on Linux without systemd.
