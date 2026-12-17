# Concepts

## Slugs, Groups, and Instances

Every agent is an instance, named by its slug, primary group, and
instance name, giving a full name of `$slug:$group:$instance`, such as
`www:web:web-01`.

- Slug :: The broadest grouping, such as a customer, site, or service.
- Primary group :: What the instance is, such as `web` or `db`.
- Instance :: Its own name, unique within its slug and group.
- Secondary groups :: Any number of extra groups, such as `dmz` or
  `freebsd`, set via `instance edit -G`, `--add-group`,
  `--remove-group`, or `--no-groups`. Group patterns match these too,
  unless limited to the primary group.

Names may use `A-Z`, `a-z`, `0-9`, `_`, `.`, and `-`, may not have two
`-` or `.` in a row, and may not start or end with `_`, `.`, or `-`.
Slugs and groups must exist before an agent can register into them.

```
dangernoodle slug create www -d 'public web'
dangernoodle group create web
dangernoodle group create dmz
dangernoodle instance edit www:web:web-01 --add-group dmz
```

## Patterns

Anywhere a list of names is matched, such as job targets, ACL entries,
waivers, and the list filters, each pattern is one of these.

- Whole name :: Must match exactly, such as `web-01`.
- Glob :: Contains a `*`, which matches anything, such as `web-*`.
- Regex :: Wrapped in `/`, such as `/^web-\d+$/`.

A list matches if any of its patterns do, and an empty list matches
everything. Most options take a pattern more than once or comma
separated, such as `-g web,db`.

The OS, OS release, and kernel are matched as text, so whole-name
patterns for them may hold spaces, such as
`-R 'Debian GNU/Linux 13 (trixie)'`.

## The Instance Filter

Most list commands, and the commands acting on many instances at once,
take the same filter. Every kind given must match.

- `-s`, `-g`, `-i` :: Slug, group, and instance patterns. Group patterns
  match secondary groups too.
- `-O` :: OS, `freebsd` or `linux`, from the inventory.
- `-R` :: OS release, `FreeBSD` plus `freebsd-version -u` on FreeBSD, or
  `PRETTY_NAME` from `/etc/os-release` on Linux.
- `-K` :: Kernel, from `uname -r`.
- `-A`, `--agent-version` :: Agent version patterns, matched against
  the version the agent last sent.
- `-V`, `--virtualization` :: Virtualization patterns, matched against
  the type (`vm`, `container`, or `none` for bare metal) and what it
  runs under (such as `kvm`, `vmware`, or `jail`), from the inventory.
  A match on either is enough, so `-V vm` gets every VM and `-V kvm`
  only KVM ones.
- `-H`, `--host` :: Patterns matched against the full name of the host
  instance it runs on, so `-H www:kvm:kvm-01` lists that host's VMs and
  jails. See [Where Things Run](instances.md#where-things-run).
- `--var NAME=pattern` :: CMDB vars, see
  [Vars in Your Own Jobs](cmdb/jobs.md#targeting-by-vars). A dot reaches
  into nested vars, such as `--var snmpd.enable=1`, and instances without
  a CMDB system never match.
- `--iwhere TYPE=FILTER` :: Instances with a row of an inventory type
  passing a `--where` filter, such as
  `--iwhere 'block_devices=size>=1000000000000'`.
  A leading `!` means none of its rows pass, so instances without
  inventory match. Given more than once on one type, a single row must
  pass all of them, so
  `--iwhere listening=port=5432 --iwhere listening=commands=postgres`
  means postgres on 5432. See
  [Filtering With --where](inventory.md#filtering-with---where) for the
  filters.
- `--offline`, `--online` :: Only those offline or never seen, or only those
  online.
- `--not-seen <age>` :: Only those not seen in at least that long, such
  as `90`, `45m`, `2h`, `7d`, or `1d12h`, a plain number being seconds.
  Those never seen always match.
- `--not-ensured <age>` :: Only those with no ensure task ending ok
  within that age, including those never ensured. For `instance list`.
  See [Coverage](cmdb/drift.md#coverage).
- `--paused`, `--not-paused` :: Only paused instances, or only those not.
- `--needs-reboot`, `--no-needs-reboot` :: Only those whose inventory
  says they need a reboot, or only those that do not or whose inventory
  has not said.
- `--cmdb`, `--no-cmdb` :: Only those bound to a CMDB system, or only
  those that are not. A list filter, not a job target.

Instances that have not sent an inventory never match `-O`, `-R`, `-K`,
or `-V`.

```
dangernoodle instance list -g web -O freebsd
dangernoodle instance list --not-seen 7d -R 'FreeBSD 13.*'
dangernoodle sneck failing --online
dangernoodle instance list -A '0.0.*'
dangernoodle instance list -V none --needs-reboot
dangernoodle instance list --no-cmdb --online
```

## The CLI

Every command talks to the management daemon over its socket, and the
daemon checks each command against the [ACL](acl.md). Options may be
given anywhere on the line.

- `--help`, `-h` :: Help for the command, or the list of commands.
  `dangernoodle help job` works too.
- `--json`, `-j` :: Print the raw result as JSON, for scripts.
- `--csv` :: Print tables as CSV, and single results as `field,value`
  rows.
- `--socket`, `-S` :: Another daemon socket. Defaults to
  `DANGERNOODLE_SOCKET`, or `/var/run/dangernoodle/dangernoodle.sock`.

Tables have no border by default. To get one, set
`DANGERNOODLE_TABLE_BORDER` to a Text::ANSITable border style, such as
`ASCII::SingleLine` or `UTF8::SingleLineOuterOnly`.

Times are anything PostgreSQL takes, such as `2026-12-31` or
`'2026-12-31 17:00'`. Ages are a number of seconds, or with `s`, `m`,
`h`, `d`, or `w`, combined as in `1d12h`.

`dangernoodle whoami` says who the daemon sees you as, your groups, and
whether you are an admin. `dangernoodle acl permissions` lists every
permission.

## Environment Variables

- `DANGERNOODLE_SOCKET` :: The daemon socket the CLI talks to, as `-S`.
- `DANGERNOODLE_TABLE_BORDER` :: A Text::ANSITable border style for the
  CLI's tables.
- `DANGERNOODLE_SIGNING_KEY`, `DANGERNOODLE_SIGNING_KEY_PATH` :: The
  key to sign with, as `--key` and `--key-path`. See
  [Signing a Job](signing.md#signing-a-job).
- `DANGERNOODLE_CONFIG` :: The config file, for the daemon, the
  endpoint, and `dangernoodle migrate`. See
  [Configuration](configuration.md).
- `MOJO_TRUSTED_PROXIES`, `MOJO_REVERSE_PROXY` :: Have the endpoint
  take the client address from `X-Forwarded-For`. See
  [Reverse Proxies](endpoint.md#reverse-proxies).
- `DANGERNOODLE_TASK_ID`, `DANGERNOODLE_JOB_ID` :: Set by the agent for
  every task it runs. See [Job Types](jobs.md#job-types).
- `DANGERNOODLE_FOR_FULL_NAME`, `DANGERNOODLE_FOR_SLUG`,
  `DANGERNOODLE_FOR_GROUP`, `DANGERNOODLE_FOR_INSTANCE`,
  `DANGERNOODLE_FOR_HOSTNAME` :: Set for a delegated chain link's task,
  naming the instance it runs for. See
  [Delegates](jobs/chains.md#delegates).
- `DANGERNOODLE_TEST_PG` :: A database the tests may wipe. See
  [From Source](install.md#from-source).
- `DANGERNOODLE_REGISTRATION_KEY` :: Read by the agent's `register`,
  not the server. See [Registering Agents](install.md#registering-agents).
