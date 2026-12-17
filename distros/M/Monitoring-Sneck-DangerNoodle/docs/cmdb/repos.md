# Repos From the CMDB

A system's `repos` var says which package repos the instance should
have. `repo_config` jobs apply it and `cmdb drift` checks it. On the
agent side, see the agent's
[Repo Jobs](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle-Agent/blob/main/docs/repos.md).

```json
{ "repos": {
    "repos": {
      "vendor": { "url": "https://vendor.example.com/apt", "suites": [ "trixie" ],
                  "components": [ "main" ], "key": "-----BEGIN PGP PUBLIC KEY BLOCK-----\n..." },
      "epel":   { "state": "disabled" },
      "old":    { "state": "absent" } },
    "jails": {
      "www": { "repos": { "FreeBSD": { "state": "enabled" } } } } } }
```

- `state` :: One of these, `present` by default:
  - `present` :: Added, or if added before, updated to what is given.
  - `absent` :: Removed, when the job allows removing.
  - `enabled`, `disabled` :: Turned on or off, for any repo, such as
    the OS's own.
- `url`, `url_type`, `key`, `key_name`, `allow_unsigned`, `suites`,
  `components`, `priority` :: For `present`, the same as `repo add`
  takes, see [Repo Jobs](../jobs/repos.md). `url` is required. `key` is
  the key's text.
- `jails` :: FreeBSD only. Each jail's own `repos`, done inside the
  running jail.

Repos not given are left alone. Only repos added by DangerNoodle can be
`present` or `absent`, as with `repo` jobs, so naming the OS's own repo
`present` fails that repo. Repo definitions differ by OS, so a var
naming one belongs in a role per OS, or in the host's file, see
[Mixed Fleets](vars.md#mixed-fleets).

## Setting It Up

```
dangernoodle job create -t repo_config -g web --simulate
dangernoodle job create -t repo_config -g web --allow-remove --update-db
```

The host is done first, then each jail, a repo at a time, each planned
once those before it are done. A repo failing does not stop the rest,
but fails the task.

- `--allow-remove` :: Needed to remove repos wanted `absent`.
- `--update-db` :: Refreshes the package database of the host or jail
  after, if anything changed.

The flags every config job takes, such as `--simulate`, and what an
invalid var does, are on [Config Jobs](config-jobs.md).

## Drift

Each repo is compared with the repos in the inventory, those in jails
named as `jail/www|FreeBSD`. A `present` repo drifts if it is missing,
not added by DangerNoodle, disabled, or its URL differs. A `disabled`
one that is not there at all is fine. A jail not in the inventory, such
as one not running, is `unknown`.
