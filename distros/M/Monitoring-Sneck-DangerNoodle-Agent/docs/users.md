# User Jobs

`user_config` tasks set up local users and groups as the `users` var of
the instance's CMDB system says, which the server hands out as
`config.json`. The work is done by
[System::InvAndConf::Users](https://github.com/VVelox/System-InvAndConf), with the
OS's own tools, `pw` on FreeBSD and the shadow tools on Linux.

## The Config

The config has `groups` and `users` for the host, and on FreeBSD
`jails`, jail names to their own `groups` and `users`. Keys left out are
left alone.

- groups :: Names to `state`, `present` or `absent`, and `gid`.
- users :: Names to `state`, `present`, `locked`, or `absent`, plus
  `uid`, `group`, `groups`, `groups_exclusive`, `home`, `create_home`,
  `shell`, `comment`, `expire`, `login_class` on FreeBSD,
  `password_hash`, `password_update`, `ssh_keys`, and
  `ssh_keys_exclusive`.

For a `password_hash_secret` in the CMDB, the server hands out the hash
from the secret at pickup in `user_passwords.json`, apart from
the config, so the agent only ever sees hashes. See the server's
[Users From the CMDB](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle/blob/main/docs/cmdb/users.md)
for each field.

## What Is Done

The host is done first, then each jail, from inside it via `jexec`. For
each, in this order...

1. groups :: Added, or their GID changed.
2. users :: Added, or changed. A changed home is only changed in the
   passwd file, unless the user has `move_home` and the job has
   `allow_move_home`, when what is in it is moved first. That refuses if
   the new path is there, the old one is a symlink or its own
   mountpoint, such as a ZFS dataset, or the user has processes
   running.
3. passwords :: Set if the hash differs, or only for new users with
   `password_update` set to `on_create`.
4. keys :: Written to `~/.ssh/authorized_keys`. Keys not listed are kept
   unless `ssh_keys_exclusive` is set.
5. locks :: Passwords locked or unlocked.
6. removing users :: Only with the job's `allow_remove`, and their homes
   only with `remove_home`. Otherwise each is skipped, saying so,
   without failing the task.
7. removing groups :: Only with `allow_remove`.

Commands run without a shell. Password hashes and keys go to them on
stdin, so they are never in the process list or the task output. Keys
are written by `/bin/sh` running as the user, through a temp file
renamed into place, so a symlink in their home cannot get anything
written as root. In a jail that is `jexec -l -U`.

`locked` locks the password only. Key logins still work, so to stop
those too, also set `expire` to a past date or remove the keys.

A failed step stops the rest of that host or jail, but not the others,
and fails the task.

## Refused Without force

These fail the task unless the job has `force`...

- Removing or locking `root`, `toor`, the user the agent runs as, or a
  system user, one below `UID_MIN` on Linux or `minuid` on FreeBSD.
  Removing `root`, `wheel`, or a system group.
- Changing a UID or GID, as files keep the old one.
- A user or group that is not in the local files, but NSS has one by
  that name, such as from LDAP. Only checked on the host.
- `ssh_keys_exclusive` with no keys, which would remove every key the
  user has.

A group that is still some user's primary group is never removed.

## Dry Runs

With `dry_run`, the output lists what would be done, and nothing is
run, as none of the tools can show what they would do. Dry runs do not
change the inventory, so it is not pushed after.
