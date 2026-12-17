# Rollouts

A job can roll out in stages, each released once the one before it has
finished, so a bad change stops at a few machines instead of the fleet.
Jobs, templates, and crons all take the same options.

```
dangernoodle job create -T upgrade -g web --canary-count 2 --batch 25% --max-failures 1
dangernoodle job create -t shell -r 'pkg upgrade -y' -O freebsd --canary-count 5% --batch 10 --dry-run
```

## Canaries

Canaries go first, as their own stage.

- `--canary <pattern>` :: Targets matching these full name patterns,
  such as `www:web:web-01`. Each must match at least one target. May be
  given more than once or comma separated.
- `--canary-count <count>` :: That many targets picked at random, or a
  percent of them, such as `10%`, which must come to less than all of
  them. Picked again for each job, so a cron's canaries change from run
  to run, and a dry run's are only an example.

Only one of the two may be given. Any canary failing halts the job.

## Batches

- `--batch <count>` :: Splits the rest into stages of that many targets,
  or that percent of them. Without it, the rest go in one stage.
- `--max-failures <count>` :: How many tasks of a batch may fail, or what
  percent of it, before the job halts. Default 0.

Failed, errored, timed out, lost, and `no_reboot` all count as
failures.

## Spreading

- `--spread-by <what>` :: Keeps targets that share something out of the
  same stage, so both halves of a pair never go down together. `hypervisor`
  is the instance each runs on, see
  [Where Things Run](instances.md#where-things-run), `chassis` its chassis
  serial from the inventory, `switch` the switches behind its uplink,
  and `var:NAME` a CMDB var, a dot reaching into nested ones, such as
  `var:ha.pair`.

Each stage takes one target from each group, largest groups first, up to
`--batch`, so there are never fewer stages than the largest group, and
without `--batch` exactly that many. Targets with nothing to spread by,
such as bare metal under `hypervisor`, go anywhere. A dry run shows what
each target is spread by.

`switch` uses the switches heard by LLDP or CDP on the ports behind the
interface the default route uses, a bond's members included, so a
management switch every host is on does not count. Neighbors that say
they are neither a bridge nor a router, or are phones, are left out,
and with none heard, the `cabling` var's `switch` for those ports is
used, see [Network From the CMDB](cmdb/lldp.md#cabling). A host
behind an MLAG pair is behind both, and two sharing either are kept
apart, so each stage takes at most one host per switch.

```
dangernoodle job create -T upgrade -g db --spread-by var:ha_pair --dry-run
dangernoodle job create -t reboot -s '*' --needs-reboot --batch 10 --spread-by hypervisor
dangernoodle job create -t network_config -g web --confirm 300 --spread-by switch --dry-run
```

## Sneckaries

`--sneckary <pattern>` also requires canaries to pass
[sneck](sneck-and-compliance.md) checks. After a canary's command finishes,
its agent waits for sneck to run again, up to `--sneckary-timeout`,
default 7m, then checks every sneck check and compliance test matching the
patterns.

- Patterns :: Whole names, globs, or regexes, matched against check
  names, and compliance test names and controls. A `check:` or
  `compliance:` prefix limits one to that kind.
- Passing :: Every pattern matches something, and everything matched is
  ok. Compliance tests waived by the sneck config count as ok.
- Failing :: Anything not ok, a pattern matching nothing, or sneck not
  running again in time. A canary whose sneckary did not pass is a
  failure, halting the job, even if its command worked.

It needs canaries, and the agent to be new enough to know of sneckaries.
Older ones report nothing, which counts as a failure.

```
dangernoodle job create -T upgrade -g web --canary-count 1 --sneckary http --sneckary 'compliance:CIS-5.*'
```

## Verifying

A config task that ends ok, such as `package_config`, `network_config`,
`files_deploy`, or `ensure`, is checked against the inventory its agent
sends right after it. The daemon's sweeper works out the
[drift](cmdb/drift.md) of the vars the task set up, and the task's
`verify` becomes one of these.

- verified :: Nothing drifted.
- drifted :: Something did, with the rows in `task show`.
- unknown :: Something could not be told, the instance has no CMDB
  system, or no inventory came within an hour of the task ending.

Dry runs are not checked, and a kernel param waiting on a reboot counts
as done. Vars are checked as they stand at check time, so if the CMDB
changes after the task, the new values are checked, not what was
delivered.

`--verify-gate` makes a drifted task a failure, the same as a failed one,
so a drifted canary halts the job, and holds each stage until its tasks
are checked. An unknown one is not a failure. Templates and crons take it
too.

```
dangernoodle job create -t package_config -g web --canary-count 1 --batch 25% --verify-gate
```

## Soaking

`--soak <age>` holds the stage after the canaries until their change has
lasted that long in service, such as `3d`, rather than only passing a
check right after it. It needs canaries.

- Start :: Each canary's soak starts with its first inventory after
  its task. The rows and fields the inventory history shows changed in
  between are what must hold. What changes on its own, such as
  vulnerabilities, neighbors, time sync, and a package's
  `update_version`, is left out.
- Holding :: Those fields keep the values they were changed to, sneck
  keeps reporting, and every check stays ok from when the clock
  started. With `--sneckary`, only the checks it matches count, each
  pattern having to match one. Without, every check counts.
- Passing :: Once the time is up and an inventory has come since, so the
  change was seen to last. Agents resend their inventory at least
  daily, so that can take up to a day more, which an `inventory` job
  cuts short.

`--soak-fail` says what a canary failing its soak does.

- `halt` :: The default. The job halts, as when a canary fails.
- `hold` :: The stage stays held and the canary's clock starts again,
  so it passes once it has held for the whole soak after the last
  problem. If the change is rolled back, the stage stays held until it
  is reapplied.

Each canary's `soak` in `task show` is `soaking`, `passed`, `failed`,
or `skipped`, with why in `soak_detail`. `job release` goes on
regardless, marking those still soaking `skipped`.
`dangernoodle extend` counts the jobs held by a soak as `jobs.soaking`.

```
dangernoodle job create -T upgrade -g web --canary-count 2 --batch 25% --soak 3d
dangernoodle job create -T upgrade -g db --canary db-01 --soak 1d --soak-fail hold --sneckary postgres
```

## Correlating Failures

`job correlate` compares the inventory of the targets whose tasks failed
with those that succeeded, and lists what sets them apart, so a halted
rollout comes with a lead. Failed counts as for the stage gates,
sneckaries and `--verify-gate` included.

- What is compared :: OS release, distro version, kernel, arch, DMI
  vendor, product, board, and BIOS version, virtualization, the MAC
  mode, CPU model and microcode, package versions, loaded kernel
  modules, the drivers and firmware of NICs, GPUs, storage controllers,
  and the BMC, interface drivers, and enabled repos. Serials, addresses, and names are not, as they set every host
  apart.
- When :: As the inventory was when the job was made, so what a failed
  task changed does not count, or as it is now if the history does not
  go back that far.
- `score` :: The share of failed targets with it less the share of
  succeeded ones, 1 being all of the one and none of the other. Those
  under 0.5 are left out. `present` 0 means the failed ones lack what
  the succeeded ones have.
- `remaining` :: How many targets that have not run yet (held or
  canceled by the halt) share it, showing how much of the rest is at
  risk.

With a canary or two, plenty sets them apart by chance, so take these
as leads, not causes. It needs a failed and a succeeded task.

```
dangernoodle job correlate 42
dangernoodle job correlate 42 --limit 5
```

## Halting and Releasing

The daemon's sweeper releases the next stage within `sweep_interval`
seconds of the one before finishing. A halt cancels the tasks still held,
and `dangernoodle extend` counts halted and still staged jobs, so
LibreNMS can alert on them.

`job release` releases the next stage now, whether or not the current
one has finished, and picks a halted job back up, making its held tasks
pending again. It needs the `job.create` permission for the job type,
covering every instance in the job.

```
dangernoodle job release 42
```

`job show` shows the stage each task is in, counting from 1 after the
canaries. The pickup timeout of a held task starts when its stage is
released.
