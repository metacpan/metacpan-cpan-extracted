# LibreNMS

DangerNoodle does no alerting itself. `dangernoodle extend` prints
counts about the fleet, and about DangerNoodle itself, as LibreNMS JSON
app output, so LibreNMS can graph and alert on them.

## Setting It Up

Give the user that snmpd runs as the `extend` permission. Only the
instances the entry covers are counted, and crons and waivers only when
it covers every instance they match, so a scoped entry gives a scoped
view.

```
dangernoodle acl create -p extend -u snmpd -d 'LibreNMS extend'
```

Then in `snmpd.conf`:

```
extend dangernoodle /usr/local/bin/dangernoodle extend -c
```

- `-c` :: Compresses the output with gzip and encodes it as base64, which
  LibreNMS understands, for when it is too large for SNMP.
- `--hours` :: How far back to count finished tasks and halted jobs,
  default 24. At least 1.
- `--expiring` :: How many days ahead to count waivers as expiring,
  default 7. At least 1.

If the daemon cannot be reached, or refuses, `error` is 1, `errorString`
says why, and it exits 1, so a broken DangerNoodle shows up in LibreNMS
too.

## What It Counts

- `hours`, `expiring_days` :: The windows the counts below used.
- `instances` :: Counts of instances.
  - `total`, `online`, `offline`, `paused`, `needs_reboot` :: As named.
  - `never` :: Registered but never polled.
  - `reboot_unknown` :: Whose inventory has not said if a reboot is
    needed.
  - `guests`, `hosts` :: Those known to run on another instance, and
    those with guests, see
    [Where Things Run](instances.md#where-things-run).
  - `host_ambiguous` :: Those more than one host claims, so linked to
    none.
  - `no_cmdb` :: Those bound to no CMDB system.
  - `clones` :: Those sharing a machine ID, system UUID, SSH host key,
    MAC, or IP with an instance they are not related to, see
    [Clones](inventory.md#clones).
  - `stale_services` :: Those with a service running a binary or
    library an upgrade replaced, see
    [Stale Processes](jobs/services.md#stale-processes).
  - `stale_processes` :: Those with any process doing so.
- `agent_versions` :: Instances per agent version, `unknown` for those
  that have not sent one.
- `keyring` :: Which keyrings agents have. `current` and `behind` stay
  0 until some agent has a keyring. See
  [Signing Keys and Keyrings](signing-keys.md#keyrings).
  - `newest` :: The ID of the newest keyring an agent installed.
  - `current` :: Instances with it.
  - `behind` :: Those with an older one or none.
  - `expired` :: Those whose keyring ran out.
- `sneck` :: Counts of instances.
  - `reporting`, `no_results` :: Those that have, and have not, sent
    sneck results.
  - `stale` :: Those with no sneck results in over `sneck_stale`, which
    usually means sneck stopped running.
  - `alert` :: Those with a sneck check in warning, critical, or unknown.
  - `compliance_alert` :: Those with a compliance check in warning,
    critical, unknown, or errored, and not waived.
- `tasks` :: `pending` and `picked_up` right now, and `ok`, `failed`,
  `errored`, `pickup_timed_out`, `run_timed_out`, `lost`, `canceled`,
  and `no_reboot` for tasks that finished within `--hours`.
- `packages` :: Vulnerability and update counts.
  - `vulnerable`, `vulnerabilities`, `unchecked` :: Instances with known
    vulnerabilities, how many, and instances not checked.
  - `critical`, `high`, `medium`, `low`, `unknown`, `fixable` :: By
    severity, and how many have a fix.
  - `accepted`, `not_affected` :: Findings vulnerability exceptions
    cover, left out of the rest.
  - `overdue` :: Findings open past their SLA.
  - `overdue_critical`, `overdue_high`, `overdue_medium`, `overdue_low`,
    `overdue_unknown` :: The same, by severity.
  - `mttr_critical`, `mttr_high`, `mttr_medium`, `mttr_low`,
    `mttr_unknown` :: Mean seconds open for findings of that severity
    fixed in the last 90 days, null if none were.
  - `pending_updates`, `with_updates` :: Updates waiting, and instances
    with any.
  - `vuln_db_oldest`, `trivy_db_oldest` :: Age in seconds of the oldest
    vulnerability and Trivy databases.
  - `oslvm_vulnerabilities`, `oslvms_vulnerable` :: Findings inside
    OSLVMs, such as jails, and how many OSLVMs have any. The rest are
    only the host's own.
- `jobs` :: Staged jobs and chains.
  - `halted` :: Staged jobs halted within `--hours`.
  - `staged` :: Staged jobs still going.
  - `soaking` :: Those held by canaries still
    [soaking](rollouts.md#soaking).
  - `chains` :: [Job chains](jobs/chains.md) still going.
  - `stale_chains` :: Chains going longer than `chain_max_age`, such as
    stuck on a reboot that never came.
- `cmdb` :: `systems`, CMDB systems, and `unmatched`, those bound to no
  instance, the latter only for an `extend` entry not limited to some
  instances. See
  [Naming and Matching](cmdb/layout.md#naming-and-matching).
- `crons` :: `enabled`, `disabled`, and `failing`, enabled crons whose
  last run failed or was skipped as not signed.
- `waivers` :: `active` and `expiring` central waivers.
- `health` :: How DangerNoodle itself is doing, not limited by the ACL.
  - `uptime` :: Of the daemon.
  - `sweep_ago`, `cron_ago`, `prune_ago`, `cmdb_ago` :: Seconds since
    each loop last ran, with `sweep_ok`, `cron_ok`, `prune_ok`, and
    `cmdb_ok` 1 if it worked, null before it has run. The CMDB one
    only runs with `cmdb_sync_interval` set.
  - `crons_overdue`, `cron_lag` :: Enabled crons over two minutes past
    due, and by how much.
  - `last_poll_ago` :: Seconds since any agent last polled, which shows
    the endpoint is up.
  - `db_bytes` :: The size of the database.
  - `results_bytes`, `results_tasks` :: The size of the saved task
    output and how many tasks it is for, worked out every 5 minutes.

## Things Worth Alerting On

- `instances.offline` going up, or `health.last_poll_ago` over a few
  poll intervals, which means the endpoint is down.
- `sneck.stale`, meaning sneck stopped running somewhere.
- `health.sweep_ok`, `cron_ok`, or `prune_ok` being 0, or `crons_overdue`
  above 0.
- `jobs.halted`, `jobs.stale_chains`, and `crons.failing`.
- `packages.overdue_critical` and `packages.vuln_db_oldest`, the latter
  catching a vulnerability database that stopped updating.
- `keyring.behind` and `keyring.expired`, if keyrings are used.
- `instances.clones` above 0, a cloned VM or reused image.
