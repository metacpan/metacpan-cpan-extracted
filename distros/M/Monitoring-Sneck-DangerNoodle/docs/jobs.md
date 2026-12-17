# Jobs

A job is something to run on a set of instances. It is split into
tasks, one per instance, which agents pick up on their next poll, run,
and report back on.

```
dangernoodle job create -t shell -r uptime -g web
dangernoodle job show 42
dangernoodle task list --failed --since 1d
dangernoodle task show 1337
dangernoodle task output 1337
```

## Targeting

Targets are slug (`-s`), group (`-g`), and instance (`-i`) patterns, OS
(`-O`), OS release (`-R`), and kernel (`-K`) patterns from the
inventory, CMDB vars via `--var NAME=pattern`, and inventory rows via
`--iwhere TYPE=FILTER`. Every kind given must match. Within a kind, any
one pattern is enough. At least one is needed, so use `-s '*'` to
target everything. See [Concepts](concepts.md#patterns) for how
patterns work, and
[The Instance Filter](concepts.md#the-instance-filter) for `--var` and
`--iwhere`.

- `-P` :: Group patterns only match the primary group, not secondary
  ones.
- `--needs-reboot` :: Only instances whose inventory says they need a
  reboot to finish updates. A filter on the targets, not a target by
  itself.
- `--skip-offline` :: Leave out instances that are offline or have never
  polled, instead of their tasks waiting for them.
- `--include-paused` :: Give paused instances tasks too, which wait
  until they are resumed.
- `--drifted` :: For a config job, only the instances whose
  [drift](cmdb/drift.md) for the vars it sets up is not all ok, so
  fixing drift leaves alone the hosts that need nothing. Unknown counts
  as not ok. A filter on the targets, worked out at create. Reruns keep
  the instances the job had.

Targets are resolved when the job is created, from the inventory as
last reported, so instances added later are not picked up. Crons
resolve theirs each time they fire.

Instances whose agents do not run the job type, via `job_types` in their
`agent.json`, are left out. Instances that have not sent an inventory
never match `-O`, `-R`, or `-K`.

```
dangernoodle job create -t shell -r 'freebsd-update fetch' -O freebsd
dangernoodle job create -t shell -r 'apt-get update' -g web -R 'Debian GNU/Linux 13*'
dangernoodle job create -t inventory -R '/^FreeBSD 1[34]\./'
dangernoodle job create -T upgrade --var ROLE=db --var SITE='dc2*'
dangernoodle job create -t reboot -s '*' --needs-reboot
dangernoodle job create -t shell -r 'smartctl -a /dev/da0' --iwhere 'block_devices=size>=1000000000000'
dangernoodle job create -t service --action restart --service nginx -g web --iwhere 'listening=port=443'
dangernoodle job create -T upgrade --iwhere '!services=name=postgresql'
dangernoodle job create -t package_config -g web --drifted
```

## Job Types

- `shell` :: Runs `-r` via `/bin/sh -c`.
- `script` :: Copies `--script` into a temp dir as `script`, makes it
  executable, and runs it. Its first line picks the interpreter.
- `ansible` :: Copies `--yaml` into a temp dir as `ansible.yaml` and runs
  `ansible-playbook -i localhost, -c local ansible.yaml` on the agent.
  `-v` makes it verbose.
- `package_upgrade` :: Upgrades packages with the OS's own package
  manager. See [Upgrading Packages](jobs/packages.md#upgrading-packages).
- `package` :: Installs, removes, upgrades, or refreshes packages with
  the OS's own package manager, `--action` picking which. See
  [Package Jobs](jobs/packages.md).
- `service` :: Starts, stops, restarts, reloads, enables, disables, masks,
  or unmasks services, or sets or unsets their vars, `--action` picking
  which. See [Service Jobs](jobs/services.md).
- `repo` :: Adds, removes, enables, or disables package repos, `--action`
  picking which. See [Repo Jobs](jobs/repos.md).
- `service_config`, `package_config`, and the other `*_config` types,
  and `files_deploy` :: One per CMDB var, each setting that var up on
  every instance as its system says, `files_deploy` writing the `files`
  var. The table in [CMDB](cmdb.md#each-var) maps vars to types and
  pages, and [Config Jobs](cmdb/config-jobs.md) has what they share.
  `network_config` must have `--confirm` and is never part of an
  ensure.
- `multi` :: Runs several steps in one task, each a job of its own
  type, such as installing a package then reloading a service if its
  config changed. See [Multi Jobs](jobs/multi.md).
- `ensure` :: Sets each instance up as its CMDB system says, running
  each of the CMDB types above for the vars it has, in order. See
  [Ensure Jobs](cmdb/ensure.md).
- `reboot` :: Reboots each instance. The agent runs `shutdown -r +1`,
  or `--reboot-delay` minutes, up to 1440, reports the task done, then
  runs nothing else until it has rebooted. It cannot have `--confirm`
  nor be a multi step.
- `keyring_update` :: Hands agents the signing keys in the key table. See
  [Keyrings](signing-keys.md#keyrings).
- `agent_update` :: Has each agent replace itself with a agent build
  from `dangernoodle agent build`, after the new one passes a self test.
  `--build` picks it, and `--include-unpacked` takes agents not running
  as a fatpacked file. Always has a confirm window. See
  [Agent Updates](agent-updates.md).
- `inventory` :: Has the agent report its inventory now, instead of
  waiting for its next one. See [Inventory](inventory.md).
- `sneck_fetch` :: Has the agent send its sneck cache now. See
  [Sneck and Compliance](sneck-and-compliance.md).
- `api_key_update` :: Has the agent switch to a new API key. The old one
  keeps working until the agent first uses the new one, so a lost reply
  cannot lock it out.

For script and ansible jobs, `-f` adds more files to the temp dir, by
their base name. For shell, script, and ansible jobs, `-e NAME=value`
sets an environment variable. Every task also gets `DANGERNOODLE_TASK_ID`
and `DANGERNOODLE_JOB_ID`.

```
dangernoodle job create -t script --script deploy.sh -f app.conf -g web -e DEPLOY_ENV=prod
dangernoodle job create -t ansible --yaml site.yaml -f vars.yaml -g web -v
```

Secrets and CMDB configs can be handed to a task too, filled in when it
is picked up. See [Secrets](secrets.md) and
[Vars in Your Own Jobs](cmdb/jobs.md).

## Other Job Options

- `-n`, `-d`, `--note`, `--ticket` :: A name, description, note, and
  ticket ID, all kept with the job. The name and ticket ID can be
  filtered on in `job list`.
- `--start` :: The earliest it may be picked up, anything PostgreSQL
  takes as a time.
- `--expire` :: When tasks not yet picked up give up.
- `--pickup-timeout`, `--run-timeout` :: Seconds, overriding
  `pickup_timeout` and `run_timeout` from the config.
- `--stream` :: Stream the output while it runs. See
  [Streaming Output](jobs/output.md#streaming-output).
- `-T` :: Start from a template. See [Templates](templates.md).
- `--sign` :: Sign it once created. See [Signing](signing.md).
- `--confirm` :: Seconds, 1 to 3600, the agent has to reach the server
  after the task, or it rolls back. Not for inventory, sneck_fetch,
  api_key_update, keyring_update, or reboot jobs. See
  [Confirm or Roll Back](#confirm-or-roll-back).
- `--confirm-path` :: An absolute path or glob to back up first and put
  back on a rollback. Repeatable, up to 100. Needs `--confirm`.
- `--confirm-notify` :: `SERVICE=restart` or `SERVICE=reload`, done after
  a rollback. Repeatable. Needs `--confirm`.

`--canary`, `--canary-count`, `--batch`, `--spread-by`,
`--max-failures`, `--sneckary`, `--verify-gate`, and `--soak` stage a
job, so it rolls out a few machines at a time, each stage released once
the one before it finishes. See [Rollouts](rollouts.md).

## Confirm or Roll Back

A change to a firewall, sshd, or the network can cut a host off. With
`--confirm`, once the task has made its changes, the agent must reach
the server on a new connection within that many seconds. If it cannot,
it rolls back:

1. Puts back the files it backed up, deleting those that were not there.
2. Runs any [rollback steps](jobs/multi.md#rollback-steps) of a multi job.
3. Restarts or reloads the `--confirm-notify` services.

The task then fails, and `task show` has `rolled_back` and
`rollback_detail` saying what happened. A confirmed task has
`rolled_back` set to 0.

Files a `files_deploy` step writes or deletes are backed up anyway, so
`--confirm-path` is only for files changed some other way, such as by a
script, and must be within the agent's `file_paths`. The wait counts
against the run timeout, so `--confirm` must be less than it.

```
dangernoodle job create -t shell -r 'cp /var/tmp/pf.conf /etc/pf.conf && pfctl -f /etc/pf.conf' -g fw \
    --confirm 60 --confirm-path /etc/pf.conf --confirm-notify pf=reload
```

Files in the CMDB can ask for this themselves, see
[Managed Files](files.md#confirm-and-check-recipes). Confirming only
proves the agent can still reach the server outbound. It says nothing
about whether inbound SSH still works, so keep console access in mind
for changes to sshd.

## Dry Runs

`--dry-run` checks everything the same as a real create, then shows what
it would run on, without creating it.

- The job values, after merging any template.
- The instances it would run on, in their stages if staged.
- Those offline or never seen, whose tasks would wait, or be
  left out with `--skip-offline`.
- Those left out because they are paused, their agents do not run the
  job type, or they have no CMDB system.
- For the job types that take them down, the targets that host other
  instances, or that other instances depend on, and which. See
  [Where Things Run](instances.md#where-things-run) and
  [Blast Radius](instances.md#blast-radius).
- How many signatures it would need, if any.
- Those the ACL would refuse, which make the real create fail. A dry run
  with any exits non-zero.

```
dangernoodle job create -t shell -r 'pkg upgrade -y' -O freebsd -g web --dry-run
```

## Task States

- `pending` :: Waiting to be picked up.
- `picked_up` :: Picked up by the agent and running.
- `ok` :: Exited 0.
- `failed` :: Exited non-zero. Signal deaths are 128 plus the signal.
- `errored` :: Could not run, such as a needed program missing, a
  signature check failing on the agent, or the agent shutting down mid
  task.
- `pickup_timed_out` :: Not picked up before the pickup timeout, the
  job's expire time, or for a job waiting on signatures, its signing
  window.
- `run_timed_out` :: Killed by the agent after the run timeout. On
  timeout or cancel, the whole process group gets TERM, then KILL 10
  seconds later.
- `lost` :: Picked up, but the agent did not report back within the run
  timeout plus `lost_grace`. A result arriving later is still taken.
- `canceled` :: Canceled before or while running.
- `no_reboot` :: A chain link's task whose instance did not reboot
  within the link's `reboot_timeout`. Counted as failed.

## Job States

- `pending` :: No task has been picked up yet.
- `in_progress` :: Some tasks are picked up or done, but not all are
  done.
- `done` :: Every task is in a final state.
- `no_targets` :: The targets matched nothing.

The task counts per state and the job state are kept up to date by the
database as tasks change.

## Canceling

`job cancel` cancels the tasks still pending and tells agents running the
others to stop on their next poll, which they report as `canceled`.

```
dangernoodle job cancel 42
```

## Reruns

`job rerun` makes a new job with the same values as an old one, on the
instances it ran on, or with `--failed`, only those whose tasks failed,
errored, timed out, were lost, or did not reboot in time.

- Targets :: Not resolved again, so instances added since are not
  picked up, and deleted ones are left out.
- Options :: `--skip-offline`, `--no-skip-offline`, and
  `--include-paused` override the old job's setting. Staging options
  are not copied, so give them again to stage the rerun.
- The new job :: Has `rerun_of` set, and as a new job, needs signing
  again. `--sign`, `--key`, `--key-path`, and `-y` work as on
  `job create`.
- Chains :: A link cannot be rerun alone. With `--with-links`, any job
  of a chain reruns with the links after it, as a new chain. Without
  it, the first job reruns without its chain. See
  [Job Chains](jobs/chains.md#reruns).

```
dangernoodle job rerun 42 --failed
dangernoodle job rerun 42 --dry-run
```

## Output and Listing

A task's output, streaming it live, and listing jobs and tasks are
covered in [Output and Listing](jobs/output.md).
