# DHCP Server Jobs

`dhcp_server_config` tasks set up the scopes and reservations of the
host's Kea or dnsmasq, as the `dhcp_server` var of the instance's CMDB
system says, which the server hands out as `config.json`. The work
is done by
[System::InvAndConf::Network::Config::DHCPServer](https://github.com/VVelox/System-InvAndConf).

## The Config

```json
{ "daemon": "kea",
  "scopes": {
    "192.0.2.0/24": { "ranges": [ "192.0.2.100-192.0.2.200" ], "routers": [ "192.0.2.1" ],
                      "dns_servers": [ "192.0.2.53" ], "domain": "example.com", "lease_time": 3600,
                      "interface": "eth1" },
    "2001:db8::/64": { "ranges": [ "2001:db8::100-2001:db8::1ff" ], "interface": "eth1" } },
  "reservations": {
    "printer": { "mac": "52:54:00:12:34:56", "ip": "192.0.2.5" },
    "nas": { "client_id": "00:01:00:01:2a:3b:4c:5d:52:54:00:aa:bb:cc", "ip": "2001:db8::5" } } }
```

- daemon :: `kea` or `dnsmasq`.
- scopes :: Subnets as CIDR, host bits 0, each with `ranges`, as
  `first-last`, `routers`, IPv4 only, `dns_servers`, `domain`, the
  search domain for IPv6, `lease_time` and `max_lease_time`, in
  seconds, and `interface`. Kea only takes `max_lease_time` and
  `interface`. A scope with no ranges only hands out reservations.
- reservations :: Host names, each with a `ip` in one of the scopes and
  a `mac` or `client_id`, the client ID or DUID as hex bytes split by
  `:`.

See the server's
[DHCP Servers From the CMDB](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle/blob/main/docs/cmdb/dhcp-server.md)
for more.

## What Is Done

What is set up goes in files of DangerNoodle's own, which hold all it
manages, so a scope or reservation left out of the config is removed.
The main config is only edited once, to pull them in.

| Daemon | Files | Main config gets | Check | Then |
|---|---|---|---|---|
| Kea | `dangernoodle-subnet4.json`, `dangernoodle-subnet6.json` | `"subnet4": <?include ...?>` | `kea-dhcp4 -t`, `kea-dhcp6 -t` | SIGHUP |
| dnsmasq | `dnsmasq-dangernoodle.conf`, `dnsmasq-dangernoodle.hosts` | `conf-file=...` | `dnsmasq --test` | restart, or SIGHUP for only reservations |

The files are next to `kea-dhcp4.conf` or `dnsmasq.conf`, so under
`/usr/local/etc` on FreeBSD. If the check or restart fails, the files
are put back as they were. A daemon not running is not reloaded, its
config taking effect when it starts.

These are refused, failing the task, the rest still being done:

- A daemon whose main config is not there, or that is not installed.
- Kea, a main config whose `subnet4` already lists subnets, or that uses
  a `config-control` config backend, a scope overlapping a subnet of a
  shared network, or on a interface `interfaces-config` does not
  listen on, and a reservation with the address or identifier of a
  global one.
- dnsmasq, a scope overlapping a `dhcp-range`, or a reservation with the
  address, MAC, or client ID of a `dhcp-host`, elsewhere in its config,
  and a scope giving `interface` or `max_lease_time`.
- A reservation in a scope that was refused.

Each Kea subnet gets an `id` worked out from its subnet, so it stays the
same as others come and go, keeping its leases tied to it. With Kea's
`high-availability` hook, both peers need the same config. Libvirt's
dnsmasq instances are left alone.

A dry run lists what would be written and run. The agent pushes its
inventory after.
