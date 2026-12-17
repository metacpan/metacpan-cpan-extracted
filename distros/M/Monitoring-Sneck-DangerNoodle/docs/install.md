# Install

## Requirements

- Perl :: 5.20 or newer.
- PostgreSQL :: 12 or newer. It may be on the same host or another one.
- OS :: For the server, anything Perl and PostgreSQL run on. The agent
  runs on Linux and FreeBSD.
- ssh-keygen and ssh-add :: From OpenSSH 8.2 or newer, if jobs are to be
  signed. Signing goes through ssh-agent.
  See [Signing](signing.md).

DangerNoodle is three programs, all in this dist.

- `dangernoodle daemon` :: The management daemon. Owns the database,
  migrates it when it starts, times out tasks, fires crons, prunes old
  data, and serves the CLI on a Unix socket.
- `mojo_dangernoodle` :: The HTTP(S) endpoint agents poll for work and
  upload results to. See [Endpoint](endpoint.md).
- `dangernoodle` :: The CLI. It only talks to the management daemon,
  which checks everything against the [ACL](acl.md).

The daemon and endpoint may run on the same host or different ones, as
long as both can reach the database. The CLI has to run where the
daemon's socket is.

## Installing

### FreeBSD

```
pkg install p5-App-Cmd p5-CryptX p5-DBD-Pg p5-DBIx-Class p5-File-Slurp p5-JSON p5-JSON-XS \
    p5-Mojo-Pg p5-Mojolicious p5-POE p5-Text-ANSITable p5-DateTime p5-DateTime-Event-Cron \
    p5-DateTime-TimeZone p5-IO-Socket-SSL p5-Template-Toolkit p5-YAML-LibYAML p5-App-cpanminus postgresql17-server
cpanm DateTime::TimeZone::Tzfile POE::Component::Server::JSONUnix Crypt::JSON::Sign Monitoring::Sneck::DangerNoodle
```

### Debian

```
apt-get install libapp-cmd-perl libcryptx-perl libdbd-pg-perl libdbix-class-perl libfile-slurp-perl libjson-perl \
    libjson-xs-perl libmojo-pg-perl libmojolicious-perl libpoe-perl libdatetime-perl \
    libdatetime-event-cron-perl libdatetime-timezone-perl libdatetime-timezone-tzfile-perl libio-socket-ssl-perl libtemplate-perl libyaml-libyaml-perl \
    cpanminus postgresql
cpanm Text::ANSITable POE::Component::Server::JSONUnix Crypt::JSON::Sign Monitoring::Sneck::DangerNoodle
```

### From Source

```
perl Makefile.PL
make
make test
make install
```

Most tests run without a database. The PostgreSQL tests, `t/pg.t` and
`t/chain.t`, start their own throwaway server in a temp dir on a free
port if
[Test::PostgreSQL](https://metacpan.org/pod/Test::PostgreSQL) and the
PostgreSQL server are installed (`p5-Test-PostgreSQL` and
`postgresql17-server` on FreeBSD, or `libtest-postgresql-perl` and
`postgresql` on Debian). PostgreSQL will not run as root, so run them as
another user. Otherwise, or to use your own server, point
`DANGERNOODLE_TEST_PG` at an empty database they may wipe.

```
DANGERNOODLE_TEST_PG=postgresql://dn@127.0.0.1/dangernoodle_test make test
```

## The Service User and Database

The daemon and endpoint run as the `dangernoodle` user, which owns
`/var/db/dangernoodle`, where task output and the secret key are kept.

On Linux:

```
useradd --system --home-dir /var/db/dangernoodle --shell /usr/sbin/nologin dangernoodle
```

or via systemd-sysusers with `rc/systemd/dangernoodle.sysusers.conf`.

On FreeBSD:

```
pw useradd dangernoodle -d /var/db/dangernoodle -s /usr/sbin/nologin -c DangerNoodle
```

With the default `pg` setting, the daemon and endpoint connect over the
local socket with peer auth, so they need a PostgreSQL role of the same
name owning the database.

```
su postgres -c "createuser dangernoodle"
su postgres -c "createdb -O dangernoodle dangernoodle"
```

With PostgreSQL older than 16 from FreeBSD ports, the superuser is
`pgsql` rather than `postgres`.

For a database on another host, or password auth, use the `pg_*`
settings. See [Configuration](configuration.md#database).

CLI users need nothing special. Anyone may connect to the socket, and
the ACL decides what they may do.

## Configuration

The config is YAML at `/usr/local/etc/dangernoodle.yaml`, or wherever
`DANGERNOODLE_CONFIG` points. Every setting has a default, so an empty
file works for a single host setup. It may hold a database password, so
keep it readable only by root and the service user.

```
touch /usr/local/etc/dangernoodle.yaml
chown root:dangernoodle /usr/local/etc/dangernoodle.yaml
chmod 0640 /usr/local/etc/dangernoodle.yaml
```

See [Configuration](configuration.md) for every setting.

## Service Files

systemd units and FreeBSD rc.d scripts for the daemon and endpoint are
in `rc/`, along with an example certbot deploy hook. See
[rc/README.md](../rc/README.md) for installing them and the TLS cert.

On Linux:

```
systemctl enable --now dangernoodle mojo_dangernoodle
```

On FreeBSD:

```
sysrc dangernoodle_enable=YES mojo_dangernoodle_enable=YES
service dangernoodle start
service mojo_dangernoodle start
```

The daemon migrates the database when it starts. The endpoint does not,
so start the daemon first after upgrading.

## Admins

Users in `admin_users`, root by default, and members of `admin_groups`
bypass the ACL. Everyone else starts with nothing and is given what they
need via `dangernoodle acl create`. See [ACL](acl.md).

```
dangernoodle whoami
dangernoodle acl create -p job.list -G ops
```

## Registering Agents

Agents register themselves with a registration key, which limits the
slugs, groups, and instance names it may be used for, how many times, and
until when. The slug and group must exist first.

```
dangernoodle slug create www
dangernoodle group create web
dangernoodle regkey create -s www -g web --remaining 10 --expire 2026-12-31 -d 'web rollout'
```

Then on each agent, with the agent dist installed:

```
DANGERNOODLE_REGISTRATION_KEY=... agent_dangernoodle register \
    -e https://dn.example.org:5443 -s www -g web -i web-01
```

and start it via its service file. Registering generates an API key, of
which only a SHA-256 hash is kept. `-r` on the key, and `--reregister` on
the agent, allow replacing an instance that already exists, such as after
reinstalling it.

```
dangernoodle instance list
dangernoodle job create -t shell -g web -r uptime
```

See the agent's [install](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle-Agent/blob/main/docs/install.md)
and
[configuration](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle-Agent/blob/main/docs/configuration.md)
docs for its settings.

## Registration Keys

A registration key is what an agent trades for an API key, once per
instance. Only its SHA-256 hash is kept, so it is shown once, when
created.

```
dangernoodle regkey create -s www -g web -i 'web-*' --remaining 10 --expire 2026-12-31 -d 'web rollout'
dangernoodle regkey create -s www -g web -r -d 'reinstalls'
dangernoodle regkey list
dangernoodle regkey show 3
dangernoodle regkey edit 3 --remaining 20 --expire 2027-03-31
dangernoodle regkey edit 3 --unlimited --no-expire -R
dangernoodle regkey history 3
dangernoodle regkey delete 3
```

- `-s`, `-g`, `-i` :: Patterns for the slugs, groups, and instance
  names it may register. Empty is any. The slug and group must exist
  either way.
- `--remaining` :: How many registrations it has left, going down by
  one each time it is used. Unlimited if not given, and `--unlimited`
  on edit removes the limit.
- `--expire` :: When it stops working. Never if not given, and
  `--no-expire` on edit removes the expiry.
- `-r` :: Lets it replace an instance that already exists, giving that
  instance a new API key and locking out whatever still has the old
  one. For reinstalls. `-R` on edit turns it off again.
- Edit :: Each list given replaces the old one. `--clear-slugs`,
  `--clear-groups`, and `--clear-instances` empty the matching list.

A refused registration tells the agent why, such as the key being
expired or used up, or the name being outside its patterns, and goes in
the audit log as `agent.register`. Every reason is under
[Registration Is Refused](troubleshooting.md#registration-is-refused).
`instance history` shows which key registered an instance, as
`register:KEY_ID:NAME`. Keys that have expired or been used up are
pruned after `prune_regkeys` days. Managing them needs the `regkey.*`
permissions.

## Shell Completion

`dangernoodle completion bash` and `dangernoodle completion zsh` print
completion scripts for commands, actions, and the options each action
takes.

- Names :: Slugs, groups, instances, full names, templates, crons,
  secrets, CMDB systems, signing key fingerprints, and job, task,
  registration key, ACL, waiver, and vulnerability exception IDs are
  looked up from the management daemon as they are completed. Only
  what the ACL lets you list is offered, and lookups are kept for 60
  seconds. Job IDs are limited to the 50 newest and task IDs to the 100
  newest. zsh shows a short description beside each ID.
- Types :: Inventory and job types complete from those the CLI knows,
  plus the area sections and job types from other distros the daemon
  knows of, if you have `inventory.list`. Without the daemon, or if it
  does not answer within 5 seconds, only the CLI's own are offered.
- Fixed values :: Options with fixed values, such as job states, ACL
  permissions, severities, and timezones, complete from those.
- NSS :: ACL users and groups, `--keyring-user`, and `key -u` complete
  from NSS.
- Files :: Everything else falls back to file names.

Regenerate the scripts after upgrading, as they are built from the
installed version.

On FreeBSD:

```
dangernoodle completion bash > /usr/local/share/bash-completion/completions/dangernoodle
dangernoodle completion zsh > /usr/local/share/zsh/site-functions/_dangernoodle
```

On Debian:

```
dangernoodle completion bash > /usr/share/bash-completion/completions/dangernoodle
dangernoodle completion zsh > /usr/share/zsh/vendor-completions/_dangernoodle
```

Or just for yourself, in `~/.bashrc` or `~/.zshrc` after `compinit`:

```
eval "$(dangernoodle completion bash)"
eval "$(dangernoodle completion zsh)"
```

## Backing Up

Four things hold state. Back up the first two together, as neither is
much use without the other.

- The database :: Everything: instances and their API key hashes, jobs
  and tasks, inventory, sneck results, the ACL, templates, crons,
  signing keys, evidence documents, and every history table. `pg_dump`
  it like any other.
- `secret_key_file` :: The key that secret values and signing payloads
  are encrypted with, `/var/db/dangernoodle/secrets.key` by default.
  Without it every secret value is gone and pending signed jobs cannot
  be handed out, though the database is otherwise fine.
- `base_dir` :: Task output, under `results/`. Losing it loses what
  tasks printed, nothing else.
- The config, `cmdb_dir`, and `files_dir` :: Plain files. The last two
  are best in git anyway.

`config export` is a fallback for rebuilding when the database is gone.
It holds the setup alone: slugs, groups, templates, crons, the ACL,
waivers, exceptions, and secret names. Instances and secret values are
not in it, so after that every agent registers again with a new
registration key, and every secret is given its value again. See
[Export and Import](export-import.md).

To restore, stop the daemon and endpoint, put the database and key file
back, and start the daemon first, which migrates the database if the
version changed.

## Upgrading

1. Install the new version.
2. Restart the management daemon, which migrates the database. Or run
   `dangernoodle migrate` by hand first. It talks to PostgreSQL
   directly, prints the version it is at, and reads the same config, or
   the one `-c` names.
3. Restart the endpoint.
4. Regenerate the shell completion scripts.

Agents keep working across server upgrades, and may be upgraded after.
Features needing a newer agent, such as sneckaries or signed jobs, say so
in their docs.
