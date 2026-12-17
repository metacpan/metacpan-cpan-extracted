# Package Jobs

`package` jobs install, remove, upgrade, refresh, hold, or unhold
packages with each OS's own package manager, such as apt, dnf, or pkg.
The agent runs the package manager directly, without a shell, and
nothing prompts.

```
dangernoodle job create -t package --action install --package tmux -g web
dangernoodle job create -t package --action remove --package telnet -g web --simulate
dangernoodle job create -t package --action refresh -g lab
dangernoodle job create -t package --action upgrade --full --update-db -g lab --canary-count 1
dangernoodle job create -t package --action install --jail-package www=nginx -i web-01
dangernoodle job create -t package --action hold --package linux-image-amd64 -g db
```

- `--action` :: What to do. Required.
  - `install` :: Installs the given packages. Any already installed are
    skipped.
  - `remove` :: Removes the given packages. Any not installed, or held,
    are skipped. The package manager may also remove packages that
    depend on them.
  - `upgrade` :: Upgrades the given packages, or everything with
    `--full`. Only installed packages are upgraded, held ones are left
    alone, and nothing new is installed. This is the same as a
    `package_upgrade` job.
  - `refresh` :: Only refreshes the package database, such as
    `apt-get update` or `pkg update`. Needs no packages.
  - `hold` :: Holds the given packages at their installed version, so
    upgrades leave them alone and removing them is refused: `pkg lock`,
    `apt-mark hold`, `dnf versionlock add`, or `zypper addlock`. Any not
    installed, or already held, are skipped. RHEL needs dnf5 or the
    versionlock plugin. Arch, Alpine, and Gentoo cannot hold
    packages, so the task errors there.
  - `unhold` :: Releases the given held packages. Any not held are
    skipped.
- `--package` :: The packages to act on, given more than once or comma
  separated. Required for install, remove, hold, and unhold, and for
  upgrade without `--full`. Names are passed to the package manager
  exactly as written, so use the name that OS uses. They may have
  letters, digits, and `+ _ . @ : / -`, and may not start with `-`.
- `--full` :: Upgrade only. Upgrades everything installed instead of
  just the named packages, such as `apt-get dist-upgrade` or
  `pkg upgrade`. To finish the upgrade, the package manager may install
  or remove other packages. It does not apply inside jails.
- `--allow-full` :: Only matters for upgrade, and only on Arch. Arch
  cannot upgrade just some packages, so a named upgrade there fails
  unless this is given, which makes it a full upgrade. Not for hold or
  unhold.
- `--update-db` :: Refreshes the package database before the action, the
  same as `refresh` does. Off by default, leaving it to the system's own
  timers. On Arch, refreshing and then installing without upgrading is a
  partial upgrade, which Arch does not support. Not for hold or unhold.
- `--include-phased` :: Only matters for install and upgrade, and only
  on Ubuntu, which rolls out some updates in phases, apt holding one
  back until it is that machine's turn. With this flag, apt takes them
  right away. Other OSes ignore it. Not for hold or unhold.
- `--jail-package` :: FreeBSD only. `JAIL=names` acts inside that jail
  through `pkg -j`, using the jail's own pkg config. Give it more than
  once for more jails. For refresh, give just `JAIL`. A jail that is not
  running is skipped. If only jails are given, the host is left alone.
- `--simulate` :: Changes nothing. The package manager reports what it
  would do, such as `apt-get -s` or `pkg -n`, and that report is the
  task output. The refresh is skipped too, so the result reflects the
  package database as it is now. Holding and unholding cannot be
  simulated, so they are only listed as not run. This is different from
  `--dry-run`, which checks the job without creating it.

Each action needs its own permission, such as
`job.create.package.install`. See [ACL](../acl.md). Agents only run
`package` jobs if their `job_types` allows it, and the jobs need
signing like any other job. After a real run, the agent pushes its
inventory so the server sees what changed.

## Upgrading Packages

`package_upgrade` jobs are what `vuln fix` builds, and can be made by
hand too. One is the same as `package --action upgrade`, and takes the
same `--package`, `--full`, `--allow-full`, `--update-db`,
`--include-phased`, and `--jail-package` options, described above.
Packages left out, as not installed or held, are reported as skipped,
as is a jail that is not running.

```
dangernoodle job create -t package_upgrade --package openssl,curl -g web
dangernoodle job create -t package_upgrade --full --update-db -g lab --canary-count 1
dangernoodle job create -t package_upgrade --jail-package www=nginx,openssl -i web-01
```

| Family | `--update-db` | Named packages | `--full` |
|---|---|---|---|
| FreeBSD | `pkg update` | `pkg upgrade -y`, plus `-U` without `--update-db` | `pkg upgrade -y` |
| Debian, Ubuntu | `apt-get update` | `apt-get install --only-upgrade` | `apt-get dist-upgrade` |
| RHEL and its relatives | `dnf makecache` | `dnf -y upgrade`, or `yum -y update` | the same, unnamed |
| SUSE, openSUSE | `zypper refresh` | `zypper update`, plus `--no-refresh` without `--update-db` | `zypper update`, or `zypper dup` on Tumbleweed and Slowroll |
| Arch | always, via `-Syu` | only with `--allow-full` | `pacman -Syu --noconfirm` |
| Alpine | `apk update` | `apk upgrade` | `apk upgrade` |
| Gentoo | `emaint sync -a` | `emerge --oneshot --update` | `emerge --update --deep --newuse @world` |

- apt :: Run with `DEBIAN_FRONTEND=noninteractive`,
  `APT_LISTCHANGES_FRONTEND=none`, `APT_LISTBUGS_FRONTEND=none`,
  `NEEDRESTART_MODE=l`, so needrestart only lists what needs restarting,
  and `UCF_FORCE_CONFOLD=1`. Changed config files keep the local
  version, and apt waits up to five minutes for the dpkg lock. If an
  earlier dpkg run was interrupted, it refuses, saying to run
  `dpkg --configure -a` by hand.
- pkg :: Run with `ASSUME_ALWAYS_YES=yes`.
- dnf :: May still refresh metadata that has expired by its own settings,
  even without `--update-db`.
- Full upgrades :: `dist-upgrade` and the others may install or remove
  packages as the package manager decides is needed to finish the
  upgrade, including ones installed by hand. They never move to a new OS
  release.
- Root :: The agent must run as root.

The task's output lists what each package went from and to, and what was
skipped and why. A kernel or libc upgrade leaves the instance needing a
reboot, which `--needs-reboot` jobs can pick up. See
[Inventory](../inventory.md#reboots-needed).
