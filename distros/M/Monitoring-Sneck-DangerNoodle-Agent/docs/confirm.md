# Confirm or Roll Back

A job with `confirm` gives the agent that many seconds, once the task is
done, to reach the endpoint again. If it cannot, the agent puts back
what the task changed. This keeps a bad pf, nftables, sshd_config, or
network change from cutting a host off for good. For setting it on a
job, see the server's
[Jobs](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle/blob/main/docs/jobs.md).

- `confirm` :: Seconds, 1 to 3600.
- `confirm_paths` :: Paths or globs to copy before the task starts and
  put back on a rollback. A glob covers the plain files matching it
  then. A path without one that is not there is deleted on a rollback.
- `confirm_notify` :: Services to restart or reload after a rollback.

Files a `files_deploy` task or step writes, deletes, or sets the mode of
are copied first anyway, so `confirm_paths` is only needed for files
changed some other way, such as by a script. A file or dir in the CMDB
can also have its own `confirm`, which gives the task a window even
without the job's. The longest one wins.

## How It Goes

1. Before the task starts, the copies are made, and a record of them is
   kept in `rollback/`. `confirm_paths` must be within `file_paths`, or
   the task is refused before anything is done.
2. The task runs as usual.
3. The agent polls the endpoint every 5 seconds, each time on a new
   connection, as stateful firewalls let existing ones through. If a
   poll works, the change stays.
4. If none does before the window ends, the agent rolls back:
   1. Copies are put back, newest first. Files that were not there are
      deleted, and dirs `files_deploy` made are removed if empty.
   2. Multi steps with `when = "rollback"` are run, in order.
   3. Services in the restored files' `notify` and in
      `confirm_notify` are restarted or reloaded. ssh and sshd do not
      need `force` here, as the job already asked for them.
   4. The task fails, unless it already had.

`network_config` tasks always need a window, and copy the files their
plan edits themselves, then after a rollback run the plan's reapply
commands, `service netif restart` or `netplan apply`, so the restored
config takes effect. See [Network Jobs](network.md).

A task that succeeded without changing anything has nothing to confirm.
A dry run only says it would confirm. The result says how it went, with
`rolled_back` and a detail such as `confirmed after 3s`.

## If the Agent Stops

The record is saved after each change, so if the agent dies, is
stopped, or the host reboots partway, it deals with the record when it
starts again. If the window is still open, it keeps trying to reach the
endpoint until it ends. Otherwise it rolls back, logging what it did.
Rollback steps are not run then, as the task is gone.

An `agent_update` task works this way on purpose. The old agent starts
the window as it puts the new file in place and exits, and the new one
confirms when it starts. If the new one can not reach the endpoint in
time, it puts the old file back and exits, so init starts the old one.
See [Updating Itself](tasks.md#updating-itself).

## Limits

Reaching the endpoint only proves the agent can get out. A change that
blocks inbound SSH but allows outbound HTTPS still confirms. The wait
counts against the run timeout, so `confirm` must be less than it.
