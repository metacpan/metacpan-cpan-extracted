# Locale From the CMDB

A system's `locale` var says what the instance's default locale is and
which locales it has. `locale_config` jobs apply it and `cmdb drift`
checks it. On FreeBSD, its running jails are set up the same way. On the
agent side, see the agent's
[Locale Jobs](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle-Agent/blob/main/docs/locale.md).

```json
{ "locale": {
    "default": { "LANG": "en_US.UTF-8", "LC_TIME": "en_GB.UTF-8" },
    "available": [ "en_US.UTF-8", "en_GB.UTF-8" ],
    "remove": [ "fr_FR.UTF-8" ],
    "exclude_jails": [ "build" ] } }
```

- `default` :: `LANG`, the `LC_*` categories except `LC_ALL`, and
  `LANGUAGE`, such as `en_US:en`. Exact, so those not given are removed.
  An empty hash clears it.
- `available` :: Locales to add.
- `remove` :: Locales to remove. Not `C`, `POSIX`, `C.UTF-8`, or one
  `default` uses.
- `available_exact` :: True to remove every locale not in `available`,
  except those and the ones the default uses. Not with `remove`.
- `exclude_jails` :: Jails left alone, or `"*"` for all of them.

Names are compared with the codeset folded, so `en_US.utf8`, as glibc's
`locale -a` lists it, is `en_US.UTF-8`. Anything left out is left alone.

## Where It Goes

- Default :: `localectl set-locale` where systemd runs. Otherwise the
  lines setting it are replaced in `/etc/default/locale` on Debian and
  Ubuntu, `/etc/env.d/02locale` on Gentoo (followed by `env-update`),
  `/etc/profile.d/locale.sh` on Alpine, or `/etc/locale.conf`. On
  FreeBSD, `lang`, `charset`, and the `setenv` of the `default` class in
  `/etc/login.conf`, its other settings kept, then `cap_mkdb`.
- Locales :: On Debian, Ubuntu, Arch, and Gentoo, uncommented or added
  in `/etc/locale.gen`, with the charset from
  `/usr/share/i18n/SUPPORTED`, or commented out to remove them, then
  `locale-gen`.

Only new logins and services started afterwards see a new default.
Nothing is restarted.

A jail's files are written from the host and `cap_mkdb` run there, so
nothing runs inside the jail. A file there reached through a symlink
inside the jail is refused.

## Refused

These fail the task, the rest still being done:

- A locale glibc does not know, i.e. not in `/usr/share/i18n/SUPPORTED`.
- Adding a locale on RHEL and kin, where each language is a
  `glibc-langpack` package, such as `glibc-langpack-de`, or on SUSE,
  `glibc-locale`. Install those via the [packages](packages.md) var,
  which [ensure](ensure.md) sets up first.
- Adding one FreeBSD does not have in `/usr/share/locale`.
- Removing one where `locale.gen` does not decide what is there: RHEL
  and kin, SUSE, Alpine, FreeBSD, and Debian with `locales-all`. So
  `available_exact` on FreeBSD is always refused, as every locale is
  part of the base system.
- A default needing a locale that is not there and will not be. The
  default is left as it is.

On Alpine, musl takes any locale name, so `available` adds nothing.

## Setting It Up

```
dangernoodle job create -t locale_config -g web --simulate
dangernoodle job create -t locale_config -g web
```

The flags every config job takes, such as `--simulate`, and what an
invalid var does, are on [Config Jobs](config-jobs.md).

## Drift

`cmdb drift` gives `locale_default` rows, one per variable given or set,
and `locale_available` rows, one per locale in `available` or `remove`,
and with `available_exact`, one named `others` listing those there but
not wanted. A jail's rows start with `jail/NAME|`. Jails are checked when
they have a locale in the inventory, so a jail the agent could not read
is still checked against what was last read.

With `locale.available` in the agent's `inventory_skip`, which locales are there is not
known, so `locale_available` rows are `unknown`.
