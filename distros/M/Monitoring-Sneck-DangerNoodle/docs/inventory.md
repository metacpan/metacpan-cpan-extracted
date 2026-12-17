# Inventory

Agents report their inventory on their own every 6 hours by default,
only sending it when it changed or a day has gone by. An `inventory`
job has them report it now, and they also report it right after a job
that may have changed packages, services, or repos, other than a
simulated one.

```
dangernoodle job create -t inventory -g web
dangernoodle inventory show www:web:web-01
```

## Types

What each type holds, and how its items are told apart, is listed in
[Inventory Types](inventory-types.md).

## Devices Coming and Going

Each item is matched to its row from the last report by a key. For
hardware, that is the first of these it has.

- CPU :: Package ID.
- DIMM :: Bank and locator, or the module.
- PCI device :: Address.
- USB device :: Port path, then vendor, product, and serial, then name.
- Disk :: WWN, then serial, then name.
- Network interface :: Name, then MAC.
- IP address :: The address.
- Partition :: UUID or name.
- Filesystem :: Mountpoint.
- Pool :: Kind and name.
- Controller :: PCI address, then name.

Software and system types mostly key on their name, with packages on
name and arch, listening sockets on protocol, address, and port, and so
on. The key itself is the type, then those values, joined by `|`, such
as `packages|curl|amd64`, with the OSLVM first for a row inside one,
such as `jail/www|services|nginx`. See the KEYS section of
`perldoc Monitoring::Sneck::DangerNoodle::Inventory`.

An item no longer reported keeps its row, with `present` set to false
and `removed_at` set, and is set present again if it comes back. `-r` on
the list commands includes removed ones, and `prune_inventory` deletes
them after a while.

A section the agent could not collect is left out of its report and
named in its `skipped` list, which leaves what is stored untouched. A
section missing from the report and not named in `skipped` is taken as
empty, marking everything in it as removed.

Placeholder values firmware vendors use, such as
`To be filled by O.E.M.`, `Default string`, `0123456789`, or all zero
UUIDs, are stored as null, so a search by serial does not match half
the fleet.

## Searching

`inventory find` searches every type for a serial, UUID, asset tag, MAC,
WWN, SAS address, IP address, machine ID, SSH host key fingerprint,
image digest, repo URL, share path, share client, the firmware or driver
version of a NIC, GPU, storage controller, BIOS, BMC, TPM, or ME, iSCSI
target, iSCSI LUN serial, the serial or WWN of a disk behind a RAID
controller, a RAID controller's serial, optic serial, a PCI address
passed through to a VM, or a neighbor's chassis ID, system name, or
management address. So you can trace a pulled disk or board back to its
machine; an address (BMC ones included) to the machine
holding it; an array's WWPN to the hosts zoned to it; a retiring mirror
to who still uses it; or a switch to every host cabled to it. The value
has to match a field as a whole, ignoring case, and a repo URL as
configured, but a short name also finds a neighbor whose system name is
its FQDN. A MAC may be written with colons, dashes, Cisco's dots, or
nothing between. ARP and NDP entries are searched too, by MAC and
address, with the MAC shown as `detail`. Entries a host has for its own
addresses are skipped, as FreeBSD lists those.

`inventory locate` takes a IP or MAC and works out who it is and who
sees it, going one step out from what is given, a IP to the MACs the
ARP tables have for it, a MAC to its addresses. Each row is a role:

- `owner` :: The instance whose interface has the MAC or address.
- `guest` :: The host of a jail or container with the address, or of a
  VM with the MAC, or the instance with a row of a area section with a
  table of its own holding it, such as a jail's address.
- `dhcp` :: A lease or reservation for it, on the DHCP server instance.
- `seen_by` :: An instance whose ARP or NDP table has it, on which
  interface, and when it last reported.
- `bridge_port` :: A bridge port it is behind, and on which bridge. It
  also says whether the port is the tap or vnet of a VM on that host
  with the MAC, or a physical port, meaning the device is out on the
  network beyond it.
- `owner_port` :: The switch and port LLDP hears on the owner's
  interface, where the device itself is plugged in.
- `seer_port` :: The same for a seer's interface or a physical bridge
  port, the switch the device is behind.

With no owner or guest, it is reported as unmanaged: on the network,
but not any instance. When the seers have more than one MAC for an
address, it says so, as that is an IP conflict, a failover, or ARP
spoofing. ARP only covers each seer's own network, so a device behind a
router is only seen by the router, and only if it runs an agent. The
result reflects each seer's last report, which only comes when
something else changed or a day passed, so short lived devices may be
missed. `-r` counts rows no longer present.

`inventory unmanaged` does the unmanaged check for every MAC in the ARP,
NDP, and bridge forwarding tables of the instances its filter matches,
listing those no instance, VM, OSLVM, or IP address or MAC field of a
area section with a table of its own is, such as printers,
appliances, phones, and anything else on the network DangerNoodle does
not know. Each has the addresses it was seen with, the hostname of a
DHCP lease for it, who sees it and on which interface or bridge port,
and when it was first and last seen. The filter chooses whose tables to
look in, while whether something is managed is checked against every
instance. A FreeBSD host's entries for its own addresses are not
listed, as its own MACs are an instance's.

`inventory dhcp` checks the DHCP servers of the instances its filter
matches against what their ARP and NDP tables see, and reports these:

- `reservation_mac` :: A reserved address is seen with another MAC, so
  the reservation is wrong, or something took the address by hand.
- `reservation_leased` :: The same server leased a reserved address to
  another MAC.
- `static_in_pool` :: An address inside a scope's ranges is seen, but no
  server has a lease or reservation for it, so a host set it by hand
  where the server will hand it to the next client that asks.

`inventory list` takes the instance filter and lists one type across
the fleet. `--unsigned` limits `repos` and `oslvm_repos` to those
without signature checks. `inventory history` shows the changes to one
type on an instance. History only gets a row when something changed,
not on every report. `inventory list --as-of TIME` lists a type as it
was then, rebuilt from that history, `-r` adding rows already gone, and
`--where` filtering them. The instance filter matches instances as they
are now, and `--as-of` goes back as far as the type's history and
`prune_inventory` both keep, 365 days by default. See
[Audit and History](audit-and-history.md) for types that keep less, or
only some fields.

`inventory health` lists why agents could not collect parts of their
inventory, as each sends why it skipped a section. Each section and
error pair is one row, with how many instances have it and which, the
most common first, such as `bmc`, `ipmitool not found`, on 30 hosts.
It takes the instance filter, and `--skipped` adds sections skipped
with no error, such as those turned off in the agent's config. A
skipped section keeps its rows from before, so `cmdb drift` reports
each var that depends on it as one `unknown` row carrying the error,
rather than comparing against old rows.

```
dangernoodle inventory find S3Z1NB0K123456X
dangernoodle inventory find 192.0.2.10
dangernoodle inventory find 0000.5e00.5301
dangernoodle inventory locate 192.0.2.50
dangernoodle inventory locate 00-00-5E-00-53-32
dangernoodle inventory unmanaged -g web
dangernoodle inventory dhcp
dangernoodle inventory find 21:00:00:24:ff:12:34:56
dangernoodle inventory find SHA256:nThbg6kXUpJWGl7E1IGOCspRomTxdCARLviKw6E5SY8
dangernoodle inventory list -t block_devices -g web
dangernoodle inventory list -t system -O freebsd
dangernoodle inventory list -t storage_pools -g db
dangernoodle inventory list -t storage_controllers -g db
dangernoodle inventory list -t enclosure_slots -g db --where 'status!=ok'
dangernoodle inventory list -t optics --where 'vendor=FINISAR*'
dangernoodle inventory list -t raid_volumes --where 'state!=optimal'
dangernoodle inventory find core-sw1
dangernoodle inventory list -t network_neighbors --where 'system_name=core-sw1*'
dangernoodle inventory list -t raid_volumes --where 'cache_policy=write_through'
dangernoodle inventory list -t oslvms -O freebsd
dangernoodle inventory list -t repos --unsigned
dangernoodle inventory list -t bmc_users -g db
dangernoodle inventory list -t time -O freebsd
dangernoodle inventory list -t time_servers -g web
dangernoodle inventory list -t boot -O linux
dangernoodle inventory list -t boot_settings -g db
dangernoodle inventory list -t firmware -g db
dangernoodle inventory list -t share_clients -g nas
dangernoodle inventory find 16.35.2000
dangernoodle inventory find https://old-mirror.example.com/debian
dangernoodle inventory find sha256:0f3c9a1e5b7d4c2a8e6f1b3d5a7c9e0f0f3c9a1e5b7d4c2a8e6f1b3d5a7c9e0f
dangernoodle inventory history www:web:web-01 -t usb_devices
dangernoodle inventory health -g db
dangernoodle inventory list -t packages -g web --as-of 2026-10-01 --where 'name=openssl*'
```

### Filtering With --where

`inventory list --where` filters a type on any of its fields, as a
field, an operator, and a value. Give it more than once and each has to
match. The fields are those in [Inventory Types](inventory-types.md),
plus `key`, `first_seen`, `last_seen`, and `removed_at`, and `oslvm`
for the `oslvm_` types. `system` has `collected_at` in place of `key`
and `removed_at`. An unknown field is refused, listing the type's
fields.

| Operator | Means |
|---|---|
| `=` | Matches. |
| `!=` | Does not match, rows with the field unset included. |
| `!!=` | Does not match and the field is set. |
| `>`, `>=`, `<`, `<=` | Compares, as numbers for number fields, as times for `first_seen` and the like, as addresses for IP address, network, and MAC fields, else as text. |
| `<<=` | Is in a network, for IP address and network fields, such as `address<<=192.0.2.0/24`. |

- Plain values :: An exact match, ignoring case.
- Globs :: `*` and `?` over the whole field, such as `name=zfs*`.
- Regexes :: `/re/`, case insensitive, matched anywhere unless
  anchored. PostgreSQL's regex flavor, so no lookbehind.
- Empty :: `field=` matches unset or empty, and `field!!=` set and not
  empty.
- Numbers, true or false fields, and times :: Plain values only, true
  or false being `1`, `0`, `true`, `false`, `yes`, or `no`. Times are
  only compared, such as `last_seen<2026-10-01`.
- IP addresses, networks, and MACs :: Matched with `=` as the text they
  print as, a IP address without its prefix length, so globs and regexes
  work, and a MAC written with dashes or Cisco's dots finds the same
  one. Compared as addresses, so `10.0.0.9` sorts before `10.0.0.10`,
  and the value has to be a valid one.

```
dangernoodle inventory list -t services --where 'name=nginx*' --where running=0
dangernoodle inventory list -t listening --where port=5432 -g db
dangernoodle inventory list -t listening --where 'port<1024' --where 'commands!=sshd'
dangernoodle inventory list -t share_clients --where 'options=/no_root_squash/'
dangernoodle inventory list -t kernel_modules --where 'name=zfs*' -O freebsd
dangernoodle inventory list -t block_devices --where 'size>=1000000000000'
dangernoodle inventory list -t users --where 'shell!!=/nologin/'
dangernoodle inventory list -t sysctls --where name=vm.swappiness --where 'value!=10'
dangernoodle inventory list -t filesystems --where mountpoint=/ --where encrypted=0
dangernoodle inventory list -t cpu_vulnerabilities --where state=vulnerable
dangernoodle inventory list -t network_interfaces --where kind=bond
dangernoodle inventory list -t ip_addresses --where 'address<<=192.0.2.0/24'
dangernoodle inventory list -t arp --where 'address>=10.0.0.10' --where 'address<10.0.0.20'
```

Quote filters containing `!`, `>`, `<`, or a glob, especially `!!`, or
the shell will interpret them. Each filter narrows the one type
searched, so it stays as quick as listing that type.

## Areas From Other Distros

System::InvAndConf areas from other distros, such as one for
poudriere, send their own inventory sections under `areas` in the
report. Each section is named after its area, such as
`poudriere_jails`, and says which of its row fields tell rows apart.
Each row is kept whole, keyed by the section and those fields, such as
`poudriere_jails|builder`, and comes and goes like any other item. A
section may also name up to 16 row fields `inventory find` searches,
such as a jail's `ip` or `image_digest`.

- Skipped :: A section the agent could not collect is named in
  `skipped` and keeps its rows.
- Skipped OSLVMs :: Rows with a `oslvm` field are those inside that
  jail or container. A OSLVM the agent could not read, named for its
  section in `area_skipped_oslvms`, keeps its rows.
- Removed :: A section no longer sent, as the area was uninstalled or
  turned off, has its rows marked removed.
- Limits :: Up to 64 sections, 4096 rows a section, and 64 KiB a row
  as JSON, else the report is refused.

Once any instance has sent one, a section can be used as a type with
`-t` on `inventory show`, `list`, and `history`, including
`list --as-of`, and in `--iwhere`. `--where` takes any field of its
rows, matched as text, or as a number when `>` and the like are given a
number, plus `key`, `first_seen`, `last_seen`, and `removed_at`. For a
row field with one
of those names, use `data.FIELD`, as in `--where data.key=x`, which
always means the row field. `show` and `list` print the rows' fields as
columns. `inventory find` searches the fields each section names,
matching the whole value and ignoring case as for other types, or any
item of a field holding a list.
[Evidence](evidence.md) includes the sections an instance has. `clones`
covers the IP address and MAC fields of those with a table of their own,
see below.

```
dangernoodle inventory list -t poudriere_jails --where 'version=14.*'
dangernoodle inventory list -t poudriere_jails --where 'size>10' -g build
dangernoodle inventory list -t poudriere_jails --where 'data.key=main'
dangernoodle inventory find 192.0.2.40
dangernoodle inventory history www:build:builder-01 -t poudriere_jails
```

### Tables of Their Own

Every inventory type is a section of a System::InvAndConf area, and each
section whose area gives `fields`, a type for each row field, gets a
table of its own, `invarea_SECTION`, when the area is installed on the
server. `dangernoodle migrate`, which the daemon also runs at start,
makes the table of each section installed without one, moving the rows
it had in the shared table, and brings each whose area changed in line,
as `--update` below would. So installing a area from another distro on
the server and restarting gives its sections tables of their own. Their
rows have a column per field, typed as any other type's, so `--where`
compares numbers, addresses, and networks properly, `<<=` included,
and find uses indexes. The area's `key`, `find`, and `fields` installed
on the server decide, whatever a agent sends, a mismatch being logged.

```
dangernoodle inventory tables
dangernoodle inventory tables --create poudriere_jails
dangernoodle inventory tables --update poudriere_jails
dangernoodle inventory tables --drop poudriere_jails --force
```

- tables :: Lists every section, `created`, `outdated` with the steps
  `--update` would take, `installed, no table`, `installed, no fields`,
  or `reported, not installed`, and which have history settings
  waiting for a table.
- --create :: Makes the table and moves the section's rows and history
  into it, keeping their ids.
- --update :: After the area changes, lists the steps, asks, and runs
  them in one go. Fields are added, dropped, renamed where the area
  says what a field `was`, or retyped, values that do not fit becoming
  null. A key change works keys out again from the columns, or with
  `--rekey-fresh` marks every row removed for the next reports to add
  anew. `--drop-history` drops the history table when history becomes
  `none`.
- --drop :: Drops the table, its rows, and its history. Refused while
  the area is installed, unless `--force`.

The commands need admin. A section whose area is uninstalled keeps its
table until dropped.
Fields of a row its area does not know are dropped, or kept in the
row's `extra` with `area_extra: keep`, see
[Configuration](configuration.md#inventory). Only `keep` lets a field
added by `--update` be filled in straight away, else it stays unset
until the next report.

The full format is in the AREAS section of
`perldoc Monitoring::Sneck::DangerNoodle::Inventory`.

## Clones

`inventory clones` lists identifiers shared by instances not related to
each other. This is how cloned VMs and reused images show up before
DHCP, systemd, or SSH known hosts start misbehaving.
`dangernoodle extend` counts the instances involved as
`instances.clones`.

- `machine_id` :: `/etc/machine-id` or `kern.hostuuid`.
- `system_uuid` :: The DMI UUID. Not for containers, which see their
  host's.
- `ssh_host_key` :: Any of the SSH host key fingerprints.
- `mac` :: A present interface's MAC, other than the VRRP and CARP
  virtual ones, `00:00:5e:00:01:*` and `00:00:5e:00:02:*`.
- `ip` :: A present address, other than CARP ones.

A guest and the host it runs on (see
[Where Things Run](instances.md#where-things-run)) are related, as are
two guests of one host where either is a container, since a jail
without its own network stack sees its host's interfaces. A container
sharing a value with its host is left out of that value, having got it
from the host. Two VMs on one host are not related, as that is where
clones usually are. Each row lists only the instances with an unrelated
partner.

`--kind` limits it to some kinds, and the instance filter to some
instances, which are only compared with each other. `clone_ignore` in
the [config](configuration.md#inventory) leaves out values that may be
shared, such as a keepalived address. Each entry is `kind:pattern`,
where the pattern is an address or CIDR network for `ip` and a
[pattern](concepts.md#patterns) for the rest.

```
dangernoodle inventory clones
dangernoodle inventory clones -g web --kind machine_id,ssh_host_key
```

```yaml
clone_ignore: [ "ip:192.0.2.10", "mac:52:54:00:12:*" ]
```

## Virtualization

`virtualization_type` in `system` is `vm`, `container`, or `none` for
bare metal, and `virtualization` is what it runs under, named the way
`systemd-detect-virt` names them, such as `kvm`, `vmware`, `microsoft`,
`bhyve`, `jail`, or `lxc`.

- Linux :: `systemd-detect-virt`, or without it the container env and
  marker files, `/sys/hypervisor`, the DMI vendor, and the CPU's
  hypervisor flag.
- FreeBSD :: `security.jail.jailed` and `kern.vm_guest`.

`-V` filters on either, so `-V vm` gets every VM and `-V jail` only
jails.

```
dangernoodle instance list -V vm
dangernoodle inventory list -t system -V container
```

## Reboots Needed

The system section says if a reboot is needed to finish updates, such as
after a new kernel.

- Debian and Ubuntu :: `/run/reboot-required`.
- RHEL and its relatives :: `needs-restarting -r`, or
  `dnf needs-restarting -r`.
- SUSE :: `zypper needs-rebooting`.
- FreeBSD :: The installed and running kernels differ, via
  `freebsd-version -k` and `-r`.
- Elsewhere on Linux, and Debian without that file :: The running
  kernel's `/lib/modules` dir is gone, or a newer kernel of the same
  flavor is installed.

It is left unknown if the agent cannot tell. `--needs-reboot` limits any
command taking the instance filter to instances needing one, and jobs,
templates, and crons to targets needing one, so a nightly cron can reboot
only what needs it. `dangernoodle extend` counts those needing one and
those unknown.

```
dangernoodle instance list --needs-reboot
dangernoodle cron create reboots -c '0 3 * * *' -t reboot -s '*' --needs-reboot \
    --canary-count 1 --batch 25%
```

Agents also send their boot time with each poll, shown as
`boot_time` in `instance show`, so a reboot shows up without waiting for
the next inventory. It only changes when it moves by more than a minute,
as clock steps shift it a little on Linux.

## The OS, Release, and Kernel

Job targets, waivers, vulnerability exceptions, and the instance filter
match `-O`, `-R`, and `-K` against the inventory.

- OS :: `freebsd` or `linux`.
- OS release :: `FreeBSD` plus `freebsd-version -u` on FreeBSD, such as
  `FreeBSD 14.3-RELEASE-p4`, or `PRETTY_NAME` from `/etc/os-release` on
  Linux, such as `Debian GNU/Linux 13 (trixie)`.
- Distro :: `ID` from `/etc/os-release`, lower cased, such as `debian`
  or `ubuntu`, or `freebsd`.
- Distro version :: `VERSION_ID`, such as `13` or `24.04`, empty on
  rolling distros, or `freebsd-version -u`, such as `14.3-RELEASE-p4`.
- Kernel :: From `uname -r`.

When an instance's inventory changes any of these, such as after an
upgrade, its waivers are re-checked.
`instance list` shows the OS, distro, and distro version, and
`instance show` the release and kernel too.

The VMs and jails or containers a host lists are matched to the
instances that are them, see
[Where Things Run](instances.md#where-things-run).

See `perldoc Monitoring::Sneck::DangerNoodle::Inventory` for the report
format.
