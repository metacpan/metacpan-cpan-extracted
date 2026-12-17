# Network Jobs

`network_config` tasks set up the host's interfaces, addresses, routes,
and LLDP as the `network` var of the instance's CMDB system says, which
the server hands out as `config.json`. The work is done by
[System::InvAndConf::Network](https://github.com/VVelox/System-InvAndConf). Only the
host is set up, and only the interfaces named are touched.

## The Config

```json
{ "interfaces": {
    "bond0":     { "kind": "bond", "members": [ "eth0", "eth1" ], "mode": "802.3ad", "mtu": 9000,
                   "addresses": [ "192.0.2.10/24" ], "gateway": "192.0.2.1" },
    "bond0.100": { "kind": "vlan", "parent": "bond0", "vlan_id": 100, "addresses": [ "198.51.100.10/24" ] },
    "eth2":      { "dhcp": true },
    "eth3":      { "description": "mirror port", "arp": false, "link": { "speed": 1000, "duplex": "full", "offloads": { "tso": "off" } } } },
  "routes": [ { "destination": "203.0.113.0/24", "gateway": "192.0.2.254" } ],
  "lldp": { "interfaces": [ "eth*", "bond*", "!docker*" ], "system_name": "web-01", "cdp": true } }
```

See the server's
[Network From the CMDB](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle/blob/main/docs/cmdb/network.md)
for the config.

## What Is Done

- FreeBSD :: The `ifconfig_`, `cloned_interfaces`, `vlans_`,
  `defaultrouter`, and `static_routes` vars of `/etc/rc.conf` for the
  interfaces and routes named, other lines left alone, then
  `service netif cloneup` if anything is cloned, `service netif restart`
  for each interface whose vars changed, members first, and
  `service routing restart` if a gateway or route changed. Words in
  an `ifconfig_` line the config does not cover are kept. `description`,
  `-arp`, `media` and `mediaopt`, `wol_magic`, and the offload flags go
  in the same line. Rings, channels, coalescing, and pause cannot be set
  through rc.conf and are noted as such without failing. A bond is a
  lagg and must be named `laggN`, a vlan `PARENT.ID`, and a bridge
  `bridgeN`.
- Linux with netplan :: `/etc/netplan/60-dangernoodle.yaml` written
  whole with the interfaces named, then `netplan generate` as a check
  and `netplan apply`. An absent bond, vlan, or bridge is deleted with
  `ip link delete`.
- Linux with NetworkManager :: A connection named `dangernoodle-NAME` per
  interface, added with `nmcli connection add` or changed with
  `nmcli connection modify` where its settings differ, then brought up,
  members first. An absent interface has its connection and device
  deleted. A rollback puts the connections' keyfiles back and reloads
  them.
- Linux with ifupdown, Debian's default :: `/etc/network/interfaces.d/dangernoodle`
  written whole, sourced from `/etc/network/interfaces` if nothing
  there does. An interface the config names that has stanzas in the
  main file, as the one the installer set up does, is taken over, its
  `auto`, `allow-hotplug`, and `iface` stanzas removed from there with
  everything else left as it is, and restarted on that run. Then
  `ifdown --force` and `ifup` for each interface whose stanzas changed,
  members first. An interface set up in another `interfaces.d` file is
  refused, as that file is someone else's.

The first of netplan, NetworkManager, and ifupdown found is used.

Whichever of those is used, `description` and `link` go in a systemd
link file per interface,
`/etc/systemd/network/50-dangernoodle-NAME.link`, applied with
`udevadm trigger --action=add` and again by udev at every boot. A
setting the link file has no key for is set with `ethtool` now only
and noted. Without systemd, everything is set with `ethtool` and
`ip link set ... alias` now only, and noted as not kept. `arp` is set
with `ip link set ... arp` now, and kept with an `up` line under
ifupdown, a networkd drop-in,
`/etc/systemd/network/10-netplan-NAME.network.d/dangernoodle.conf`,
under netplan, and `/etc/NetworkManager/dispatcher.d/50-dangernoodle`
under NetworkManager. `link` on a bond, vlan, or bridge is skipped
without failing.

`lldp` goes through lldpd where it is installed, on Linux or FreeBSD:
the system name, interfaces, and VLANs advertised, `vlans`, in
`/etc/lldpd.d/dangernoodle.conf`,
CDP as lldpd's `-c` flag in `/etc/default/lldpd`,
`/etc/sysconfig/lldpd`, or `lldpd_flags` via `sysrc`, then it is
enabled and started, or restarted if anything changed. Turned off, it
is stopped and disabled. Without lldpd, a NetworkManager host has LLDP
listening turned on for its `dangernoodle-NAME` connections, and the
system name, CDP, and VLANs are refused, as NetworkManager only listens. A host running
systemd-networkd, as netplan's default renderer does, gets a drop-in
beside each matching link's `.network` file,
`dangernoodle-lldp.conf`, with `LLDP=yes` and `EmitLLDP=yes`, then
`networkctl reload` and `networkctl reconfigure` for each, which
reapplies the link, so they count as touched. Before systemd 244 it
takes hold when networkd next sets the link up. networkd sends the
hostname, no VLANs, and has no CDP, so those are refused too. Elsewhere it is
refused, needing lldpd, which a `package_config` job can install. A
config of only `lldp` needs no network backend and leaves its files
alone.

The `priv_flags` of a `link`, and `firmware_agent` of `lldp`, set a
NIC's private flags. `firmware_agent` false turns off the LLDP agent in
the firmware of Intel i40e and ice NICs, which eats LLDP frames before
the host sees them, by whichever flag each matching interface has,
`disable-fw-lldp` or `fw-lldp-agent`. That agent also does DCBX, so
turning it off breaks DCB, as RoCE, FCoE, or iSCSI over DCB may need.
On Linux they are set with `ethtool --set-priv-flags` and kept by a
udev rule per interface, `/etc/udev/rules.d/90-dangernoodle-link-NAME.rules`,
or `90-dangernoodle-lldp-NAME.rules` for `firmware_agent`. On FreeBSD
only `fw_lldp` of ixl and `fw_lldp_agent` of ice can be set, through
`sysctl dev.DRIVER.UNIT.FLAG` and kept in `/etc/sysctl.conf`. A flag
the inventory says the interface does not have fails the plan. Changing
one may reset the link, so those interfaces count as touched.

The file is written first, then the commands, and a step failing stops
the rest, as a file not written must not be put into effect.

## Confirm or Roll Back

A bad change cuts the host off, so a task that is not a dry run must
have a `confirm` window, see [Confirm or Roll Back](confirm.md), and is
errored without one. Before anything is changed, the files the plan
edits are copied into the task's rollback record, with the plan's
reapply commands. If the agent cannot reach the endpoint again within
the window, it puts the files back and runs them, `service netif
restart` or `netplan apply`, so the host comes back. A link file
put back is reapplied with `udevadm trigger`, and ARP put back as it
was. The agent deals
with the record when it starts again too, if it was stopped or the host
rebooted partway.

The output says which interfaces the task touches, and whether that
includes the interface the endpoint is reached over, directly or
through a member or parent. Reaching the endpoint only proves the agent
can get out, so a change that breaks inbound SSH but leaves outbound
HTTPS working still confirms.

## Job Details

- `dry_run` :: Shows the file edits and commands, changing nothing.
  Needs no window.

A config that is not valid, a bond mode lagg has no equal of, or the
FreeBSD naming not being followed, errors or fails the task before
anything is changed. The inventory is pushed after, other than for dry
runs.
