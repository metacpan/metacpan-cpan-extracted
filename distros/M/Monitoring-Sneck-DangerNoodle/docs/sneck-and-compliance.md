# Sneck and Compliance

Agents running [Monitoring::Sneck](https://github.com/VVelox/Monitoring-Sneck)
send its cache when the results change, and once a day otherwise. A
`sneck_fetch` job has them send it now. The check and compliance
results in it are kept per instance, along with whether any are
alerting, and a compliance score. Debug checks are not kept.

## Sneck Checks

```
dangernoodle sneck list -g web
dangernoodle sneck failing
dangernoodle sneck failing -R 'Debian GNU/Linux 13*'
dangernoodle sneck show www:web:web-01
dangernoodle sneck history www:web:web-01 -c http
```

- list :: Each instance, with its counts and whether it is stale.
- failing :: Every check that is not ok, across the fleet.
- show :: Every check on one instance. `-r` includes ones no longer
  reported.
- history :: Changes to an instance's results. `-c` limits it to one
  check.

History only records changes that matter, such as the exit status, not
output or run times changing on their own, which would be noise.

An instance is stale once nothing has arrived from it for longer than
`sneck_stale`, a bit over a day by default. Agents stop sending a cache
once sneck has not updated it for an hour, so a stopped sneck shows up
as stale, instead of its last results looking current forever.

## Compliance

Compliance checks are sneck checks with a framework, control, and
severity, such as CIS benchmarks.

```
dangernoodle compliance summary -f CIS
dangernoodle compliance list -g web
dangernoodle compliance failing --severity high
dangernoodle compliance control CIS-5.2.10
dangernoodle compliance show www:web:web-01
dangernoodle compliance scores www:web:web-01 -f CIS
dangernoodle compliance waived --expiring 30
```

- summary :: Counts and scores across every matching instance, overall
  and per framework.
- list :: The counts and score of each instance.
- show :: Every compliance check on one instance.
- failing :: Every check not ok and not waived, filterable by severity.
- control :: One control across every instance.
- waived :: Every waived check, by its sneck config or a central waiver,
  with the reason and when it runs out.
- history :: Changes to an instance's results. `-c` limits it to one
  check.
- scores :: How an instance's score changed over time. `--limit` sets
  how many snapshots to show, default 100.

The commands also take:

- `-f` :: Only that framework, such as `CIS`. For summary, list,
  failing, control, and scores.
- `--severity` :: Only checks of that severity, for failing.
- `--expiring` :: Only waivers running out within that many days, for
  waived.
- `-r` :: Include checks no longer reported, for show.

The score is the percent of checks that are ok, leaving out waived ones.
A snapshot is kept each time an instance's score or counts change, overall
and per framework, so it can be followed over time. `prune_scores` prunes
old ones, always keeping the newest.

Summary, list, failing, control, and waived take the instance filter.
See [Concepts](concepts.md#the-instance-filter).

## Waivers

Sneck configs can waive checks per host. Central waivers do the same
across many instances, without editing each one's config.

```
dangernoodle waiver create -C CIS-2.2.18 -g legacy -u 2026-12-31 -d 'telnet for the old PLCs, ticket 1234'
dangernoodle waiver list
dangernoodle waiver show 3
dangernoodle waiver edit 3 -u 2027-03-31
dangernoodle waiver delete 3
```

- What :: `-c` check name and `-C` control patterns. At least one is
  needed. If both are given, both must match. `-f` limits it to a
  framework, and `--no-framework` on edit drops that.
- Where :: `-s`, `-g`, `-i`, `-O`, `-R`, and `-K` patterns, and `--var`
  for CMDB vars, as for job targets. Leaving them out covers every
  instance. On edit, each replaces its list, and `-s ''` clears it.
- Why and until :: `-d`, the reason, and `-u`, when it runs out, are
  required. A bare date such as `2026-12-31` runs through the end of that
  day, the same as sneck. `--ticket` adds a ticket ID.

Results are updated as soon as a waiver is created, edited, deleted, or
imported, when it runs out, when an instance is moved or its groups
change, when a CMDB sync changes any vars, and when an inventory changes
an instance's OS, OS release, or kernel. Only warning, critical, and
unknown are waived. Errored never is, as that means the check itself is
broken. A check waived by its sneck config stays waived regardless.

`waiver list` leaves out expired waivers unless `-e` is given, and
`dangernoodle extend` counts active ones and those running out within
`--expiring` days. A waiver matching no instances right now is only
covered by an ACL entry with no scope, as it could match any added later.
