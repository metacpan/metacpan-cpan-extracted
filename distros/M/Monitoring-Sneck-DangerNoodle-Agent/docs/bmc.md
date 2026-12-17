# BMC Jobs

`bmc_config` tasks set up the host's BMC as the `bmc` var of the
instance's CMDB system says, which the server hands out as `config.json`,
with the passwords from secrets in `bmc_passwords.json`. The work is
done by [System::InvAndConf::BMC](https://github.com/VVelox/System-InvAndConf), in band via
the IPMI device and ipmitool, so no BMC login is needed, only root.

## The Config

```json
{ "users": {
    "ADMIN": { "state": "disabled" },
    "ops":   { "privilege": "administrator", "password_secret": "bmc_ops", "channels": [ 1 ] } },
  "anonymous": "disabled",
  "cipher_suite_privileges": { "1": "XaaaXXaaaXXaaXX" },
  "lan": { "1": { "ip_source": "dhcp" } } }
```

- users :: Names to their `state`, `enabled` or `disabled`, their
  `privilege` on each of their `channels`, and the secret holding their
  password. A user not there yet goes in the lowest empty slot.
- anonymous :: `disabled` disables user 1 and takes its access away.
- cipher_suite_privileges :: Each LAN channel's `Cipher Suite Priv Max`.
- lan :: Each LAN channel's IP source, address, netmask, gateway, and
  VLAN.

See the server's
[BMC From the CMDB](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle/blob/main/docs/cmdb/bmc.md)
for more.

## Passwords

Passwords are checked with `ipmitool user test`, so only set when they
differ. They are never put on a command line, where any user on the host
could see them, nor in the task's output. Each is written to a mode 0600
file in the task's own dir, run via `ipmitool exec`, and removed.

## Refused

These fail the task, the rest of it still being done:

- LAN changes, without `allow_bmc_network`, as a wrong one cuts off
  remote access. In band access is kept, so it can be put right from the
  host.
- Leaving no enabled administrator on a LAN channel, without `force`.
- A user not there yet without a password, or without a empty slot.

## Needs

- The IPMI device, `/dev/ipmi0` or the like. On FreeBSD, `ipmi(4)`
  loaded. On Linux, `ipmi_si` and `ipmi_devintf`.
- ipmitool.
- `bmc_config` in the agent's `job_types`, if it is set.
