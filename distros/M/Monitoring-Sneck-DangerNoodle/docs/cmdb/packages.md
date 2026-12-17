# Packages From the CMDB

A system's `packages` var says which packages the instance should have.
`package_config` jobs apply it and `cmdb drift` checks it. On the agent
side, see the agent's
[Package Jobs](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle-Agent/blob/main/docs/packages.md).

```json
{ "packages": {
    "state": { "sudo": "present", "curl": "latest", "openssl": "held", "telnetd": "absent" },
    "jails": {
      "www": { "state": { "nginx": "latest", "php83": "present" } },
      "db":  { "state": { "postgresql17-server": "held" } } } } }
```

- `present` :: Installed if not. Upgrades and holds are left alone.
- `latest` :: Installed if not, and upgraded if an update is out. A held
  package is unheld first.
- `held` :: Installed if not, then held, so upgrades leave it be.
- `absent` :: Removed if installed, when the job allows removing.
- `jails` :: FreeBSD only. Each jail's own `state`, done inside the
  running jail via `pkg -j`, and optionally its own `versions`,
  `mapping`, and `manual`. A jail's mapping is on top of the host's.

Packages not given are left alone. Names are as each package manager
knows them, a name in the `mapping`, or a language module, see below,
so one CMDB works across OSes. Versions are not taken, as every package
manager writes them its own way, so pin one with `held`.

## Language Modules and Mappings

The same thing is named differently on every OS, such as `p5-JSON-XS`
and `libjson-xs-perl`, or `apache24`, `apache2`, and `httpd`. Two things
let one CMDB cover them all.

```toml
[packages.state]
apache = "latest"
"perl:JSON::XS" = "present"
"python:requests" = "latest"
"php:intl" = "present"
telnetd = "absent"

[packages.versions]
python = [ "3.11", "3.12" ]

[packages.mapping.apache]
freebsd = "apache24"
debian = "apache2"
rhel = "httpd"
opensuse = "apache2"

[packages.mapping.telnetd]
freebsd = "~"
debian = "telnetd"
rhel = "telnet-server"
"rhel/10" = "~"
```

- Language modules :: `perl:MODULE`, `python:NAME`, and `php:EXTENSION`,
  with `@X.Y` for one python or php version, such as
  `python:requests@3.12`. The agent works out its own package for each,
  `p5-JSON-XS`, `libjson-xs-perl`, `perl-JSON-XS`, and so on, via
  System::InvAndConf, so the server never needs to know how each OS
  names them.
- `versions` :: The python and php versions modules are installed for,
  one version or a list, one package each. Without it, it is whatever
  `python3` or `php` points to there, so an instance follows its own
  default. A jail's are its own.
- `mapping` :: Any name to the package on each OS, by os-release `ID`,
  optionally with its major version, such as `rocky/9`, then each of its
  `ID_LIKE`, so `debian` covers Ubuntu and `rhel` covers Rocky. FreeBSD
  is `freebsd` or `freebsd/14`. `~` means it is not packaged there and
  is left out. A mapping wins over the module rules, for modules that do
  not fit them, such as PECL extensions on FreeBSD.
- `manual` :: What drift makes of modules cpan, pip, or pecl put in.
  `ignore`, the default, leaves them be. `unexpected` adds a drift row
  for each one `state` does not name. `all` also flags those it does,
  as `package_config` would install a package over them.

Some OSes only package one version of a language, python on Debian,
Fedora, Arch, and Alpine, and php on RHEL and Arch, so asking for
another fails the task for that name. RHEL's php version comes from its
module stream, so set that up with the [repos var](repos.md). A core
perl module is left alone, as perl has it, except on RHEL and its kin,
which package core modules separately, such as `perl-Data-Dumper`. A name
that cannot be resolved fails the task, saying why, but the rest is
still done.

## Setting It Up

```
dangernoodle job create -t package_config -g web --simulate
dangernoodle job create -t package_config -g web --allow-remove --update-db
dangernoodle cron create packages -c '0 4 * * *' -t package_config -s '*'
```

The host is done first, then each jail. For each, the actions needed
are done in this order, each seeing what those before it did: refresh
(with `--update-db`), unhold, remove, install, upgrade, then hold. A
`latest` package is only upgraded if the host says an update is pending,
or always with `--update-db`, as the refresh may bring new ones.

- `--allow-remove` :: Needed to remove packages wanted `absent`. The
  package manager may remove what depends on them too, which the output
  lists as `also removed`.
- `--force` :: Allows removing what the agent needs: perl, the package
  manager, the agent's own package, and the SSH server, or `pkg` in a
  jail. Without it, asking for any of these fails the task.
- `--update-db` :: Refreshes the package database first.
- `--allow-full` :: Arch can only upgrade everything, so `latest` there
  needs this, doing a full upgrade.
- `--include-phased` :: Takes updates Ubuntu is phasing in.

A failed action stops the rest of that host or jail, but not the
others, and the task fails. A jail that is not running fails too. The
flags every config job takes, such as `--simulate`, and what an invalid
var does, are on [Config Jobs](config-jobs.md).

## Drift

Each package with a state is compared with the packages and holds in
the inventory, those in jails named as `jail/www|nginx`. A `latest` one
drifts when the inventory has an update pending for it, as of when the
host last refreshed its package database and reported, and is `unknown`
where that cannot be told, such as from an older agent. A jail not in
the inventory, such as one not running, is `unknown`.

A mapped name is checked as what it maps to, shown as `apache
(apache2)`. A language module is there if a package of it is, if the
agent found it put in by cpan, pip, or pecl, or for perl, if it is core
in the instance's perl. So drift is about whether the module is
missing, however it got there. With more than one python or php
version, each gets a row, such as `python:requests@3.12`. The version
used without `versions` is what `python3` or `php` points to, from the
`interpreters` inventory. An agent too old to report that gives
`unknown` for modules no package has.

## Capture

`cmdb capture` gives `held` for the packages held, else `present` for
those not installed only as a dependency, on the host and in jails. See
[Capture](capture.md).
