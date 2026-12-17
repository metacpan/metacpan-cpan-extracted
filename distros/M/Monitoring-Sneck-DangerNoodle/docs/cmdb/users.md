# Users From the CMDB

A system's `users` var says which local users and groups the instance
should have. `user_config` jobs apply it and `cmdb drift` checks it. On
the agent side, see the agent's
[User Jobs](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle-Agent/blob/main/docs/users.md).

```json
{ "users": {
    "groups": { "ops": { "gid": 2000 }, "oldteam": { "state": "absent" } },
    "users": {
      "jdoe": { "uid": 2001, "groups": [ "ops", "wheel" ], "shell": "/bin/sh",
                "password_hash_secret": "jdoe_password",
                "ssh_keys": [ "ssh-ed25519 AAAAC3... jdoe@laptop" ] },
      "contractor": { "state": "locked", "expire": "2026-12-31" },
      "olduser": { "state": "absent" } },
    "jails": { "www": { "users": { "deploy": { "uid": 3001, "shell": "/bin/sh" } } } } } }
```

- `groups` :: Group names to `state` (`present` or `absent`) and `gid`.
- `users` :: User names to:
  - `state` :: `present`, `locked`, or `absent`. Default is present.
  - `uid`, `group`, `groups` :: The UID, the primary group, and the
    supplementary groups.
  - `groups_exclusive` :: Also take the user out of groups not listed.
    Otherwise they are only added to those listed.
  - `home`, `shell`, `comment` :: Home dir, login shell, and GECOS
    comment. A new home is only set in the passwd file unless `move_home`
    is set.
  - `move_home` :: Move what is in an existing user's home when it
    changes, if the job has `--allow-move-home`.
  - `create_home` :: For a new user. Default is true.
  - `expire` :: `YYYY-MM-DD` or `never`.
  - `login_class` :: FreeBSD only.
  - `password_hash` :: A crypt hash, such as `$6$...` or `$y$...`, or
    `*` for no password. Plain passwords are not taken.
  - `password_hash_secret` :: The name of a [secret](../secrets.md) holding
    the crypt hash, so it is not in the CMDB. Only one of the two may be
    given.
  - `password_update` :: `always`, the default, or `on_create`, which
    leaves a password the user changed alone.
  - `ssh_keys` :: `authorized_keys` lines, options and all.
  - `ssh_keys_exclusive` :: Remove keys not listed. Otherwise they are
    kept and the ones listed added.
- `jails` :: FreeBSD only. Each jail's own `groups` and `users`, done
  inside the running jail via `jexec`.

Users, groups, and keys not given are left alone. `locked` locks the
password, but key logins still work, so to stop those too, set `expire`
to a past date or remove the keys.

## Password Secrets

A `password_hash_secret` is looked up when the agent picks up the task
and handed out as `user_passwords.json`, separate from the config, so
the hash is never in the CMDB, the job, or anything shown, the same as
other secrets. The secret's scope must cover the instance, and creating
a `user_config` job or cron for an instance whose system names one needs
`secret.use` covering it, along with `job.create.user_config`.

## Setting It Up

```
dangernoodle job create -t user_config -g web --simulate
dangernoodle job create -t user_config -g web --allow-remove --remove-home
dangernoodle cron create users -c '30 * * * *' -t user_config -s '*'
```

The host is done first, then each jail. For each, groups are added or
changed, then users, then their passwords, keys, and locks, then users
and groups wanted absent are removed.

- `--allow-remove` :: Needed to remove users and groups wanted
  `absent`. A group that is still some user's primary group is never
  removed.
- `--remove-home` :: Removes the home dirs of users removed too.
- `--allow-move-home` :: Moves the homes of users with `move_home` whose
  home changed, before changing the passwd file. It refuses if the new
  path is there, the old one is a symlink or its own mountpoint, such
  as a ZFS dataset, or the user has processes running. Without it, such
  a user's home is skipped with a note, and the task does not fail.
- `--force` :: Allows what is otherwise refused, failing the task:
  removing or locking `root`, `toor`, the agent's own user, or system
  accounts, changing a UID or GID (files keep the old one), creating a
  local user or group whose name NSS already has, such as from LDAP, and
  removing every key a user has.

A failed step stops the rest of that host or jail, but not the others,
and the task fails. Password hashes and keys reach the commands on
stdin, so they never show in the process list or the output, and keys
are written as the user. The flags every config job takes, such as
`--simulate`, and what an invalid var does, are on
[Config Jobs](config-jobs.md).

## Drift

Each user and group the `users` var gives is compared with the users
and groups in the inventory, those in jails named as `jail/www|deploy`,
by state, IDs, groups, home, shell, comment, expire, login class,
whether it is locked, and the fingerprints of its keys. Hashes are
never reported, so a password can only be checked as being set. A user
wanted `locked` with no password to lock is `ok`. Where the agent could
not read the shadow file or the keys, those are `unknown`.
