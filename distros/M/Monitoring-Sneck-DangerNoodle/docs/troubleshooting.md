# Troubleshooting

Where to look when something does not happen, and what it usually
turns out to be.

## Where to Look

- `job show`, `task show` :: Each task's state, stage, and times, and
  for a chain link, why it was canceled. See
  [Reading a Task](jobs/output.md#reading-a-task).
- `instance show` :: Whether the agent is online or paused, which job
  types it runs, whether it enforces signing, and what it last sent.
  See [Instance Fields](instances.md#instance-fields).
- The daemon and endpoint logs :: On syslog as `dangernoodle` with
  `syslog_logs`, and on the terminal otherwise. The endpoint logs why it
  would not hand a task out.
- The audit log :: Every ACL refusal and refused agent request, with the
  reason. See [Audit and History](audit-and-history.md).
- The access log :: Every request from every agent, with its status.
  See [The Access Log](audit-and-history.md#the-access-log) and
  [Status Codes](endpoint.md#status-codes).
- `dangernoodle extend` :: The daemon's own health, such as when it
  last swept and fired crons, and how many agents are offline. See
  [LibreNMS](librenms.md).

## A Task Stays Pending

A task is only handed out when all of these hold. `task show` has the
times to check them against.

- Its stage is released :: `released_at` is set. A task in a later
  stage waits for the stage before to finish, a halted job's for
  `job release`, and a chain link's for the task before it on that
  instance. See [Rollouts](rollouts.md) and [Job Chains](jobs/chains.md).
- The job is not waiting for signatures :: `job list
  --awaiting-signatures`. With `required_signatures` set, nothing goes
  out until enough people have signed, and a job not signed within its
  window times out. See [Signing](signing.md).
- The job's start time has passed :: `--start`.
- The instance is not paused :: A paused instance is handed nothing,
  and its tasks wait for `instance resume` or `--until`. See
  [Pausing](instances.md#pausing).
- The agent is polling :: An offline or never-seen instance gets nothing
  until it does. See [below](#an-instance-is-offline).
- The pickup has not failed :: The endpoint leaves a task pending, and
  logs why, when it cannot fill in what the task needs: a secret with no
  value or that cannot be decrypted, a CMDB var that `cmdb sync` listed
  as invalid, or files that cannot be built, such as from a template
  that fails. The agent gets a 500 and tries again next poll, so fixing
  the cause is enough. See [Secrets](secrets.md),
  [Invalid Vars](cmdb/config-jobs.md#invalid-vars), and
  [Managed Files](files.md#declaring-files).

Past `pickup_timeout` from release, the job's expire time, or the
signing window, the task becomes `pickup_timed_out`, and
`job rerun --failed` makes a new one.

## A Task Errored

The task's output says why, as does `job results`.

- The agent refused it :: Its `job_types` does not allow the type, or
  the type of a step of a multi or ensure task, or a signature check
  failed, such as a signer it does not trust or the job not targeting
  its name. A dry run lists the agents that would refuse a type, and
  `instance show` has `job_types` and `signing_required`. See
  [Agent Versions and Job Types](instances.md#agent-versions-and-job-types).
- A pinned value changed :: For a signed job, a secret was edited or
  the CMDB synced after it was signed. The endpoint errors the task
  rather than hand out what nobody signed, and logs it as
  `task.refused`. Make the job again. See
  [Secrets and CMDB Configs](signing.md#secrets-and-cmdb-configs).
- Something was missing :: A program the task needed, such as
  `ansible-playbook` or `ipmitool`, or the agent shut down mid-task.

## A Task Failed, Is Lost, or Timed Out

- `failed` :: The command exited non-zero. `task output` has what it
  printed, and `job results` groups a job's tasks by how they ended.
- `run_timed_out` :: It ran past `run_timeout`, or the job's own. A
  `--confirm` wait counts against it.
- `lost` :: The agent picked it up and never reported within the run
  timeout plus `lost_grace`, such as its host dying mid-task. A result
  arriving later is still taken.
- `no_reboot` :: A chain link waited for a reboot that did not come
  within its `reboot-timeout`. See
  [Job Chains](jobs/chains.md#links).

## A Job Has No Targets

`job create --dry-run` lists what matched and what was left out, and
why: paused, no CMDB system, or the agent not running the job type.
Every kind of target given must match, so `-g web -O freebsd` is the
FreeBSD hosts in web, not both lists. `-O`, `-R`, `-K`, and `-V` need an
inventory, so an instance that has not sent one never matches them, and
`--var` needs a CMDB system. A cron resolves its targets each time it
fires, and `cron show` has what it would target now.

## An Instance Is Offline

- `never` :: It registered but has not polled. The agent is not running,
  or cannot reach the endpoint. On the agent,
  `agent_dangernoodle status -p` polls once and says what went wrong.
- `offline` :: It stopped polling `offline_after` seconds ago. If every
  instance went offline at once, the endpoint is down, which
  `health.last_poll_ago` in `extend` shows. If only one did, its agent
  stopped, or its API key no longer works, see below.
- TLS :: Agents check the endpoint's cert against the system CAs or
  their own `ca_file`, and refuse plain HTTP unless `allow_http` is set.
  A self-signed cert needs `ca_file`.

## An Agent Gets 401

Each failed login goes to the audit log with the client address, and
the access log shows `401` on its requests. The name and API key do
not match an instance.

- Reregistered :: Registering again with `-r` made a new key, so a copy
  of the old `agent.json` elsewhere, such as a cloned VM, is locked out.
- Moved :: Once the agent has switched to its new name, the old one
  stops working, so anything still using it is locked out. See
  [Moving Instances](instances.md#moving-instances).
- Deleted :: Its key went with it. Register again, with `-r` on the
  agent so it replaces its own `agent.json`.

## Registration Is Refused

The agent gets the reason, and the audit log has it as
`agent.register` with `ok` 0.

- `invalid registration key` :: No key with that value.
- `registration key is expired or used up` :: Its expiry has passed, or
  it has no uses left. `regkey edit` extends either.
- `registration key may not be used for NAME` :: The slug, group, or
  instance name is outside the key's patterns.
- `the slug and group must already exist` :: Create them first.
- `NAME already exists, reregister to replace its key` :: Use `-r` on
  the agent, with a key that allows it.
- `registration key does not allow reregistering` :: The key needs
  `-r`.
- `NAME was moved and its agent has not switched yet` :: The old name
  of a moved instance is still held for its agent.

See [Registration Keys](install.md#registration-keys).

## A Cron Did Not Fire

`cron show` has its last status and next run. See
[Firing](crons.md#firing) for every status.

- Disabled :: `cron enable`.
- Skipped, still running :: The job from its last run, or a job of that
  job's chain, has not finished. `--overlap` fires anyway.
- Skipped, not signed :: Jobs of its type need signing, and the cron is
  not signed or what it runs has changed since. `cron sign` it. See
  [Signed Crons](signing.md#signed-crons).
- Skipped missed runs :: It came due while the daemon was down, and has
  `--no-catch-up`.
- Wrong time :: Check the schedule and timezone with `cron next`.
- Nothing fires :: `health.cron_ago` and `crons_overdue` in `extend`
  say whether the daemon is running crons at all.

## The Sync Did Nothing

`cmdb sync` reports each system it found and what happened to it.
Finding none means `cmdb_dir` or `cmdb_path` points at nothing, or the
configs have not been generated from the shell files yet. A system
listed as `unmatched` has no instance named `slug:instance`. See the
[Troubleshooting](cmdb/sync.md#troubleshooting) section of the CMDB sync
docs, and for the files dir, [Syncing](files.md#syncing).

## Output Is Empty

Output arrives when the task finishes unless the job has `--stream`.
`task output -F` follows it either way. A simulated package, service,
or repo task's output is the package or service manager's report of
what it would do, not the command's. Reading output needs
`job.results`.

## Drift Shows Unknown

A var is `unknown` when the agent has not sent the inventory it is
judged on, such as a section turned off or one it could not collect,
which `inventory health` lists, or when the instance has no CMDB
system. A task's `verify` is `unknown` when no inventory came within
an hour of it ending. See [Drift](cmdb/drift.md).

## The ACL Refused Me

The refusal names the permission and what it was for, and is in the
audit log as `denied`. `whoami` shows who the daemon sees you as and
your groups, as NSS gives them. A command acting on many instances
needs the permission for every one of them, or does nothing. See
[ACL](acl.md).
