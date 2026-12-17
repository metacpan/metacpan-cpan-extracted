# LLDP and Cabling From the CMDB

Two things say what an instance is plugged into. The `lldp` part of the
[network var](network.md) sets LLDP up on the host, and
`network_config` jobs apply it. Switches and other hosts then know what
is cabled to them, and the inventory knows what each interface is
cabled to. The `cabling` var says what each interface should be plugged
into. Nothing sets it up, and `cmdb drift` checks it against the
neighbors heard.
Both feed [Blast Radius](../instances.md#blast-radius) and
`--spread-by switch`, see [Spreading](../rollouts.md#spreading).

## LLDP

```json
{ "network": {
    "lldp": { "interfaces": [ "eth*", "bond*", "!docker*" ], "system_name": "web-01", "cdp": true,
              "vlans": [ "!*" ], "firmware_agent": false } } }
```

- `enabled` :: `false` stops and disables it. Default `true`.
- `interfaces` :: Names or globs of the interfaces to run on, a
  leading `!` leaving one out, the last that matches winning. Default
  all.
- `system_name` :: The name sent. Default the hostname.
- `cdp` :: Also speak CDP, or stop. If not given, it is left alone.
- `vlans` :: Names or globs of the VLAN interfaces to advertise, as
  for `interfaces`, `["!*"]` for none, so a trunk with hundreds of
  VLANs stays within a frame. lldpd only. Default all.
- `firmware_agent` :: `false` turns off the LLDP agent in the
  firmware of Intel i40e and ice NICs on the interfaces matched, as it
  takes the LLDP frames before the host sees them, so nothing is
  heard there. `true` turns it back on. That agent also does DCBX, so
  leave it on where DCB is used, as by RoCE, FCoE, or iSCSI over DCB.
  If not given, it is left alone.

### Where It Goes

LLDP is set up through lldpd where it is installed, on Linux or
FreeBSD, with its settings in `/etc/lldpd.d/dangernoodle.conf` and CDP
as its `-c` flag, then enabled and started. Without lldpd, a host running
systemd-networkd, as netplan's default renderer does, gets a drop-in
per matching link with `LLDP=yes` and `EmitLLDP=yes`, and a
NetworkManager host has LLDP listening turned on for its
`dangernoodle-NAME` connections. Both refuse `system_name`, `cdp`, and
`vlans`. Elsewhere it is refused, needing lldpd, which `package_config`
can install.

The firmware agent is set with `ethtool --set-priv-flags` and kept by
a udev rule per interface on Linux, and set with sysctl and kept in
`/etc/sysctl.conf` on FreeBSD, as are the `priv_flags` of a
[link](network.md#link-settings). Setting it may reset the link, so
those interfaces count as touched for the confirm window.

### Setting It Up

A var of only `lldp` needs no network backend and leaves the interface
files alone, but the job is still `network_config`, so it needs
`--confirm` like any other, see [Network](network.md#setting-it-up).

```
dangernoodle job create -t network_config -g web --confirm 120
```

## Cabling

A system's `cabling` var says what each interface should be plugged
into. Nothing sets it up; `cmdb drift` checks it against the
neighbors the inventory heard by LLDP or CDP, see
[Inventory Types](../inventory-types.md).

```json
{ "cabling": {
    "eth0": { "switch": "core-sw1", "port": "Ethernet12", "pvid": 20 },
    "eth1": { "switch": "core-sw2", "port": "Ethernet12" } } }
```

- `switch` :: The neighbor's system name, with or without its domain,
  or its chassis ID.
- `port` :: Its port ID or description, such as `Ethernet12`.
- `pvid` :: The VLAN the switch port gives untagged frames, 1 to 4094.

Each interface needs at least one of these, and case is ignored. It is
a host's own, so it belongs in the host's file, see
[Which File](vars.md#which-file).

## Drift

- `network_lldp` :: With `firmware_agent` in `lldp`, each physical
  interface it matches that has a firmware LLDP agent, checked by the
  private flags in the inventory. Drift reads like `firmware agent on`
  when `firmware agent off` is wanted. One whose `link` sets that flag
  itself is checked on its `network_interface` row instead.
- `network_vlan` :: Each port under a `vlan` interface (its parent, or
  the members of a parent bond or bridge), named such as
  `bond0.100 on eth0`. It is `drift` if the neighbor on it does not
  list the VLAN among those the port carries. Many switches only send
  their VLAN list when told to, so a port whose neighbor sends none, or
  one with no neighbor, is `unknown`. An instance with no neighbors at
  all gives no `network_vlan` rows, as it is not listening for them.
- `network_cabling` :: Each interface in `cabling`, `drift` with the
  reason, such as `switch core-sw2 not core-sw1, PVID 30 not 20`, if no
  neighbor heard on it is as wanted, and `unknown` if no neighbor is
  heard on it, or what is wanted can not be told, such as a switch not
  sending the PVID.

Where no neighbor is heard on a port whose firmware LLDP agent is on,
the reason says so, for `network_vlan` and `network_cabling` alike.
