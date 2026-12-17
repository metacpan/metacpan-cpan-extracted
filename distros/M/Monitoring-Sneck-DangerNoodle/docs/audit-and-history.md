# Audit and History

DangerNoodle keeps three records, each answering a different question.

- Audit log :: Who did or tried what, sent to syslog for a SIEM.
- History :: What every row looked like before and after each change,
  in the database.
- Access log :: Every HTTP request to the endpoint, in the combined
  format.

## The Audit Log

The daemon and endpoint send an audit log to syslog, as
`dangernoodle_audit` to the `daemon` facility by default. Each entry is
one JSON object.

```
{"event":"job.create","who":"nss:jdoe","uid":1001,"ok":1,"row_id":42,"tasks":12,"process":"daemon","pid":812,"seq":17,"hash":"..."}
```

What it logs:

- Changes :: Every command that changes something, named after it, such
  as `job.create`, `acl.edit`, or `cron.sign`, with who ran it, whether
  it worked, the error if not, and its key args, such as names, IDs, and
  targets.
- Refusals :: Every command the ACL refused, marked `denied`.
- Sensitive reads :: Reading task output, job results, CMDB configs, and
  config exports, and fetching evidence documents. Evidence entries
  also carry each document's ID and SHA-256, see [Evidence](evidence.md).
- Agents :: Registrations, failed logins, API key changes, moves, task
  pickups (with the secrets and CMDB configs handed out), task finishes,
  and tasks refused at pickup, such as when a pinned secret changed.

Dry runs and plain lookups are left out. Secret values and job details
are never logged, only names and IDs.

### Priorities

- `warning` :: Refusals, and failed agent logins.
- `notice` :: Sensitive reads.
- `info` :: Everything else.

Nothing picks up `daemon.info` in the stock FreeBSD `syslog.conf`, which
only keeps `notice` and up, so most entries are dropped there until
routed somewhere. Debian keeps them in the journal. See
[rc/README.md](../rc/README.md#syslog) for sending them to
`/var/log/dangernoodle/audit.log` with syslogd, rsyslog, or syslog-ng.

### Hash Chaining

Entries are numbered by `seq`, counting up from 0 for each process.
With `audit_chain`, the default, each also has `hash`, the SHA-256 of
the previous entry's hash in the same process followed by this entry
without its `hash` field. Entry 0 is `audit.start`. A missing `seq`, or
a hash that does not follow on, shows entries were lost or changed
after leaving DangerNoodle. A chain starts again whenever a process does.

To check a chain, feed one process's entries, in order, to
`verify_chain` in Monitoring::Sneck::DangerNoodle::Audit, which returns
the `seq` of the first entry that does not follow, or nothing if they
all do. From a syslog file, pick the process and pid, and drop the
syslog prefix:

```
perl -MMonitoring::Sneck::DangerNoodle::Audit -ne \
    'next if !/"pid":812,/ || !/"process":"daemon"/; s/^[^{]*//; push @l, $_;
     END { my $b = Monitoring::Sneck::DangerNoodle::Audit::verify_chain(@l);
           print defined $b ? "broken at seq $b\n" : "ok, " . scalar(@l) . " entries\n" }' \
    /var/log/dangernoodle/audit.log
```

Each of the endpoint's prefork workers has a chain of its own, so check
them by pid too.

The settings are `syslog_audit`, `syslog_audit_ident`,
`syslog_facility`, and `audit_chain`. See
[Configuration](configuration.md#logging).

## History

Every insert, update, and delete on slugs, groups, instances, jobs,
tasks, ACL entries, registration keys, crons, templates, waivers,
vulnerability exceptions, secrets, signing keys, CMDB systems, managed
file sources, sneck checks, compliance results, and every inventory
table is logged to a matching history table, as JSON of the old and new
row, with who made the change.

```
dangernoodle slug history www
dangernoodle instance history www:web:web-01
dangernoodle job history 42
dangernoodle task history 1337
dangernoodle cron history nightly-fetch
dangernoodle acl history 7
dangernoodle inventory history www:web:web-01 -t usb_devices
dangernoodle sneck history www:web:web-01 -c http
```

- Who :: `nss:$user` for CLI users, `agent:$full_name` for agents,
  `register:$key_id:$full_name` for an agent registering, `cron:$name`
  for jobs made by crons, and `sweeper`, `prune`, `cmdb-sync`, or
  `files-sync` for the daemon itself.
- Noise :: Changes only to last-seen or last-changed times, a job's task
  counts, a cron's run tracking, or inventory fields that change on
  their own, such as a Wi-Fi client's signal, are not logged. Those
  inventory fields do not move a row's `mtime` either. Sneck and compliance
  history only records changes that matter, such as the exit status,
  not output.
- Secrets :: History says a value changed, never what it was. Signing
  payloads are left out of job and cron history.
- Inventory :: `inventory history` shows each field that changed, a
  field holding a hash, such as a service's vars or a area row's
  fields, key by key.
- Deleted rows :: Their history is kept, so `history` works on deleted
  slugs, groups, crons, and the like by name or ID.

`prune_history` deletes history older than that many days. See
[Configuration](configuration.md#pruning).

### Inventory History Settings

Each inventory type keeps history in one of three modes, set per type
in [`inventory_history`](configuration.md#history-per-type).

- full :: Every change, the default. Fields given to `ignore` make no
  history row when only they change.
- presence :: Only rows appearing and disappearing. `track` does the
  same plus changes to the fields it names.
- none :: No history at all. `inventory history` and `--as-of` refuse
  the type, and soaks leave it out.

`keep` sets how many days a type's history is kept, in place of
`prune_history`. `arp`, `bridge_fdb`, `dhcp_leases`, and
`network_neighbors` keep 30 days by default, as they churn. A area
section's settings only apply once it has a typed table, until then its
history is `full`.

`inventory list --as-of` rebuilds a type across the fleet as it was at a
past time from the inventory history, for incident response and audits,
such as which hosts had a vulnerable openssl on the day of a breach. It
reaches back only as far as both the type's `keep`, else `prune_history`, and `prune_inventory`
keep data.
With `track` or `presence`, the fields whose changes are not logged are
blank, and `--where` on them is refused, as their value then is not
known. Ignored fields, and those that change on their own such as a
Wi-Fi signal, show their value as of the last change logged, which is
usually still right.

```
dangernoodle inventory list -t packages --as-of 2026-10-01 --where 'name=openssl*'
```

## The Access Log

The endpoint writes a line per request in the combined format to
`access_log_dir`, as `access.log-YYYY-MM-DD`, starting a new file each
day, with the agent's full name as the user once it has authenticated.

```
192.0.2.10 - www:web:web-01 [22/Oct/2026:18:23:07 -0500] "POST /api/v1/poll HTTP/1.1" 200 13 "-" "Mojolicious (Perl)"
```

- WebSockets :: Logged when upgraded, with the status 101.
- Escaping :: Quotes, backslashes, and control characters are escaped, so
  a line cannot be split or faked.
- Prefork :: Each worker appends each line in one write, so lines do not
  mix.
- Pruning :: Files older than `prune_access_log` days are removed when a
  new one is started.
- Behind a proxy :: The client is the proxy, unless the endpoint is told
  to trust it. See [Endpoint](endpoint.md#reverse-proxies).

`access_log_dir: ""` turns it off.
