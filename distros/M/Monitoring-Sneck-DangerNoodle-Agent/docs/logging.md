# Logging Jobs

`logging_config` tasks set up where the host sends its logs and how long
it keeps them, as the `logging` var of the instance's CMDB system says,
which the server hands out as `config.json`. The work is done by
[System::InvAndConf::Logging::Config](https://github.com/VVelox/System-InvAndConf).
Only the host is set up.

## The Config

```json
{ "remote": [ { "host": "log1.example.com", "protocol": "tls", "ca_file": "/etc/ssl/log-ca.pem" },
              { "host": "192.0.2.5", "select": "auth,authpriv.*" } ],
  "journald": { "SystemMaxUse": "2G", "MaxRetentionSec": "30day" },
  "rotate": { "/var/log/nginx/*.log": { "keep": 14, "period": "daily", "compress": true } } }
```

- remote :: Targets the syslog daemon forwards to, each a `host`, a
  `port`, by default 514, or 6514 for TLS, a `protocol`, `udp`, `tcp`,
  or `tls`, a `select`, a syslog selector, by default `*.*`, and for
  TLS a `ca_file`, which [Files Jobs](files.md) can put there. Empty
  sends nowhere.
- journald :: journald settings, such as `SystemMaxUse`.
- rotate :: Logs to rotate, globs allowed, each with `keep`, a
  `period` or `max_size`, `compress`, and for newsyslog `mode`.

See the server's
[Logging From the CMDB](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle/blob/main/docs/cmdb/logging.md)
for more.

## What Is Done

Each part is one drop-in of its own. The main configs are never edited,
and a part whose main config does not read its drop-in dir is refused.

| Part | Drop-in | Check | Then |
|---|---|---|---|
| remote, rsyslog | `/etc/rsyslog.d/50-dangernoodle.conf` | `rsyslogd -N1` | restart |
| remote, syslog-ng | `/etc/syslog-ng/conf.d/dangernoodle.conf` | `syslog-ng --syntax-only` | restart |
| remote, FreeBSD syslogd | `/etc/syslog.d/dangernoodle.conf` | none | restart |
| journald | `/etc/systemd/journald.conf.d/dangernoodle.conf` | none | restart journald |
| rotate, logrotate | `/etc/logrotate.d/dangernoodle` | `logrotate -d` | |
| rotate, newsyslog | `/etc/newsyslog.conf.d/dangernoodle.conf` | `newsyslog -n` | |

On FreeBSD, the rsyslog and syslog-ng ports' files are under
`/usr/local/etc`. If a check or restart fails, the drop-in is put back
as it was and the daemon restarted again. FreeBSD's syslogd only sends
over UDP, so TCP and TLS targets are refused there. syslog-ng forwards
the first source its config names. The rotation checks look at the
drop-in alone, so a log another file already rotates is not caught.

Each drop-in starts with a `# dangernoodle:` line holding the config it
was made from, which the inventory reads back, along with whether the
file was changed by hand since, so the server's drift can tell.

A dry run lists what would be written and run. The agent pushes its
inventory after.
