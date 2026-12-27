# RocksDB::XS

A Perl binding for [RocksDB](https://rocksdb.org), the embedded, persistent key-value store with ordered keys.

```perl
use RocksDB::XS;

my $db = RocksDB::XS->open('mydb', options => {create_if_missing => 1});
$db->put('user:1', 'Alice');
say $db->get('user:1');

my $it = $db->iterator;
for ($it->seek('user:'); $it->valid; $it->next) {
  say $it->key, ' = ', $it->value;
}
```

It covers databases (read-write, read-only, secondary, TTL), column families, write batches, iterators, snapshots,
optimistic and pessimistic transactions, checkpoints, backups, and bulk loading with SST files. All RocksDB options
are passed through unchanged, so the [RocksDB wiki](https://github.com/facebook/rocksdb/wiki) applies directly.

## Installation

RocksDB::XS uses the RocksDB library installed on your system, version 9.6 or newer, including its development
headers.

```sh
zypper install rocksdb-devel        # openSUSE
apt install librocksdb-dev          # Debian, Ubuntu
dnf install rocksdb-devel           # Fedora
brew install rocksdb                # macOS

cpanm RocksDB::XS
```

RocksDB is found with `pkg-config` or in the usual install prefixes. For other locations, set `ROCKSDB_PREFIX` (or
`ROCKSDB_INC` and `ROCKSDB_LIB`) when running `perl Makefile.PL`.

## Documentation

See the [module documentation](lib/RocksDB/XS.pm) (`perldoc RocksDB::XS`), which includes recipes for common tasks.
Maintainers should read [docs/Design.md](docs/Design.md).

## License

Copyright (C) 2026, Sebastian Riedel.

This program is free software, you can redistribute it and/or modify it under the terms of the Artistic License
version 2.0.
