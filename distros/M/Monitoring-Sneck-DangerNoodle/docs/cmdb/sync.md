# Syncing

Point `cmdb_dir` at the CMDB (see [Configuration](../configuration.md))
and sync after each regenerate, or set `cmdb_sync_interval` to have the
daemon sync, along with `files_dir`. Syncing needs `cmdb.sync`, and
listing and showing need `cmdb.list`.

```
dangernoodle cmdb sync --dry-run
dangernoodle cmdb sync
dangernoodle cmdb list
dangernoodle cmdb list --unmatched
dangernoodle cmdb show www:web:web-01
dangernoodle cmdb show www:web:web-01 --format yaml
```

Syncing reads every JSON config under `cmdb_dir` matching `cmdb_path`.
It also keeps each system's YAML, TOML, and shell configs if present.
The JSON is parsed as the system's vars, and the system is named by
the full name in them, see
[Naming and Matching](layout.md#naming-and-matching). Systems no longer
there are removed. A sync that adds, changes, or removes a system re-checks
waivers. A sync finding nothing matching `cmdb_path` fails rather than
removing every system, so a wrong path or an empty checkout does no
harm.

`cmdb list` shows each system by its full name, `match_note`, why no
instance has it, the formats it has, and when its config last changed. `cmdb show` prints a system's vars, or with
`--format`, one of its generated configs as it was read. Every system
keeps a history, so what a sync changed can be seen afterwards.

## What the Report Says

Each system is one row, with a result and a detail.

- `matched` :: Bound to the instance of its full name.
- `unmatched` :: No instance has its full name. See
  [Unmatched and Unbound](layout.md#unmatched-and-unbound).
- `error` :: The config could not be read or parsed, or has no full
  name, and is shown by its path. Or more than one config has the same
  full name, and the row is that name, listing the configs. None of
  them are synced.
- `removed` :: Gone from `cmdb_dir`, so removed.
- `invalid services`, `invalid packages`, `invalid repos`,
  `invalid users`, `invalid kernel`, `invalid mounts`, `invalid zfs`,
  `invalid time`, `invalid boot`, `invalid shares`, `invalid bmc`,
  `invalid logging`, `invalid locale`, `invalid network`,
  `invalid cabling`, `invalid files` :: That var is not what its page
  says it takes, or conflicts with another var, with the reason. The
  system is still synced, and its other vars still apply, but that
  type's tasks are not handed out to the instance and stay pending, and
  drift shows one `unknown` row saying why, until a sync brings in a
  fixed var.
- `ignored DN_WHEN` :: The system has a `DN_WHEN` var, which no longer
  does anything. Conditions belong in the generator, see
  [Conditional Vars](vars.md#conditional-vars).

A dry run says the same for what it would do, changing nothing.

## Previewing a Change

A dry run also says what the change would do, touching no host. For
each instance whose vars would change, it works out
[drift](drift.md) under the old vars and the new.

- Would change :: Rows drifted under the new vars but not the old, such
  as a package to install or a service to restart, what a run would act
  on.
- Risky :: Those for network, boot, kernel, mount, ZFS, and BMC changes,
  which can cut a host off or keep it from booting.
- No longer managed :: How many rows the new vars drop.
- Re-renders :: Managed files that would come out differently, as
  templates see every var.

It ends with counts, such as `12 instance(s), 2 package, 3 service, 1
boot_param, 1 risky`.

`--dir` previews a CMDB other than `cmdb_dir`, such as a pull request's
checkout. It must be under `cmdb_preview_root`, so a CI job can check a
CMDB change before it is merged, reading the result with `--json`. The
checkout has to be generated first, as only the generated dirs are
read.

```
cmdb_shell_var_reader -d /var/db/dangernoodle/previews/pr-42/www
dangernoodle cmdb sync --dry-run --dir /var/db/dangernoodle/previews/pr-42 --json
```

## Troubleshooting

- A system is unmatched :: No instance has its full name. The instance
  is not registered, or is under another name, the full name has a
  typo, or the host moved with `instance move` and the CMDB has not
  been updated.
- A config is an error with no full name :: It has no `DN_FULL_NAME`
  and is missing one of `SLUG`, `GROUP`, and `INSTANCE`. The
  [munger](getting-started.md#the-munger) can fill it in for every
  system. No system is removed until it is fixed.
- Two configs have one full name :: Two systems say they are the same
  instance. Neither is synced until one is fixed.
- An instance has no system :: `instance list --no-cmdb`. Its file is
  missing from the group dir, was not generated, or its slug dir is not
  named after the slug.
- Tasks of a config job stay pending :: The var they need is invalid,
  so the endpoint will not hand them out. `cmdb list` shows the system
  as `invalid X` with the reason, and `cmdb drift` one `unknown` row
  with the same. Fix the var, regenerate, and sync, and the tasks go
  out on the agent's next poll. The same happens when the system went
  away after the job was made.
- A signed job's tasks error at pickup :: The config changed since the
  job was signed, so the pin no longer matches. Sync before creating
  signed jobs, and rerun the job.
- Drift is `unknown` :: The agent did not report the inventory the var
  is judged on. `inventory health` lists why, such as `ipmitool not
  found`, and the row's reason says if the agent leaves it out, such as
  `services` being in its `inventory_skip`.
- The sync failed with nothing matching :: `cmdb_path` does not fit the
  layout, `cmdb_dir` points above or below the slug dirs, or the
  checkout was not generated.
- A change is not in the vars :: It was not generated, or
  `cmdb_sync_interval` has not come round. `cmdb list` shows when each
  system's config last changed.
