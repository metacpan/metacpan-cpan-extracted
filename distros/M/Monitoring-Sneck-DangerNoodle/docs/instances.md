# Instances

Every agent is an instance, named `$slug:$group:$instance`. This is
what the server keeps of each one and what can be done to it. Names,
groups, patterns, and the filter most commands take are in
[Concepts](concepts.md).

## Online, Offline, and Never

An instance is online while it polls within `offline_after` seconds, 600
by default, offline once it stops, and `never` if it registered but has
never polled. Agents keep polling while they run tasks, so a long task
does not make an instance offline. `last_seen` in `instance list` says
how long ago it last polled.

Tasks for offline instances wait until the agent comes back, or the
pickup timeout passes. `--skip-offline` on a job leaves them out
instead.

## Instance Fields

`instance list` has a column for each of these. The extra fields named
under some of them are only in `instance show`.

- `status`, `last_seen` :: Online, offline, or never, and how long ago
  it last polled. See [above](#online-offline-and-never).
- `group_names` :: Its secondary groups.
- `hostname`, `agent_version` :: What the agent sent on its last poll.
- `os`, `distro`, `distro_version` :: From the inventory, with
  `os_release` and `kernel` in `show`. See
  [The OS, Release, and Kernel](inventory.md#the-os-release-and-kernel).
- `runs_on` :: The instance it runs on, if it is a VM or jail of one,
  with `host_kind`, `host_guest_name`, and a host's `guests` in `show`.
  See [Where Things Run](#where-things-run).
- `paused` :: With `pause_reason` and `paused_until` in `show`. See
  [Pausing](#pausing).
- `reboot_required` :: Whether its inventory says it needs a reboot.
  See [Reboots Needed](inventory.md#reboots-needed).
- `signing` :: Whether its agent enforces signing, as `yes (2)`, `no`,
  or `unknown`, from `signing_enforced` and `signing_required` in
  `show`. See [Signing Enforcement](#signing-enforcement).
- `ensured` :: How long since an ensure task last ended ok on it, or
  never, from `last_ensure_ok` in `show`. See
  [Coverage](cmdb/drift.md#coverage).
- `keyring_job_id` :: The keyring its agent has, with
  `keyring_not_after` in `show`. See
  [Keyrings](signing-keys.md#keyrings).
- `api_key_mtime` :: When its API key last changed, by registering or
  an `api_key_update` job, with `api_key_pending` in `show` while a new
  one waits to be used.

`show` also adds these.

- `boot_time` :: When it last booted.
- `previous_name` :: Its old name, while a [move](#moving-instances)
  waits on the agent.
- `job_types` :: The job types the agent is limited to, if it is.
- `task_states` :: How many of its tasks are in each state.
- Neighbors :: What is on the other end of each interface by LLDP or
  CDP and which instance that is, plus the interfaces nothing is heard
  on because their firmware LLDP agent is on. See
  [LLDP and Cabling](cmdb/lldp.md).

`-j` gives every field as JSON.

## Agent Versions and Job Types

Agents send their version on every poll, so it can be listed and
filtered on via `-A`.

An agent can be limited to some job types via `job_types` in its
`agent.json`. It reports the list on each poll. Jobs of other types
leave it out, and dry runs list it as refusing. The agent refuses them
itself too, so a compromised server still cannot run commands on
agents that did not opt in. `instance show` lists the limit.

## Signing Enforcement

Agents say on each poll whether they enforce signing, that is whether
`allowed_signers` is set in their `agent.json`, and how many signatures
they need. `instance list` shows it as `signing`, `yes (2)`, `no`, or
`unknown` for agents too old to say, and `instance show` as
`signing_enforced` and `signing_required`. It is what the agent reports
of itself, not something the server checks, so it is for spotting
agents that were never set up, not for trusting the ones that were.

## Where Things Run

A host's inventory lists the VMs and jails or containers on it, and
those may be instances of their own. After each inventory, the server
matches them up. A VM is the instance whose `system_uuid` is the VM's
UUID, or that has an interface with one of its MACs. A jail or
container is the instance with its hostname and one of its IPs. The
result shows as `runs_on` in `instance list` and `instance show`, with
`host_kind`, such as `libvirt` or `jail`, and `host_guest_name`, its
name on the host, and a host's `guests` in `instance show`. When more
than one host claims an instance, it is linked to none and `host_kind`
is `ambiguous`, which `extend` counts.

A reboot, package_upgrade, kernel_config, or boot_config job on a host,
or a multi or ensure job with one as a step, says which guests go down
with it, in its dry run and when it is created. It warns but does not
refuse.

```
dangernoodle instance list -H www:kvm:kvm-01
dangernoodle job create -t reboot -i kvm-01 --dry-run
```

## Blast Radius

`instance dependents` says what else a job on an instance would hit,
going by the inventory.

- Its guests.
- Instances mounting its NFS and SMB shares, whether mounted, in fstab,
  or in a CMDB `mounts` var.
- Clients of its exports, by name or address, or by being in an
  exported network.
- The iSCSI initiators of the targets it serves, by target IQN.
- Instances cabled to it, where either has heard the other by LLDP or
  CDP, matched by MAC, name, or management address.
- Instances using it as a nameserver, time server, or gateway.

Exports to anyone or a netgroup, iSCSI targets open to any initiator,
and initiators logged in that are no instance, such as a VMware host,
are listed as such. What it listens on is listed alongside, as that is
what the rest may be using, though who does is unknown.

A reboot, package_upgrade, kernel_config, boot_config, service,
service_config, package, share_config, zfs_config, mount_config,
network_config, time_config, logging_config, or dhcp_server_config job,
or a multi or ensure job with one as a step, says the same for each target that has
dependents, in its dry run and when it is created.

`--spread-by hypervisor` on a job keeps targets on the same host out of
the same stage, and `--spread-by chassis` or `--spread-by var:NAME` do
the same by chassis serial or a CMDB var, so both halves of a pair never
go down together. See [Rollouts](rollouts.md#spreading).

```
dangernoodle instance dependents www:nas:nas-01
dangernoodle job create -t reboot -g db --spread-by var:ha_pair --dry-run
```

## Moving Instances

`instance move` changes the slug, primary group, or name of an instance.
The new slug and group must exist. Results, inventory, and job history
stay with it.

```
dangernoodle instance move www:web:web-01 www:db:db-01
```

The agent is told its new name on its next poll, and its old name keeps
working until it switches, shown as `previous_name` until then. Agents
too old to support moves never switch, so reregister those instead.

With signing enforced on an agent, the first move keeps its old name as
the one signed jobs must target, as otherwise the server could rename it
to match any signed job. See [Signing](signing.md).

## Pausing

A paused instance is left out of new jobs and cron runs, and its agent
is handed no tasks, so ones it already has wait. `-m` says why, and
`--until` resumes it on its own at a time or after an age. Agents keep
polling while paused. `--include-paused` on a job gives paused instances
tasks anyway, which wait until they are resumed.

```
dangernoodle instance pause www:db:db-01 -m 'disk swap' --until 4h
dangernoodle instance resume www:db:db-01
```

## Deleting Instances

`instance delete` removes an instance and what its agent reported: its
inventory, sneck results, and compliance results. Its tasks keep their
rows with no instance, so `job show` still counts them. Chain links
waiting on it are canceled, `chain_reason` saying its instance was
deleted, and the rest time out at pickup. Its CMDB system is left bound
to nothing, shown by `cmdb list --unmatched`. Its history stays, so
`instance history ID` still works. Its API key goes with it, so the
machine registers again to come back.

```
dangernoodle instance delete www:web:web-01
```

## Many at Once

`instance edit`, `pause`, `resume`, and `delete` take the
[instance filter](concepts.md#the-instance-filter) in place of a name,
acting on every match. They list the instances and stop unless `--yes`
is given, and `--dry-run` only lists them. Every one must be allowed by
the ACL, or nothing changes.

```
dangernoodle instance delete --not-seen 90d
dangernoodle instance delete --not-seen 90d --yes
dangernoodle instance pause -g db -m 'storage move' --until 6h --yes
```

