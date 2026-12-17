# Multi Tasks

A `multi` task runs several steps in turn, each as a task of its own
type would be run, with the run timeout covering them all. For writing
them, see the server's [Multi Jobs](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle/blob/main/docs/jobs/multi.md).

A step may not be a `multi`, `ensure`, `keyring_update`,
`api_key_update`, `inventory`, `sneck_fetch`, `reboot`, `cmdb_push`, or
`agent_update`, the same as the server refuses. A task with one is
refused before any step runs, and reported as errored.

- on_failure :: What a failed step does: `stop` (default), `continue`,
  or `ignore`, which does not fail the task.
- when :: `changed:NAME`, `unchanged:NAME`, or `failed:NAME`, running
  the step only if the earlier step NAME did so. A step skipped or not
  run meets none.
  `rollback` runs it only on a rollback. See
  [Confirm or Roll Back](confirm.md).
- timeout :: Seconds the step may take, within what is left.
- changed_exit :: For shell, script, and ansible steps, an exit code
  meaning it changed something. Exit 0 then means no change. Otherwise
  any success counts as a change.

A step changed something if it installed, upgraded, removed, wrote,
set, loaded, or the like. Refreshing a package database alone is not a
change. A timeout, cancel, or agent shutdown ends the rest, whatever
`on_failure` says.

With `dry_run`, every step is a dry run. Shell, script, and ansible
steps are skipped, and `when` is not checked.

Each step's output is headed by `=== step NAME, TYPE ===`, and a summary
ends stdout. How each went is sent with the result as `step_results`.

## Allowing and Signing

`job_types` must allow `multi` and every step's type, or the task is
refused. With signing enforced, a multi task needs signing unless
`multi` and every step's type are in `unsigned_job_types`. What the
server fills in for each step is pinned as `STEP/NAME`. A template
cannot sign one with a `package_config`, `files_deploy`, or
`repo_config` step, or one of a config unit's job type, such as
`kernel_config`, see [Config Units](config-units.md).

## Ensure Tasks

An `ensure` task sets up the machine as its CMDB system says. It runs
as a multi task, one step per var in `order`, by default: repos,
kernel, zfs, mounts, packages, locale, users, files, services, logging,
shares, dhcp_server, time, boot, then bmc, then any other config unit
but network. Each var is set up by its type: repos by `repo_config`,
packages by `package_config`, files by `files_deploy`, and a config
unit's by its job type, see [Config Units](config-units.md). A var the
system lacks has no config and is skipped, with a note. Its flags, such
as `allow_remove`, `update_db`, `allow_daemon_change`,
`allow_boot_params`, and `allow_bmc_network`, go to each type that takes
them, a config unit from another distro getting `force` and every
`allow_*`. See
[Ensure Jobs](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle/blob/main/docs/cmdb/ensure.md).

`job_types` must allow `ensure` and every type in its order, and a
template can never sign one.
