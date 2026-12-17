# Locale Jobs

`locale_config` tasks set up the default locale and which locales there
are, as the `locale` var of the instance's CMDB system says, which the
server hands out as `config.json`. The work is done by
[System::InvAndConf::Locale](https://github.com/VVelox/System-InvAndConf).
On FreeBSD, running jails are set up too.

## The Config

```json
{ "default": { "LANG": "en_US.UTF-8", "LC_TIME": "en_GB.UTF-8" },
  "available": [ "en_US.UTF-8", "en_GB.UTF-8" ],
  "remove": [ "fr_FR.UTF-8" ],
  "available_exact": false,
  "exclude_jails": [ "build" ] }
```

- default :: `LANG`, the `LC_*` categories but `LC_ALL`, and
  `LANGUAGE`. Exact, so those not given are removed.
- available :: Locales to add.
- remove :: Locales to remove. Not `C`, `POSIX`, `C.UTF-8`, or one the
  default uses.
- available_exact :: Remove every locale not in `available`, but for
  those and the ones the default uses. Not with `remove`.
- exclude_jails :: Jails left alone, or `*` for all.

See the server's
[Locale From the CMDB](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle/blob/main/docs/cmdb/locale.md)
for more.

## What Is Done

- Locales :: On Debian, Ubuntu, Arch, and Gentoo, uncommented or added
  in `/etc/locale.gen`, or commented out, then `locale-gen`.
- Default :: `localectl set-locale` where systemd runs. Otherwise the
  lines setting it in `/etc/default/locale` on Debian,
  `/etc/env.d/02locale` on Gentoo, then `env-update`,
  `/etc/profile.d/locale.sh` on Alpine, or `/etc/locale.conf`. On
  FreeBSD, the `default` class of `/etc/login.conf`, then `cap_mkdb`.

A jail's files are written from the host and `cap_mkdb` run there, so
nothing runs inside the jail. A file there reached through a symlink
inside the jail is refused. A failed step stops the rest of that host or
jail, but not the others.

Only new logins and services started after see a new default. Nothing
is restarted.

## Refused

These fail the task, the rest of it still being done:

- A locale glibc does not know, not in `/usr/share/i18n/SUPPORTED`.
- Adding one on RHEL and kin, which is a `glibc-langpack` package, or on
  SUSE, `glibc-locale`, for the packages var.
- Adding one FreeBSD does not have in `/usr/share/locale`.
- Removing one where locale.gen does not decide what is there: RHEL and
  kin, SUSE, Alpine, FreeBSD, and Debian with `locales-all`.
- A default needing a locale that is not there and will not be.
