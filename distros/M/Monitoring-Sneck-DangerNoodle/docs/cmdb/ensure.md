# Ensure Jobs

An `ensure` job makes sure each instance is as its CMDB system says. It
runs the job type for each var its system has, in order, as steps of
one task. On the agent side, see the agent's
[Multi Tasks](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle-Agent/blob/main/docs/multi.md).

```
dangernoodle job create -t ensure -g web --simulate
dangernoodle job create -t ensure -g web --allow-remove --update-db
dangernoodle job create -t ensure -g web --order packages,services
dangernoodle job create -t ensure -g web --canary-count 1 --verify-gate
dangernoodle cron create ensure-web -c '0 3 * * *' -t ensure -g web
```

| Var | Set up by |
|---|---|
| `repos` | [repo_config](repos.md) |
| `kernel` | [kernel_config](kernel.md) |
| `zfs` | [zfs_config](zfs.md) |
| `mounts` | [mount_config](mounts.md) |
| `packages` | [package_config](packages.md) |
| `locale` | [locale_config](locale.md) |
| `users` | [user_config](users.md) |
| `files` | [files_deploy](../files.md) |
| `services` | [service_config](services.md) |
| `logging` | [logging_config](logging.md) |
| `shares` | [share_config](shares.md) |
| `dhcp_server` | [dhcp_server_config](dhcp-server.md) |
| `time` | [time_config](time.md) |
| `boot` | [boot_config](boot.md) |
| `bmc` | [bmc_config](bmc.md) |

The order is `ensure_order` in the config, by default the order above,
which puts each var after what it depends on.
A config unit of a area from another distro is set up by its key when
it is in the job's `--order`, as `ensure_order` in the config only takes
the vars the server has itself, see
[Config Jobs](config-jobs.md#units-from-other-distros).

- Repos before packages, so packages install from them.
- ZFS datasets and mounts before what is put on them.
- Files before the services that use them are started.
- Shares after services, so the NFS and Samba services are set up.
- Time after packages, so its daemon's package is there.
- Locale after packages, so a langpack the packages var installs is
  there.
- Boot settings and the BMC last, as nothing depends on them, so a
  refused change to them cannot keep the rest from being set up.

`network` is never part of an ensure. A network change must have a
confirm window and is pushed on its own, see
[Network](network.md#setting-it-up). `cabling` sets nothing up, so it
is only checked by drift.

`--order` picks the vars and their order for one job. A var the system
does not have is skipped with a note.

- `--allow-remove`, `--update-db`, `--force`, `--allow-full`,
  `--include-phased`, `--remove-home`, `--allow-move-home`,
  `--allow-daemon-change`, `--allow-boot-params`, `--allow-bmc-network`,
  `--any-var`, `--on-change` :: Handed to each type that takes them,
  with the same meaning as for a job of that type, see
  [Config Jobs](config-jobs.md#flags).
- `--on-failure` :: What a failed step does: `stop` (the default),
  `continue`, or `ignore`, as for [multi jobs](../jobs/multi.md).
- `--simulate` :: Every step is a dry run.
- `--confirm`, `--confirm-path`, `--confirm-notify` :: A confirm window
  for the whole task, see
  [Confirm or Roll Back](../jobs.md#confirm-or-roll-back). Files with
  their own `confirm` get one anyway.

Each step's output is headed by its var, and `task show` lists how each
went, as for a multi job. A task that ends ok is checked against the
inventory that follows it, and `--verify-gate` holds a rollout on one
that still drifts, see [Verifying](../rollouts.md#verifying).
`cmdb coverage` shows how long since each instance was last ensured,
and `instance list --not-ensured 7d` which have not been in that long,
see [Drift and Coverage](drift.md#coverage).

Creating one needs `job.create.ensure` plus what a job of each type in
its order needs, such as `job.create.package_config.remove` with
`--allow-remove`. Its configs differ per instance, so ensure templates
and crons cannot be signed. Agents only run it if their `job_types`
allows `ensure` and every type in its order.
