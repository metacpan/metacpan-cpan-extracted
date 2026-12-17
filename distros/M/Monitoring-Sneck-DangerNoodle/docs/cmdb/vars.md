# Writing Vars

A system's vars are one hash, built by the generator from the
instance's shell file and the YAML CMDB, and read by DangerNoodle as
JSON. DangerNoodle knows some of them and uses them to set up the
instance.
The rest are yours, for templates, for targeting jobs, and for handing
to scripts.

## The Vars DangerNoodle Knows

| Var | Page | Set up by | In ensure | Captured |
|---|---|---|---|---|
| `repos` | [Repos](repos.md) | `repo_config` | yes | |
| `kernel` | [Kernel](kernel.md) | `kernel_config` | yes | yes |
| `zfs` | [ZFS](zfs.md) | `zfs_config` | yes | yes |
| `mounts` | [Mounts](mounts.md) | `mount_config` | yes | yes |
| `packages` | [Packages](packages.md) | `package_config` | yes | yes |
| `locale` | [Locale](locale.md) | `locale_config` | yes | |
| `users` | [Users](users.md) | `user_config` | yes | |
| `files` | [Managed Files](../files.md) | `files_deploy` | yes | |
| `services` | [Services](services.md) | `service_config` | yes | yes |
| `logging` | [Logging](logging.md) | `logging_config` | yes | yes |
| `shares` | [Shares](shares.md) | `share_config` | yes | yes |
| `dhcp_server` | [DHCP Server](dhcp-server.md) | `dhcp_server_config` | yes | |
| `time` | [Time](time.md) | `time_config` | yes | yes |
| `boot` | [Boot](boot.md) | `boot_config` | yes | yes |
| `bmc` | [BMC](bmc.md) | `bmc_config` | yes | yes |
| `network` | [Network](network.md) | `network_config` | no | |
| `cabling` | [LLDP and Cabling](lldp.md) | nothing, drift only | no | |
| `DN_FULL_NAME`, `SLUG`, `GROUP`, `INSTANCE` | [Layout and Matching](layout.md#naming-and-matching) | | | |

Anything not named here is left alone. A var that is there but not
valid is listed by `cmdb sync` as `invalid services` and the like, with
the reason, and that type's jobs are not handed out for the instance
until it is fixed. See [Syncing](sync.md#what-the-report-says).

## JSON and YAML

The var pages show their examples as JSON, as `cmdb show` prints them
and as the agent gets them. In `cmdb/` you write the same thing as
YAML. This:

```json
{ "services": {
    "vars":  { "nginx": { "nginx_flags": "-c /usr/local/etc/nginx/alt.conf" } },
    "state": { "nginx": "enabled_started", "telnetd": "disabled_stopped" } } }
```

is this, at the top level of a role, default, or host file:

```yaml
services:
  vars:
    nginx:
      nginx_flags: -c /usr/local/etc/nginx/alt.conf
  state:
    nginx: enabled_started
    telnetd: disabled_stopped
```

Quote a value YAML would otherwise take as something else, such as
`"0644"` for a mode and `"yes"` or `"no"` where a string is meant.
`null` is `null` or `~`.

## Which File

The YAML CMDB reads, for each instance, `cmdb/$instance.yaml`, then
`cmdb/default.yaml`, then the roles either lists. The first to set a
plain value wins, hashes merge a key at a time, and lists are joined.
See [Setting Up a CMDB](getting-started.md#the-yaml).

- Roles, `cmdb/roles/NAME.yaml` :: What a kind of host is. The
  `packages`, `services`, `files`, and `kernel` tuning of a web, db,
  or nas host. A host lists its roles under `roles`, and `default.yaml`
  can list one every host gets.
- `cmdb/default.yaml` :: What the slug shares. `time`, `logging`,
  `repos`, `locale`, the ops `users` and their keys.
- `cmdb/$instance.yaml` :: What one host has. `network`, `cabling`,
  `bmc`, `mounts`, `zfs`, `boot`, and `shares` are nearly always per
  host, as are overrides of a role's values.
- `$group/$instance.sh` :: Flat values only that host knows, such as a
  site or rack, for templates and `--var`. It may be empty.

As the vars are one hash, a role and `default.yaml` that both set
`services` are merged a service at a time, so a role's states and the
slug's sit side by side. A plain value set in more than one file is
taken from the host file first, then `default.yaml`, then the roles in
the order listed, the host's before the slug's.

As lists are joined, a host cannot drop an entry a role or
`default.yaml` lists, such as a time server or a kernel flag. Put a
list where it is right for every host that gets it, or give the host
its own role.

## Mixed Fleets

The var pages say where names differ by OS. Package names go through
the `mapping` and the language module names of the
[packages var](packages.md#language-modules-and-mappings), so one role
fits every OS. File paths, service names, interface names, and the
like do not, so `files` or `services` naming them belong in a role per
OS, such as `web-freebsd` and `web-debian`, or in a role for what is
the same and a host file for the rest.

## Conditional Vars

Vars that only some instances should get, such as `zfs` for those with
a ZFS pool, are left out where the CMDB is generated. The
[munger](getting-started.md#the-munger) can ask DangerNoodle for the
instance's inventory and drop what does not apply:

```perl
# munger.pl, after DN_FULL_NAME is set
use JSON ();

my $full_name = quotemeta( $found_vars->{DN_FULL_NAME} );
my $pools     = JSON->new->decode(`dangernoodle --json inventory show $full_name -t storage_pools`);
if ( !grep { $_->{kind} eq 'zfs' } @{ $pools->{storage_pools} } ) {
	delete( $found_vars->{zfs} );
}
```

Every job, drift, ensure, and the instance's own copy (see
[Each Instance's Own Copy](jobs.md#each-instances-own-copy)) then get
the same vars. A instance whose inventory changes gets the new vars at
the next generate and sync. Which instances a job runs on is up to its
targeting, `--iwhere` on the inventory and `--var` on the CMDB vars.

`DN_WHEN` once did this in DangerNoodle. It no longer does anything,
and `cmdb sync` lists the systems still having one as
`ignored DN_WHEN`.

## Vars That Conflict

Two vars can claim the same thing. Where they do, the system or the
conflicting setting is refused rather than letting each job undo the
other.

- `time` and `services` :: A system whose `time` var sets `daemon` may
  not have its `services` var set the state of a time daemon's service,
  `chronyd`, `chrony`, `ntpd`, `ntp`, `ntpsec`, `openntpd`, or
  `systemd-timesyncd`. Its vars are fine. Listed as `invalid time`.
  See [Time](time.md#the-services-var).
- `logging` and `services` :: A system whose `logging` sets `remote` or
  `journald` may not have `services` stop or disable the daemon doing
  it, such as `rsyslog` or `systemd-journald`. Listed as
  `invalid logging`.
- `shares` and `zfs` :: A path shared by ZFS `sharenfs` or `sharesmb`
  belongs to the [zfs var](zfs.md), and `share_config` refuses it.
- `boot` and `kernel` :: `*_load` names in FreeBSD's `loader.conf` are
  kernel modules, set via the [kernel var](kernel.md), not the
  [boot var](boot.md)'s `loader`.
- `files` and the rest :: A file another var writes, such as the
  drop-ins [logging](logging.md) keeps or the netplan file
  [network](network.md) owns, is best left out of `files`, as the two
  would overwrite each other in turn.

## Everything Else

Vars DangerNoodle does not know are kept with the rest, and are what
make a CMDB more than a list of things to set up.

- Templates :: Every var is in scope when a
  [managed file](../files.md#templates) is rendered, so
  `[% NGINX_WORKERS %]` reads a role's value.
- Targeting :: `--var NAME=pattern` picks instances by any var, a dot
  reaching into nested ones. See
  [Vars in Your Own Jobs](jobs.md#targeting-by-vars).
- Scripts :: `--cmdb-env` hands the flat top level vars to shell,
  script, and ansible jobs as `CMDB_NAME`, and `--cmdb-file` the whole
  config as a file. See
  [Handing Out Configs](jobs.md#handing-out-configs).
- Waivers and exceptions :: Compliance waivers and vulnerability
  exceptions take `--var` too, so a `SITE` or `ROLE` var scopes them.
