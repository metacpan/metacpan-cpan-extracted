# Configuration

The config is YAML, a single mapping of settings, read from
`/usr/local/etc/dangernoodle.yaml`, or the file `DANGERNOODLE_CONFIG`
names. Every setting has a default, and an unknown setting is an error,
so typos do not go unnoticed. A setting given with no value, such as
`cmdb_dir:` with nothing after it, is an error too, so use `""` for
empty. So is a setting given twice. The daemon, the endpoint, and
`dangernoodle migrate` all read it. The CLI does not, as it only talks
to the daemon.

Changes take effect when the daemon and endpoint are restarted.

Here is every setting with its default.

```yaml
base_dir:        "/var/db/dangernoodle"
pg:              "postgresql://dangernoodle@/dangernoodle"
socket:          "/var/run/dangernoodle/dangernoodle.sock"
socket_mode:     "0666"
admin_users:     [ "root" ]
admin_groups:    [ ]

pickup_timeout:  86400
run_timeout:     3600
lost_grace:      900
sweep_interval:  30
chain_max_age:   86400
poll_interval:   60
offline_after:   600
max_upload:      268435456
sneck_stale:     90000
clone_ignore:    [ ]

access_log_dir:  "/var/log/dangernoodle"
syslog_audit:    true
syslog_audit_ident: "dangernoodle_audit"
syslog_logs:     true
syslog_facility: "daemon"
syslog_ident:    "dangernoodle"
audit_chain:     true

secret_key_file:    "/var/db/dangernoodle/secrets.key"
cmdb_dir:           ""
cmdb_path:          "$slug/$conf_type/$instance.$conf_ext"
cmdb_full_name_var: "DN_FULL_NAME"
cmdb_slug_var:      "SLUG"
cmdb_group_var:     "GROUP"
cmdb_instance_var:  "INSTANCE"
cmdb_sync_interval: 0
cmdb_preview_root:  ""
cmdb_push:          true
files_dir:          ""
files_dir_lock:     false
ensure_order:       [ "repos", "kernel", "zfs", "mounts", "packages", "locale", "users", "files", "services", "logging", "shares", "time", "boot", "bmc" ]

prune_jobs:       365
prune_history:    365
prune_inventory:  365
prune_sneck:      365
prune_scores:     365
prune_waivers:    365
prune_regkeys:    365
prune_access_log: 365

vuln_sla_critical: 7
vuln_sla_high:     30
vuln_sla_medium:   90
vuln_sla_low:      180
vuln_sla_unknown:  0

required_signatures: 0
unsigned_job_types:  [ "inventory", "sneck_fetch" ]
allowed_signers:     ""
signed_job_window:   86400
signing_keys:        "any"
keyring_lifetime:    0

agent_build_lib:      []
agent_build_timeout:  900
agent_update_confirm: 70
```

## Paths and the Socket

- `base_dir` :: Where task output is kept, under
  `results/$job_id-$task_id/`. The service user must own it. On a split
  setup, the daemon and endpoint must both see the same dir, such as
  via NFS, as the endpoint writes output and the daemon reads it.
- `socket` :: The management daemon's Unix socket, which the CLI talks
  to. The dir is made with mode 0755 if missing. The CLI takes `-S` or
  `DANGERNOODLE_SOCKET` for another one.
- `socket_mode` :: The socket's permissions, as octal. The daemon learns
  who connects from the kernel and the ACL decides what they may do, so
  anyone may connect by default. Tighten it to keep users off it
  altogether.
- `admin_users`, `admin_groups` :: Users, and members of groups, that
  bypass the ACL.

## Database

- `pg` :: A [Mojo::Pg](https://metacpan.org/pod/Mojo::Pg) connection
  string, such as `postgresql://dangernoodle@/dangernoodle` for the local
  socket, or `postgresql://dn:secret@db.example.org/dangernoodle`.
- `pg_host`, `pg_port`, `pg_user`, `pg_pass`, `pg_database` :: The
  connection in parts, used in place of `pg`. Giving these and `pg`
  together is an error. User and database default to `dangernoodle`. The
  rest are left to libpq, so the `PG*` environment variables,
  `~/.pgpass`, or `PGPASSFILE` work, and the host defaults to the local
  socket.

```yaml
pg_host:     "db.example.org"
pg_user:     "dangernoodle"
pg_database: "dangernoodle"
```

## Timeouts and Polling

- `pickup_timeout` :: Seconds a task may wait for an agent to pick it
  up, counted from when its stage was released, or the job's start time
  if later. Past it, the task is `pickup_timed_out`. Jobs may set their
  own.
- `run_timeout` :: Seconds a task may run. The agent kills it at this
  point and reports `run_timed_out`. Jobs may set their own.
- `lost_grace` :: Seconds past the run timeout before a picked up task
  the agent never reported on is marked `lost`, such as when the agent
  host died.
- `sweep_interval` :: Seconds between the daemon's timeout sweeps, which
  also release stages, move job chains on, end pauses, time out
  unsigned jobs, and expire compliance waivers.
- `chain_max_age` :: Seconds after which a [job chain](jobs/chains.md)
  still going counts as stale in `dangernoodle extend`, such as one
  stuck waiting on a reboot or a halted job. 0 for never.
- `poll_interval` :: Seconds agents are told to wait between polls.
  Lower is snappier, higher is less load.
- `offline_after` :: Seconds without a poll before an instance counts as
  offline. Agents poll while running tasks too, so long tasks do not
  make an instance look offline. Must be at least three times
  `poll_interval`.

## Uploads and Sneck

- `max_upload` :: The largest result upload, in bytes, and the most each
  streamed output (`stdout`, `stderr`, or `combined`) may hold. 256MB by
  default.
- `sneck_stale` :: Seconds since sneck results were last received before
  an instance is stale. Agents resend daily even if nothing changed, and
  stop sending if sneck stops updating its cache, so keep this a bit over
  a day. See [Sneck and Compliance](sneck-and-compliance.md).

## Inventory

- `clone_ignore` :: What instances may share without `inventory clones`
  listing it, as `kind:pattern`, such as `ip:192.0.2.10` for a
  keepalived address, `ip:198.51.100.0/24`, or `mac:52:54:00:12:*`. The
  kinds are `machine_id`, `system_uuid`, `ssh_host_key`, `mac`, and
  `ip`. See [Clones](inventory.md#clones). Empty by default.
- `area_extra` :: What becomes of the fields of a row of a area section
  with a [table of its own](inventory.md#tables-of-their-own) that its
  area does not know, `drop` or `keep`, in the row's `extra`. Only
  `keep` lets a field added by `inventory tables --update` be filled in
  straight away, else it stays unset until the next report. `drop` by
  default.
- `area_extra_sections` :: A mapping of area sections to `drop` or
  `keep`, in place of `area_extra` for them, such as
  `area_extra_sections: { poudriere_jails: keep }`.

### History per Type

The `inventory_history` mapping sets how a inventory type, or a area
section with a typed table, keeps history, overriding its defaults. Each
value is a string of space separated tokens, in any order.

```yaml
inventory_history:
  arp:             "keep:30"
  poudriere_jails: "full"
  bastille_scans:  "none"
  foo_neighbors:   "ignore:signal,rate keep:90"
  bar_ports:       "track:state,speed"
```

- `full`, `presence`, `none` :: The mode. `full` logs every change,
  `presence` only rows appearing and disappearing, and `none` nothing.
- `ignore:a,b` :: Changes to only these fields are not logged. They are
  still in the old and new row when something else changes.
- `track:a,b` :: Only changes to these fields are logged, plus rows
  appearing and disappearing. Not with `ignore`.
- `keep:N` :: Days of history kept, in place of `prune_history`.

Anything left out keeps the type's default, see
[Inventory Types](inventory-types.md). A unknown token or field, `ignore`
with `track`, or a `keep` that is not a whole number of days refuses
startup. Changes to a type's history settings take effect when the
daemon starts, or on `dangernoodle migrate`, which rewrite the history
triggers to match. A area section's settings wait for it to have a
typed table, until then its history is `full`, which is logged at
startup.

## Logging

- `access_log_dir` :: Where the endpoint writes its access log, in the
  combined format, as `access.log-YYYY-MM-DD`, starting a new file each
  day. Must exist and be writable by the endpoint. `""` turns it off.
- `syslog_audit` :: Send the audit log to syslog.
- `syslog_audit_ident` :: Its ident, `dangernoodle_audit` by default.
  Kept apart from `syslog_ident` so syslog can send it to its own file.
- `syslog_logs` :: Send the other logs, such as startup, sweeps, and
  failures, to syslog too. They then go to STDERR only when it is a
  terminal, so daemon(8) and systemd do not pass them on twice.
- `syslog_facility` :: The facility for both, `daemon` by default. One
  of `auth`, `authpriv`, `daemon`, `user`, or `local0` to `local7`.
- `syslog_ident` :: The ident for the other logs, `dangernoodle` by
  default.
- `audit_chain` :: Hash chain audit entries, so lost or changed ones can
  be detected.

See [Audit and History](audit-and-history.md), and
[rc/README.md](../rc/README.md#syslog) for sending them to their own
files.

## Secrets, the CMDB, and Files

- `secret_key_file` :: The key that secret values and signing payloads
  are encrypted with. The daemon makes it, mode 0640, the first time
  it is needed. The endpoint must be able to read it too, and nothing
  else should. Losing it loses every secret value. See
  [Secrets](secrets.md).
- `cmdb_dir` :: A Shell::Var::Reader CMDB, or a dir of them, to read
  per instance configs from, `""` for none. See
  [Layout and Matching](cmdb/layout.md).
- `cmdb_path` :: Where in `cmdb_dir` the generated configs are, such as
  `$slug/$conf_type/$instance.$conf_ext`, the default. See
  [Layout and Matching](cmdb/layout.md#the-path).
- `cmdb_full_name_var` :: The var holding a system's full name,
  `$slug:$group:$instance`, which names it and binds it to the instance.
  Defaults to `DN_FULL_NAME`. See
  [Layout and Matching](cmdb/layout.md#naming-and-matching).
- `cmdb_slug_var`, `cmdb_group_var`, `cmdb_instance_var` :: The vars the
  full name is joined from when `cmdb_full_name_var` is not set. Default
  to `SLUG`, `GROUP`, and `INSTANCE`.
- `cmdb_sync_interval` :: Seconds between CMDB syncs by the daemon, 0 to
  only sync via `dangernoodle cmdb sync`. The first runs 30 seconds
  after start. `files_dir` is synced along with it.
- `cmdb_preview_root` :: A dir under which `cmdb sync --dry-run --dir`
  may read another CMDB, such as a pull request's checkout, to preview
  what it would change. `""`, the default, allows none. See
  [Previewing a Change](cmdb/sync.md#previewing-a-change).
- `cmdb_push` :: If true, the default, each sync makes a `cmdb_push` job
  for the instances whose CMDB config changed. Each then keeps its own
  copy (`cmdb.json`, `cmdb.yaml`, `cmdb.toml`, and `cmdb.sh`) for checks
  and scripts on it. See the agent's `cmdb_dir`. Agents with
  `cmdb_pull` on fetch it on their next poll instead of getting a job.
  False hands out neither.
- `files_dir` :: A dir holding `files` and `templates` for `files_deploy`
  jobs, plus job templates under `jobs` and crons under `crons`. `""`
  for none. The daemon must be able to read it. See
  [Managed Files](files.md).
- `files_dir_lock` :: If true, templates and crons synced from
  `files_dir` can only be changed there, and the CLI refuses to edit
  or delete them. If false, the default, the CLI can, but the next sync
  puts them back. See
  [Job Templates and Crons in Git](templates-in-git.md).
- `ensure_order` :: The CMDB vars `ensure` jobs set up, in order, for
  jobs that do not give their own `--order`. Defaults to repos, kernel,
  zfs, mounts, packages, locale, users, files, services, logging,
  shares, time, boot, then bmc. See [Ensure Jobs](cmdb/ensure.md).

## Pruning

The daemon prunes old data a minute after starting and then daily. Each
setting is days to keep, 0 meaning forever. Pruned rows are not copied
into the history tables.

- `prune_jobs` :: Jobs that are done or matched nothing, with their tasks
  and saved output, from when they last changed. A job chain goes as a
  whole, once every job of it is past this.
- `prune_history` :: Rows in every history table. A inventory type with `keep`
  in [`inventory_history`](#history-per-type), or a default of its own,
  uses that instead.
- `prune_inventory` :: Inventory items no longer present, from when they
  were removed. This includes fixed vulnerabilities, so it limits how
  far back `vuln mttr` can look.
- `prune_sneck` :: Sneck checks and compliance results no longer
  reported, from when they were removed.
- `prune_scores` :: Compliance score snapshots. The newest of each
  instance, overall and per framework, is always kept.
- `prune_waivers` :: Central waivers, from when they expired.
- `prune_regkeys` :: Registration keys, counted from expiry, or from
  their last change once used up.
- `prune_access_log` :: Access log files. Done by the endpoint, which
  may run on another host, when it starts a new file.

## Vulnerability SLAs

Days a known vulnerability of each severity may stay open, counted from
when it was first reported, before it is overdue. 0 means no SLA.
Findings a vulnerability exception covers are never overdue. See
[Vulnerabilities](vulnerabilities.md#slas-and-fix-times).

- `vuln_sla_critical` :: 7.
- `vuln_sla_high` :: 30.
- `vuln_sla_medium` :: 90.
- `vuln_sla_low` :: 180.
- `vuln_sla_unknown` :: 0. For findings without a severity, or with one
  that is not recognized.

## Signing

See [Signing](signing.md) for how these fit together.

- `required_signatures` :: How many people must sign a job before its
  tasks are handed out, 0 to hand them out unsigned. At 2 or more, it is
  a two person rule.
- `unsigned_job_types` :: Job types never held for signatures.
- `allowed_signers` :: An OpenSSH allowed signers file to check
  signatures against as they are added, `""` to only check they are good
  for the job. Only the agents' own check gives trust, so this catches
  mistakes early.
- `signed_job_window` :: How long a job without an expire time may be
  signed and run, in seconds from its start time, or from its creation
  if it has no start time.
- `signing_keys` :: `table` to only count a signature made with one of
  the signer's own keys in the key table, or `any` to count any good one.
- `keyring_lifetime` :: Seconds a keyring handed out by a
  `keyring_update` job is good for, after which agents stop counting its
  keys. 0 means never.

## Agent Builds

- `agent_build_lib` :: Dirs to load the agent and System::InvAndConf
  from when building, before `@INC`, such as the `lib` dirs of
  checkouts. Empty by default.
- `agent_build_timeout` :: Seconds a build may take before it is killed.
  900 by default.
- `agent_update_confirm` :: Seconds a agent updated by a `agent_update`
  job has to reach the server before it puts the old one back. It is
  also how long the old one waits on the new one's self test. A job's
  `--confirm` overrides it. 70 by default.

See [Agent Updates](agent-updates.md).
