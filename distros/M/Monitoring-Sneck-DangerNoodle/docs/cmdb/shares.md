# Shares From the CMDB

A system's `shares` var says what the instance should share over NFS and
SMB. `share_config` jobs apply it and `cmdb drift` checks it. Only the
host is set up, not its jails or containers. On the agent side, see the
agent's
[Share Jobs](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle-Agent/blob/main/docs/shares.md).

```json
{ "shares": {
    "nfs": {
      "/srv/data": { "clients": { "10.0.0.0/24": [ "rw", "sync", "no_subtree_check" ], "*": [ "ro" ] } },
      "/srv/old":  { "clients": { "backup1": [ "ro" ] } } },
    "smb": {
      "data": { "path": "/srv/data", "options": { "read only": "no", "valid users": "@staff" } } },
    "smb_global": { "server min protocol": "SMB2" },
    "absent": { "nfs": [ "/srv/scratch" ], "smb": [ "scratch" ] } } }
```

- `nfs` :: Paths to their `clients`, each client to its options, without
  a `-`, in the host OS's syntax, such as `rw` and `no_root_squash` on
  Linux or `maproot=root` and `alldirs` on FreeBSD. A client is a host,
  a Linux `@netgroup` or wildcard, a network as CIDR, or `*` for anyone.
  On FreeBSD, `V4:` with a `path` sets the NFSv4 root.
- `smb` :: Share names to their `path` and `options`, Samba's options
  as `testparm` spells them, lower case. True and false are written as
  `yes` and `no`. `[homes]` and `[printers]` need no path.
- `smb_global` :: Samba `[global]` settings.
- `absent` :: NFS paths and Samba shares taken out.
- `whole_nfs`, `whole_smb` :: True if the config is every export or
  share, so what it does not list is removed. Each needs `nfs` or
  `smb`, even if empty, so removing everything is never an accident.

Only what is listed, plus `absent`, is touched unless `whole_nfs` or
`whole_smb` is set. `include` and `config file` are never taken, as
they pull in files that are not managed.

## Where It Goes

- NFS :: A marked block in `/etc/exports`, the rest left alone, or all
  of `/etc/exports` with `whole_nfs`. Linux then runs `exportfs -ra`.
  FreeBSD reloads mountd, if running, and checks `showmount -e` lists
  each path, as mountd only logs what it did not like.
- Samba :: Shares go in `dangernoodle-shares.conf` next to `smb.conf`,
  which gets an `include` line for it at the end. With `whole_smb`, the
  shares in `smb.conf` are removed, `[homes]` and `[printers]` too, so
  list those to keep them. `smb_global` settings are edited into
  `[global]` a setting at a time. `testparm` then checks the config, and
  smbd, if running, reloads.

If a check fails, that protocol's files are put back as they were and
reloaded again, so a bad option does not leave the host exporting
nothing.

### FreeBSD Lines

FreeBSD's mountd allows a host once per filesystem, not just once per
path, and a line has either hosts or one network. So the lines are
worked out, not written as given:

- Clients of paths on one filesystem with the same options go on one
  line listing those paths, such as
  `/usr /usr/local -maproot=0:10 friends`.
- Hosts with the same options and paths share a line.
- Each network gets its own line, as `-network 10.0.0.0/24`.
- `*` is a line without hosts.

A client given different options on paths of one filesystem is refused,
as mountd would reject it. So are `@` netgroups, which FreeBSD names
without the `@`, wildcards, and `network` or `mask` as options.

## Other Files

Linux's `/etc/exports.d/*.exports`, the exports files FreeBSD's
`mountd_flags` lists, and files `smb.conf` includes are never edited.
Anything one of them already sets up is refused, as the edit would not
take effect.

- An NFS path and client one of them also exports, or on FreeBSD a
  client of another path on the same filesystem.
- A Samba share one of them defines.
- An `smb_global` setting an included file sets.
- The same in `/etc/exports` outside the marked block, or in
  `smb.conf`, unless `whole_nfs` or `whole_smb` is set.

Move it into the CMDB, or out of that file.

ZFS `sharenfs` and `sharesmb` belong to [zfs_config](zfs.md), so a path
shared that way is refused. Samba usershares are left alone.

## Setting It Up

```
dangernoodle job create -t share_config -g nas --simulate
dangernoodle job create -t share_config -g nas
```

A path that is not there is refused, and so is NFS without `exportfs`
on Linux or Samba without `testparm`. Installing them is for the
[packages](packages.md) var and starting them for the
[services](services.md) var, which [ensure](ensure.md) sets up first. A
refusal fails the task, the rest still being done. The flags every
config job takes, such as `--simulate`, and what an invalid var does,
are on [Config Jobs](config-jobs.md).

## Drift

- `share_client` :: Each wanted client of each path, its options
  compared with what the inventory has. A client in `/etc/exports` of a
  path the var lists, or of any path with `whole_nfs`, but not wanted,
  is drift. Clients from other files, ZFS, or `exportfs` alone are left
  out, as `share_config` does not change them.
- `share_nfs` :: Each `absent` path, drift while still exported.
- `share_smb` :: Each share's path and options, and each `absent`
  share. With `whole_smb`, a share not wanted is drift.
- `share_smb_global` :: Each `smb_global` setting.

`testparm -s` leaves out options at their default, so one wanted but
not in the inventory is `unknown` rather than drift. True and false
match however they are spelled, such as `no` and `No`.

## Capture

`cmdb capture` gives the NFS clients in `/etc/exports`. Where a Samba
service (`samba_server`, `samba`, `smbd`, or `smb`) is enabled or
running, it also gives the shares `testparm` lists and the `[global]`
settings not at their default. See [Capture](capture.md).
