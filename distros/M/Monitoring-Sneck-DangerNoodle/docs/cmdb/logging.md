# Logging From the CMDB

A system's `logging` var says where the instance sends its logs and how
long it keeps them. `logging_config` jobs apply it and `cmdb drift`
checks it. Only the host is set up. On the agent side, see the agent's
[Logging Jobs](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle-Agent/blob/main/docs/logging.md).

```json
{ "logging": {
    "remote": [
      { "host": "log1.example.com", "protocol": "tls", "ca_file": "/etc/ssl/log-ca.pem" },
      { "host": "192.0.2.5", "select": "auth,authpriv.*" } ],
    "journald": { "SystemMaxUse": "2G", "MaxRetentionSec": "30day" },
    "rotate": { "/var/log/nginx/*.log": { "keep": 14, "period": "daily", "compress": true } } } }
```

- `remote` :: Targets the syslog daemon forwards to, up to 16:
  - `host` :: A name or IP. Required.
  - `port` :: Default 514, or 6514 for TLS.
  - `protocol` :: `udp`, the default, `tcp`, or `tls`.
  - `select` :: A syslog selector, one or more `facilities.level` parts
    joined by `;`, such as `*.info;mail.none`. A level is that level and
    up, `=level` only that one, and `none` leaves the facilities out.
    Default `*.*`.
  - `ca_file` :: For TLS, the CA the target's certificate must be
    signed by. Put it there with [files](../files.md).

  An empty array sends nowhere.
- `journald` :: journald settings, such as `SystemMaxUse`,
  `MaxRetentionSec`, `Storage`, or `ForwardToSyslog`.
- `rotate` :: Logs to rotate, globs allowed, each with:
  - `keep` :: How many old logs to keep, 1 to 1000. Required.
  - `period` :: `hourly`, `daily`, `weekly`, or `monthly`.
  - `max_size` :: Rotate once bigger, such as `100M`. Either this or
    `period` is required.
  - `compress` :: True to compress old logs.
  - `mode` :: newsyslog only, the octal mode of new logs. Default `640`.
  - `missing_ok` :: False to complain when the log is missing. Default
    true.

Parts left out are left alone. A system whose `logging` sets `remote`
or `journald` while its `services` var stops or disables the daemon
doing it, such as `rsyslog` or `systemd-journald`, is refused, and
listed by `cmdb sync` as `invalid logging`. The remote targets are
usually the slug's, so they belong in `default.yaml`, and the `rotate`
part a role's, see [Which File](vars.md#which-file).

## Where It Goes

Each part is one drop-in of its own, so the daemons' main configs are
never edited. A part whose main config does not read its drop-in dir is
refused.

| Part | Drop-in | Check | Then |
|---|---|---|---|
| remote, rsyslog | `/etc/rsyslog.d/50-dangernoodle.conf` | `rsyslogd -N1` | restart |
| remote, syslog-ng | `/etc/syslog-ng/conf.d/dangernoodle.conf` | `syslog-ng --syntax-only` | restart |
| remote, FreeBSD syslogd | `/etc/syslog.d/dangernoodle.conf` | none | restart |
| journald | `/etc/systemd/journald.conf.d/dangernoodle.conf` | none | restart |
| rotate, logrotate | `/etc/logrotate.d/dangernoodle` | `logrotate -d` | |
| rotate, newsyslog | `/etc/newsyslog.conf.d/dangernoodle.conf` | `newsyslog -n` | |

The syslog daemon is whichever runs. On FreeBSD, the rsyslog and
syslog-ng ports' files are under `/usr/local/etc`. If a check or the
restart fails, the drop-in is put back as it was and the daemon
restarted again.

- FreeBSD's syslogd only sends over UDP, so TCP and TLS targets are
  refused there.
- syslog-ng forwards the first source its config names, with the
  selector turned into a filter.
- rsyslog queues TCP and TLS targets in memory and keeps retrying, so a
  log server going away does not block logging.
- The rotation checks look at the drop-in alone, so a log another file
  already rotates is not caught, and logrotate skips the second entry.
  Logs whose writer must be told to reopen them need that set up
  separately, such as via [files](../files.md).

Each drop-in starts with a `# dangernoodle:` line holding the config it
was made from, which the agent's inventory reads back, along with
whether the file was changed by hand since.

## Setting It Up

```
dangernoodle job create -t logging_config -g web --simulate
dangernoodle job create -t logging_config -g web
```

[Ensure Jobs](ensure.md) set it up after `services`, so the syslog
daemon is running first. The flags every config job takes, such as
`--simulate`, and what an invalid var does, are on
[Config Jobs](config-jobs.md).

## Drift

Each remote target is a `logging_remote` row, named
`protocol://host:port`, `ok` when the drop-in forwards it with the same
selector and CA, and `drift` when it does not. A target the drop-in has
that is not wanted is `drift` too. Each journald setting is a
`logging_journald` row, compared with what journald reads from all its
files, the last of a name winning, and true and false matching however
they are spelled. Each rotated log is a
`logging_rotate` row, and one rotated but not wanted is `drift`. A
drop-in changed by hand since it was written is one more `drift` row
named `drop-in`, and no syslog daemon running or no rotator is `drift`
too.

## Capture

`cmdb capture` gives the remote syslog targets, journald settings, and
rotated logs that `logging_config` set up, read from the agent's
drop-ins. Drop-ins changed by hand since are left out. See
[Capture](capture.md).
