# Vars in Your Own Jobs

Besides the [config jobs](config-jobs.md), any job can pick its
instances by their vars, and shell, script, and ansible jobs can be
handed the instance's config.

## Targeting by Vars

Jobs, crons, templates, waivers, vulnerability exceptions, and the list
commands take `--var NAME=pattern`. Every name given must match. A dot
reaches into nested vars, such as `--var snmpd.enable=1`. `ROLE=web,db`
matches either. Instances without a system never match.

```
dangernoodle job create -T upgrade --var ROLE=db --var SITE='dc2*'
dangernoodle instance list --var ROLE=web
dangernoodle job create -t reboot -g db --spread-by var:ha_pair --dry-run
```

`--spread-by var:NAME` keeps instances sharing a var out of the same
rollout stage, see [Spreading](../rollouts.md#spreading). Signed crons
and templates cannot target by vars, as agents cannot check them, see
[Signed Crons](../signing.md#signed-crons).

## Handing Out Configs

- `--cmdb-file format[=file]` :: Puts the instance's generated config,
  json, yaml, toml, or shell, in the temp dir the job runs in, named
  `cmdb.json`, `cmdb.yaml`, `cmdb.toml`, or `cmdb.sh` unless a file name
  is given. May be given more than once. For script and ansible jobs.
- `--cmdb-env` :: Sets the config's top-level vars that are not hashes
  or arrays as environment variables, prefixed by `CMDB_`, or by
  `--cmdb-env-prefix`, which may be empty. Variables the job sets
  itself win. For shell, script, and ansible jobs.

```
dangernoodle job create -t ansible --yaml site.yaml -g web --cmdb-file json=hostvars.json
dangernoodle job create -t shell -r 'echo $CMDB_SITE' -s www --cmdb-env
```

The formats are the four the generator wrote, as they are, so the YAML
and TOML are the same vars in another shape, and the shell one is what
`shell_var_reader -o shell` gives, flat vars only.

A job asking for either is refused if any instance it targets has no
system, unless:

- `--allow-missing-cmdb` :: Those instances get the task without it.
- `--allow-default-cmdb <slug:group:instance>` :: Those instances use
  the system of that full name, such as `www:default:default`. If that
  does not exist, they are left out, unless `--allow-missing-cmdb` is
  given too.

A default system is one the generator made like any other, from a file
such as `www/default/default.sh`, whose full name no instance has. Unmatched
systems are kept for this.

The configs are filled in when the agent picks up the task, so an
instance whose system went away by then gets its task left pending.
Dry runs list which instances use the default, go without, or are left
out. In a [multi job](../jobs/multi.md), `--cmdb-file` goes to its
script and ansible steps and `--cmdb-env` to its shell, script, and
ansible ones.

## Each Instance's Own Copy

Each instance also keeps its config, so anything on it can read it
without a job, such as a Nagios check in shell:

```sh
. /var/db/dangernoodle_agent/cmdb/cmdb.sh
[ "$ROLE" = web ] || exit 0
```

After each `cmdb sync`, a `cmdb_push` job hands the four formats, as
the generator made them, to the instances whose config changed, and the
agent keeps them in its `cmdb_dir` as `cmdb.json`, `cmdb.yaml`,
`cmdb.toml`, and `cmdb.sh`, with `cmdb_meta.json` saying which system
and revision they are. An instance whose system went away has them
removed. The agent's `cmdb_group` and `cmdb_mode`, by default its own
group and `0640`, say who may read them.

Agents with `cmdb_pull` on, the default, get no `cmdb_push` jobs.
They send the revision they have with each poll and fetch the config
when their system has another, so a copy follows the CMDB on the next
poll after a sync, and one that was lost is fetched again. Older agents
and those with `cmdb_pull` off get the jobs as before.

- The copies are only for reading. Jobs that change something use the
  config handed out with them, so `cmdb_push` jobs are never signed and
  need no confirm window.
- `cmdb_push: false` in the config stops the server making
  `cmdb_push` jobs and stops pulling agents from being handed the
  config.
  `job.create.cmdb_push` allows making one by hand, such as
  `dangernoodle job create -t cmdb_push -g web`.

## Signing

For signed jobs, each instance's config as of when the job was made is
pinned as a salted hash, and `job sign` shows each instance's config
and checks it before signing, which also needs `cmdb.list` covering
every instance in the job. A sync changing a config makes that
instance's task error at pickup, so sync before creating signed jobs.
Signed crons and templates cannot hand out configs, as they differ per
instance and change over time. See
[Signing](../signing.md#secrets-and-cmdb-configs).
