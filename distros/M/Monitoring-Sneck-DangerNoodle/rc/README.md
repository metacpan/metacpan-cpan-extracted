# Service Files

```
rc/
├── systemd/   # unit files and a sysusers file
├── freebsd/   # rc.d scripts, plus syslogd and newsyslog routing
├── rsyslog/   # syslog routing for rsyslog
├── syslog-ng/ # syslog routing for syslog-ng
├── logrotate/ # rotation for the rsyslog or syslog-ng files
└── certbot/   # deploy hook for renewing the endpoint's cert
```

- `dangernoodle` :: The management daemon. Migrates the database on
  start, times out tasks, and serves the CLI socket.
- `mojo_dangernoodle` :: The HTTP(S) endpoint for agents. Starts after
  the management daemon so the database is migrated first.

Both run as the `dangernoodle` user and share `/var/db/dangernoodle`,
which each creates on start. `make install` does not install these.

The endpoint also creates `/var/log/dangernoodle` for its access log,
`access.log-YYYY-MM-DD`. If `access_log_dir` is changed in the config,
change `LogsDirectory=` in the systemd unit or set
`mojo_dangernoodle_log_dir` on FreeBSD to match. Files older than
`prune_access_log` days, 365 by default, are removed by the endpoint.

The agent's service files are in the
[Monitoring::Sneck::DangerNoodle::Agent](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle-Agent)
dist.

## Users

The daemons run as the `dangernoodle` user, which owns `/var/db/dangernoodle`.
The default `pg` setting, `postgresql://dangernoodle@/dangernoodle`, connects
over the local socket with peer auth, so it also needs a PostgreSQL role
of the same name owning the database. For a remote database or password
auth, see `pg_*` in [docs/configuration.md](../docs/configuration.md#database).

The CLI needs no special user. Anyone may connect to the socket, and
the ACL decides what they may do. Users in `admin_users` or members of
`admin_groups`, root by default, bypass it.

### Linux

Via systemd-sysusers, using the file in `systemd/`...

```
install -m 0644 systemd/dangernoodle.sysusers.conf /etc/sysusers.d/dangernoodle.conf
systemd-sysusers
```

Or by hand...

```
useradd --system --home-dir /var/db/dangernoodle --shell /usr/sbin/nologin dangernoodle
```

Then the database...

```
su postgres -c "createuser dangernoodle"
su postgres -c "createdb -O dangernoodle dangernoodle"
```

### FreeBSD

```
pw useradd dangernoodle -d /var/db/dangernoodle -s /usr/sbin/nologin -c DangerNoodle
su postgres -c "createuser dangernoodle"
su postgres -c "createdb -O dangernoodle dangernoodle"
```

With PostgreSQL older than 16 from ports, the superuser is `pgsql`
instead of `postgres`.

## Before Starting

The config holds the database connection string, so make it readable
only by root and the service user.

```
chown root:dangernoodle /usr/local/etc/dangernoodle.yaml
chmod 0640 /usr/local/etc/dangernoodle.yaml
```

Agents send their API key with every request, so the endpoint defaults
to HTTPS on port 5443 using `/usr/local/etc/dangernoodle/tls/server.pem`,
which holds the cert chain followed by the key. It must be readable by
the service user, and IO::Socket::SSL must be installed.

To build it from a separate cert and key, such as a self-signed one...

```
cd /usr/local/etc/dangernoodle/tls
umask 077
cat server.crt server.key > server.pem
chown root:dangernoodle server.pem
chmod 0640 server.pem
```

## Renewing the Cert

The endpoint reads the cert and key from disk for each new connection,
so replacing them needs no restart or reload. Connections already open,
such as streams, keep the old cert until they close.

Both `cert` and `key` point at the same file because replacing two files
is not atomic, and a handshake that lands between the two gets a
mismatched cert and key and fails. Write the new one next to it and
swap it in with `mv`.

Agents with `ca_file` set to the old cert, such as a self-signed one,
will stop trusting the endpoint once it changes, so update them first.

### certbot

`certbot/dangernoodle` is a certbot deploy hook. After each renewal it
builds the combined file and moves it into place. Install it and set
`cert_name` in it to the cert's name.

```
install -m 0755 certbot/dangernoodle /usr/local/etc/letsencrypt/renewal-hooks/deploy/dangernoodle
```

Hooks in that dir only run on renewal, so run it by hand once after
the cert is first issued.

```
RENEWED_LINEAGE=/usr/local/etc/letsencrypt/live/dn.example.org \
    /usr/local/etc/letsencrypt/renewal-hooks/deploy/dangernoodle
```

On Linux, where certbot uses `/etc/letsencrypt`...

```
install -m 0755 certbot/dangernoodle /etc/letsencrypt/renewal-hooks/deploy/dangernoodle
RENEWED_LINEAGE=/etc/letsencrypt/live/dn.example.org \
    /etc/letsencrypt/renewal-hooks/deploy/dangernoodle
```

## systemd

```
install -m 0644 systemd/dangernoodle.service systemd/mojo_dangernoodle.service /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now dangernoodle.service mojo_dangernoodle.service
journalctl -u dangernoodle -u mojo_dangernoodle -f
```

The socket ends up in `/run/dangernoodle/`, the unit's
`RuntimeDirectory`, which is the same place as `/var/run/dangernoodle/`.

To change the listen address or cert paths for the endpoint, set
`DANGERNOODLE_LISTEN` in `/usr/local/etc/dangernoodle/mojo_dangernoodle.env`.

```
DANGERNOODLE_LISTEN=https://0.0.0.0:443?cert=/etc/ssl/dn.crt&key=/etc/ssl/dn.key
```

Binding a port below 1024 also needs the `AmbientCapabilities` and
`CapabilityBoundingSet` lines in the unit uncommented.

If `ExecStart=` paths do not match where `make install` put the
scripts, such as `/usr/bin`, edit them.

## FreeBSD

```
install -m 0555 freebsd/dangernoodle freebsd/mojo_dangernoodle /usr/local/etc/rc.d/
sysrc dangernoodle_enable=YES
sysrc mojo_dangernoodle_enable=YES
service dangernoodle start
service mojo_dangernoodle start
```

The listen address goes in `mojo_dangernoodle_listen`, and the rest of
the args for mojo_dangernoodle in `mojo_dangernoodle_flags`. Keep the
value in double quotes so the `&` is not taken by the shell.

```
sysrc mojo_dangernoodle_listen="https://0.0.0.0:5443?cert=/usr/local/etc/dangernoodle/tls/server.pem&key=/usr/local/etc/dangernoodle/tls/server.pem"
```

Other knobs are documented at the top of each script. Both log to
syslog themselves with `syslog_logs`, the default, so `*_output` only
catches anything else on STDERR, such as a crash. Without `*_output`,
daemon(8) sends that to syslog too. daemon(8) restarts either if it
exits. See [Syslog](#syslog) for sending the logs to their own files.

## Syslog

The audit log goes to syslog as `dangernoodle_audit`, `syslog_audit_ident`
in the config, and the other logs as `dangernoodle`, `syslog_ident`, both
to the `daemon` facility. Routine audit entries are `info`, which the
stock FreeBSD `syslog.conf` drops, so route them to their own files.
Each example sends them to...

- `/var/log/dangernoodle/audit.log` :: The audit log.
- `/var/log/dangernoodle/dangernoodle.log` :: The other logs, plus
  anything daemon(8) or systemd pass on from STDERR.

On FreeBSD with syslogd...

```
install -m 0644 freebsd/syslog.d/dangernoodle.conf /usr/local/etc/syslog.d/
install -m 0644 freebsd/newsyslog.conf.d/dangernoodle.conf /usr/local/etc/newsyslog.conf.d/
install -d -o dangernoodle -g dangernoodle -m 0750 /var/log/dangernoodle
newsyslog -C
service syslogd reload
```

On Debian with rsyslog...

```
install -m 0644 rsyslog/dangernoodle.conf /etc/rsyslog.d/30-dangernoodle.conf
install -m 0644 logrotate/dangernoodle /etc/logrotate.d/dangernoodle_server
systemctl restart rsyslog
```

The rotation file is `dangernoodle_server`, as the agent writes
`/etc/logrotate.d/dangernoodle` for a `logging` var with `rotate`, so on a
host running both it would replace the server's.

For syslog-ng, see the top of `syslog-ng/dangernoodle.conf`, as its install
path and source name differ between Debian and FreeBSD.

If `syslog_audit_ident` or `syslog_ident` are changed in the config,
change the names in these files to match.

## Reverse Proxy

Behind a reverse proxy, such as nginx terminating TLS, the client
address in the access log and in bad API key warnings is the proxy's,
unless the endpoint is told to take it from `X-Forwarded-For`. Set one of
two environment variables Mojolicious reads.

- `MOJO_TRUSTED_PROXIES` :: Comma separated addresses or CIDR networks
  of the proxies, such as `127.0.0.1,::1` or `10.0.0.0/8`, with no
  spaces, as the rc files pass it as is. `X-Forwarded-For` and
  `X-Forwarded-Proto` are only used for connections from them, and the
  client address is the last entry in `X-Forwarded-For` that is not one
  of them, so clients cannot fake their address. Use this one.
- `MOJO_REVERSE_PROXY` :: If `1`, those headers are used for every
  connection, the client address being the last entry of
  `X-Forwarded-For`. Anyone who can reach the endpoint directly can then
  set the address they are logged as, so only use it if nothing but the
  proxy can reach it.

Either way, have the proxy serve HTTPS, as agents send their API key
with every request, and have the endpoint listen only where the proxy
can reach it. The proxy must add the client to `X-Forwarded-For` and
pass WebSocket upgrades if streaming is used. For nginx...

```
location / {
    proxy_pass         http://127.0.0.1:8080;
    proxy_http_version 1.1;
    proxy_set_header   Host              $host;
    proxy_set_header   X-Forwarded-For   $proxy_add_x_forwarded_for;
    proxy_set_header   X-Forwarded-Proto $scheme;
    proxy_set_header   Upgrade           $http_upgrade;
    proxy_set_header   Connection        $connection_upgrade;
    proxy_read_timeout 300s;
}
```

`$connection_upgrade` needs the usual `map $http_upgrade
$connection_upgrade { default upgrade; '' close; }` in the `http` block.

### systemd

In `/usr/local/etc/dangernoodle/mojo_dangernoodle.env`...

```
DANGERNOODLE_LISTEN=http://127.0.0.1:8080
MOJO_TRUSTED_PROXIES=127.0.0.1,::1
```

The unit has the same, commented out.

### FreeBSD

```
sysrc mojo_dangernoodle_listen="http://127.0.0.1:8080"
sysrc mojo_dangernoodle_trusted_proxies="127.0.0.1,::1"
```

Or `sysrc mojo_dangernoodle_reverse_proxy=YES` for `MOJO_REVERSE_PROXY`.
