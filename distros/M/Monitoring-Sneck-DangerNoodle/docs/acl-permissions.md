# ACL Permissions

The scope says what an entry's slug, group, and instance patterns are
checked against. `dangernoodle acl permissions` lists them with a short
description.

## Slugs, Groups, and Instances

- `slug.list` :: List and show slugs and their history. Scope: slug.
- `slug.create`, `slug.edit`, `slug.delete` :: Create, edit, and delete
  slugs. Scope: slug.
- `group.list` :: List and show groups and their history. Scope: group.
- `group.create`, `group.edit`, `group.delete` :: Create, edit, and
  delete groups. Scope: group.
- `instance.list` :: List and show instances, their history, and what
  depends on them. Scope:
  instance.
- `instance.edit` :: Edit instances, such as secondary groups. Scope:
  instance.
- `instance.move` :: Move instances, checked against the instance before
  and after the move. Scope: instance.
- `instance.pause` :: Pause and resume instances. Scope: instance.
- `instance.delete` :: Delete instances. Scope: instance.

## Jobs

- `job.list` :: List and show jobs, their tasks, and history. Showing a
  job of a [chain](jobs/chains.md) also lists every job of the chain in
  outline: names, notes, targets, and task counts, without details or
  signatures. That includes jobs on instances this does not cover, such
  as a barrier on another group. Showing those jobs themselves is still
  refused.
- `job.results` :: Read task output. `job results` also needs `job.list`
  for the job.
- `job.cancel` :: Cancel jobs. Canceling a job of a chain also cancels
  the links after it, as the chain is then broken, whatever instances
  they are on.
- `job.sign` :: Sign jobs. Trust comes only from the agents' own check.
  This permission just controls who may add a signature. Signing a job
  that uses CMDB configs also needs `cmdb.list` covering every instance
  in it, to review what each is handed.
- `job.create.shell`, `job.create.script`, `job.create.ansible`,
  `job.create.inventory`, `job.create.sneck_fetch`,
  `job.create.api_key_update`, `job.create.keyring_update`,
  `job.create.reboot`, `job.create.package_upgrade` :: Create jobs of
  that type. The last also covers `vuln fix`.
- `job.create.agent_update` :: Create `agent_update` jobs, which have
  agents replace themselves with a agent build. See
  [Agent Updates](agent-updates.md).
- `job.create.cmdb_push` :: Create `cmdb_push` jobs by hand, handing
  instances their CMDB config to keep. `cmdb sync` makes them on its own.
- `job.create.package.install`, `job.create.package.remove`,
  `job.create.package.upgrade`, `job.create.package.refresh`,
  `job.create.package.hold`, `job.create.package.unhold` :: Create
  `package` jobs of that action, simulated ones included.
- `job.create.service.start`, `job.create.service.stop`,
  `job.create.service.restart`, `job.create.service.reload`,
  `job.create.service.enable`, `job.create.service.disable`,
  `job.create.service.mask`, `job.create.service.unmask` :: Create
  `service` jobs of that action, simulated ones included. Stopping or
  masking carries more risk than starting, so each has its own
  permission.
- `job.create.service.set`, `job.create.service.unset` :: Create
  `service` jobs that set or unset a service's vars. On FreeBSD, only
  vars starting with the service's name.
- `job.create.service.set_any` :: Create `service` jobs that set or
  unset any rc.conf var on FreeBSD, with `--any-var`.
- `job.create.repo.add`, `job.create.repo.remove`,
  `job.create.repo.enable`, `job.create.repo.disable` :: Create `repo`
  jobs of that action, simulated ones included.
- `job.create.repo.add_unsigned` :: Create `repo` jobs that add a repo
  with signature checks off, which `job.create.repo.add` does not
  allow.
- `job.create.service_config` :: Create `service_config` jobs, setting
  services up from the CMDB. On FreeBSD, only each service's own vars
  are set, unless the CMDB gives it `any_var`.
- `job.create.package_config` :: Create `package_config` jobs, setting
  packages up from the CMDB, other than removing them.
- `job.create.package_config.remove` :: Create `package_config` jobs
  with `--allow-remove`, also removing packages wanted absent.
- `job.create.user_config` :: Create `user_config` jobs, setting users
  and groups up from the CMDB, other than removing them. An instance whose
  system names a `password_hash_secret` also needs `secret.use`.
- `job.create.user_config.remove` :: Create `user_config` jobs with
  `--allow-remove`, also removing users and groups wanted absent.
- `job.create.kernel_config` :: Create `kernel_config` jobs, setting
  sysctls and loading and blacklisting kernel modules from the CMDB,
  other than unloading them.
- `job.create.kernel_config.remove` :: Create `kernel_config` jobs with
  `--allow-remove`, also unloading modules wanted absent or blacklisted.
- `job.create.time_config` :: Create `time_config` jobs, setting the
  timezone, hardware clock, and NTP servers up from the CMDB, other than
  changing which daemon runs.
- `job.create.time_config.daemon` :: Create `time_config` jobs with
  `--allow-daemon-change`, also changing which NTP daemon runs.
- `job.create.network_config` :: Create `network_config` jobs, setting
  interfaces, addresses, and routes up from the CMDB. Scope: instance.
- `job.create.boot_config` :: Create `boot_config` jobs, setting kernel
  params and GRUB, systemd-boot, or FreeBSD `loader.conf` settings up
  from the CMDB, other than boot critical params.
- `job.create.boot_config.params` :: Create `boot_config` jobs with
  `--allow-boot-params`, also changing params such as `root` and `init`.
- `job.create.share_config` :: Create `share_config` jobs, setting NFS
  exports and Samba shares up from the CMDB.
- `job.create.logging_config` :: Create `logging_config` jobs, setting
  remote syslog, journald, and log rotation up from the CMDB.
- `job.create.dhcp_server_config` :: Create `dhcp_server_config` jobs,
  setting the scopes and reservations of Kea or dnsmasq up from the CMDB.
- `job.create.locale_config` :: Create `locale_config` jobs, setting the
  default locale and which locales there are up from the CMDB.
- `job.create.unit_config` :: Create jobs for the config units that
  agents report from System::InvAndConf areas in other distros, such as
  `poudriere_config`. See
  [Config Jobs](cmdb/config-jobs.md#units-from-other-distros).
- `job.create.unit_config.force` :: Create those jobs with `--force` or
  `--allow`.
- `job.create.bmc_config` :: Create `bmc_config` jobs, setting BMC
  users, the anonymous user, and cipher suites up from the CMDB, other
  than LAN settings. An instance whose system names a `password_secret`
  also needs `secret.use`.
- `job.create.bmc_config.network` :: Create `bmc_config` jobs with
  `--allow-bmc-network`, also changing BMC LAN settings.
- `job.create.repo_config` :: Create `repo_config` jobs, adding,
  enabling, and disabling package repos from the CMDB, other than
  removing them.
- `job.create.repo_config.remove` :: Create `repo_config` jobs with
  `--allow-remove`, also removing repos wanted absent.
- `job.create.mount_config` :: Create `mount_config` jobs, setting up
  mounts and swap from the CMDB, other than unmounting and removing.
- `job.create.mount_config.remove` :: Create `mount_config` jobs with
  `--allow-remove`, also unmounting and removing those wanted absent.
- `job.create.zfs_config` :: Create `zfs_config` jobs, making and setting
  up ZFS datasets from the CMDB, other than destroying them.
- `job.create.zfs_config.remove` :: Create `zfs_config` jobs with
  `--allow-remove`, also destroying datasets wanted absent.
- `job.create.files_deploy` :: Create `files_deploy` jobs, writing the
  files each instance's CMDB system declares. See
  [Managed Files](files.md).
- `job.create.multi` :: Create `multi` jobs. Each step also needs what
  a job of its type would.
- `job.create.ensure` :: Create `ensure` jobs. Each type in its order
  also needs what a job of that type would.

All scope: instance. Acting on existing jobs needs the following.

- Rerunning a job :: `job.list` for the job being rerun, and the
  `job.create` permission for its type covering every instance it will
  run on.
- Rerunning a chain with `--with-links` :: The same for each link after
  the job it is rerun from, covering what each would run on.
- Rerunning a delegated job :: Also its type's `job.create` covering the
  instances it runs for.
- Releasing a stage, or picking a halted job back up :: The
  `job.create` permission for its type covering every instance in the
  job.

## Crons and Templates

- `cron.list` :: List and show crons, their history, and upcoming runs.
- `cron.create` :: Create crons. Also needs `job.create` for the cron's
  job type and for the type of each of its chain links, and
  `secret.use` if it names secrets.
- `cron.edit` :: Edit, enable, and disable crons, checked against what
  the cron targets before and after, along with the same `job.create`
  and `secret.use` permissions as creating it.
- `cron.sign` :: Sign crons.
- `cron.delete` :: Delete crons.

All scope: instance.

- `template.list` :: List and show templates and their history. Scope:
  none.
- `template.create`, `template.delete` :: Create and delete templates.
  Scope: none.
- `template.edit` :: Edit templates. For crons using it, the `job.create`
  permissions for its job type and its links' types must also cover
  every instance they would target. Scope: none.
- `template.sign` :: Sign templates, with `template sign` or by a `.sig`
  file committed to `files_dir`. Every instance it targets must be
  covered. Scope: instance.

Using a template for a job or cron needs nothing beyond what the job or
cron would need without it.

## What Agents Report

- `inventory.list` :: Show, list, search, and see the history of
  inventory, packages, and vulnerabilities, export SBOMs, and list the
  keys agents trust, via `trust`. Seeing which users those keys belong
  to also needs `key.list`.
- `sneck.list` :: List and show sneck check results.
- `compliance.list` :: Compliance results, their history, and scores.
- `waiver.list`, `waiver.create`, `waiver.edit`, `waiver.delete` ::
  Central compliance waivers. Edits are checked against what the waiver
  matches before and after.
- `vuln_exception.list`, `vuln_exception.create`, `vuln_exception.edit`,
  `vuln_exception.delete` :: Vulnerability exceptions, the same way.
- `extend` :: The fleet wide counts for `dangernoodle extend`, counting
  only the instances covered. Crons and waivers are counted only if every
  instance they match is covered.
- `evidence` :: Make, list, fetch, sign, and verify
  [evidence documents](evidence.md). Making one needs only `evidence`,
  but the document holds what `instance.list`, `inventory.list`,
  `cmdb.list`, `compliance.list`, `sneck.list`, `job.list`,
  `waiver.list`, and `vuln_exception.list` would show for each instance
  covered. So `evidence` grants seeing all of that through the
  document. Job details and task output are never in it. A kept
  document needs every instance in it covered.

All scope: instance.

## Secrets and the CMDB

- `secret.list`, `secret.create`, `secret.edit`, `secret.delete` ::
  Values are never shown. Scope: none.
- `secret.use` :: Create jobs and crons naming secrets (along with the
  `job.create` permission), and `user_config` and `bmc_config` jobs for
  instances whose CMDB system names a `password_hash_secret` or
  `password_secret`. Scope: instance.
- `cmdb.list` :: List and show CMDB systems and their vars. Systems not
  matched to an instance are only covered by an entry with no scope. Scope:
  instance.
- `cmdb.sync` :: Sync the CMDB. Scope: none.
- `files.list` :: List and show the synced files and templates, and
  render templates, which also needs `cmdb.list` covering the instance.
  Scope: none.
- `files.sync` :: Sync `files_dir`. Scope: none.

## Administration

- `acl.list` :: List and show ACL entries and their history. Scope:
  none.
- `acl.create`, `acl.edit`, `acl.delete` :: Create, edit, and delete ACL
  entries. Anyone with these can give themselves any permission, so
  treat them as admin. Scope: none.
- `regkey.list` :: List and show registration keys and their history.
  Scope: none.
- `regkey.create`, `regkey.edit`, `regkey.delete` :: Create, edit, and
  delete the registration keys agents register with. Scope: none.
- `agent_build.list`, `agent_build.create`, `agent_build.remove` :: List,
  build, and remove the fatpacked agents agent_update jobs hand out. See
  [Agent Updates](agent-updates.md). Scope: none.
- `key.list` :: List everyone's signing keys and export them. Everyone
  may list their own. Scope: none.
- `key.admin` :: Remove anyone's signing key without proof, for lost or
  stolen keys. Everyone may add and remove their own with proof. Scope:
  none.

`config export` and `config import` need an admin user. Anyone may run
`whoami` and `acl permissions`, and add and remove their own signing
keys.
