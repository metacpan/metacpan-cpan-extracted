# Files Jobs

`files_deploy` tasks write and delete the files the instance's CMDB
system declares in its `files` var. The server hands them out already
rendered, as the file `config.json`, so templates are never
rendered here and the agent needs nothing extra installed. See the
server's [Managed Files](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle/blob/main/docs/files.md)
for declaring files and writing templates.

## Where It May Write

Nothing is written unless `agent.json` says where, via `file_paths`, a
list of globs.

```
"file_paths" : [ "/usr/local/etc/nginx/**", "/etc/motd" ],
"file_checks" : true
```

- `*` :: Anything within one part of a path, so `/etc/nginx/*.conf`
  does not reach `/etc/nginx/sites/a.conf`.
- `?` :: One character.
- `**` :: Any number of parts.

With `file_paths` unset or empty, the default, every file is refused.
Globs must be absolute, without `.` or `..` parts, and the agent will
not start otherwise.

A file is also refused if it, or any dir above it, is a symlink, or if
it is not a plain file, so a symlink cannot lead a write out of
`file_paths`.

## What Is Done

Each file is compared with what is there, by contents, mode, owner, and
group, and left alone if they all match.

- Contents differ, or not there :: Written to a temp file in the same
  dir, mode 0600, given its owner and mode, checked if it has a check,
  then renamed into place, so nothing ever sees it half written.
- Only mode or owner differ :: Those are set.
- Declared absent :: Deleted if there.

A new file gets 0644, root, and the group of its dir unless the CMDB
says otherwise. An existing one keeps what it has for anything not
given.

Once every file is done, each service in a changed file's `notify` is
restarted or reloaded once. Restart wins if both were asked for. Restarting or reloading ssh or sshd
needs the job's force, and the agent's own service is never touched.

A file that cannot be done does not stop the rest, but the task fails
and the services its `notify` names are left alone. Nothing replaced is
backed up, unless the task confirms. See [Confirm or Roll Back](confirm.md).

## Dirs

A dir entry in the CMDB reaches the agent already expanded into its
files, plus a list of its dirs. Those are done first, parents before
what is in them.

- Not there :: Made, with 0755, root, and the group of the dir it is in,
  unless the CMDB says otherwise.
- There :: Its mode and owner are set if given and different.
- A symlink, not a dir, or under a symlink :: Refused, along with
  every file in it.

Dirs not from a dir entry are never made, so a single file's dir must
already be there.

If the dir has `purge`, every plain file under it, at any depth, that is
not in the config is deleted after the files are written, and
the dir's `notify` services are restarted or reloaded. Symlinks are
neither followed nor deleted. A file to purge outside `file_paths` is
refused, failing the task. Dry runs list each file to purge.

## Checks

A file may have a `check`, a command such as `nginx -t -c %s` that must
pass before it goes into place, `%s` being the temp file's path. As
these are commands from the CMDB, they are only run if `file_checks` is
true in `agent.json`. Otherwise any file with one is refused.

The command is split on whitespace and run without a shell, with
`LC_ALL=C` and a fixed PATH. If it exits non-zero, the temp file is
removed and the old file stays.

## Dry Runs

With `--simulate` on the job, nothing is changed. Each file is listed
with what would be done, with a diff for text files, or the old and new
sha256 for binary ones, and the services that would be restarted or
reloaded.

## Signing

A signed `files_deploy` job pins each instance's rendered files, so the
agent only uses `config.json` if
its hash matches the signed one, as with any CMDB config. The hash of
each file's contents is checked against the `sha256` given for it too.
See [Signing](signing.md).

## Inventory

The plain files under `file_paths` are reported as `managed_files`,
with their sha256, size, mode, owner, and group, so the server can show
which declared files differ via `cmdb drift`. See
[Inventory](inventory.md#managed-files).
