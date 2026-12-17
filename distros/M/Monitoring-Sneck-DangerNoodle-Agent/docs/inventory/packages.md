# Packages and Vulnerabilities

## Per OS

| OS | Packages | Vulnerabilities | Pending updates | Holds |
|---|---|---|---|---|
| FreeBSD | `pkg query` | `pkg audit` | `pkg version -vRL=` | locked, via `pkg query` |
| Debian, Ubuntu | `dpkg-query` | `debsecan`, if installed | `apt-get -s upgrade`, phased ones included | `apt-mark showhold` |
| RHEL, Fedora, Rocky, Alma | `rpm` | `dnf updateinfo` | `dnf check-update` | the versionlock files |
| SUSE, openSUSE | `rpm` | `zypper list-patches` | `zypper list-updates` | `/etc/zypp/locks` |
| Arch | `pacman -Q` | `arch-audit`, if installed | `checkupdates`, from pacman-contrib | `IgnorePkg` in pacman.conf |
| Gentoo | `/var/db/pkg` | `glsa-check`, from gentoolkit | not counted | none, skipped |
| Alpine | `apk list` | Trivy, if installed | `apk version` | none, skipped |

- The family is read from `/etc/os-release`.
- Debian and Arch only count vulnerabilities with a fix out, unless
  `vuln_unfixed` is set, as the rest are many and cannot be acted on.
- zypper is run without refreshing the repos, leaving that to the
  system's own timer.
- On FreeBSD, `pkg audit` uses the vulnerability database the daily
  security run fetches, and its age is sent along, so the server can
  spot one that stopped updating.
- Holds are read the same way for system container roots, with the
  dpkg status file standing in for `apt-mark` on Debian, and with `pkg
  -j` for jails. Docker and Podman containers have none, as they are
  rebuilt rather than held. One whose holds cannot be read is listed in
  `skipped_oslvm_holds`.
- Each package has `update_version`, the version a pending update would
  bring, empty if none is pending, or null where that cannot be told,
  as on Gentoo. Jails have it too, via `pkg -j`, as their packages come
  from their own repos. Other containers do not.
- Each package has `repo`, the repo it came from as its package manager
  names it, such as `FreeBSD`, `baseos`, `deb.debian.org/debian
  trixie/main`, or `core`, and `automatic`, true if it was only pulled
  in as a dependency, false if asked for by name. Either is null where
  it cannot be told, see below. Jails have both, via `pkg -j`. Docker
  and Podman containers, read through Trivy, have both null.
- `packages` in `inventory_skip` leaves all five out, along with those
  inside jails and containers.

### Repo and Automatic

| OS | `repo` | `automatic` |
|---|---|---|
| FreeBSD | `pkg query %R` | `pkg query %a` |
| Debian, Ubuntu | `apt-cache policy` over all the names at once, the installed version's source as `site suite/component` | `Auto-Installed` in `/var/lib/apt/extended_states` |
| RHEL, Fedora, Rocky, Alma | `dnf repoquery --installed`, its `from_repo` | its `reason`, `dependency` or `weak-dependency` |
| SUSE, openSUSE | `zypper search --installed-only --details`, the repo holding that version | `/var/lib/zypp/AutoInstalled` |
| Arch | `pacman -Sl`, the sync repo holding that name and version | `pacman -Qd` |
| Gentoo | the `repository` file in its `/var/db/pkg` dir | not in `/var/lib/portage/world`, or a set file it lists |
| Alpine | none | not in `/etc/apk/world` |

- A package installed from a file, or whose installed version is no
  longer in any repo, has no repo. So does one from the AUR.
- rpm alone knows neither, so a RHEL host with only yum has both null.
- Inside system containers the same files are read under the root, and
  on Debian apt-cache is pointed at it. zypper is not, so SUSE
  containers have no repo.

### Repos

| OS | Read from |
|---|---|
| FreeBSD | `pkg -vv`, so overrides are applied, and `pkg -j` for jails |
| Debian, Ubuntu | `sources.list`, and the `.list` and `.sources` files in `sources.list.d` |
| RHEL, Fedora, Rocky, Alma | `/etc/yum.repos.d` |
| SUSE, openSUSE | `/etc/zypp/repos.d` |
| Arch | the repo sections of `pacman.conf` |
| Gentoo | `repos.conf`, over Portage's defaults |
| Alpine | `/etc/apk/repositories` |

Each repo has:

- `name` :: Its ID. On Debian, every entry in a file is one repo, named
  for the file without its extension, or `sources.list` for the main
  one. On Alpine, its tag, or the last two parts of its URL path, such
  as `v3.20/main`.
- `url` :: As configured, with variables such as `$releasever` left
  as is. A Debian file with more than one lists them space separated.
- `enabled` :: If it is used.
- `signed` :: If signatures are checked, or unknown, as for a Gentoo
  repo that does not sync.
- `signing_key` :: The key or keyring it is checked with, if not the
  system's own.
- `priority` :: Its priority, if the family has one.
- `file` :: Where it is set up.
- `managed` :: If it was added by a [repo job](../repos.md).
- `raw` :: What else the family has, such as Debian's suites and
  components.

Repos are read the same way inside jails and system containers. One
whose repos cannot be read is listed in `skipped_oslvm_repos`.

## Automatic Updates

`auto_updates` is one item, for the host only:

- `tool` :: `unattended-upgrades`, `dnf5-automatic`, `dnf-automatic`,
  or `yum-cron`, null if none is installed. Always null on FreeBSD and
  the families other than Debian and RHEL.
- `enabled` :: If it runs. On Debian, `APT::Periodic` must have it on
  and the `apt-daily` timer for it be enabled, or with no such timer,
  `/etc/cron.daily/apt-compat` runs it. On RHEL, any of its timers, or
  the `yum-cron` service, being enabled.
- `policy` :: `security` or `all`. On Debian, `security` if every
  `Origins-Pattern` and `Allowed-Origins` entry is for security
  updates, Ubuntu's release pocket aside, as it never changes. On RHEL,
  from `upgrade_type`, or `update_cmd` for yum-cron.
- `apply` :: `install`, `download`, or `notify`. dnf-automatic's
  `-install`, `-download`, and `-notifyonly` timers say, or else
  `apply_updates` and `download_updates`.
- `reboot` :: `never`, `when_needed`, or `when_changed`, from
  `Automatic-Reboot` or dnf's `reboot`.
- `raw` :: The settings it went by.

## Language Modules

`interpreters` has an item for each of `perl`, `python3`, `python`, and
`php` in PATH, with `path`, `target`, the file it runs with symlinks and
`/etc/alternatives` followed, `version`, and `language_version`, its
`X.Y`. A `python` that is 2.x is left out. The version is asked of each,
php with `-n` so a broken php.ini cannot break it.

`language_modules` has the modules of each that no package installed,
with `language`, `language_version`, `module`, `version`, `source`, and
`path`.

- perl :: Distributions with a `.packlist`, those cpan, cpanm, or a
  `make install` put in. Packages do not ship those.
- python :: Every distribution `importlib.metadata` finds, python 3.8 and
  up, less those whose metadata a package owns.
- php :: The extensions `php -m` lists. Those `php -n -m` lists too are
  compiled in, with `source` `core`. Others are left out if a package
  owns their `.so`.

`source` is `manual`, `core`, or `unknown` where who owns a file cannot
be told, such as on Gentoo. Packages of language modules, such as
`py311-requests` or `libjson-xs-perl`, get `language`,
`language_version`, if the name has one, and `module`, lower cased.
Together, the server can tell whether a module is there however it got
there.

Jails are done via `jexec`, as `oslvm_interpreters` and
`oslvm_language_modules`. A jail whose interpreters cannot be told is in
`skipped_oslvm_interpreters`. Containers are not done, as their
interpreters would have to be run inside them.
`packages.language_modules` in `inventory_skip` skips `language_modules`
and `oslvm_language_modules`.

## Inside OSLVMs

An OSLVM whose root is the host's own `/`, by device and inode, is left
out, as its packages are the host's.

### Jails

On FreeBSD, the packages of each running jail are read from its package
database by the host's pkg, with `pkg -r`, falling back to `pkg -j`, so
the jail needs no pkg of its own. They are checked by the host's `pkg
audit`, given as `name-version`, the same way the ports framework checks
a package, against the host's vulnerability database.

- A jail without a package database has no packages.
- A jail whose packages cannot be read or checked is listed in
  `skipped_oslvms`, so the server leaves what it has for that jail
  alone.
- Without the host's vulnerability database, `oslvm_vulnerabilities` is
  skipped as a whole.

### System Containers

On Linux, the packages of each running LXC, Incus, LXD, and nspawn
container are read through `/proc/$pid/root`, with the host's own tool
pointed at that root. The family goes by the container's
`/etc/os-release`, never the host's tools.

| Family | How |
|---|---|
| Debian, Ubuntu | `dpkg-query --admindir=$root/var/lib/dpkg` |
| RHEL, SUSE | `rpm --root $root` |
| Arch | `pacman --dbpath $root/var/lib/pacman` |
| Alpine | `apk --root $root` |
| Gentoo | `$root/var/db/pkg` |

- A container the host has no tool for, such as Alpine on a host
  without apk, or of an unknown family, is listed in `skipped_oslvms`.
- Their vulnerabilities come from Trivy, `trivy rootfs` on each root
  with OS packages included, as nothing native checks them from outside.
  Without Trivy, `oslvm_vulnerabilities` is skipped as a whole.
- Stopped containers are not read, and are left as they were.

### Docker and Podman

Docker and Podman containers, running or not, get packages and
vulnerabilities from a `trivy image --list-all-pkgs` scan of the image
each was made from, against the local engine, so nothing is pulled.
This covers Podman on FreeBSD too.

- Containers from the same image share one scan, by local image ID.
- An image Trivy will not take by ID is exported with `docker image save`
  or `podman image save` to a temp file in the base dir, scanned, and
  removed.
- Only the image's OS packages are listed as packages. Language
  packages show up through their vulnerabilities.
- Findings have `source` set to `trivy image`, as fixing them means
  rebuilding the image.
- A container whose image has not been scanned yet, or with Trivy not
  installed, is listed in `skipped_oslvms`, so what the server has is
  left alone.

## Trivy

If [Trivy](https://trivy.dev/) is installed, the agent also runs `trivy
rootfs` on `/` for the vulnerabilities of language packages, such as
jars, Python and Node packages, and Go and Rust binaries, which OS
package tools never see. Where there is no native way to check OS
packages, such as on Alpine or Debian without debsecan, Trivy checks
those too. Its findings have a severity, the fixed version, and for
language packages, the file they were found in.

A whole filesystem scan can take minutes, so it runs in the background
once a day, and each inventory sends the last result. A failed scan
keeps the last good one. The last scan is kept in `trivy.json` in the
base dir.

System container roots, and the images of Docker and Podman containers,
are scanned the same way, each set one after another in a single
background run, kept in `trivy-oslvms.json` and `trivy-images.json`. A
system container not scanned yet has its packages sent without
vulnerabilities.

Trivy normally downloads its own vulnerability database. To avoid that
on every machine, point `trivy_server` at a `trivy server` so the agent
needs no database at all, or `trivy_db_repository` at a mirror.

- `trivy` :: `auto` to use it if installed, the default, or `false`.
- `trivy_os` :: `true` to have Trivy check OS packages everywhere too,
  merged with the native tool by CVE, adding its severities and fixed
  versions. Advisories without CVEs, from dnf or glsa-check, cannot be
  merged.
- `trivy_interval` :: Seconds between scans. Default is 86400.
- `trivy_timeout` :: Seconds a scan may take. Default is 1800.
- `trivy_skip_dirs` :: Dirs not to scan. Default is `/proc`, `/sys`,
  `/dev`, `/run`, `/tmp`, and `/var/tmp`.
- `trivy_server` :: URL of a `trivy server` to use.
- `trivy_db_repository` :: Where to get Trivy's database from.
