# Package Jobs

`package` tasks install, remove, upgrade, refresh, hold, or unhold
packages with the OS's own package manager, via
[System::InvAndConf::Packages](https://github.com/VVelox/System-InvAndConf). They work
the same way as [Package Upgrades](package-upgrades.md): commands run
without a shell and never prompt, held packages are left alone, the run
timeout covers every step, and the output says what changed. Anything
but a dry run needs the agent to run as root.

Package names are used as given, so for a fleet of mixed OSes, target
each kind with its own job, such as by group.

## Job Details

- `action` :: What to do. Required.
  - `install` :: Installs the given packages. Any already installed are
    skipped.
  - `remove` :: Removes the given packages. Any not installed, or held,
    are skipped. The package manager may also remove packages that
    depend on them.
  - `upgrade` :: Upgrades the given packages, or everything with
    `full`. Only installed packages are upgraded, held ones are left
    alone, and nothing new is installed. This is the same as a
    `package_upgrade` task.
  - `refresh` :: Only refreshes the package database, such as
    `apt-get update` or `pkg update`. Takes no packages.
  - `hold` :: Holds the given packages at their installed version, so
    upgrades leave them alone and removing them is refused. Any not
    installed, or already held, are skipped. See [Holds](#holds).
  - `unhold` :: Releases the given held packages. Any not held are
    skipped.
- `packages` :: Array of packages to act on. Required for every action
  but refresh, and for upgrade unless `full` is set.
- `full` :: Upgrade only. If true, everything installed is upgraded
  instead of just the named packages, such as `apt-get dist-upgrade` or
  `pkg upgrade`. To finish the upgrade, the package manager may install
  or remove other packages. It does not apply inside jails.
- `allow_full` :: Upgrade only, and only matters on Arch. Arch cannot
  upgrade just some packages, so a named upgrade there fails unless this
  is true, which makes it a full upgrade.
- `update_db` :: If true, the package database is refreshed before the
  action, the same as `refresh` does. Off by default, leaving it to the
  system's own timers. Not for hold or unhold.
- `include_phased` :: Install and upgrade, Ubuntu only. Ubuntu rolls out
  some updates in phases, and apt holds one back until it is that
  machine's turn. If true, apt takes them right away. Other OSes ignore
  it. See [Phased Updates](package-upgrades.md#phased-updates).
- `dry_run` :: If true, nothing is changed. See below.
- `jails` :: FreeBSD only. A hash of jail names to arrays of packages to
  act on inside each, through `pkg -j`, using the jail's own pkg config.
  For `refresh`, the arrays are empty. A jail that is not running is
  skipped. If only jails are given, the host is left alone.

## Dry Runs

A dry run uses each package manager's own way of showing what it would
do, and the output says what would have been done. Refreshing,
holding, and unholding cannot be shown without doing them, so they
are listed as not run, and the rest goes by the package database as it
is. The inventory is not pushed after, as nothing changed.

| Family | How |
|---|---|
| FreeBSD | `pkg -n`, exit 1 meaning it would change something |
| Debian, Ubuntu | `apt-get -s` |
| RHEL, Fedora | `dnf --assumeno`, exit 1 meaning it would change something |
| SUSE | `zypper --dry-run` |
| Arch | `pacman --print`. An upgrade is simulated with `pacman -Su --print`, leaving out the `-y` that would refresh |
| Alpine | `apk --simulate` |
| Gentoo | `emerge --pretend` |

## Per OS

| Family | Install | Remove | Refresh |
|---|---|---|---|
| FreeBSD | `pkg install -y` | `pkg delete -y` | `pkg update` |
| Debian, Ubuntu | `apt-get install` | `apt-get remove` | `apt-get update` |
| RHEL, Fedora | `dnf -y install` | `dnf -y remove` | `dnf makecache` |
| SUSE | `zypper install` | `zypper remove` | `zypper refresh` |
| Arch | `pacman -S --needed` | `pacman -R` | `pacman -Sy` |
| Alpine | `apk add` | `apk del` | `apk update` |
| Gentoo | `emerge` | `emerge --depclean` | `emaint sync -a` |

## Holds

| Family | Hold | Unhold |
|---|---|---|
| FreeBSD | `pkg lock -y` | `pkg unlock -y` |
| Debian, Ubuntu | `apt-mark hold` | `apt-mark unhold` |
| RHEL, Fedora | `dnf -y versionlock add` | `dnf -y versionlock delete` |
| SUSE | `zypper addlock` | `zypper removelock` |

- RHEL needs dnf5, or the versionlock plugin, python3-dnf-plugin-versionlock
  for dnf4 or yum-plugin-versionlock for yum. Without it, the task errors
  saying so.
- Arch's `IgnorePkg` in pacman.conf is reported in the inventory, but
  cannot be changed by a job, as that means editing pacman.conf.
- Alpine and Gentoo have no holds, so the task errors.
- After the task, the holds are read again, and the output says if each
  took, such as `held curl` or `not held curl`.

Upgrades are as in [Package Upgrades](package-upgrades.md). On Arch,
installing after a refresh without upgrading is a partial upgrade, which
Arch does not support, so upgrade first where that matters. On Gentoo,
`--depclean` leaves anything still needed.

## From the CMDB

`package_config` tasks set up packages as the `packages` var of the
instance's CMDB system says, which the server hands out as
`config.json`. Each package is `present`, `latest`, `held`, or
`absent`, for the host, and on FreeBSD for each jail under `jails`.
Packages not named are left alone.

Names may be the OS's own, a name under `mapping`, or a perl, python, or
php module, such as `perl:JSON::XS`, `python:requests`, or `php:intl`.
Those are turned into the host's or jail's own names before anything is
planned, via System::InvAndConf::Packages::Names, so one CMDB works on
every OS.

```json
{ "state": { "python:requests": "latest", "perl:JSON::XS": "present", "apache": "latest" },
  "versions": { "python": [ "3.11", "3.12" ] },
  "mapping": { "apache": { "freebsd": "apache24", "debian": "apache2", "rhel": "httpd" } } }
```

- `mapping` :: Names to the package on each OS or distro, by os-release
  `ID`, optionally with its major version, such as `rocky/9`, then each
  of its `ID_LIKE`. `~` means it is not packaged there, so it is left
  out. A jail's mapping is on top of the host's.
- `versions` :: The python and php versions modules are installed for,
  a version or a list of them, one package each. Without it, it is the
  version of what `python3` or `php` points to there. `python:NAME@3.12`
  picks one for that name. A jail's versions are its own.
- `manual` :: Only for the server's drift, so ignored here.

Some OSes only package one version of a language, such as python on
Debian, so asking for another fails. A core perl module resolves to
nothing, as perl has it, except on RHEL, where core modules are packages
of their own. A name that can not be resolved fails the task, saying
why, but the rest of that host or jail is still done. The output says
what each resolved to, such as `python:requests is py311-requests`.

The host is done first, then each jail via `pkg -j`. For each, only the
actions needed are done, in this order, each seeing what those before it
did...

1. refresh :: If the job has `update_db`.
2. unhold :: Held packages wanted `latest`, or `absent` when removing.
3. remove :: Installed packages wanted `absent`, only if the job has
   `allow_remove`. Otherwise each is skipped, saying so, without failing
   the task.
4. install :: Packages not installed, whatever they are wanted as.
5. upgrade :: Installed packages wanted `latest` with an update pending,
   or all of them if pending updates cannot be told or the job has
   `update_db`.
6. hold :: Packages wanted `held` that are not.

Each is done as a `package` task would, with the same commands, dry
runs, and per OS rules, so on Arch, `latest` needs `allow_full`.

- Removing what the agent needs is refused without the job's `force`,
  failing the task: perl, the package manager, the agent's own package,
  or the SSH server on the host, and `pkg` in a jail.
- The package manager may remove what depends on a removed package. The
  output lists those as `also removed`.
- A failed action stops the rest of that host or jail, but not the
  others. A jail that is not running fails the task, but the rest
  are still done.
- The output says what was installed, removed, upgraded, held, or
  unheld, from the packages before and after, or for a dry run, what
  would be.
