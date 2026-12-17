# DangerNoodle Docs

The [top level README](../README.md) covers what DangerNoodle is and a
quick setup. These go into detail.

## Setting Up

- [Architecture](architecture.md) :: The daemon, endpoint, and agents,
  how they talk, a job from start to finish, and how signing works.
- [Install](install.md) :: Installing, the service user and database,
  service files, registering agents, registration keys, backing up,
  and upgrading.
- [Configuration](configuration.md) :: Every setting in
  `dangernoodle.yaml`.
- [Endpoint](endpoint.md) :: What agents talk to, TLS, and reverse
  proxies.
- [ACL](acl.md) :: Who may do what.
  - [Permissions](acl-permissions.md) :: Every permission.
- [Troubleshooting](troubleshooting.md) :: Why a task is still pending,
  an agent is offline or refused, or a cron did not fire.

## Using It

- [Concepts](concepts.md) :: Slugs, groups, patterns, the instance
  filter, the CLI, and environment variables.
- [Instances](instances.md) :: What the server keeps of each, where
  they run and what depends on them, and moving, pausing, and deleting
  them.
- [Jobs](jobs.md) :: Targeting, job types, dry runs, states, and
  reruns.
  - [Package Jobs](jobs/packages.md) :: Installing, removing, holding,
    and upgrading packages.
  - [Service Jobs](jobs/services.md) :: Starting, stopping, enabling,
    and setting vars.
  - [Repo Jobs](jobs/repos.md) :: Adding, removing, enabling, and
    disabling repos.
  - [Multi Jobs](jobs/multi.md) :: Several steps in one task, with
    conditions and what a failure does.
  - [Job Chains](jobs/chains.md) :: Jobs followed by more jobs, per
    instance, such as upgrade, reboot, then verify.
  - [Output and Listing](jobs/output.md) :: Output, streaming, and
    listing jobs and tasks.
- [Rollouts](rollouts.md) :: Canaries, batches, sneckaries, and halting.
- [Agent Updates](agent-updates.md) :: Building fatpacked agents on the
  server and pushing them out.
- [Crons](crons.md) :: Running jobs on a schedule.
- [Templates](templates.md) :: Job defaults, and signed templates.
  - [Job Templates and Crons in Git](templates-in-git.md) :: Keeping
    them in the files dir.
- [Secrets](secrets.md) :: Passwords and keys jobs use by name.

## The CMDB

- [CMDB](cmdb.md) :: What it is, the half you write and the half
  DangerNoodle reads, and a map of these pages.
  - [Setting Up a CMDB](cmdb/getting-started.md) :: One slug from an
    empty dir to a nightly ensure cron, every file shown.
  - [Layout and Matching](cmdb/layout.md) :: `cmdb_dir`, `cmdb_path`,
    and matching systems to instances.
  - [Writing Vars](cmdb/vars.md) :: Which file each var belongs in,
    how the files merge, conditional vars, and vars that conflict.
  - [Syncing](cmdb/sync.md) :: Syncing, previewing a change, what the
    report says, and troubleshooting.
  - [Config Jobs](cmdb/config-jobs.md) :: What every job type setting
    something up from the CMDB has in common.
  - [Ensure Jobs](cmdb/ensure.md) :: Setting all of it up in one job,
    in order.
  - [Drift and Coverage](cmdb/drift.md) :: Where instances differ from
    their systems, and how much of each the CMDB speaks for.
  - [Capture](cmdb/capture.md) :: Writing vars from a host as it is.
  - [Vars in Your Own Jobs](cmdb/jobs.md) :: Targeting by vars, and
    handing shell, script, and ansible jobs the config.
- Each var :: [Services](cmdb/services.md), [Packages](cmdb/packages.md),
  [Repos](cmdb/repos.md), [Users](cmdb/users.md),
  [Kernel](cmdb/kernel.md), [Mounts](cmdb/mounts.md),
  [ZFS](cmdb/zfs.md), [Time](cmdb/time.md), [Boot](cmdb/boot.md),
  [Shares](cmdb/shares.md), [BMC](cmdb/bmc.md),
  [Logging](cmdb/logging.md), [Locale](cmdb/locale.md),
  [Network](cmdb/network.md), and [LLDP and Cabling](cmdb/lldp.md).
- [Managed Files](files.md) :: Files and templates handed out from the
  CMDB, kept in the files dir.

## What Agents Report

- [Inventory](inventory.md) :: What is reported, searching, and reboots
  needed.
  - [Inventory Types](inventory-types.md) :: Each type and its fields.
- [Sneck and Compliance](sneck-and-compliance.md) :: Check and compliance
  results, scores, and waivers.
- [Vulnerabilities](vulnerabilities.md) :: Known vulnerabilities, SLAs,
  exceptions, fixing them, and SBOMs.

## Trust and Records

- [Signing](signing.md) :: Signed jobs, crons, and templates.
  - [Signing Keys and Keyrings](signing-keys.md) :: Adding keys, handing
    them to agents, and revoking them.
- [Audit and History](audit-and-history.md) :: The audit log, change
  history, and the access log.
- [Evidence](evidence.md) :: One signed, hashed document of what is known
  of a set of instances, for auditors.
- [LibreNMS](librenms.md) :: Fleet counts to graph and alert on.
- [Export and Import](export-import.md) :: Keeping the setup in git.

The agent is documented in its own dist, under
[Monitoring::Sneck::DangerNoodle::Agent](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle-Agent/blob/main/docs/README.md).
Each module and command also has its own POD, such as
`perldoc Monitoring::Sneck::DangerNoodle::Jobs` or `dangernoodle help job`.
