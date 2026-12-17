# CMDB

DangerNoodle can read the per system configs a
[Shell::Var::Reader::CMDB](https://metacpan.org/pod/Shell::Var::Reader::CMDB)
CMDB generates. A system's vars say how its instance should be set up,
config jobs set it up that way, `cmdb drift` shows where it has
strayed, and any job can be handed the instance's vars or pick its
instances by them.

There are two halves. The half you write is a dir per slug, kept in
git, with a shell file per instance and a YAML CMDB of roles, slug wide
defaults, and per host overrides. The half DangerNoodle reads is what
`cmdb_shell_var_reader` generates from that, one JSON config per
instance, synced into the database.

```
/srv/cmdb/                      cmdb_dir
  www/                          a Shell::Var::Reader CMDB per slug
    cmdb/
      .cmdb_type                YAMLwithRoles
      default.yaml              the whole slug
      roles/web.yaml            what a web host is
      web-01.yaml               one host
    web/
      web-01.sh                 one file per instance, in its group's dir
    json_confs/web-01.json      generated, what DangerNoodle reads
```

DangerNoodle never updates the CMDB. Generate it, then sync.

## Start Here

- [Setting Up a CMDB](cmdb/getting-started.md) :: One slug from an
  empty dir to a nightly ensure cron, every file shown.
- [Layout and Matching](cmdb/layout.md) :: `cmdb_dir`, `cmdb_path`,
  and how systems are matched to instances.
- [Writing Vars](cmdb/vars.md) :: Which file each var belongs in, how
  the files merge, conditional vars, and vars that conflict.

## Using It

- [Syncing](cmdb/sync.md) :: Syncing, previewing a change, what the
  report says, and troubleshooting.
- [Config Jobs](cmdb/config-jobs.md) :: What every job type that sets
  something up from the CMDB has in common.
- [Ensure Jobs](cmdb/ensure.md) :: Setting everything up in one job,
  in order.
- [Drift and Coverage](cmdb/drift.md) :: Where instances differ from
  their systems, and how much of each the CMDB speaks for.
- [Capture](cmdb/capture.md) :: Writing vars from a host as it is.
- [Vars in Your Own Jobs](cmdb/jobs.md) :: Targeting by vars, and
  handing shell, script, and ansible jobs the instance's config.

## Each Var

| Var | Page | Set up by |
|---|---|---|
| `repos` | [Repos](cmdb/repos.md) | `repo_config` |
| `kernel` | [Kernel](cmdb/kernel.md) | `kernel_config` |
| `zfs` | [ZFS](cmdb/zfs.md) | `zfs_config` |
| `mounts` | [Mounts](cmdb/mounts.md) | `mount_config` |
| `packages` | [Packages](cmdb/packages.md) | `package_config` |
| `locale` | [Locale](cmdb/locale.md) | `locale_config` |
| `users` | [Users](cmdb/users.md) | `user_config` |
| `files` | [Managed Files](files.md) | `files_deploy` |
| `services` | [Services](cmdb/services.md) | `service_config` |
| `logging` | [Logging](cmdb/logging.md) | `logging_config` |
| `shares` | [Shares](cmdb/shares.md) | `share_config` |
| `dhcp_server` | [DHCP Server](cmdb/dhcp-server.md) | `dhcp_server_config` |
| `time` | [Time](cmdb/time.md) | `time_config` |
| `boot` | [Boot](cmdb/boot.md) | `boot_config` |
| `bmc` | [BMC](cmdb/bmc.md) | `bmc_config` |
| `network` | [Network](cmdb/network.md) | `network_config`, never by ensure |
| `areas` | [Area Sections](cmdb/areas.md) | nothing, drift only |
| `cabling` | [LLDP and Cabling](cmdb/lldp.md) | nothing, drift only |

The order is the one [ensure](cmdb/ensure.md) uses. The var pages show
their examples as JSON, as `cmdb show` prints them and as the agent
gets them. In the CMDB you write the same thing as YAML, see
[Writing Vars](cmdb/vars.md#json-and-yaml).

## Permissions

- `cmdb.list` :: List and show systems, scoped by the instance a system
  is matched to. Unmatched systems are only covered by an entry with no
  scope. `cmdb show` is in the audit log, as configs may hold anything.
- `cmdb.sync` :: Sync, and preview a sync with `--dry-run`. Scope: none.
- `cmdb.list` and `inventory.list` :: Drift and coverage, for the
  instances both cover.
- `inventory.list` :: Capture.
- `job.create.TYPE` :: Config jobs, see
  [Config Jobs](cmdb/config-jobs.md#permissions).
