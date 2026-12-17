# Overview

System::InvAndConf does two jobs. It reports what a Linux or FreeBSD
host is made of and what runs on it, and it changes the host to match
a config. The two are kept apart throughout: reading never changes
anything, and changing always goes through a plan that can be looked at
first.

This page covers how the pieces fit. Each module's POD covers what it
takes and returns.

## Glossary

- area :: A top-level subject, such as `storage` or `time`. Each has an
  entry point, `System::InvAndConf::AREA`, whose `collect` returns its
  piece of the report. The areas and their order are in `@AREAS` in
  `System::InvAndConf`.
- part :: One piece of an area's inventory, such as `storage.raid`. Most
  areas list theirs in `@PARTS`, and the `collect` they inherit from
  System::InvAndConf::Area collects them via `collect_parts`. A few areas, such as `users`, build their tree
  themselves and have no parts.
- path :: A place in the report, `AREA` or `AREA.PART`, such as
  `storage.san`. Paths pick what to collect (`want`) and name what was
  skipped.
- type :: A module that collects one thing and picks a backend for it by
  OS, a subclass of `System::InvAndConf::Type`. Most parts are types.
- backend :: The OS-specific code a type hands collecting to,
  `TYPE::backends::OS` or `TYPE::backends::OS::DISTRO`.
- family :: The Linux distro family a backend may be picked by:
  `debian`, `rhel`, `suse`, `arch`, `gentoo`, `alpine`, or `openwrt`.
- report :: What `System::InvAndConf->collect` returns: a tree with a
  key per area, plus `skipped` and `errors`.
- skipped :: Paths that could not be collected. A skipped path means
  "unknown", not "empty". A host with no motd file and a host with an
  empty motd are reported differently.
- config unit :: A module that makes the host match a config, such as
  `System::InvAndConf::Time::Config`. It has `check_config`, `facts`,
  `plan`, and `apply`. Each area lists its units in its `%AREA`, and
  `System::InvAndConf->config_units` lists them all, in order.
- action :: A module that does one thing asked of it, such as installing
  a package, rather than matching a config. Packages::Config,
  Packages::Config::Repos, and Services are actions.
- facts :: What a unit reads from the host to plan, such as the current
  contents of a file. Kept apart so a plan can be made from made-up
  facts.
- plan :: The steps a unit would take, worked out without changing
  anything. See [plan-and-apply.md](plan-and-apply.md).
- step :: One thing a plan does: a command to run, or a file to write,
  edit, delete, make, or link.
- group, needs :: How steps say what stops them. A failed step stops
  the rest of its group, and steps that need that group.

## Collecting

```
System::InvAndConf->collect
  for each area in @AREAS that is wanted
    AREA->collect                   (Area::collect, unless its own)
      collect_parts                 (for an area with @PARTS)
        for each wanted part
          PART->collect             (a type)
            backend picked by os and family
              backend->collect      reads /proc, /sys, sysctl, files, tools
```

Areas are collected in order, and each is handed the report built so
far as `collected`. That is how one area can build on another, such as
RAID looking at `storage.controllers` and `pci.devices`. Order only
matters where a part does this.

A part that returns undef, or dies, is left out of the tree and its
path put in `skipped`. If it died, the error goes in `errors` under the
same path. Collecting carries on with the next part either way, so one
broken tool never costs the whole report.

### What to collect

`want` is a list of paths. A path is collected if nothing was asked
for, if it was asked for, if the area it is in was asked for, or if
something under it was. So `want => ['storage.san']` collects the
storage area, but only its `san` part. An area without parts is
collected whole for any path in it.

### How backends are picked

`System::InvAndConf::Type->backend` turns `$OSNAME` into `Linux` or
`FreeBSD`, and dies on anything else. For Linux, it works out the
family from `/etc/os-release` (`ID`, then `ID_LIKE`, then which package
tools are installed). It then tries the most specific backend first:

```
System::InvAndConf::Host::Inventory::Host::backends::Linux::Debian
System::InvAndConf::Host::Inventory::Host::backends::Linux
```

A distro backend subclasses the OS one and overrides only what differs.
A type with nothing distro-specific has no distro backends, and one
picked by something else overrides `backend_variant`. Services picks by
init system (systemd, OpenRC, procd) instead of distro.

Both `os` and `family` can be passed to `collect` or `plan`, which is
mostly useful in tests.

## Changing

```
System::InvAndConf->plan( config => { UNIT => {...}, ... } )
  for each unit, in order, given a config
    UNIT->plan
      start_plan              check_config, facts, root check
      ... work out steps from config and facts ...
      add_steps / skip
  returns { order, plans, skipped, errors }

System::InvAndConf->apply($plan)
  for each unit in order
    not applied if a unit it needs failed
    UNIT->apply
      Steps::apply            runs each step, stops by group and needs
  returns { ok, results, errors }
```

Every unit plans and applies through `System::InvAndConf::Steps`. That
is why every plan has the same shape, every step fails the same way,
and why a unit from another distro behaves like the built-in ones.

### Units vs. actions

A unit is given how things should be, and works out what to change. Run
it twice and the second run does nothing. That makes units the tool for
keeping a host the way its config says.

An action is given what to do, such as "install curl" or "restart
sshd". There is nothing to compare against the host, so every run does
it again. Actions are for one-off jobs. They are planned and applied
the same way, with two differences. Nothing Packages::Config or
Packages::Config::Repos skips fails the plan, while Services, as a unit
does, fails it for what could not be done, such as a service not found
to start. And a dry run of Packages::Config still runs the package
manager's own dry run, such as `apt-get -s`, so it can say what would
be pulled in.

### Unit order and dependencies

Each area lists its units in its `%AREA`, the built-in ones the same as
those from other distros. Three fields of a unit place it:

- needs :: Units it runs after and depends on. If `zfs` fails, `mounts`,
  `users`, and `shares` are not applied, as each needs zfs. A unit that
  could not be planned counts as failed for those needing it.
- after, before :: Units it only runs after or before. `services` goes
  after `users`, as a service may run as a user that unit makes, but is
  still changed if users failed.

The units are put in order by these across every area. Where they leave
a choice, units go in the order of their areas, then as each area lists
them. So a unit that relies on another must say so, and the reason is
written in the area that relies on it.

## Options

Options are given flat, or under an area, part, or unit:

```perl
System::InvAndConf->collect(
    os       => 'freebsd',                                     # every area
    storage  => { zfs => { ignore => ['zroot/iocage/**'] } },  # one part
    packages => { unfixed => 1 },                              # one area
);
```

A hash ref under an area's key goes only to that area, and a hash ref
under a part's key, inside it, goes only to that part. Anything else is
given to everything.

Some options mean something different to each area or unit, so they are
refused flat:

- target :: Which jail or container to look at or change. Packages,
  services, users, and mounts each read it their own way, so collecting
  all of them for one jail is rarely what was meant.
- protect :: What a unit must never touch, paths to zfs and mounts, user
  names to users, and service names to services.

Flags that override a unit's safety checks, `force` and those starting
`allow_`, are part of what is wanted, so they go in that unit's config,
such as `services => { state => { ... }, force => 1 }`. `plan` refuses
them flat or under a unit.

Unit keys can't be any of `config`, `planned`, `dry_run`, `os`,
`family`, `timeout`, or `on_output` (`%RESERVED`), as those are taken
flat by `plan` and `apply`.

## Design choices

- Kernel interfaces first :: `/proc`, `/sys`, sysctl, and the files
  themselves, before any tool. Tools are only run where there is no
  other way, and a missing tool means a skipped path, not a failure.
- No shell :: Commands are run as argument lists, never through a
  shell. Inventory commands get stdin and stderr on `/dev/null` and are
  killed after 120 seconds. Plan steps get `LC_ALL=C`, so output parses
  the same everywhere, and a fixed `PATH` that includes the sbin dirs
  daemons often lack.
- Native names :: Values are reported as the OS gives them. CPU flags,
  for example, are not renamed to match between Linux and FreeBSD.
- Skipped is not empty :: A part that can not tell returns undef, so a
  caller can keep what it last knew instead of treating it as gone.
- Nothing by surprise :: Installing an add-on area does nothing until
  it is registered, so what a host collects and changes never shifts
  just because a distro was installed.
- Marked changes :: Files the Config modules write are marked as
  DangerNoodle's, with names starting `dangernoodle-`, marker lines
  such as `# dangernoodle NAME`, or `Managed by DangerNoodle` headers,
  so what is managed can be told apart from what was there before.
  Both names can be changed, see `$TOOL_NAME` and `$TOOL_DISPLAY_NAME`
  in System::InvAndConf::Util.

## Root

Collecting works without root, but less is reported. SMBIOS serials,
memory modules, USB descriptors, CPUID via cpuctl, and on Linux, which
processes hold listening sockets, usually need it. See
[support-matrix.md](support-matrix.md).

Planning without root only works as a dry run. A real plan dies, so
nothing is half-planned for a run that would fail anyway.
