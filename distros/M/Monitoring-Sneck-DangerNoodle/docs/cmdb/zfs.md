# ZFS From the CMDB

A system's `zfs` var says which ZFS datasets the instance should have.
`zfs_config` jobs apply it and `cmdb drift` checks it. Datasets only,
never pools. Datasets and properties not named are left alone. On the
agent side, see the agent's
[Storage Jobs](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle-Agent/blob/main/docs/storage.md).

```json
{ "zfs": {
    "datasets": {
      "zroot/srv":      { "properties": { "compression": "zstd", "atime": "off" } },
      "zroot/srv/pg":   { "properties": { "recordsize": "16K", "mountpoint": "/var/db/postgres" } },
      "zroot/vm/web01": { "type": "volume", "properties": { "volsize": "40G" } },
      "zroot/srv/b":    { "inherit": [ "compression" ] },
      "zroot/srv/old":  { "state": "absent" } } } }
```

- `state` :: `present`, the default, or `absent`.
- `type` :: `filesystem`, the default, or `volume`, which needs
  `volsize` when made.
- `properties` :: Names to values, set where they differ. Sizes may be
  given as `16K` and the like.
- `inherit` :: Properties to reset to inherited, where set on the dataset.

Encryption (`encryption`, `keyformat`, `keylocation`, `pbkdf2iters`) is
not supported yet. A dataset shared with `sharenfs` or
`sharesmb` is shared from here, not the [shares var](shares.md). A var
in a role fits hosts without ZFS when the munger leaves it off them,
see [Conditional Vars](vars.md#conditional-vars).

## Setting It Up

```
dangernoodle job create -t zfs_config -g db --simulate
dangernoodle job create -t zfs_config -g db --allow-remove
```

Missing datasets are made, parents first, then differing properties are
set, those to inherit reset, and datasets wanted absent destroyed, deepest
first. Changing `mountpoint` remounts the dataset. Nothing is
done unless ZFS is loaded and the pool imported.

- `--allow-remove` :: Needed to destroy datasets wanted `absent`.
- `--force` :: Allows destroying a dataset with children or snapshots,
  with `zfs destroy -r`, and shrinking a volume.

Even with `--force`, a pool's root dataset, a boot environment, one
under `*/ROOT`, and those holding `/`, `/boot`, `/home`, `/usr`, `/var`,
or the agent's dir are never destroyed. Changing a property only
settable when a dataset is made, such as `casesensitivity`, fails that
step. The flags every config job takes, such as `--simulate`, and what
an invalid var does, are on [Config Jobs](config-jobs.md).

## Drift

Each dataset is compared with the datasets in the inventory, which
reports properties set on them or inherited from a parent. A dataset
drifts if it is missing, of the other type, or wanted absent but there.
A property drifts if its value differs, sizes compared as bytes, and is
`unknown` if not set anywhere, as defaults are not reported. One to
inherit drifts if it is set on the dataset.

## Capture

`cmdb capture` gives the datasets with properties set on them, only
those properties whose source is local. See [Capture](capture.md).
