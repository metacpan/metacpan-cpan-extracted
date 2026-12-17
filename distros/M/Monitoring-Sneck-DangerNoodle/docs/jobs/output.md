# Output and Listing

## Output

Each task's output is saved under `$base_dir/results/$job_id-$task_id/`
as `stdout`, `stderr`, and `combined`, the last being both interleaved in
the order they were written, along with its exit code.

```
dangernoodle task output 1337
dangernoodle task output 1337 --which stderr
```

`job results` groups a job's tasks by state, exit code, sneckary,
verify, and output, biggest group first, so a fleet-wide job reads as a
handful of outcomes. Each group shows how many instances, the first few
with their task IDs in brackets, as `www:web:web-01[17]`, and the first
lines of output. `--lines` sets how many lines, `--tail` takes them from
the end, `--which` which stream, and `-a` lists every instance.

```
dangernoodle job results 42
dangernoodle job results 42 --which stderr --lines 20
```

Output is not scrubbed, so a task that prints a secret puts it there.
Reading output needs `job.results`.

## Reading a Task

`task show` is the task's row, then for a multi or ensure task a table
of its steps.

- `job_name`, `job_type`, `job_state` :: Its job, the state with
  `halted` added while the job is halted.
- `full_name`, `instance_id` :: Its instance, the name empty once the
  instance is deleted.
- `stage` :: `canary`, or the batch counting from 1. See
  [Rollouts](../rollouts.md).
- `state`, `exit` :: See [Task States](../jobs.md#task-states). Signal
  deaths are 128 plus the signal.
- `sneckary`, `sneckary_detail` :: `passed`, `failed`, or `timed_out`
  for a canary with a sneckary, and what it checked. See
  [Sneckaries](../rollouts.md#sneckaries).
- `verify`, `verify_time` :: `pending` until checked, then `verified`,
  `drifted`, or `unknown`, for a config task, with the drifted rows in
  `verify_detail`. See [Verifying](../rollouts.md#verifying).
- `soak`, `soak_detail` :: `soaking`, `passed`, `failed`, or `skipped`
  for a canary with a soak. See [Soaking](../rollouts.md#soaking).
- `rolled_back`, `rollback_detail` :: For a task with a confirm window,
  whether it rolled back and what was put back. See
  [Confirm or Roll Back](../jobs.md#confirm-or-roll-back).
- `parent_task_id`, `chain_reason`, `for_full_name` :: For a chain
  link, the task it followed, why it was canceled or failed, and for a
  delegated one, the instance it ran for. See [Job Chains](chains.md).
- `stdout_size`, `stderr_size`, `combined_size` :: Bytes of output
  saved.
- `released_at`, `pickup_time`, `start_time`, `end_time`,
  `notify_time` :: When its stage was released, the agent claimed it,
  it started, it ended, and the agent reported it. `waited` is from
  release to pickup, and `ran` from start to end.
- Steps :: Each step's name, type, state, exit, whether it changed
  anything, how long it ran, and why it was skipped or not run. See
  [Results](multi.md#results).

`-j` gives the row as JSON, `verify_detail` and `step_results`
included.

## Streaming Output

Jobs created with `--stream` have the agent send their output to the
endpoint over a WebSocket as the task runs. It is appended to the result
files as it arrives, so `task output -F` can follow it, printing new
output about once a second, like `tail -f`, until the task is done.
Without `--stream`, `-F` still works, but the output all shows up when the
task finishes.

```
dangernoodle job create -t shell -r 'apt-get -y upgrade' -g web --stream
dangernoodle task output 1337 -F
```

- Best effort :: The agent still uploads the full output when the task
  finishes, which replaces whatever was streamed. A dropped connection
  loses nothing, and the agent resumes where it left off when it
  reconnects.
- One per task :: Only one stream per task is taken, even across prefork
  workers.
- Limits :: `max_upload` applies to streamed output too, per stream.
  Past it, the endpoint tells the agent to stop streaming. The full
  upload at the end still happens, under the same limit.
- Opting out :: An agent with `"stream": false` in its `agent.json` never
  streams, which suits agents behind proxies that block WebSockets.
- Internal jobs :: `sneck_fetch`, `api_key_update`, `inventory`, and
  `keyring_update` never stream.

Templates and crons take `--stream` too, and a template's setting can be
overridden with `--stream` or `--no-stream`. Behind a reverse proxy, see
[Endpoint](../endpoint.md#reverse-proxies).

## Listing Jobs

`job list` shows the newest first, 50 by default. Every filter given must
match.

- `--state`, `-t`, `--ticket` :: Exact state, job type, and ticket ID.
- `-n`, `--by` :: Patterns for the name and who created it, such as
  `nss:jdoe` or `cron:*`.
- `--cron`, `-T` :: Made by that cron or from that template.
- `--since`, `--until` :: Created at or after, or at or before, a time
  such as `2026-10-01` or an age such as `7d`.
- `--failed` :: Jobs with tasks that failed, errored, timed out, or were
  lost.
- `--rerun-of` :: Reruns of that job.
- `--chain` :: Every job of that chain.
- `--awaiting-signatures`, `--no-awaiting-signatures` :: Only jobs
  still waiting to be signed, or only those not.
- The instance filter :: Jobs with a task on a matching instance. See
  [Concepts](../concepts.md#the-instance-filter).
- `--limit`, `--offset` :: For paging.

```
dangernoodle job list --failed --since 1d -O freebsd
dangernoodle job list --by 'cron:*' --limit 20 --offset 20
```

`job history` shows every change to a job and who made it.

## Listing Tasks

`task list` shows tasks across every job, newest first, 50 by default,
for finding what ran where without going job by job. Only tasks on
instances `job.list` covers are shown. Every filter given must match.

- `--state` :: Task states, more than once or comma separated. See
  [Task States](../jobs.md#task-states).
- `--failed` :: Tasks that failed, errored, timed out, were lost, or
  did not reboot in time.
- `--job`, `-t` :: Tasks of that job, or of jobs of that type.
- `--since`, `--until` :: Created at or after, or at or before, a time
  or an age.
- The instance filter :: Tasks on a matching instance. See
  [Concepts](../concepts.md#the-instance-filter).
- `--limit`, `--offset` :: For paging.

```
dangernoodle task list --failed --since 1d -g web
dangernoodle task list -i web-01 --limit 20
dangernoodle task list --state picked_up
```

`task show` shows one task, with its job, output sizes, and how long it
waited for pickup and ran. `task history` shows every change to a task
and who made it. `job task-show`, `job task-history`, and `job output`
are the same as `task show`, `task history`, and `task output`.

```
dangernoodle task show 1337
dangernoodle task history 1337
```
