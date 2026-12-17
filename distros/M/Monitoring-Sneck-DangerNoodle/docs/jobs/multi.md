# Multi Jobs

A `multi` job runs several steps on each instance in one task, one
after another, each being what a job of its type would do. So "add the
repo, install nginx, write its config, reload it if the config changed"
is one job, with one set of targets, one rollout, and one result per
instance.

```
dangernoodle job create -t multi --steps web.yaml -g web --simulate
dangernoodle job create -t multi --steps web.yaml -g web --on-failure continue
dangernoodle task show 1337
```

## Steps

Steps are given as a file of up to 50 steps. It is YAML, a mapping with
a `steps` list and the job-level keys, or JSON if it ends in `.json`.
The JSON is either an array of steps or an object with `steps` and the
job-level keys.

```yaml
steps:
  - name: nginx
    job_type: package
    details:
      action: install
      packages: [ nginx ]
  - name: config
    job_type: files_deploy
  - name: reload
    job_type: script
    script_file: reload.sh
    when: "changed:config"
    changed_exit: 2
    timeout: 60
```

- `name` :: Letters, digits, and `_ . -`, starting with a letter or
  digit, up to 64 characters, unique within the job.
- `job_type` :: Any type but `keyring_update`, `api_key_update`,
  `inventory`, `sneck_fetch`, `multi`, `ensure`, and `reboot`.
- `details` :: Its job details, as the API takes them for that type,
  such as `run` for shell or `action` and `packages` for package.
- `script_file`, `yaml_file`, `files` :: Files beside the steps file,
  read into the step's details, as for
  [Job Templates and Crons in Git](../templates-in-git.md).
- `on_failure` :: What the step failing does, see below.
- `when` :: `changed:NAME`, `unchanged:NAME`, or `failed:NAME`, to only
  run it if that earlier step changed something, changed nothing, or
  failed. The step named must come before it. A step that was skipped
  or not run meets none of these. `rollback` makes it a rollback step,
  see below.
- `timeout` :: Seconds it may take, at most what is left of the run
  timeout, which covers the whole task.
- `changed_exit` :: For shell, script, and ansible, an exit, 1 to 255,
  that means it changed something and is fine. Exit 0 then means it
  changed nothing. Without it, any success counts as a change.

A step changed something if it installed, upgraded, removed, wrote,
set, loaded, or the like. Refreshing a package database alone is not a
change.

## Rollback Steps

A job with `confirm`, see
[Confirm or Roll Back](../jobs.md#confirm-or-roll-back), may have steps
with `when: rollback`. They are skipped on a normal run, shown as
`skipped`, and only run if the task rolls back, in order, after the
files are put back and before services are restarted or reloaded.

```yaml
confirm: 60
confirm_paths: [ /etc/pf.conf ]
steps:
  - name: rules
    job_type: files_deploy
  - name: load
    job_type: shell
    when: "changed:rules"
    details:
      run: pfctl -f /etc/pf.conf
  - name: reload
    job_type: shell
    when: rollback
    details:
      run: pfctl -f /etc/pf.conf
```

`confirm`, `confirm_paths`, and `confirm_notify` go at the top of the
steps file, or come from `--confirm` and the like, which win. They are
for the job only, never a step's own `details`. A rollback step may not
have its own `on_failure`, and no other step's `when` may name it. A
failing rollback step is noted, but the rest of the rollback goes on.

## When a Step Fails

`--on-failure`, or a step's own `on_failure`, says what happens:

- `stop` :: The default. The rest are not run, and the task fails.
- `continue` :: The rest are run, and the task fails.
- `ignore` :: The rest are run, as if it had not failed.

Running out of the run timeout, or the task being canceled, stops the
rest whatever `on_failure` says.

## Dry Runs

`--simulate` makes every step a dry run, listing what it would do.
Shell, script, and ansible steps are not run at all, as they cannot be
simulated, and `when` is not checked, as nothing changes.

## Results

The output has each step's output under a `=== step NAME, TYPE ===`
line, then a summary. `task show` lists each step's state, exit, if it
changed anything, how long it took, and why it was skipped or not run.
A step's state is one a task can have, or `skipped` if its `when` was
not met, or `not_run` if an earlier step stopped the rest.

## Permissions and Signing

Creating one needs `job.create.multi` plus what a job of each step would
need, such as `job.create.package.install` for a package install step.
Secrets and CMDB configs are handed out per step, as they would be for a
job of its type. The job's `--cmdb-file` only goes to ansible and script
steps, and `--cmdb-env` only to shell, ansible, and script ones.

It needs signing if any of its steps' types do. When signed, what is
filled in for each step is pinned as `STEP/NAME`. A template or cron of
one can only be signed if none of its steps hand out per-instance CMDB
configs, the same as for a job of those types. Agents only run one if
their `job_types` allows `multi` and the type of every step.
