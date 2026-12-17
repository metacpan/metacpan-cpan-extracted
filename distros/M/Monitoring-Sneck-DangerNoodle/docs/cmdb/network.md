# Network From the CMDB

A system's `network` var says how the instance's interfaces, addresses,
and routes should be set up. `network_config` jobs apply it and
`cmdb drift` checks it. Only the host is set up, not its jails or
containers, and only the interfaces named are touched. The var's `lldp`
part, and the `cabling` var, are on [LLDP and Cabling](lldp.md). On
the agent side, see the agent's
[Network Jobs](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle-Agent/blob/main/docs/network.md).

```json
{ "network": {
    "interfaces": {
      "bond0":     { "kind": "bond", "members": [ "eth0", "eth1" ], "mode": "802.3ad", "mtu": 9000,
                     "addresses": [ "192.0.2.10/24", "2001:db8::10/64" ],
                     "gateway": "192.0.2.1", "gateway6": "2001:db8::1" },
      "bond0.100": { "kind": "vlan", "parent": "bond0", "vlan_id": 100, "addresses": [ "198.51.100.10/24" ] },
      "eth0":      { "description": "uplink to core", "arp": false },
      "br0":       { "kind": "bridge", "members": [ "bond0.100" ], "stp": true },
      "eth2":      { "dhcp": true },
      "old0":      { "state": "absent" } },
    "routes": [ { "destination": "203.0.113.0/24", "gateway": "192.0.2.254" } ] } }
```

## Interfaces

`interfaces` maps interface names to how each should be.

- `kind` :: `physical`, the default, `bond`, `vlan`, or `bridge`. On
  FreeBSD a bond is a lagg and must be named `laggN`, a vlan
  `PARENT.ID`, and a bridge `bridgeN`.
- `state` :: `present`, the default, or `absent`, removing a bond,
  vlan, or bridge, or clearing a physical interface's config.
- `addresses` :: Addresses with prefix lengths, both families.
- `dhcp` :: Get an IPv4 address by DHCP. Not with IPv4 addresses.
- `gateway`, `gateway6` :: The default router of each family.
- `mtu` :: 68 to 65535.
- `members` :: For a bond or bridge, the interfaces in it.
- `mode` :: For a bond, `802.3ad`, `active-backup`, `balance-rr`,
  `balance-xor`, `broadcast`, `balance-tlb`, or `balance-alb`, or the
  lagg names `lacp`, `failover`, `roundrobin`, `loadbalance`, and
  `broadcast`. Default `802.3ad`. `balance-tlb` and `balance-alb` have
  no lagg equal.
- `parent`, `vlan_id` :: For a vlan.
- `stp` :: For a bridge, run spanning tree.
- `description` :: What it is for, up to 64 characters of letters,
  digits, spaces, and `_.,:/+@-`, the interface description on FreeBSD
  and the alias on Linux.
- `arp` :: `false` turns ARP off on the interface, `-arp` on FreeBSD
  and `NOARP` on Linux, for a link where it is unwanted, such as a
  point-to-point or sniffing one. `true` turns it back on. If not
  given, it is left alone.
- `link` :: What ethtool sets, for physical interfaces only. See
  [Link Settings](#link-settings).

A system whose var names a bond mode lagg cannot do, or breaks the
FreeBSD naming, fails that interface and the task before anything is
changed.

## Routes

`routes` is a list of static routes, each with `destination` as CIDR,
`gateway`, and optionally `interface` and `metric`. One without an
interface goes out the one whose address covers its gateway.

## Link Settings

```json
{ "network": { "interfaces": {
    "eth0": { "link": { "speed": 1000, "duplex": "full", "autoneg": false, "wol": "g",
                        "offloads": { "tso": "off", "generic-receive-offload": "off" },
                        "rings": { "rx": 4096, "tx": 4096 }, "channels": { "combined": 8 },
                        "coalesce": { "rx-usecs": 50, "adaptive-rx": "off" },
                        "pause": { "rx": "on", "tx": "off" } } } } } }
```

- `speed` :: In Mbps.
- `duplex` :: `half` or `full`.
- `autoneg` :: Whether to negotiate speed and duplex.
- `wol` :: The wake-on letters such as `g`, or `d` for off.
- `offloads` :: Feature names as `ethtool -k` has them, or FreeBSD's
  such as `tso4`, to `on` or `off`.
- `rings` :: `rx`, `tx`, `rx_mini`, and `rx_jumbo`.
- `channels` :: `rx`, `tx`, `other`, and `combined`.
- `coalesce` :: The `ethtool -c` names such as `rx-usecs`, plus
  `adaptive-rx` and `adaptive-tx`.
- `pause` :: `rx`, `tx`, and `autoneg`.
- `priv_flags` :: The driver's private flags as
  `ethtool --show-priv-flags` names them, case and all, or on FreeBSD
  `fw_lldp` for ixl and `fw_lldp_agent` for ice. A private flag the
  interface does not have fails the job. The firmware LLDP agent those
  flags control has its own setting under `lldp`, see
  [LLDP and Cabling](lldp.md#lldp), so it need not be named here.

Switches take `true`, `false`, `on`, `off`, `yes`, or `no`. Anything
left out is left as it is. `link` is refused on a bond, vlan, or
bridge without failing the task, as those have no link to set, and is
checked only for being well formed. A speed or offload the card cannot
do fails that step on the host, see the `link_settings` inventory for
what it reports.

## Where It Goes

- FreeBSD :: The `ifconfig_`, `cloned_interfaces`, `vlans_`,
  `defaultrouter`, and `static_routes` vars of `/etc/rc.conf`, other
  lines left alone, then `service netif restart` for what changed,
  members first, and `service routing restart`. Words in an
  `ifconfig_` line that the config does not cover, such as `wlan` or
  `wpa`, are kept. `description`, `-arp`, `media` and `mediaopt` for
  the speed and duplex, `wol_magic`, and the offload flags such as
  `-tso4` go in the same line. Rings, channels, coalescing, and pause
  cannot be set through rc.conf and are noted as such without failing.
- Linux with netplan :: One file DangerNoodle owns,
  `/etc/netplan/60-dangernoodle.yaml`, then `netplan generate` as a
  check and `netplan apply`. An interface meant to be only here must
  not be in the other netplan files too.
- Linux with NetworkManager :: A connection named `dangernoodle-NAME` per
  interface, added or changed with `nmcli` and brought up. The
  connections' keyfiles are what a rollback puts back.
- Linux with ifupdown, Debian's default :: One file DangerNoodle owns,
  `/etc/network/interfaces.d/dangernoodle`, sourced from
  `/etc/network/interfaces`, then `ifdown` and `ifup` for what changed.
  An interface the config names that the installer set up in the main
  file, as the primary one usually is, is taken over. Its stanzas are
  removed from there, so it is set up in one place, and it is restarted
  on that first run. Both files are put back on a rollback. An
  interface set up in another `interfaces.d` file is refused, as that
  file is someone else's.

The first of netplan, NetworkManager, and ifupdown found is used, so a
host with netplan rendering to NetworkManager goes through netplan.

On Linux, whichever of those is used, `description` and `link` go in a
systemd link file per interface,
`/etc/systemd/network/50-dangernoodle-NAME.link`, applied with
`udevadm trigger` and again at every boot, so they hold. A setting the
link file has no key for, such as a less common offload, is set with
`ethtool` now only and noted. Without systemd, everything is set with
`ethtool` and `ip link set ... alias` now only, and noted as not kept.
`arp` is set with `ip link set ... arp` now, and kept with an `up`
line under ifupdown, a networkd drop-in under netplan, and a
dispatcher script, `/etc/NetworkManager/dispatcher.d/50-dangernoodle`,
under NetworkManager. A rollback puts the link file back, reapplies
it, and puts ARP back as it was.

The work is done by
[System::InvAndConf::Network](https://github.com/VVelox/System-InvAndConf).

## Setting It Up

```
dangernoodle job create -t network_config -g web --simulate
dangernoodle job create -t network_config -g web --confirm 120
dangernoodle job create -t network_config -i kvm-01 --confirm 120 --dry-run
dangernoodle job create -t network_config -g web --confirm 300 --spread-by switch
```

This is the riskiest push there is, as a bad address cuts the host
off, so it is different from the other [config jobs](config-jobs.md)
in four ways.

- `--confirm` is required :: A `network_config` job, or a `multi` job
  with one as a step, is refused without a confirm window, unless it is
  `--simulate`. The agent copies the files it will change before it
  starts, and if it cannot reach the endpoint again within the window,
  puts them back and reapplies them, `service netif restart` or
  `netplan apply`, so the host comes back. See the agent's
  [Confirm or Roll Back](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle-Agent/blob/main/docs/confirm.md).
- The management interface :: The task says in its output when it
  touches the interface the agent reaches the endpoint over, directly
  or through a member or parent. Reaching the endpoint again only
  proves the agent can get out, so a change that leaves inbound SSH
  broken but outbound HTTPS working still confirms.
- Dependents :: Dry runs and the create say which instances depend on
  each target, see [Blast Radius](../instances.md#blast-radius).
- Not in ensure :: An [ensure job](ensure.md) never sets `network` up.
  It is pushed on its own, with the confirm window and a rollout of its
  own, and `--spread-by switch` keeps hosts behind one switch out of
  the same stage, see [Spreading](../rollouts.md#spreading).

## Drift

Each interface named is a `network_interface` row, `ok`, `drift`, or
`unknown`, with the reason, such as
`mtu 1500 not 9000, missing 192.0.2.11/24`,
and each route a `network_route` row. An interface wanted absent that
is still there is drift, as is one wanted that is not. A DHCP
interface's IPv4 addresses are not checked, and the gateways are
checked against the default routes in the inventory. `description` and
`arp` are checked against the interface, and `link` against the
`link_settings` inventory, such as `speed 100 not 1000` or
`offload tso off not on`. A link setting the inventory does not have is
not held against it, as not every driver reports every one. An
instance whose inventory has no interfaces gives `unknown` rows.

VLAN interfaces are also checked against the VLANs the switch says the
port carries, and interfaces in `cabling` against the neighbor heard,
see [LLDP and Cabling](lldp.md#drift).
