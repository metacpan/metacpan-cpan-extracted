# BMC From the CMDB

A system's `bmc` var says how the instance's BMC should be set up.
`bmc_config` jobs apply it and `cmdb drift` checks it. The agent sets
it up in band, via the IPMI device and ipmitool, so no BMC login is
needed. On the agent side, see the agent's
[BMC Jobs](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle-Agent/blob/main/docs/bmc.md).

```json
{ "bmc": {
    "users": {
      "ADMIN": { "state": "disabled" },
      "ops":   { "privilege": "administrator", "password_secret": "bmc_ops", "channels": [ 1 ] } },
    "anonymous": "disabled",
    "cipher_suite_privileges": { "1": "XaaaXXaaaXXaaXX" },
    "lan": { "1": { "ip_source": "static", "ip": "192.0.2.10", "netmask": "255.255.255.0",
                    "gateway": "192.0.2.1", "vlan_id": 40 } } } }
```

- `users` :: User names to:
  - `state` :: `enabled`, the default, or `disabled`.
  - `privilege` :: `callback`, `user`, `operator`, `administrator`, or
    `no_access`, on each of its channels. Left alone if not given.
  - `password_secret` :: The [secret](../secrets.md) holding its
    password, set only when it differs. Needed for a user not there yet,
    which goes in the lowest empty slot.
  - `channels` :: The LAN channels its privilege is set on. Default is
    every LAN channel.
- `anonymous` :: `disabled`, to disable user 1, the anonymous user, and
  take its access away.
- `cipher_suite_privileges` :: LAN channels to their
  `Cipher Suite Priv Max` string, as `ipmitool lan print` shows it,
  such as to turn off cipher 0, which needs no password.
- `lan` :: LAN channels to `ip_source` (`static` or `dhcp`), `ip`,
  `netmask`, and `gateway` (for static), and `vlan_id` (null for none).

Users and parts left out are left alone. IPMI users cannot be deleted,
so there is no `absent`, only `disabled`. Passwords are 1 to 20
characters, without whitespace, quotes, or `#`, and are never put on a
command line on the host, but in a mode 0600 temp file run via
`ipmitool exec`. The users and cipher suites are usually the slug's,
so they go in `default.yaml`, while the `lan` part is a host's own and
goes in the host's file. The munger can leave the var off hosts
without a BMC, see [Conditional Vars](vars.md#conditional-vars).

## Setting It Up

```
dangernoodle job create -t bmc_config -g db --simulate
dangernoodle job create -t bmc_config -g db
dangernoodle job create -t bmc_config -i db-01 --allow-bmc-network
```

In order: naming new users, passwords, enabling, privileges,
disabling, the anonymous user, cipher suites, then LAN settings, so a
new administrator is ready before the old one is taken away, and the
network is last. A step failing does not stop the rest, but fails the
task.

- `--allow-bmc-network` :: Needed to change LAN settings, as a wrong
  one cuts off remote access to the BMC. In band access is kept, so it
  can be put right from the host. Without it, the LAN changes are
  refused and fail the task, but users and cipher suites are still set
  up.
- `--force` :: Allows leaving no enabled user with `administrator` on a
  LAN channel.

An instance whose system names a `password_secret` also needs
`secret.use`. The passwords its secrets hold reach the agent as
`bmc_passwords.json`, separate from the config, and are pinned like
it when signed. The flags every config job takes, such as
`--simulate`, and what an invalid var does, are on
[Config Jobs](config-jobs.md).

## Drift

Each user the `bmc` var gives is compared with the BMC users in the
inventory, by whether it is there, enabled, and its privilege on each
channel. The anonymous user, cipher suites, and LAN settings are
compared too. Passwords cannot be read, so they are not compared.
Without a BMC in the inventory, every row is `unknown`.

## Capture

`cmdb capture` gives the users' state and privilege, the anonymous user
if off, cipher suites, and LAN settings. Never passwords. See
[Capture](capture.md).
