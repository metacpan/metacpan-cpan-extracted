# Tasks

## Polling

The agent polls the endpoint every poll interval, 60 seconds unless the
server says otherwise, sending its hostname, version, when it last
booted, the job types it allows if limited, and which keyring it has.
The boot time comes from `btime` in `/proc/stat` on Linux and
`kern.boottime` on FreeBSD. The reply lists the tasks
ready for it, which it runs one at a time.

Every request comes from the agent, so nothing needs to listen on the
machine. Each one carries the agent's full name and API key, and the
endpoint's cert is checked against the system's CAs or `ca_file`,
unless `tls_insecure` is set.

## Running a Task

1. The task is picked up, which claims it and returns what to run, with
   secrets and CMDB configs filled in.
2. If it needs a signature, that is checked. See [Signing](signing.md).
3. If its job type is not allowed by `job_types`, it is refused.
4. It runs in its own temp dir under `tmp/`, mode 0700, which is removed
   afterwards. stdin is `/dev/null`, and it gets its own session.
5. If it has a confirm window, the endpoint must be reached in time, or
   what it changed is put back. See [Confirm or Roll Back](confirm.md).
6. If the job asked for a sneckary, the agent waits for sneck to run
   again and checks it. See [Sneck](sneck.md#sneckaries).
7. The result goes to the outbox and is uploaded.

While a task runs, the endpoint is still polled every poll interval to
see if the job was canceled.

### Job Types

Tasks are run by [System::Tasks](https://github.com/VVelox/System-Tasks),
whose docs go into each type. sneck_fetch, api_key_update, and cmdb_push
are types of the agent's own, and keyring_update and agent_update are
run by the agent itself. An inventory task gives the server the same
report the agent sends, from its own inventory settings.

- `shell` :: Runs the command with `/bin/sh -c`.
- `script` :: Writes the script as `script`, mode 0700, and runs it, so
  it needs a `#!` line.
- `ansible` :: Runs the playbook with `ansible-playbook -c local`.
  `ansible_playbook` in `agent.json` sets the command.
- `package_upgrade` :: [Package Upgrades](package-upgrades.md).
- `package`, `package_config` :: [Package Jobs](packages.md).
- `service`, `service_config` :: [Service Jobs](services.md).
- `repo`, `repo_config` :: [Repo Jobs](repos.md).
- `files_deploy` :: [Files Jobs](files.md).
- `user_config` :: [User Jobs](users.md).
- `bmc_config` :: [BMC Jobs](bmc.md).
- `boot_config` :: [Boot Jobs](boot.md).
- `share_config` :: [Share Jobs](shares.md).
- `logging_config` :: [Logging Jobs](logging.md).
- `dhcp_server_config` :: [DHCP Server Jobs](dhcp-server.md).
- `locale_config` :: [Locale Jobs](locale.md).
- `time_config` :: [Time Jobs](time.md).
- `network_config` :: [Network Jobs](network.md).
- `kernel_config` :: [Kernel Jobs](kernel.md).
- `mount_config`, `zfs_config` :: [Storage Jobs](storage.md).
- `multi`, `ensure` :: [Multi Tasks](multi.md).
- `inventory`, `sneck_fetch` :: Returns the inventory or sneck cache as
  the output.
- `api_key_update` :: Switches to a new API key. See below.
- `keyring_update` :: Installs a keyring of signing keys. See
  [Signing](signing.md#keyrings).
- `reboot` :: Runs `shutdown -r +1`, or the job's `delay` in minutes,
  and reports the task done once the reboot is scheduled. Until the
  host goes down no other task is started, so none is cut off partway.
  If the reboot never comes, such as after `shutdown -c`, tasks run
  again 10 minutes past the delay.
- `agent_update` :: Replaces the agent with a build from the server, if
  its self test passes, then exits for init to start it. See
  [Updating Itself](#updating-itself).

Files sent with a job are written to the temp dir beside the command,
mode 0600. Names may use only letters, digits, `_`, `-`, and `.`, and may
not start with `.`. `script` and `ansible.yaml` are reserved.

### Updating Itself

An `agent_update` task hands the agent a fatpacked build of itself, made
on the server. The agent...

1. Refuses unless it runs as a fatpacked file, or the job sets
   `include_unpacked`, which overwrites an installed script.
2. Fetches the build to a temp file beside its own and checks its size
   and SHA-256 against the job.
3. Runs `NEW -b BASE_DIR selftest`, see [selftest](commands.md#selftest).
   It must exit 0 with nothing on stderr within the job's `confirm`
   seconds, or the task fails with its output and nothing changes.
4. Backs up its own file for a confirm window of `confirm` seconds,
   renames the new one into place, reports the task, and exits.
5. Init starts the new one, which must reach the server before the
   window ends. If it can not, it puts the old file back and exits, so
   init starts the old one. See [Confirm](confirm.md).

Init has to restart the agent when it exits. The systemd unit uses
`Restart=always`, and the FreeBSD rc script runs it under `daemon -R`.

Each poll says whether it runs as a fatpacked file and that file's
SHA-256, so the server knows which build it runs.

### Environment

Each task gets the agent's environment, plus the env vars set on the
job, plus...

- `DANGERNOODLE_TASK_ID` :: The task's ID.
- `DANGERNOODLE_JOB_ID` :: The job's ID.
- `DANGERNOODLE_FOR_FULL_NAME`, `DANGERNOODLE_FOR_SLUG`,
  `DANGERNOODLE_FOR_GROUP`, `DANGERNOODLE_FOR_INSTANCE`,
  `DANGERNOODLE_FOR_HOSTNAME` :: For a delegated chain link, the
  instance the task runs for, such as the web host a load balancer is
  draining. Each is left out unless made of letters, digits, and
  `_ . : -`, starting with a letter or digit, so none can be taken as an
  option, as the other agent said what its hostname is. None are
  signed, so treat them as input.

Under the FreeBSD rc script, PATH comes from `agent_dangernoodle_path`.

### States

- `ok` :: Exited 0.
- `failed` :: Exited non-zero. Signal deaths are 128 plus the signal.
- `errored` :: Could not run, such as `ansible-playbook` missing, the
  script not being executable, the job type not being allowed, a failed
  signature check, or the agent shutting down mid-task.
- `run_timed_out` :: Killed after the run timeout.
- `canceled` :: Killed because the job was canceled.

Refused tasks say why in their stderr.

### Timeouts and Canceling

The run timeout comes with the task, 3600 seconds if not given. On
timeout or cancel the whole process group gets TERM, then KILL 10
seconds later. Once the command exits, anything it left running in the
background is not waited on, so it cannot hold up the task.

## The Outbox

Output is written to `outbox/$task_id.partial/` as it comes, as
`stdout`, `stderr`, and `combined`, the two interleaved in the order
they were written. When the task ends, it is renamed to
`outbox/$task_id/` and uploaded. Results are removed once uploaded, or
once the endpoint says it no longer expects them.

Anything not uploaded is retried on the next poll, and on the next
start, so results survive the endpoint being down and the agent
restarting. `status` lists what is waiting.

## Limiting Job Types

`job_types` in `agent.json`, or `register -t`, lists the only job types
the agent will run. Tasks of other types are refused as errored without
running. The list is sent on each poll, so `dangernoodle instance show`
on the server shows it. Unset runs every type.

```
agent_dangernoodle register ... -t inventory,sneck_fetch,api_key_update
```

This keeps a compromised server from running commands on machines that
never opted in to them. A machine that only reports inventory and sneck
results needs only the three above, leaving out everything that changes
the machine. Leaving out `api_key_update` means the API key can only be
changed by registering again.

Signing goes further, as the server cannot make up jobs of allowed
types either. See [Signing](signing.md).

## API Key Changes

For an api_key_update task, the agent makes a new key and saves it as
`api_key_new` before uploading the result. Requests try `api_key_new`
first and fall back to `api_key` on a 401, and so does streaming task
output. The new key replaces the old one only once a 2xx reply comes
back with `X-DangerNoodle-Name` naming the agent, which DangerNoodle
sends once a request passes auth. So a lost reply, or an error from a
proxy in front of the endpoint, such as a 502 while it is down, cannot
lock the agent out.

## Moves

When the server moves the instance to a new slug, group, or name, the
next poll returns the new name, which the agent saves to `agent.json`
and uses from then on. With `allowed_signers` set, signed jobs must
still target the old name. See [Signing](signing.md#moves).

## Streaming Output

For jobs created with `--stream`, the agent opens a WebSocket to the
endpoint when the task starts and sends output as it is written, so it
can be followed live with `dangernoodle job output <task id> -F`.
Without it, the output shows up once the task finishes.

It is best effort. The full output is still uploaded when the task ends
and replaces whatever was streamed, so nothing is lost if streaming
fails.

- Reconnecting :: If the connection drops, it reconnects every 5
  seconds. The endpoint says how much it has, and the agent carries on
  from there, reading from the files in the partial dir.
- Refused :: If the endpoint refuses, such as the job not asking for
  streaming, or says to stop, such as when `max_upload` is reached, it
  gives up for that task.
- Bandwidth :: stdout, stderr, and combined are each sent, so it is
  about twice the size of the output.
- Keepalive :: A ping is sent after 60 seconds without output, so quiet
  tasks do not hit idle timeouts.
- Internal jobs :: `sneck_fetch`, `api_key_update`, `inventory`, and
  `keyring_update` never stream.

When a streamed task finishes, the log says how many bytes were sent
and why it gave up, if it did.

A proxy between the agent and the endpoint must allow WebSocket
upgrades. If it does not, set `"stream": false` in `agent.json`.

The agent makes Mojo use its own poll based event loop instead of EV,
even if EV is installed, as EV reaps every child process itself, which
would break how the agent sees a task exit.
