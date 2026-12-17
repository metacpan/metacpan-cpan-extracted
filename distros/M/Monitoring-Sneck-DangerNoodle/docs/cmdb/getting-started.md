# Setting Up a CMDB

One slug, `www`, from an empty dir to a nightly ensure cron, with
every file shown. It assumes
[Shell::Var::Reader](https://metacpan.org/pod/Shell::Var::Reader) is
installed where the CMDB is generated, and that the instances are
registered, here `web-01` and `web-02` in the group `web` and `db-01`
in `db`.

## The Tree

```
/srv/cmdb/                       cmdb_dir
  www/                           one Shell::Var::Reader CMDB per slug
    .shell_var_reader            marks the base dir
    munger.pl                    see below
    cmdb/
      .cmdb_type                 YAMLwithRoles
      default.yaml               the whole slug
      roles/
        web.yaml                 what a web host is
        db.yaml
      web-01.yaml                one host
      web-02.yaml
      db-01.yaml
    web/                         one dir per group
      web-01.sh                  one file per instance
      web-02.sh
    db/
      db-01.sh
    json_confs/                  generated
    yaml_confs/
    toml_confs/
    shell_confs/
```

A dir per slug, named after the slug, under `cmdb_dir`. In it, a dir
per group, named after the group, holding a shell file per instance,
named after the instance. `cmdb/` is the YAML CMDB, with `.cmdb_type`
saying so, as Shell::Var::Reader's own default is TOML. The four
generated dirs are what DangerNoodle reads, which is what the default
`cmdb_path`, `$slug/$conf_type/$instance.$conf_ext`, says. See
[Layout and Matching](layout.md).

```
mkdir -p /srv/cmdb/www/cmdb/roles /srv/cmdb/www/web /srv/cmdb/www/db
touch /srv/cmdb/www/.shell_var_reader
echo YAMLwithRoles > /srv/cmdb/www/cmdb/.cmdb_type
```

Keep `/srv/cmdb` in git. Committing the generated dirs too makes a
pull request show what each host's config comes out as. Leaving them
out and generating on the server keeps the repo small. Either works.

## The System Files

A system file is a shell script `shell_var_reader` runs, and every
variable it sets becomes a top level var of the system, as a string.
It is the place for the few flat things only that host knows. It may
be empty; the instance gets a system either way. Nothing nested goes
in it, as that is what the YAML is for.

```sh
# web/web-01.sh
SITE="dc1"
RACK="r12"
```

Shell::Var::Reader adds `SYSTEM_NAME`, the instance name, unless the
file sets it.

## The YAML

For each instance, the YAML CMDB reads `cmdb/$instance.yaml`, then
`cmdb/default.yaml`, then each role either of them lists under
`roles`, from `cmdb/roles/$role.yaml`. The first file to set a plain
value wins, hashes are merged a key at a time, and lists are joined,
so a host that lists a time server adds one rather than replacing the
slug's. Roles cannot list roles. The result is merged over the shell
vars, winning where both set something.

So what a kind of host is goes in a role, what the whole slug shares
in `default.yaml`, and what only one host has in its own file.

```yaml
# cmdb/default.yaml
time:
  timezone: America/Chicago
  daemon: chrony
  servers:
    - ntp1.example.com
    - ntp2.example.com
logging:
  remote:
    - host: log1.example.com
      protocol: tls
      ca_file: /etc/ssl/log-ca.pem
users:
  groups:
    ops: { gid: 2000 }
  users:
    jdoe:
      uid: 2001
      groups: [ ops ]
      shell: /bin/sh
      ssh_keys:
        - "ssh-ed25519 AAAAC3... jdoe@laptop"
```

```yaml
# cmdb/roles/web.yaml
NGINX_WORKERS: 4
packages:
  state:
    nginx: latest
services:
  state:
    nginx: enabled_started
files:
  /usr/local/etc/nginx/nginx.conf:
    template: nginx/nginx.conf.tt
    mode: "0644"
    check: "nginx -t -c %s"
    notify: { nginx: reload }
```

```yaml
# cmdb/roles/db.yaml
packages:
  state:
    postgresql: latest
  mapping:
    postgresql:
      freebsd: postgresql17-server
      debian: postgresql
services:
  state:
    postgresql: enabled_started
zfs:
  datasets:
    zroot/pg:
      properties: { recordsize: 16K, mountpoint: /var/db/postgres }
```

```yaml
# cmdb/web-01.yaml
roles:
  - web
mounts:
  mounts:
    /srv/nfs:
      device: nas:/export/srv
      fstype: nfs
      options: ro,soft
```

```yaml
# cmdb/web-02.yaml
roles:
  - web
```

```yaml
# cmdb/db-01.yaml
roles:
  - db
cabling:
  em0: { switch: core-sw1, port: Ethernet12 }
```

`NGINX_WORKERS` is not a var DangerNoodle knows. It is there for the
template below, and for `--var NGINX_WORKERS=4` on a job. The `zfs`
var is for db hosts on ZFS, see
[Conditional Vars](vars.md#conditional-vars) for leaving it off those
on UFS. The `mapping` names the package on
each OS, while the nginx path is FreeBSD's, so a mixed fleet needs a
web role per OS. See [Writing Vars](vars.md) for all of this,
and each var's page for what it takes.

## The Munger

DangerNoodle names each system by its full name, `slug:group:instance`,
from its `DN_FULL_NAME` var, or else from its `SLUG`, `GROUP`, and
`INSTANCE` vars, and binds it to the instance of that name. A config
with neither is not synced. The group dir is not in what is generated,
so it has to come from the vars. The generator runs each system
file with its group dir as the working dir, and runs the base dir's
`munger.pl` after the YAML is merged in, so the full name can be
filled in from the dirs once and for all:

```perl
# munger.pl
use Cwd qw(getcwd);
use File::Basename qw(basename dirname);

my $group_dir = getcwd();
$found_vars->{DN_FULL_NAME}
	//= join( ':', basename( dirname($group_dir) ), basename($group_dir), $found_vars->{SYSTEM_NAME} );
```

## Generating

```
cd /srv/cmdb/www
cmdb_shell_var_reader
cmdb_shell_var_reader web/web-01.sh
cat json_confs/web-01.json
```

The first does every system, the second only one, and `-d` names the
dir instead of running from inside it. Each system is written out four
times, as JSON, YAML, TOML, and shell. The JSON is what DangerNoodle
parses, and the rest are kept for handing out.

DangerNoodle never runs this. Run it from a git hook or a cron after
pulling, then sync.

## Syncing

In `dangernoodle.yaml`:

```yaml
cmdb_dir:           "/srv/cmdb"
cmdb_sync_interval: 300
files_dir:          "/srv/files"
```

```
dangernoodle cmdb sync --dry-run
dangernoodle cmdb sync
dangernoodle cmdb list
dangernoodle cmdb list --unmatched
dangernoodle cmdb show www:web:web-01
```

`cmdb list` shows each system by its full name, and why if no instance
has it. `cmdb show` prints its merged vars. See
[Syncing](sync.md) for what the report says and what to do about it.

## The Template

Templates live in `files_dir`, not the CMDB, and are rendered on the
server with the instance's vars. See [Managed Files](../files.md).

```
# /srv/files/templates/nginx/nginx.conf.tt
worker_processes [% NGINX_WORKERS %];
http {
    server {
        server_name [% dn.hostname %];
    }
}
```

```
dangernoodle files sync
dangernoodle files render nginx/nginx.conf.tt www:web:web-01
```

With `cmdb_sync_interval` set, `files_dir` is synced along with the
CMDB.

## Drift, Then Ensure

```
dangernoodle cmdb drift -s www --drift-only
dangernoodle job create -t ensure -s www --simulate
dangernoodle job create -t ensure -g web --canary-count 1 --verify-gate
dangernoodle cron create ensure-www -c '0 3 * * *' -t ensure -s www --skip-offline
dangernoodle cmdb coverage -s www
dangernoodle instance list --not-ensured 7d
```

Drift says what each host would change before anything runs. The
simulated ensure shows the edits and commands. The real one sets a
canary up first and holds the rest if it still drifts afterwards. Then
the cron keeps every host that way. See [Ensure Jobs](ensure.md) and
[Drift and Coverage](drift.md).

Ensure leaves `network` out. A network change must have a confirm
window, and is pushed on its own:

```
dangernoodle job create -t network_config -g web --confirm 120
```

## Starting From a Host You Have

A host already set up the way it should be can write its own vars:

```
dangernoodle cmdb capture -i web-01 --area services,packages
dangernoodle cmdb capture -g web --area services,packages --disagree
```

It prints YAML, in the shape of a host file. Paste what every host of
the kind shares into its role, and what is one host's own into that
host's file. See [Capture](capture.md).

## Checking a Change Before Merging

A CI job can say what a pull request would change before it is merged.
Set `cmdb_preview_root`, check the pull request out under it, generate
there, and preview the sync.

```yaml
cmdb_preview_root: "/var/db/dangernoodle/previews"
```

```
cmdb_shell_var_reader -d /var/db/dangernoodle/previews/pr-42/www
dangernoodle cmdb sync --dry-run --dir /var/db/dangernoodle/previews/pr-42 --json
```

The dry run lists, per instance, what a run would act on under the new
vars, flags the risky ones, and says which managed files would render
differently. See [Previewing a Change](sync.md#previewing-a-change).
