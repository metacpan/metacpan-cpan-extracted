# Managed Files

DangerNoodle can hand each instance the files declared in its CMDB
system. They are either static or rendered from templates for that
instance, and `files_deploy` jobs write them out. Agents only write
where their own `file_paths` allows, and `cmdb drift` shows which files
differ from what was declared, without running anything. On the agent
side, see the agent's [Files Jobs](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle-Agent/blob/main/docs/files.md).

## The Files Dir

Point `files_dir` at a dir, best kept in git, holding two dirs.

- `files` :: Static files, handed out as they are.
- `templates` :: [Template Toolkit](http://template-toolkit.org/)
  templates, rendered on the server for each instance.

```
files_dir/
  files/motd
  files/ssl/ca.pem
  templates/nginx/nginx.conf.tt
  templates/sshd_config.tt
```

Each file or template is named by its path under its dir, such as
`nginx/nginx.conf.tt`. Names are made of letters, digits, and
`_ . @ + = , -`, with no part starting with `.`. Files and dirs starting
with `.`, such as `.git`, are passed over. Symlinks are refused, as is
anything over 1 MiB, and templates must be UTF-8 and must compile.

## Syncing

Nothing is read from `files_dir` when handing files out. Syncing reads
it into the database, so what instances get is what was last synced,
and each source keeps a history like everything else.

```
dangernoodle files sync --dry-run
dangernoodle files sync
dangernoodle files list
dangernoodle files show templates/nginx/nginx.conf.tt
```

A source that cannot be synced, such as a template that no longer
compiles, is listed with the reason and left as it was, rather than
removed. Sources gone from the dir are removed. A `files_dir` with none
of `files`, `templates`, `jobs`, or `crons` fails, so a wrong path does
not remove every source. With `cmdb_sync_interval` set, the daemon syncs
`files_dir` along with the CMDB.

## Declaring Files

A system's `files` var is a hash of absolute paths on the instance to
what goes there. It is usually set in a role. See
[Which File](cmdb/vars.md#which-file).

```json
{ "files": {
    "/usr/local/etc/nginx/nginx.conf": {
      "template": "nginx/nginx.conf.tt",
      "owner": "root", "group": "wheel", "mode": "0644",
      "notify": { "nginx": "reload" },
      "check": "nginx -t -c %s" },
    "/etc/motd": { "source": "motd" },
    "/usr/local/etc/old.conf": { "state": "absent" } } }
```

- `source` :: A static file, by its name under `files`.
- `template` :: A template, by its name under `templates`.
- `state` :: `present`, the default, or `absent` to delete the file, in
  which case neither `source` nor `template` may be given.
- `owner`, `group` :: A name or a number. A new file gets root and the
  group of its dir, an existing one keeps its own.
- `mode` :: Octal, as a string, such as `"0644"`. A new file gets
  `0644`, an existing one keeps its own.
- `notify` :: Services to `restart` or `reload` if the file changed.
- `check` :: A command checking the new file before it replaces the old
  one, `%s` being where its path goes, such as `nginx -t -c %s`. Only
  agents with `file_checks` on run them.
- `confirm` :: Seconds, 1 to 3600. If the file changed, the agent must
  reach the server within this long, or it rolls back. See
  [Confirm and Check Recipes](#confirm-and-check-recipes).

Paths may not have `.` or `..` parts or doubled slashes, and one ending
in `/` is a dir, see below. An instance's files may not come to more
than 16 MiB in all. `cmdb sync` lists systems whose `files` is not
valid as `invalid files`, saying why. They are still synced, but their
`files_deploy` tasks are not handed out and stay pending. The same goes
for tasks naming a source not synced or a template that fails to render.

## Dirs

A path ending in `/` fills a dir from a dir of sources, its `source` or
`template` naming a dir that ends in `/` too.

```json
{ "files": {
    "/usr/local/etc/nginx/conf.d/": {
      "template": "nginx/conf.d/",
      "owner": "root", "group": "wheel", "mode": "0644",
      "dir_mode": "0755", "purge": true,
      "notify": { "nginx": "reload" } },
    "/usr/local/etc/nginx/conf.d/local.conf": { "source": "nginx/local.conf" } } }
```

Each source under it becomes a file under the path, subdirs and all.
From `templates`, those ending in `.tt` are rendered with the `.tt`
dropped, so `nginx/conf.d/default.conf.tt` becomes `default.conf`, and
the rest are copied as they are, so static files can sit beside
templates.

- `owner`, `group`, `mode`, `notify`, `confirm` :: Apply to every file
  in it, and the owner and group to its dirs too. A dir's `confirm`
  covers files it purges as well.
- `dir_mode` :: The mode of the dir and those under it. Missing ones are
  made, getting `0755` unless `dir_mode` is given. Existing ones keep
  their own unless it is given.
- `purge` :: If true, plain files under the dir, at any depth, that are
  not declared are deleted, and its `notify` services are restarted or
  reloaded. Symlinks are left alone. Off by default.

A file declared on its own, such as `local.conf` above, wins over one
from the dir. Any of these stops the instance's files from being built:
two dirs giving the same file, a dir with nothing synced under it, or a
failing template. Dirs may not have a `check` or be `absent`. Checking
one file of a dir alone means little.

## Templates

Templates are rendered on the server, never on agents, which only get
the finished bytes. A template gets the instance's CMDB vars, plus
`dn`, a hash of the instance's `full_name`, `slug`, `group`, `instance`,
`hostname`, `os`, `os_release`, and `kernel` from its inventory.

```
server_name [% dn.hostname %];
[% FOREACH port IN PORTS %]listen [% port %];
[% END %]
[% INCLUDE 'nginx/common.tt' %]
```

Anyone who can commit to `files_dir` can write templates, so Template
Toolkit is locked down.

- No Perl :: `PERL` and `RAWPERL` blocks fail.
- No disk :: Includes only reach other synced templates. Absolute and
  relative paths are refused, and nothing is read from disk.
- No plugins :: `USE` fails.
- No writing elsewhere :: The `stdout` and `redirect` filters fail.

A var that is not set renders as nothing, as Template Toolkit does by
default. To see exactly what an instance will get, render it.

```
dangernoodle files render nginx/nginx.conf.tt www:web:web-01
```

## Deploying

```
dangernoodle job create -t files_deploy -g web --simulate
dangernoodle job create -t files_deploy -g web
dangernoodle cron create files -c '*/30 * * * *' -t files_deploy -s '*'
```

Each file is compared with what is there by contents, mode, owner, and
group, and skipped if all match. Otherwise, in order:

1. Dirs from dir entries are made, parents before what is in them. Dirs
   are only made for dir entries, so a single file's dir must be there.
2. A file whose contents differ is written to a temp file in the same
   dir, checked if it has a `check`, and renamed into place, so it is
   never seen half-written. One whose contents match only has its mode
   and owner set.
3. Absent files are deleted, then those purged.
4. Each service named by the `notify` of a file that changed is
   restarted or reloaded once, a restart winning over a reload.

- `--simulate` :: Shows a diff of each text file and what would be done,
  changing nothing.
- `--force` :: Allows restarting or reloading `ssh` or `sshd`. The
  agent's own service is never touched.

A file that fails, such as one outside the agent's `file_paths` or one
whose check failed, does not stop the rest, but the task fails and its
`notify` services are left alone. Agents only run `files_deploy` if
their `job_types` allows it. Only a task with a confirm window backs up
what it replaces, so there is no undo otherwise.

## Confirm and Check Recipes

A bad firewall rule or `sshd_config` can cut a host off. Give such a
file a `confirm`, and a task that changes it gets a confirm window, even
if the job has no `--confirm`. The agent backs up every file the task
writes or deletes, and if it cannot reach the server within the longest
`confirm` among the changed files and the job, it puts them all back and
restarts or reloads their `notify` services. See
[Confirm or Roll Back](jobs.md#confirm-or-roll-back).

```json
{ "files": {
    "/etc/pf.conf": {
      "template": "pf.conf.tt", "mode": "0600",
      "check": "pfctl -nf %s", "confirm": 60,
      "notify": { "pf": "reload" } } } }
```

A `check` catches a file that will not load, before it is put in place.
`confirm` catches one that loads but locks the server out. Use both
where you can. Checks for common files:

- pf :: `pfctl -nf %s`
- nftables :: `nft -c -f %s`
- iptables :: `iptables-restore --test %s`
- ip6tables :: `ip6tables-restore --test %s`
- sshd :: `sshd -t -f %s`
- ipfw :: No dry run check exists, so lean on `confirm`.

Confirming only proves the agent can reach the server outbound. It says
nothing about whether inbound SSH still works.

## Drift

`cmdb drift` compares each declared file with the instance's
`managed_files` inventory, alongside the other CMDB vars.

```
dangernoodle cmdb drift -g web
dangernoodle cmdb drift --drift-only
```

Each file is `ok`, `unknown`, or `drift` with a reason, such as
`contents differ` or `mode is 0600`. The inventory only covers the
agent's `file_paths`. A file outside them, going by the `file_paths` the
agent reports in `agent_settings`, is `unknown`, as the agent neither
reports nor deploys it. An older agent that does not report them shows
such a file as missing. An instance whose agent reports no managed files
is `unknown`. A file in the inventory under a dir with `purge` that is
not declared is listed as `drift`, as the next run deletes it. Dirs are
not in the inventory, so their modes and owners are not compared. An
instance whose files cannot be built, such as when a template fails,
gets one `unknown` row saying why.

`job create` for a `files_deploy` job, or a multi or ensure job deploying
files, lists the instances whose agents would refuse some of the files
because their `file_paths` do not cover them. It does so both on a dry
run and when the job is made.

## Signing

Templates and sources are never signed themselves, as what a template
gives depends on the instance it is rendered for.

What is signed is the result. When a `files_deploy` job is created, the
whole of what each instance gets, its `config.json` with every file
already rendered, is pinned in the job's signing payload as a
salted hash, the same as any CMDB config. `job sign` shows each
instance's files before signing and checks them against what was
pinned. So a signature covers the exact bytes, owners, modes, checks,
notifies, and confirms each instance will get, plus its dirs and their
purge settings. Dirs are expanded on the server, so adding a file to a
source dir changes what is pinned like any other change.

At pickup the server builds it again. If anything changed since the
job was made, such as a sync, CMDB change, template edit, or even the
hostname or OS a template uses, it no longer matches and that
instance's task errors, rather than handing out something nobody
signed. Sync before creating signed jobs. An unsigned job's task just
gets the files as they are now.

Signed crons cannot use `files_deploy`, as what each instance gets is
only known when it fires. See [Signing](signing.md).

## Job Templates and Crons

Job templates and crons can be kept in the files dir too, beside their
scripts, and signed there. See
[Job Templates and Crons in Git](templates-in-git.md).

## Permissions

- `files.sync` :: Sync `files_dir`, its job templates and crons
  included. Scope: none.
- `files.list` :: List and show the synced sources. Rendering a
  template for an instance also needs `cmdb.list` covering it. Scope:
  none.
- `job.create.files_deploy` :: Create `files_deploy` jobs. Scope:
  instance.

`cmdb drift` needs `cmdb.list` and `inventory.list`.
