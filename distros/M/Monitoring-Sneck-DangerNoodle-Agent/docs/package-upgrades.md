# Package Upgrades

`package_upgrade` tasks upgrade packages with the OS's own package
manager. Commands run without a shell, stdin, or terminal, so package
names can never be read as anything else. It needs
the agent to run as root.

- Only packages already installed are upgraded. Nothing new is
  installed, and named packages that are not installed are reported as
  skipped.
- Held or locked packages are left alone and reported as held.
- The output says what each package went from and to, and what was
  skipped and why.
- The inventory is pushed straight after, so the server sees what
  changed.
- The run timeout covers every step.

## Job Details

- `packages` :: Names of packages to upgrade.
- `full` :: If true, everything is upgraded instead, and `packages` is
  ignored.
- `allow_full` :: If true, on Arch, which cannot upgrade only some
  packages, a full upgrade is done instead. Without it,
  those refuse.
- `update_db` :: If true, the package database is refreshed first. Off
  by default, leaving that to the system's own timers.
- `include_phased` :: If true, updates being phased in are taken too.
  See [Phased Updates](#phased-updates).
- `jails` :: FreeBSD only. A hash of jail names to the packages to
  upgrade inside each, via `pkg -j`, so the jail's own pkg config and
  ABI are used. Only what that jail has installed and not locked is
  upgraded. A jail that is not running, or has no pkg, has its names
  reported as skipped. `full` does not reach into jails, and with only
  `jails` given, the host is left alone.

## Per OS

The family is read from `/etc/os-release`, except on FreeBSD.

| Family | Refresh, with `update_db` | Named packages | Full |
|---|---|---|---|
| FreeBSD | `pkg update` | `pkg upgrade -y` | `pkg upgrade -y` |
| Debian, Ubuntu | `apt-get update` | `apt-get install --only-upgrade` | `apt-get dist-upgrade` |
| RHEL, Fedora | `dnf makecache` | `dnf -y upgrade` | `dnf -y upgrade` |
| SUSE | `zypper refresh` | `zypper update` | `zypper update`, `zypper dup` on Tumbleweed and Slowroll |
| Arch | always, via `-Syu` | full only, with `allow_full` | `pacman -Syu --noconfirm` |
| Alpine | `apk update` | `apk upgrade` | `apk upgrade` |
| Gentoo | `emaint sync -a` | `emerge --oneshot --update` | `emerge --update --deep --newuse @world` |

- FreeBSD :: `-U` is given unless refreshing, so pkg does not refresh on
  its own. `ASSUME_ALWAYS_YES=yes` is set. Only packages are upgraded,
  never the base system.
- Debian :: See below.
- RHEL :: `yum` is used if dnf is missing. dnf may still refresh
  metadata that has expired by its own settings.
- SUSE :: `--no-refresh` is given unless refreshing. Tumbleweed and
  Slowroll are rolling releases, and `zypper dup` is how those are meant
  to be upgraded.
- Arch :: Does not support upgrading only some packages, so named
  upgrades need `allow_full` and then upgrade everything.
- Gentoo :: `--ask=n` is given. Builds can take a while, so give these
  jobs a long run timeout.

`LC_ALL=C` and a PATH with the sbin dirs are set for all of them.

## Debian and Ubuntu

apt is run with...

- `DEBIAN_FRONTEND=noninteractive` :: No debconf prompts.
- `APT_LISTCHANGES_FRONTEND=none` :: No changelogs.
- `APT_LISTBUGS_FRONTEND=none` :: No bug reports.
- `NEEDRESTART_MODE=l` :: needrestart only lists what needs restarting,
  and restarts nothing.
- `UCF_FORCE_CONFOLD=1`, and dpkg told to keep old configs :: Changed
  config files keep the local version.

It waits up to five minutes for the dpkg lock, such as when
unattended-upgrades is running. If an earlier dpkg run was interrupted,
it refuses, saying to run `dpkg --configure -a`, rather than finishing
someone else's half-done upgrade.

## Phased Updates

Ubuntu rolls some updates out in phases, and apt holds one back until
the machine's turn comes, so an upgrade can leave it out. With
`include_phased`, apt is told to take them anyway, via
`APT::Get::Always-Include-Phased-Updates`. Only apt has phased updates,
so the other families leave it be.

## Full Upgrades

`dist-upgrade` and the other full upgrades may install or remove
packages to finish the upgrade, as the package manager decides. On
Debian that can include removing packages that were installed by hand
if they conflict with the upgrade, so look at what `apt-get -s
dist-upgrade` would do first on machines that matter. They never move
to a new OS release.

## Rebooting

Nothing is restarted or rebooted. If the upgrade needs a reboot, the
inventory pushed after says so, and the server can list and target the
instances that need one.
