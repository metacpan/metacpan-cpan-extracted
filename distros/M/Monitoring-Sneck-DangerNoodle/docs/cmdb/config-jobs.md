# Config Jobs

Every var DangerNoodle knows has a job type that sets it up,
`service_config` for `services` and so on, see
[The Vars DangerNoodle Knows](vars.md#the-vars-dangernoodle-knows).
They all work the same way, and this page is what they share. Each
var's page covers what is specific to it, and [ensure](ensure.md) runs
them all as steps of one task.

## What They Do

A config job has no details of its own. Each task is filled in when
the agent picks it up, from the var as its system has it then, and
handed to the agent as `config.json`, with the job's flags, such as
`--force` or `--allow-remove`, in it, so a job made yesterday applies
today's CMDB. The agent then makes the
instance match, in the order the var's page gives, doing nothing for
what already matches, so a run that changes nothing says so.

- Only what the var names is touched. Anything it does not name is
  left alone, on the host and in the files edited.
- An instance whose system does not have the var gets an empty
  config and reports nothing to do.
- A thing that fails does not stop the rest, but the task fails. A few
  types stop the rest of that host or jail, as the page says.
- After a real run the agent pushes its inventory, so drift and the
  task's [verify](../rollouts.md#verifying) are current right after.
- A repeat run has nothing left to do, so a cron running one every
  hour costs little.

## Instances Without a System

A config job is refused if any instance it targets has no system,
unless `--allow-missing-cmdb` gives those instances the task anyway
(they report nothing to do), or
`--allow-default-cmdb <slug:group:instance>` has them use a default
system, see [Handing Out Configs](jobs.md#handing-out-configs).
A default that does not exist leaves them out instead. Dry runs list
which instances use the default, go without, or are left out.

## Flags

- `--simulate` :: Every type. Shows the edits and commands, changing
  nothing. Unlike `--dry-run`, which checks the job without creating
  it, a simulated task runs on the agent, and its output is what a real
  one would do.
- `--allow-remove` :: `package_config`, `repo_config`, `user_config`,
  `kernel_config`, `mount_config`, and `zfs_config`. Things wanted
  `absent` are only removed, unloaded, unmounted, or destroyed with it.
  Without it, each is skipped with a note, and the task does not fail,
  so a job without it is safe to run anywhere.
- `--force` :: Allows what each type otherwise refuses as too easy to
  regret, such as stopping `sshd`, removing the agent's own package,
  unmounting `/usr`, or destroying a dataset with children. Each page
  lists what.
- Gated changes :: `--allow-daemon-change` for `time_config`,
  `--allow-boot-params` for `boot_config`, `--allow-bmc-network` for
  `bmc_config`, `--allow-move-home` for `user_config`, and `--any-var`
  for `service_config`. Without the flag, that change is refused and
  fails the task, or is skipped with a note, as the page says, and the
  rest is still done.
- A type's own :: `--update-db`, `--allow-full`, and
  `--include-phased` for `package_config`, `--update-db` for
  `repo_config`, `--on-change` for `service_config`, and
  `--remove-home` for `user_config`.
- `--confirm` :: Required for `network_config`, and taken by the rest
  as for any job, see
  [Confirm or Roll Back](../jobs.md#confirm-or-roll-back). Managed
  files can ask for one themselves.
- `--drifted` :: Targets only the instances whose drift for the job's
  var is not all ok, see [Drift](drift.md#what-uses-it).

All of them are taken by [ensure](ensure.md) too, and handed to each
type that takes them.

## Invalid Vars

A var that is not what its page says it takes is listed by `cmdb sync`
as `invalid services` and the like, with the reason. The system is
still synced and its other vars apply, but that type's tasks are not
handed out to the instance and stay pending until a sync brings in a
fixed var, as the endpoint will not fill in a config it cannot build.
`cmdb drift` shows one `unknown` row with the same reason. A `time` or
`logging` var that conflicts with `services` counts as invalid too, see
[Vars That Conflict](vars.md#vars-that-conflict). An instance whose
system went away after the job was made has its task left pending the
same way. See [Syncing](sync.md#what-the-report-says).

## Agents

Agents only run a config job if their `job_types` allows the type, and
an ensure only if it allows `ensure` and every type in its order.
Instances whose agents do not are left out of the job, and dry runs
list them. What each type does on the host is in the agent's docs,
linked from each page, and the work itself is done by
[System::InvAndConf](https://github.com/VVelox/System-InvAndConf).

## Signing

Each instance's config is pinned in a signed job as a salted hash of
what it would be handed, made when the job is created. `job sign` shows
each instance's config and checks it against the pin before signing. A
sync changing it after that errors the task at pickup rather than
handing out something nobody signed, so sync before creating signed
jobs. Signed crons and templates cannot run config jobs, nor a `multi`
job with a config job as a step, as what each instance gets is only
known when the job is made. See
[Signing](../signing.md#secrets-and-cmdb-configs).

## Permissions

Each type has a `job.create` permission, scoped by instance, and the
flags that remove or change something risky have their own.

| Type | Create | With |
|---|---|---|
| `service_config` | `job.create.service_config` | the CMDB's `any_var` says which services may set any rc.conf var |
| `package_config` | `job.create.package_config` | `--allow-remove` needs `job.create.package_config.remove` |
| `repo_config` | `job.create.repo_config` | `--allow-remove` needs `job.create.repo_config.remove` |
| `user_config` | `job.create.user_config` | `--allow-remove` needs `job.create.user_config.remove`, and a system naming a `password_hash_secret` needs `secret.use` |
| `kernel_config` | `job.create.kernel_config` | `--allow-remove` needs `job.create.kernel_config.remove` |
| `mount_config` | `job.create.mount_config` | `--allow-remove` needs `job.create.mount_config.remove` |
| `zfs_config` | `job.create.zfs_config` | `--allow-remove` needs `job.create.zfs_config.remove` |
| `time_config` | `job.create.time_config` | `--allow-daemon-change` needs `job.create.time_config.daemon` |
| `network_config` | `job.create.network_config` | |
| `boot_config` | `job.create.boot_config` | `--allow-boot-params` needs `job.create.boot_config.params` |
| `share_config` | `job.create.share_config` | |
| `logging_config` | `job.create.logging_config` | |
| `dhcp_server_config` | `job.create.dhcp_server_config` | |
| `locale_config` | `job.create.locale_config` | |
| `bmc_config` | `job.create.bmc_config` | `--allow-bmc-network` needs `job.create.bmc_config.network`, and a system naming a `password_secret` needs `secret.use` |
| `files_deploy` | `job.create.files_deploy` | |
| `ensure` | `job.create.ensure` | plus what each type in its order needs |
| a unit from another distro | `job.create.unit_config` | `--force` or `--allow` needs `job.create.unit_config.force` |

See [ACL Permissions](../acl-permissions.md#jobs).

## Units From Other Distros

An agent with a System::InvAndConf area from another distro installed,
such as a System-InvAndConf-Poudriere, can set up that area's config
units too. Each agent says which units it has in its inventory, as
`config_units`, and the server takes a unit's job type from that.

- A unit `KEY` has the job type `KEY_config`, such as
  `poudriere_config`, and is set up from the `KEY` var of the system,
  handed out as `config.json`.
- Its jobs are refused until some agent has reported it, and a job type
  the server already has, or a `KEY` that is one of its own vars, never
  counts as one.
- The server only checks the var is a hash. The agent checks the rest
  with the unit's own checks before changing anything, failing the task
  if it is not valid.
- It takes `--simulate`, `--force`, and `--allow NAME`, which sets the
  flag `allow_NAME`. See the area's docs for which flags it uses.
- It can be a `multi` step, and `ensure` sets it up when its `KEY` is in
  the job's `--order`, never by default.
- Like the others, signed crons and templates can not run it.
- Its drift is worked out by its agent, from a dry run of the unit's plan
  against the var as the agent last got it by `cmdb_push`, and only
  counts while that is still the var the system has. While it counts,
  `cmdb drift` shows it, its tasks are verified, and `--drifted`
  targets it.
  Without a `cmdb_push` since the var changed, its drift is unknown.

`dangernoodle inventory list -t config_units` shows which agents have
which units.
