# Config Units

Each config unit of System::InvAndConf has a job type, so the agent can
set it up from the CMDB. That includes the units of areas from other
distros, such as a System-InvAndConf-Poudriere, once installed. The
agent finds those via System::InvAndConf's `register_installed` the
first time it looks at the units, so no agent code is needed for them.

## Job Types

A unit's job type is `KEY_config`, such as `kernel_config` or
`time_config`, `KEY` being the unit's key. Four keep the names they had
before:

- mounts :: `mount_config`
- shares :: `share_config`
- users :: `user_config`
- services :: `service_config`

A unit whose job type would be `package_config` or `repo_config` is
left out, as those are other jobs.

## What a Task Gets

The server hands out the unit's CMDB var as the file `config.json`. It is checked by the unit's `check_config` and planned by
its `plan`, then the agent does the steps, writing files itself and
running commands with what is left of the run timeout. What a failed
step stops goes by the steps' groups and needs.

The job details are...

- dry_run :: Only say what would be done.
- force, allow_* :: Handed to the unit's plan as 1 or 0, such as
  `allow_remove` for the kernel unit. See the unit's docs for which it
  takes.

The network, users, services, locale, boot, and bmc units are planned by
agent modules of their own, as there is more to them, such as the
confirm window of `network_config`. See their own pages.

## Allowing, Signing, and Ensure

- `job_types` and `unsigned_job_types` take a unit's job type like any
  other.
- A template can never sign a unit's job type, nor a `multi` job with a
  step of one, as its config is filled in at pickup. See
  [Signing](signing.md).
- An `ensure` task sets up a unit by its key, those from other distros
  after the rest by default. network is never ensured. A unit from
  another distro gets the task's `dry_run`, `force`, and `allow_*`
  flags. See [Multi Tasks](multi.md).
- The inventory is pushed after a unit's task, other than a dry run.

The server has to know the job type and hand out `config.json` for a unit
from another distro too.

## Drift

The server can not tell if a unit from another distro drifted, as it
does not know what the unit sets up. So the agent works it out with
each inventory: it plans the unit as a dry run against its CMDB var, as
it has it from the last `cmdb_push`, and reports what it would change
as `unit_drift`, and what it would refuse, with why. Nothing is
changed. The unit's `config_units` entry gets `drift_sha256`, the hash
of the var it planned, so the server only counts it if that is still the
var it has, or `drift_error` if it could not be planned.

The server uses this for `cmdb drift`, for verifying the unit's tasks,
and for `--drifted`. Without `cmdb_push` there is no drift, so those
are unknown. `inventory_unit_drift` turns it off.
