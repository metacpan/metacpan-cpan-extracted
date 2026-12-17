# Share Jobs

`share_config` tasks set up the host's NFS exports and Samba shares as
the `shares` var of the instance's CMDB system says, which the server
hands out as `config.json`. The work is done by
[System::InvAndConf::Shares](https://github.com/VVelox/System-InvAndConf). Only the host
is set up.

## The Config

```json
{ "nfs": { "/srv/data": { "clients": { "10.0.0.0/24": [ "rw", "sync", "no_subtree_check" ] } } },
  "smb": { "data": { "path": "/srv/data", "options": { "read only": "no", "valid users": "@staff" } } },
  "smb_global": { "server min protocol": "SMB2" },
  "absent": { "nfs": [ "/srv/old" ], "smb": [ "scratch" ] } }
```

- nfs :: Paths to their clients, each with its options in the host OS's
  syntax. `*` is anyone. On FreeBSD, `V4:` with a `path` sets the NFSv4
  root.
- smb :: Share names to their `path` and `options`.
- smb_global :: `[global]` settings.
- absent :: NFS paths and Samba shares taken out.
- whole_nfs, whole_smb :: The config is all there is, so what it does
  not list is removed.

See the server's
[Shares From the CMDB](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle/blob/main/docs/cmdb/shares.md)
for more.

## What Is Done

- NFS :: A marked block in `/etc/exports`, or all of it with
  `whole_nfs`. Then `exportfs -ra` on Linux, or on FreeBSD a mountd
  reload, if it is running, checked with `showmount -e`.
- Samba :: The shares in `dangernoodle-shares.conf` next to `smb.conf`,
  which includes it, and `smb_global` edited into `[global]`. Then
  `testparm` checks it, and smbd, if running, reloads.

If a check fails, that protocol's files are put back as they were, and
nothing more of it is run. Edits are atomic, and refused if the file
changed since the plan was made.

## Refused

These fail the task, the rest of it still being done:

- A path and client also exported in a file not edited, such as
  `/etc/exports.d`, or in `/etc/exports` outside the block without
  `whole_nfs`. On FreeBSD, the same goes for the client on another path
  of the filesystem.
- On FreeBSD, a client given different options on paths of one
  filesystem, as mountd allows a host once per filesystem.
- A share also defined in `smb.conf` without `whole_smb`, or in a file
  it includes, and a `smb_global` setting a included file sets.
- A path that is not there, or a ZFS dataset with `sharenfs` or
  `sharesmb` on, as `zfs_config` sets those.
- No `exportfs` or `testparm`, which the packages var installs.
