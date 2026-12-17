# Repo Jobs

`repo` jobs add, remove, enable, or disable package repos. Agents only
add repos in files of their own, named starting with `dangernoodle-`,
and only remove those. Repos set up any other way can be enabled and
disabled, but not changed or removed. Every target is planned before
anything is changed. To keep repos as the CMDB says instead, see
[Repos From the CMDB](../cmdb/repos.md).

```
dangernoodle job create -t repo --action add --repo docker \
    --url https://download.docker.com/linux/debian --suite trixie --component stable \
    --key-url https://download.docker.com/linux/debian/gpg \
    --fingerprint 9DC858229FC7DD38854AE2D88D81803C0EBFCD88 --update-db -g debian-web
dangernoodle job create -t repo --action add --repo local --url 'pkg+https://pkg.example.com/${ABI}/latest' \
    --key-file local.pem --repo-jail www -i host-01
dangernoodle job create -t repo --action disable --repo epel -g rhel --simulate
dangernoodle job create -t repo --action enable --repo v3.20/community -g alpine
dangernoodle job create -t repo --action remove --repo docker -g debian-web
```

- `--action` :: What to do. Required.
  - `add` :: Adds the repo. If one added before has the same name, it
    is updated to what is given, and if nothing differs, skipped. A
    repo of that name set up some other way is refused.
  - `remove` :: Removes a repo added by `add`, and its key.
  - `enable`, `disable` :: Turns a repo on or off. Any already so are
    skipped.
- `--repo` :: The repo, as `inventory list -t repos` shows it. Required.
  On Debian, a repo is a file, named without its extension, or
  `sources.list` for the main one. On Alpine, its tag, or the last two
  parts of its URL path, such as `v3.20/community`. For `add`, only
  letters, digits, and `_ . -`. A repo not there is skipped for
  `remove`, `enable`, and `disable`.
- `--url` :: For `add`, where the repo is. http, https, ftp, or file,
  any with a `pkg+` prefix on FreeBSD. Variables such as `$releasever`
  or `${ABI}` are left for the package manager, so quote them from the
  shell.
- `--url-type` :: For `add` on RHEL, `baseurl`, `mirrorlist`, or
  `metalink`. Default is `baseurl`.
- `--suite`, `--component` :: For `add` on Debian, given more than once
  or comma separated. Components are needed unless the suite is a path
  ending in `/`.
- `--priority` :: For `add`, an integer. 1 to 99 for dnf and zypper. Not
  for apt or apk.
- `--key-file` :: For `add`, the key the repo is signed with. An OpenPGP
  key for apt, dnf, and zypper, armored or binary, and a PEM
  `PUBLIC KEY` block for pkg and apk. One key per file. Binary keys are
  converted to armored form.
- `--key-url` :: For `add`, fetches the key from an http or https URL
  instead. Needs `--fingerprint`.
- `--fingerprint` :: The fingerprint the key must have, checked when the
  job is created. For OpenPGP keys, the key's own, as
  `gpg --show-keys` prints it. For PEM keys, the SHA256 of the file, as
  `sha256` or `sha256sum` prints it. Spaces, colons, and case do not
  matter. Optional with `--key-file`.
- `--key-name` :: For `add` on Alpine with a key, the file name the
  repo is signed as, such as `builder-5f8a2b10.rsa.pub`, as apk finds
  keys by name. Must end in `.pub`.
- `--allow-unsigned` :: For `add`, turns signature checks off. Cannot be
  given with a key, and apk does not support it.
- `--repo-jail` :: FreeBSD only. Acts inside these jails instead of the
  host, given more than once or comma separated.
- `--repo-host` :: With `--repo-jail`, acts on the host too.
- `--update-db` :: Refreshes the package database after, if anything
  changed.
- `--simulate` :: Changes nothing. The task output shows the files that
  would be written, with their contents, and the lines of files that
  would be edited.

The key is read, or fetched and checked, when the job is created, and
goes in the job as text. Signing the job signs the key itself, and
agents never fetch anything. Without a key, the keys the system already
trusts are used, such as Debian's archive keyring or FreeBSD's own,
so signature checks stay on unless `--allow-unsigned` is given.

| Family | Added as | Enabled and disabled by |
|---|---|---|
| FreeBSD | `/usr/local/etc/pkg/repos/dangernoodle-NAME.conf` | a `NAME.conf` override |
| Debian, Ubuntu | `/etc/apt/sources.list.d/dangernoodle-NAME.sources`, the key as its `Signed-By` | `Enabled`, or commenting out `.list` lines |
| RHEL, Fedora, Rocky, Alma | `/etc/yum.repos.d/dangernoodle-NAME.repo` | `enabled` |
| SUSE, openSUSE | `/etc/zypp/repos.d/dangernoodle-NAME.repo`, the key imported | `zypper modifyrepo` |
| Alpine | a line in `/etc/apk/repositories` | commenting the line out |
| Arch, Gentoo | not changed | not changed |

A file the agent edits is checked again just before it is written, and
if it changed since planning, the task fails rather than overwrite it.
On Debian, disabling a `.list` file marks the lines it comments out, so
enabling only uncomments those. The agent reads the repos again after,
so the output says if a change did not take. It then pushes its
inventory, other than for simulated runs. Repo definitions differ by OS,
so target each with a job of its own, such as by group.

Each action needs its own permission, such as `job.create.repo.add`,
and adding with `--allow-unsigned` needs `job.create.repo.add_unsigned`
instead. See [ACL](../acl.md). A repo is code that runs as root the next
time anything is installed, so agents only run `repo` jobs if their
`job_types` allows it, and the jobs need signing like any other job.
