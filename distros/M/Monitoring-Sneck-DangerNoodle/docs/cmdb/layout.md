# Layout and Matching

## The Dir

`cmdb_dir` holds one
[Shell::Var::Reader::CMDB](https://metacpan.org/pod/Shell::Var::Reader::CMDB)
CMDB per slug, each in a dir named after the slug.

```
cmdb_dir/
  www/
    .shell_var_reader
    munger.pl
    cmdb/                     the YAML CMDB, see Writing Vars
    web/web-01.sh             a dir per group, a file per instance
    json_confs/web-01.json    generated
    yaml_confs/web-01.yaml
    toml_confs/web-01.toml
    shell_confs/web-01.sh
```

Only the generated dirs are read. The group dirs, the shell files,
`cmdb/`, and the munger are the generator's, and what they hold ends
up in the JSON. See [Setting Up a CMDB](getting-started.md) for the
whole tree with every file, and [Writing Vars](vars.md) for what goes
where.

## The Path

`cmdb_path` says where in `cmdb_dir` the generated configs are, not the
sources they are generated from. It only finds them; it does not name
or match anything. Placeholders are `$name` or `${name}`.

- `$slug` :: The slug.
- `$group` :: The primary group.
- `$instance` :: The instance's name.
- `$system` :: A system name, for paths not named after instances.
- `$conf_type` :: `json_confs`, `yaml_confs`, `toml_confs`, or
  `shell_confs`.
- `$conf_ext` :: `json`, `yaml`, `toml`, or `sh`.

The default, `$slug/$conf_type/$instance.$conf_ext`, is the layout
above, so for the slug `www` and the instance `web-01`:

```
www/json_confs/web-01.json
www/yaml_confs/web-01.yaml
www/toml_confs/web-01.toml
www/shell_confs/web-01.sh
```

`$conf_type/$system.$conf_ext` reads a single CMDB in `cmdb_dir`
itself, for a fleet of one slug, or one whose systems are not named
after instances.

## Naming and Matching

Each system is named by its full name, `slug:group:instance`, read from
its vars:

1. `DN_FULL_NAME` :: The full name, such as `www:web:web-01`. If set,
   it is used as is.
2. `SLUG`, `GROUP`, and `INSTANCE` :: Joined into the full name when
   `DN_FULL_NAME` is not set.

`cmdb_full_name_var`, `cmdb_slug_var`, `cmdb_group_var`, and
`cmdb_instance_var` change which vars are read, see
[Configuration](../configuration.md). The
[munger](getting-started.md#the-munger) can fill `DN_FULL_NAME` in from
the dirs for every system.

The full name is what `cmdb list` shows and `cmdb show` and
`--allow-default-cmdb` take. A system is bound to the instance with
that full name. One no instance has is kept unmatched, as a job may use
it as the default, see [Handing Out Configs](jobs.md#handing-out-configs).

A config is an `error` and not synced if it can not be read, has no full
name, or has the same full name as another. While any config can not be
read or has no full name, no system is removed, as there is no telling
which system it was.

## Unmatched and Unbound

`cmdb list` shows each system by its full name with `match_note`, and
with `--unmatched`, only those whose full name no instance has.

The other side is `instance list --no-cmdb`, instances no system is
bound to. They never match `--var`, and a config job targeting one is
refused unless it allows missing or default systems. The
[extend](../librenms.md) counts both, as `cmdb.unmatched` and
`instances.no_cmdb`.

```
dangernoodle cmdb list --unmatched
dangernoodle instance list --no-cmdb --online
```
