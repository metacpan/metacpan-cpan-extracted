# Crons

A cron is a job plus a schedule. Each time it comes due, the management
daemon creates a normal job from it, with `created_by` set to
`cron:$name` and `cron_id` set, named after the cron. Targets are
resolved each time, so instances added since are picked up. It takes
the job options `job create` does, but not `--start`, `--expire`,
`--include-paused`, `--dry-run`, or `--sign`. `--disabled` creates it
disabled.

```
dangernoodle cron create nightly-fetch -c '0 3 * * *' -z America/Chicago -t sneck_fetch -g web
dangernoodle cron create uptime -c '*/15 * * * *' -t shell -r uptime -i '*'
dangernoodle cron create reboots -c '0 3 * * *' -t reboot -s '*' --needs-reboot \
    --canary-count 1 --batch 25%
```

## Schedules

The five standard cron fields: minute, hour, day of month, month, and day
of week. Each takes `*`, numbers, ranges such as `1-5`, steps such as
`*/15` or `0-30/10`, and comma separated lists of those. Month and day of
week also take three letter names, such as `jan` or `mon`, and day of week
0 and 7 are both Sunday. If both day of month and day of week are
limited, either matching is enough, the same as cron(8).

The macros `@yearly`, `@annually`, `@monthly`, `@weekly`, `@daily`,
`@midnight`, and `@hourly` are taken too.

`-z` is the timezone the schedule is evaluated in, any name
DateTime::TimeZone knows, such as `UTC`, the default, `America/Chicago`,
or `local` for the daemon's own. Times that do not exist due to a DST
change are skipped. Times that happen twice as DST ends run twice,
other than for a schedule with a fixed minute and hour, such as
`30 1 * * *`, which runs once, as cron(8) does.

`cron next` shows when a schedule fires, for checking one before using
it. It needs no permission.

```
dangernoodle cron next -c '0 3 * * mon-fri' -z America/Chicago
dangernoodle cron next nightly-fetch --count 10
```

## Firing

Each due cron is handled in order of when it was due.

- Missed runs :: If the daemon was down and runs were missed, the cron
  fires once when the daemon is back. `--no-catch-up` skips them
  instead.
- Overlap :: A run is skipped if the job from the last one, or any job
  of its [chain](jobs/chains.md), is still pending or in progress.
  `--overlap` fires anyway.
- Signatures :: When jobs of its type need signing, a run is skipped
  unless the cron is signed and still matches what was signed. See
  [Signing](signing.md#signed-crons).
- Fire :: The job is created. If nothing matches, it is created as
  `no_targets`.

What happened is saved as its last status, shown by `cron list` and
`cron show`, as one of these.

- `created job N` :: It fired. `, caught up after missed runs`,
  `, no targets matched`, and `, N chain link(s) held for signatures`
  are added when they apply.
- `skipped missed runs, catch_up is off` :: It came due while the
  daemon was down, and has `--no-catch-up`.
- `skipped, job N is still pending`, or `in_progress` :: The last run's
  job, or a job of its chain, has not finished.
- `skipped, not signed: WHY` :: Jobs of its type need signing, and the
  cron's signature is missing or no longer matches what it runs.
- `failed: WHY` :: Creating the job failed, such as a template or
  secret it needs being gone.

Its next run is always the next one after now. A cron whose last run
failed, or was skipped as not signed, counts as failing in
`dangernoodle extend`.

## Managing Crons

```
dangernoodle cron list
dangernoodle cron show nightly-fetch
dangernoodle cron edit nightly-fetch -c '30 3 * * *'
dangernoodle cron disable nightly-fetch
dangernoodle cron enable nightly-fetch
dangernoodle cron history nightly-fetch
dangernoodle cron delete nightly-fetch
```

`cron show` has the values it runs with, after merging any template, the
instances it would target now, its next 5 runs, and the last 10 jobs it
made. Edit only changes what is given, the same as for templates, and
`-n` renames it. Jobs a deleted cron made are kept. Signing one, with
`cron sign`, `--min-interval`, and `--sign-until`, is covered in
[Signing](signing.md#signed-crons).

## Templates

`-T` makes a cron use a template, with its own options overriding it.
Crons use their template live, so a change to the template applies to
their next run, and a template edit that would break a cron is refused.
`--reset` takes a field back to the template's value, and `--no-template`
stops using it, copying its values in so the cron keeps doing the same
thing. See [Templates](templates.md).

```
dangernoodle cron create hourly-uptime -T web-uptime -c '@hourly'
dangernoodle cron edit hourly-uptime --reset run_timeout
dangernoodle cron edit hourly-uptime --no-template
```

A cron's jobs are followed by its template's chain links, or its own
from `--link`. `--no-links` gives none, and `--reset links` goes back to
the template's. See [Job Chains](jobs/chains.md).

## From the Files Dir

Crons can live in `files_dir/crons`, one `cron.yaml` per cron, synced
along with the files and templates there. Quote the schedule, as in
`schedule: "*/15 * * * *"`, since YAML takes a leading `*` or `@` as
syntax. See [Job Templates and Crons in Git](templates-in-git.md).

## Permissions

Creating and editing a cron needs `cron.create` or `cron.edit`, and the
`job.create` permission for its job type and those of its chain links,
covering every instance it targets now. A cron targeting nothing at the
moment is only covered by an entry with no scope. As targets are
resolved each time it fires, a cron may later make jobs for instances
added after it was saved. See
[Actions on Many Instances](acl.md#actions-on-many-instances).
