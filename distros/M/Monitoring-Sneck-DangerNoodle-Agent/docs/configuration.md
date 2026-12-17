# Configuration

## The Base Dir

Everything the agent keeps is under its base dir, by default
`/var/db/dangernoodle_agent`. `DANGERNOODLE_AGENT_BASE_DIR` or `-b`
changes it.

- `agent.json` :: The state and settings, written by `register`. Holds
  the API key, so it is mode 0600.
- `tmp/` :: Temp dirs for running tasks, one per task.
- `outbox/` :: Results waiting to be uploaded, as `outbox/$task_id/`, and
  `outbox/$task_id.partial/` while a task runs.
- `rollback/` :: Copies of what tasks with `confirm` change, kept until
  each is confirmed or rolled back. See [Confirm or Roll Back](confirm.md).
- `inventory.json` :: The last inventory collected, as the canonical
  JSON sent, whether or not it was sent. Mode 0600.
- `inventory.status.json` :: The hash and time of the last inventory
  sent. The hash is the SHA-256 of `inventory.json` as it was then, less
  the ARP, NDP, and bridge forwarding entries that are not permanent.
- `sneck.json` :: The hash and time of the last sneck results sent.
- `trivy.json` :: The last Trivy scan of the host.
- `trivy-oslvms.json` :: The last Trivy scans of system container roots.
- `trivy-images.json` :: The last Trivy scans of the images Docker and
  Podman containers are made from.
- `trivy-image-*.tar` :: An image exported for Trivy to scan, when its
  Trivy can not scan it by its ID, removed once scanned. It is as large
  as the image, so the base dir needs room for the largest one.
- `signed_jobs.json` :: The IDs of signed jobs already run, kept until
  their window ends, so they cannot be replayed.
- `keyring.json` :: The keys from the last keyring_update job.
- `cron_runs.json` :: When each signed cron last ran here, and the job
  it ran.
- `template_runs.json` :: When each signed template last ran here, and
  the job it ran.

## agent.json

All but the keys and names may be edited by hand while the agent is
stopped. Settings left out use their defaults.

```
{
   "endpoint" : "https://dn.example.org:5443",
   "slug" : "www",
   "group" : "web",
   "instance" : "web-01",
   "api_key" : "...",
   "ca_file" : "/usr/local/etc/ssl/dn-ca.pem",
   "job_types" : [ "inventory", "sneck_fetch", "api_key_update", "shell" ],
   "allowed_signers" : "/usr/local/etc/dangernoodle/allowed_signers",
   "stream" : false
}
```

### Connection

- `endpoint` :: The endpoint URL.
- `slug`, `group`, `instance` :: The names of this instance. Updated by
  the agent when the server moves it.
- `api_key` :: The API key.
- `api_key_new` :: A new key from an api_key_update task that the
  endpoint has not confirmed yet. See [Tasks](tasks.md#api-key-changes).
- `allow_http` :: If true, an http endpoint is allowed.
- `ca_file` :: CA file for verifying the endpoint. Default is the
  system's CAs.
- `tls_insecure` :: If true, the endpoint's TLS cert is not verified.
- `hostname` :: Hostname to report. Default is the system hostname.

### Base Dir

- `base_dir_mode` :: The base dir's mode, set each time the agent
  starts. The owner must have rwx, and the group and others may not
  write. Only the dir changes. What is in it keeps its own mode, so this
  mostly matters for reaching `cmdb/`. Default is `0700`.
- `base_dir_group` :: The base dir's group, a name or GID, set each time
  the agent starts. Default is the group the agent runs as.

### Tasks

- `job_types` :: The only job types to run. Unset runs every type. See
  [Tasks](tasks.md#limiting-job-types).
- `ansible_playbook` :: The `ansible-playbook` command, a name to find
  in PATH or a full path. Default is `ansible-playbook`.
- `stream` :: If false, output is never streamed, even for jobs asking
  for it. Use this behind proxies that block WebSockets. Default is true.
- `file_paths` :: Globs of the only paths `files_deploy` tasks may write
  or delete, such as `[ "/usr/local/etc/nginx/**", "/etc/motd" ]`. The
  files under them are reported as `managed_files` too. Default is none,
  refusing every file. See [Files Jobs](files.md#where-it-may-write).
- `file_checks` :: If true, `files_deploy` tasks may run a file's check
  command before putting it in place. Otherwise files with one are
  refused. Default is false. See [Files Jobs](files.md#checks).

### CMDB

- `cmdb_dir` :: Where the instance's CMDB config is kept, `cmdb.json`,
  `cmdb.yaml`, `cmdb.toml`, and `cmdb.sh`, plus `cmdb_meta.json`, for
  checks and scripts on the host. Default is `$base_dir/cmdb`.
- `cmdb_group` :: The group its files are owned by, a name or GID.
  Default is the group the agent runs as.
- `cmdb_mode` :: The mode of its files. The group and others may not
  write. The dir gets the same, with search where read is, but only
  `$base_dir/cmdb` or a `cmdb_dir` the agent makes, never one that was
  there, such as `/usr/local/etc`. Default is `0640`.
- `cmdb_pull` :: If true, the agent sends the revision it has with each
  poll and fetches the config when the server has another, so it picks
  up a new one on the first poll after a sync, and the server makes it
  no `cmdb_push` jobs. If false, it waits for `cmdb_push` jobs. Also off
  when `job_types`, or with signing enforced `unsigned_job_types`, leave
  out `cmdb_push`. Default is true.

### Inventory

- `inventory` :: If false, inventory is not pushed. Inventory jobs still
  work. Default is true.
- `inventory_interval` :: Seconds between collecting. Default is 21600,
  6 hours. One that could not be sent is tried again every 5 minutes,
  without collecting it again, until it goes or the next is collected.
- `inventory_resend` :: Seconds after which it is sent even if
  unchanged. Default is 86400, a day.
- `inventory_skip` :: Array of the paths of System::InvAndConf not to
  report, for the host or its jails and containers. A path is a area,
  such as `packages`, or a part of one, such as `host.fru` or
  `network.arp`. Each area's docs list its parts. Default is none.
- `inventory_oslvms` :: Array of the paths also reported from inside
  jails and containers, such as `users`, `services`, or
  `network.listening`, or empty for none. Each is a command run in every
  jail or container for every part. Default is
  `["packages", "storage.mounts", "locale"]`.
- `inventory_options` :: Hash of areas to hashes of their options, those
  of a part under its key, for the host and inside jails and containers
  alike. Each area's docs say what it takes. Default is none.

```json
"inventory_skip":    ["host.fru", "network.arp"],
"inventory_oslvms":  ["packages", "storage.mounts", "locale", "users"],
"inventory_options": {
  "storage":  { "zfs": { "ignore": ["zroot/iocage/**"] } },
  "kernel":   { "sysctls": { "globs": ["net.inet.tcp.*", "vm.**"] } },
  "services": { "vars_hide": ["*pass*", "*secret*"] }
}
```

- `inventory_areas` :: If false, the areas of other distros installed,
  such as a System-InvAndConf-Poudriere, are not reported. See
  [Inventory](inventory.md#areas-from-other-distros). Default is true.
- `inventory_unit_drift` :: If false, the drift of the config units of
  areas from other distros is not worked out. See
  [Config Units](config-units.md#drift). Default is true.
- `inventory_ssh_host_keys` :: If false, the SSH host key fingerprints
  are not reported. Default is true.
- `inventory_trust` :: If false, the keys trusted for signed jobs, from
  `allowed_signers` and the keyring, and the agent's own settings are
  not reported. Default is true.
- `vuln_unfixed` :: If true, Debian and Arch vulnerabilities without a
  fix out are reported too. There are many. Default is false.
- `trivy` :: `auto` to run Trivy if it is installed, or `false` to never
  run it. Default is `auto`. See
  [Packages and Vulnerabilities](inventory/packages.md#trivy).
- `trivy_os` :: If true, Trivy checks OS packages everywhere too, not
  just where there is no native tool, merged with the native findings
  by CVE. Default is false.
- `trivy_interval` :: Seconds between scans. Default is 86400, a day.
- `trivy_timeout` :: Seconds a scan may take before it is killed.
  Default is 1800.
- `trivy_skip_dirs` :: Dirs not to scan. Default is `/proc`, `/sys`,
  `/dev`, `/run`, `/tmp`, and `/var/tmp`.
- `trivy_server` :: URL of a `trivy server` to use, so this machine needs
  no vulnerability database of its own. Default is unset.
- `trivy_db_repository` :: A mirror to download Trivy's vulnerability
  database from. Default is unset, using Trivy's own.

#### Settings that are gone

These were each a setting of their own. With one still set, the agent
does not collect inventory, and logs what to set instead.

- `inventory_areas_skip` :: Add the keys of the areas to `inventory_skip`.
- `inventory_arp` :: Add `network.arp` to `inventory_skip`.
- `inventory_audit` :: Add `audit` to `inventory_skip`.
- `inventory_bmc` :: Add `bmc` to `inventory_skip`.
- `inventory_boot` :: Add `boot` to `inventory_skip`.
- `inventory_bridge_fdb` :: Add `network.bridge_fdb` to `inventory_skip`.
- `inventory_bridge_fdb_skip` :: Set skip of bridge_fdb of network in `inventory_options`.
- `inventory_certificate_paths` :: Set paths of certificates of tls in `inventory_options`.
- `inventory_certificates` :: Add `tls.certificates` to `inventory_skip`.
- `inventory_dhcp_server` :: Add `network.dhcp_server` to `inventory_skip`.
- `inventory_exposure` :: Add `packages.running` to `inventory_skip`.
- `inventory_exposure_libraries` :: Set libraries of running of packages in `inventory_options`.
- `inventory_exposure_oslvms` :: List what is collected inside OSLVMs in `inventory_oslvms`, without `packages.running`.
- `inventory_firmware` :: Add `firmware` to `inventory_skip`.
- `inventory_fru` :: Add `host.fru` to `inventory_skip`.
- `inventory_kernel` :: Add `kernel` to `inventory_skip`.
- `inventory_language_modules` :: Add `packages.language_modules` to `inventory_skip`.
- `inventory_listening` :: Add `network.listening` to `inventory_skip`.
- `inventory_locale` :: Add `locale` to `inventory_skip`.
- `inventory_locales` :: Add `locale.available` to `inventory_skip`.
- `inventory_logging` :: Add `logging` to `inventory_skip`.
- `inventory_mounts` :: Add `storage.mounts` to `inventory_skip`.
- `inventory_oslvm_listening` :: Add `network.listening` to `inventory_oslvms`.
- `inventory_oslvm_services` :: Add `services` to `inventory_oslvms`.
- `inventory_oslvm_users` :: Add `users` to `inventory_oslvms`.
- `inventory_packages` :: Add `packages` to `inventory_skip`.
- `inventory_resolver` :: Add `network.resolver` to `inventory_skip`.
- `inventory_resource_limits` :: Add `services.resource_limits` to `inventory_skip`.
- `inventory_service_vars` :: Set vars of services in `inventory_options`.
- `inventory_service_vars_hide` :: Set vars_hide of services in `inventory_options`.
- `inventory_services` :: Add `services` to `inventory_skip`.
- `inventory_shares` :: Add `shares` to `inventory_skip`.
- `inventory_stale` :: Add `services.stale_processes` to `inventory_skip`.
- `inventory_stale_ignore` :: Set ignore of stale_processes of services in `inventory_options`.
- `inventory_sysctl` :: Set globs of sysctls of kernel in `inventory_options`.
- `inventory_time` :: Add `time` to `inventory_skip`.
- `inventory_ups` :: Add `power` to `inventory_skip`.
- `inventory_users` :: Add `users` to `inventory_skip`.
- `inventory_wireless` :: Add `network.wireless` to `inventory_skip`.
- `inventory_wireless_seen` :: Set seen of wireless of network in `inventory_options`.
- `inventory_zfs` :: Add `storage.zfs` to `inventory_skip`.
- `inventory_zfs_ignore` :: Set ignore of zfs of storage in `inventory_options`.

### Sneck

- `sneck` :: If false, sneck results are not pushed. sneck_fetch jobs
  still work. Default is true.
- `sneck_cache` :: The sneck cache. Default is `/var/cache/sneck.cache`.
- `sneck_interval` :: Seconds between looking at the cache. Default is
  300.
- `sneck_resend` :: Seconds after which it is sent even if unchanged.
  Default is 86400.
- `sneck_stale` :: Seconds since the cache was last modified after which
  it is not sent. Default is 3600.

### Signing

- `allowed_signers` :: An OpenSSH allowed signers file. If set, jobs must
  be signed. Default is unset.
- `required_signatures` :: How many different principals must have
  signed a job. Default is 1.
- `unsigned_job_types` :: Job types run without a signature. Default is
  `["inventory", "sneck_fetch", "cmdb_push"]`.
- `signing_name` :: The full name signed jobs must target, saved on the
  first move while `allowed_signers` is set.

See [Signing](signing.md) for all four.

## Environment

- `DANGERNOODLE_AGENT_BASE_DIR` :: The base dir.
- `DANGERNOODLE_REGISTRATION_KEY` :: The registration key for
  `register`.
- `DANGERNOODLE_API_KEY` :: The API key for `register`.
