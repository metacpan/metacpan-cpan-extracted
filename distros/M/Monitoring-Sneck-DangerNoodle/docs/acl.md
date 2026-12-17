# ACL

The default is deny. The management daemon learns who is connecting
from the kernel, via the Unix socket's peer credentials, and looks up
their groups via NSS, so there are no passwords or tokens for the CLI.
Users in `admin_users`, root by default, and members of `admin_groups`
bypass the ACL.

```
dangernoodle whoami
dangernoodle acl permissions
dangernoodle acl create -p job.create.shell -G ops -g web -d 'ops runs commands on web'
dangernoodle acl create -p job.list -G ops
dangernoodle acl create -p job.results -G ops
dangernoodle acl create -p compliance.list -G auditors
dangernoodle acl list -p job.list
```

## Entries

An entry allows an action if all of these hold.

- Permission :: Its permission is the one being checked.
- Who :: The user is in its users, `-u`, or one of their groups is in
  its NSS groups, `-G`. Groups are the user's primary and secondary groups
  from NSS, and numeric user entries match the UID.
- Scope :: Each of its slug, group, and instance patterns, `-s`, `-g`,
  and `-i`, that is not empty matches what is being acted on. Empty ones
  cover everything. Group patterns match the primary or any secondary
  group.

An entry that limits something the action has no value for does not
apply. An instance limit does not apply to `slug.list`, for example,
and no scope at all applies to a permission with none, such as an ACL
change.

On edit, each list given replaces the old one, and `--clear-users`,
`--clear-nss-groups`, `--clear-slugs`, `--clear-groups`, and
`--clear-instances` empty them. `acl history` shows every change.

Entries only ever allow. Each is tried in turn, and any one allowing the
action is enough, so a broad entry for a group and a narrow one for a
user sit together fine, and nothing takes a permission away.

## Actions on Many Instances

- Commands acting on many instances at once, such as
  `instance delete --not-seen 90d`, need the permission to cover every
  one, or nothing changes.
- Job permissions need to cover every instance in the job.
- Crons, waivers, vulnerability exceptions, and templates being signed
  need to cover every instance they currently match. One matching
  nothing right now is only covered by an entry with no scope, as it
  could match any instance added later.
- A cron's targets are resolved each time it fires, so it may make jobs
  for instances added later. Keep that in mind before giving
  `cron.create` to users with a scoped `job.create` entry.

## Common Setups

Each is one group's worth of entries.

An auditor who reads everything and changes nothing:

```
for p in instance.list inventory.list job.list sneck.list compliance.list \
    waiver.list vuln_exception.list cmdb.list cron.list template.list evidence; do
    dangernoodle acl create -p $p -G auditors
done
```

`evidence` alone reads most of that for the instances it covers. See
[Evidence](evidence.md#who-may). `job.results` is left out, as task
output holds whatever a command printed.

An ops team that runs things on one slug and sees how they went:

```
dangernoodle acl create -p instance.list -G ops -s www
dangernoodle acl create -p inventory.list -G ops -s www
dangernoodle acl create -p job.list -G ops -s www
dangernoodle acl create -p job.results -G ops -s www
dangernoodle acl create -p job.cancel -G ops -s www
dangernoodle acl create -p job.create.shell -G ops -s www
dangernoodle acl create -p job.create.package_upgrade -G ops -s www
dangernoodle acl create -p job.create.service.restart -G ops -s www
```

A deployer who may run approved jobs and nothing else, once
[signing](signing.md) is on:

```
dangernoodle acl create -p template.list -G deployers
dangernoodle acl create -p job.create.script -G deployers -g web
dangernoodle acl create -p job.list -G deployers -g web
dangernoodle acl create -p job.results -G deployers -g web
```

They can make any script job on `web`, but with `required_signatures`
set and no `job.sign`, one not covered by a
[signed template](templates.md#signed-templates) is held until someone
else signs it. Give them the template to run with `-T` instead.

Someone who keeps the CMDB and files dir synced and watches drift:

```
dangernoodle acl create -p cmdb.sync -G cmdb
dangernoodle acl create -p files.sync -G cmdb
dangernoodle acl create -p cmdb.list -G cmdb
dangernoodle acl create -p files.list -G cmdb
dangernoodle acl create -p instance.list -G cmdb
dangernoodle acl create -p inventory.list -G cmdb
```

The user snmpd runs as, for [LibreNMS](librenms.md):

```
dangernoodle acl create -p extend -u snmpd
```

Admins go in `admin_users` or `admin_groups` in the config rather than
the ACL, as anyone with `acl.create` can give themselves anything.

## Permissions

Every permission and what it may be scoped by is listed in
[ACL Permissions](acl-permissions.md).

## Denials

A refused command says which permission it needed and for what, and is
logged to the audit log. See [Audit and History](audit-and-history.md).
