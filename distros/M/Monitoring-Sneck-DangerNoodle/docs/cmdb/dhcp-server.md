# DHCP Servers From the CMDB

A system's `dhcp_server` var says which scopes and reservations the
instance's Kea or dnsmasq hands out. `dhcp_server_config` jobs apply it
and `cmdb drift` checks it. On the agent side, see the agent's
[DHCP Server Jobs](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle-Agent/blob/main/docs/dhcp-server.md).

```json
{ "dhcp_server": {
    "daemon": "kea",
    "scopes": {
      "192.0.2.0/24": { "ranges": [ "192.0.2.100-192.0.2.200" ], "routers": [ "192.0.2.1" ],
                        "dns_servers": [ "192.0.2.53" ], "domain": "example.com", "lease_time": 3600,
                        "interface": "eth1" },
      "2001:db8::/64": { "ranges": [ "2001:db8::100-2001:db8::1ff" ], "interface": "eth1" } },
    "reservations": {
      "printer": { "mac": "52:54:00:12:34:56", "ip": "192.0.2.5" },
      "nas": { "client_id": "00:01:00:01:2a:3b:4c:5d:52:54:00:aa:bb:cc", "ip": "2001:db8::5" } } } }
```

- `daemon` :: `kea` or `dnsmasq`. Required.
- `scopes` :: Subnets as CIDR, in their usual form with the host bits
  zeroed, such as `192.0.2.0/24`, up to 1024, each with:
  - `ranges` :: The dynamic ranges as `first-last`, in the subnet, not
    overlapping. Left out for a scope of only reservations.
  - `routers` :: IPv4 only, as IPv6 routers send RAs.
  - `dns_servers` :: Addresses of the scope's family.
  - `domain` :: The domain name, or for IPv6 the domain searched.
  - `lease_time`, `max_lease_time` :: Seconds, from 120 to a year.
    If not given, the daemon's default is used.
  - `interface` :: The interface it is served on.

  Scopes may not overlap. dnsmasq takes neither `max_lease_time` nor
  `interface`, as it picks a scope by the subnet of the interface a
  request comes in on.
- `reservations` :: Host names, a single label, up to 20000, each with
  a `ip` in one of the scopes and a `mac` or `client_id`, the client ID
  or DUID as hex bytes split by `:`. Addresses, MACs, and client IDs may
  each only be reserved once.

A var that is not valid is listed by `cmdb sync` as `invalid
dhcp_server`. For IPv6 clients not behind a relay, Kea needs the
`interface` to pick the scope.

## Where It Goes

What is set up goes in DangerNoodle's own files next to the main
config. They hold everything it manages, so a scope or reservation left
out is removed. The main config is only edited once, to pull them in.

| Daemon | Files | Main config gets | Check | Then |
|---|---|---|---|---|
| Kea | `dangernoodle-subnet4.json`, `dangernoodle-subnet6.json` | `"subnet4": <?include ...?>` | `kea-dhcp4 -t`, `kea-dhcp6 -t` | SIGHUP |
| dnsmasq | `dnsmasq-dangernoodle.conf`, `dnsmasq-dangernoodle.hosts` | `conf-file=...` | `dnsmasq --test` | restart, or SIGHUP for only reservations |

If the check or restart fails, the files are put back as they were.
These are refused, failing the task but still doing the rest:

- A daemon whose main config is not there, or that is not installed.
- Kea:
  - A main config whose `subnet4` already lists subnets, or that has a
    `config-control` config backend.
  - A scope overlapping a subnet of a shared network, or on a interface
    `interfaces-config` does not listen on.
  - A reservation with the address or identifier of a global one.
- dnsmasq, a scope overlapping a `dhcp-range`, or a reservation with the
  address, MAC, or client ID of a `dhcp-host`, elsewhere in its config.
  Debian's `/etc/dnsmasq.d` is read too.
- A reservation in a scope that was refused.

Each Kea subnet gets an `id` worked out from its subnet, so it stays the
same as others come and go, keeping its leases tied to it. With Kea's
`high-availability` hook, give both peers the same var, such as in a
role's file. Libvirt's dnsmasq instances are left alone.

## Setting It Up

```
dangernoodle job create -t dhcp_server_config -g dhcp --simulate
dangernoodle job create -t dhcp_server_config -g dhcp
```

[Ensure Jobs](ensure.md) set it up after `services` and `shares`, so the
daemon is installed and running first. The flags every config job takes,
such as `--simulate`, and what an invalid var does, are on
[Config Jobs](config-jobs.md).

## Drift

Each scope is a `dhcp_scope` row, named by its subnet, compared with
the inventory's scopes of the daemon, only the settings the var gives,
as the daemon's defaults fill in the rest. It is `drift` when a setting
differs or the daemon does not serve the subnet. Each reservation is a
`dhcp_reservation` row, named by its host name, `drift` when its address
or identifier differs or it is not reserved. Scopes and reservations the
var does not list are not compared, as the inventory does not say which
file each came from.

## Capture

`cmdb capture` does not give the `dhcp_server` var, as the inventory can
not tell what DangerNoodle set up from what the daemon's own config has.
