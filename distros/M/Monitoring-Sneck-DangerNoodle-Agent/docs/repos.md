# Repo Jobs

`repo` tasks add, remove, enable, or disable package repos, via
[System::InvAndConf::Packages](https://github.com/VVelox/System-InvAndConf). Every
target is planned before anything is changed, so a task that cannot be
done fails without touching anything. Files are written by the agent
itself, to a temp file and then renamed into place, and commands run
without a shell. Anything but a dry run needs the agent to run as root.

Repos are only ever added in files of their own, named starting with
`dangernoodle-`, and only those can be removed. Repos set up any other
way can be enabled and disabled, but not changed or removed.

A repo is code that runs as root the next time anything is installed, so
limit `repo` jobs to machines that need them
([Limiting Job Types](tasks.md#limiting-job-types)) and sign them
([Signing](signing.md)).

## Job Details

- `action` :: What to do. Required.
  - `add` :: Adds the repo. If one added before has the same name, it is
    updated to what is given, and if nothing differs, skipped. A repo of
    that name set up some other way is refused.
  - `remove` :: Removes a repo added by `add`, and its key.
  - `enable`, `disable` :: Turns a repo on or off. Skipped if already
    so.
- `name` :: The repo, as the inventory lists it. Required. For `add`,
  letters, digits, and `_ . -`, starting with a letter or digit.
- `url` :: For `add`, where the repo is. http, https, ftp, or file, plus
  `pkg+http` and `pkg+https` on FreeBSD. Variables such as
  `$releasever` or `${ABI}` are left for the package manager.
- `url_type` :: For `add` on RHEL, `baseurl`, `mirrorlist`, or
  `metalink`. Default is `baseurl`.
- `key` :: For `add`, the key to check the repo with, as text. An
  ASCII-armored OpenPGP key for apt, dnf, and zypper, and a PEM public key for
  pkg and apk. Without one, the keys the system already trusts are used.
- `key_name` :: For `add` on Alpine with a key, its file name, such as
  `builder-5f8a2b10.rsa.pub`, as apk finds keys by the name the repo is
  signed with.
- `allow_unsigned` :: For `add`, turns signature checks off. Cannot be
  given with a key, and apk cannot do it.
- `suites`, `components` :: For `add` on Debian, arrays. Components are
  needed unless the suite is a path ending in `/`.
- `priority` :: For `add`, an integer. 1 to 99 for dnf and zypper. Not
  for apt or apk.
- `jails` :: FreeBSD only. Array of jails to act inside, instead of the
  host. Their files are written under the jail's path from `jls`.
- `host` :: With `jails`, act on the host too.
- `update_db` :: Refresh the package database after, if anything
  changed.
- `dry_run` :: If true, nothing is changed, and the output shows what
  would be, with the contents of files written and the lines of files
  edited.

A repo that is not there is skipped for `remove`, `enable`, and
`disable`, so one job can cover machines that have it and those that
do not. A file edited is checked again just before it is written, and if
it changed since planning, the task fails rather than overwrite it.

The output says what changed, reading the repos again after, so a change
that did not take says so. The inventory is pushed after, other than for
dry runs.

## Per OS

| Family | Added as | Enabled and disabled by |
|---|---|---|
| FreeBSD | `/usr/local/etc/pkg/repos/dangernoodle-NAME.conf` | a `NAME.conf` override |
| Debian, Ubuntu | `/etc/apt/sources.list.d/dangernoodle-NAME.sources` | `Enabled` in `.sources`, commenting out `.list` lines |
| RHEL, Fedora, Rocky, Alma | `/etc/yum.repos.d/dangernoodle-NAME.repo` | `enabled` in the repo's section |
| SUSE, openSUSE | `/etc/zypp/repos.d/dangernoodle-NAME.repo` | `zypper modifyrepo` |
| Alpine | a line in `/etc/apk/repositories` after `# dangernoodle NAME` | commenting the line out |
| Arch, Gentoo | not changed | not changed |

- FreeBSD :: The key goes in `/usr/local/etc/pkg/keys`, used as
  `signature_type: pubkey`. Without one, the system's own keys in
  `/usr/share/keys/pkg` are used. A URL starting `pkg+` gets
  `mirror_type: srv`. Enabling or disabling a repo not added writes
  `NAME: { enabled: no }` to `/usr/local/etc/pkg/repos/NAME.conf`, read
  after `/etc/pkg`. If that file is already there and only sets up that
  repo, its `enabled` is changed instead. If it sets up others, the task
  errors.
- Debian :: The key goes in `/etc/apt/keyrings` as the repo's
  `Signed-By`, so it is trusted for that repo alone. Every entry in a
  file is one repo, named for the file without its extension, or
  `sources.list` for the main one. Disabling a `.list` file comments its
  entries out starting with `#dangernoodle-disabled#`, and enabling only
  uncomments those, never lines commented out by hand.
- RHEL :: The key goes in `/etc/pki/rpm-gpg` as the repo's `gpgkey`,
  imported by dnf when first used.
- SUSE :: The key goes in `/etc/pki/rpm-gpg` and is imported with
  `rpm --import`. Removing the repo leaves it in the rpm database, as
  other repos may be signed with it.
- Alpine :: A commented-out URL counts as a disabled repo, as that is
  how Alpine ships those not used, so `enable` turns on community and
  the like. The key goes in `/etc/apk/keys` under `key_name`. One
  already there with other contents is refused.
- Arch and Gentoo :: Repos are listed in the inventory, but not changed,
  as that means editing pacman.conf or repos.conf. The task errors.

## From the CMDB

`repo_config` tasks set up repos as the `repos` var of the instance's
CMDB system says, which the server hands out as `config.json`.

```json
{ "repos": {
    "vendor": { "url": "https://vendor.example.com/apt", "suites": [ "trixie" ],
                "components": [ "main" ], "key": "-----BEGIN PGP PUBLIC KEY BLOCK-----\n..." },
    "epel":   { "state": "disabled" },
    "old":    { "state": "absent" } },
  "jails": { "www": { "repos": { "FreeBSD": { "state": "enabled" } } } } }
```

- state :: `present` (default; adds or updates), `absent` (removes),
  `enabled`, or `disabled`.
- url, url_type, key, key_name, allow_unsigned, suites, components,
  priority :: For `present`, as for a `repo` task's add. `url` is
  required.
- jails :: FreeBSD only. Each jail's own `repos`, done inside it while
  it runs.

Repos not named are left alone. As with `repo` tasks, only repos added
by DangerNoodle can be `present` or `absent`, so a CMDB naming another
repo `present` fails that repo.

The host is done first, then each jail, a repo at a time, each planned
after those before it were done, as Alpine keeps every repo in one
file. A repo failing does not stop the rest, but fails the task.

- allow_remove :: Repos wanted `absent` are only removed with this.
  Otherwise each is skipped, saying so, without failing the task.
- update_db :: Refreshes the package database of the host or jail once
  its repos are done, if anything changed.
- dry_run :: Lists what would be done, changing nothing.
