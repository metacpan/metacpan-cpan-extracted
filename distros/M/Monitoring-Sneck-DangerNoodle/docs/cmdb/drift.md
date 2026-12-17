# Drift and Coverage

## Drift

`cmdb drift` compares what each system wants with its instance's
inventory, without running anything. It takes the
[instance filter](../concepts.md#the-instance-filter), and
`--drift-only` leaves out the rows that are ok.

```
dangernoodle cmdb drift -g web
dangernoodle cmdb drift -s www --drift-only
dangernoodle cmdb drift -O freebsd --iwhere 'services=name=nginx'
```

Each row has the instance, a `kind` saying what it compares, the
`name` of the thing, what is `wanted`, what the instance `has`, a
status, and why.

- `ok` :: As wanted.
- `drift` :: Not as wanted, the reason saying how, such as
  `not running` or `mtu 1500 not 9000`.
- `unknown` :: Cannot be told. The var is not valid, the inventory the
  row is judged on was not reported (such as with the agent's
  `bmc` in `inventory_skip` or `ipmitool` missing), or the agent is too old
  to report it. An invalid var gives a single `unknown` row saying why.
  So does a var whose inventory the instance's last report skipped, as
  the rows left are from an earlier report, with the agent's error if
  it gave one. `inventory health` lists those errors across the fleet.
- `pending` :: A kernel param set for the next boot but not booted
  with yet.

| Var | Kinds |
|---|---|
| `services` | `service`, `service_var`, `service_resource`, `jail_resource` |
| `packages` | `package` |
| `repos` | `repo` |
| `users` | `user`, `group` |
| `kernel` | `sysctl`, `module` |
| `mounts` | `mount`, `swap` |
| `zfs` | `zfs` |
| `network` | `network_interface`, `network_route`, `network_vlan`, `network_lldp` |
| `cabling` | `network_cabling` |
| `time` | `time_zone`, `time_rtc`, `time_daemon`, `time_server` |
| `boot` | `boot_param`, `boot_grub`, `boot_systemd_boot`, `boot_loader` |
| `shares` | `share_client`, `share_nfs`, `share_smb`, `share_smb_global` |
| `bmc` | `bmc_user`, `bmc_anonymous`, `bmc_cipher_suites`, `bmc_lan` |
| `logging` | `logging_remote`, `logging_journald`, `logging_rotate` |
| `dhcp_server` | `dhcp_scope`, `dhcp_reservation` |
| `locale` | `locale_default`, `locale_available` |
| `areas` | `area_field` |
| `files` | `file` |

Each var's page says under Drift how its rows are computed, and what
makes them `unknown`. Things inside jails are named `jail/NAME|thing`.

## What Uses It

- `--drifted` :: On a config job, targets only the instances whose
  drift for the vars it sets up is not all ok, unknown counting as not
  ok, so fixing drift leaves alone the hosts that need nothing. See
  [Targeting](../jobs.md#targeting).
- Verifying :: A config task that ends ok is checked against the
  inventory its agent sends right after, and `--verify-gate` makes a
  task that still drifts a failure, halting a rollout. See
  [Verifying](../rollouts.md#verifying).
- Previewing :: `cmdb sync --dry-run` works out drift under the old and
  the new vars, to say what a change would do. See
  [Previewing a Change](sync.md#previewing-a-change).
- Evidence :: An [evidence document](../evidence.md) carries each
  instance's drift rows.

## Coverage

`cmdb coverage` shows how far the CMDB speaks for each instance, then
the same for the fleet:

- Vars :: The share of the vars DangerNoodle sets up that its system
  has, those an ensure job does plus `network`.
- Rows ok :: The share of its drift rows that are ok, a kernel param
  waiting on a reboot counting as ok.
- Last ensure :: How long since an [ensure](ensure.md) task last ended
  ok on it.

`instance list --not-ensured 7d` lists those not ensured in that long,
never ensured ones included.

```
dangernoodle cmdb coverage -g web
dangernoodle instance list --not-ensured 7d
```

A host with every var, every row ok, and a recent ensure is as the
CMDB says. One with a fifth of the vars is mostly unmanaged, however
ok its rows are.

## Permissions

Drift and coverage need `cmdb.list` and `inventory.list`, and show
only the instances both cover.
