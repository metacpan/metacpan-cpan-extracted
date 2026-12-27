# RocksDB::XS Design

This document explains how the binding is built and, more importantly, *why*. It is meant for maintainers and should
be read before changing the C code. User documentation lives in the POD.

## Goals

The binding should keep working for a long time with very few changes, and it should just work wherever RocksDB is
installed with its development headers. Almost every decision below follows from that.

## Binding the C API, and only the C API

RocksDB has two public APIs: the C++ headers and a flat C API in `rocksdb/c.h`. We use only the C API, from plain C.

- **Stability.** Between major releases since 7.x, `c.h` lost only 1 to 4 functions each, almost all of them
  individual option setters. The C++ headers change much more. Before every release, compare the functions we use
  across the oldest and newest supported versions (see "Checking a new RocksDB release" below).
- **No C++ toolchain.** The module only needs a C compiler. There are no C++ ABI issues, and no clashes between Perl's
  macros and C++ headers.
- **Same as other languages.** Rust, Go and others bind the same C API, so its problems get noticed and fixed
  upstream.

The minimum supported version is 9.6, what openSUSE Leap 16.0 ships. RocksDB is never bundled: distributions handle
compression libraries, security updates and platform quirks far better than a bundled copy could.

## Options are strings

We never bind individual option setters, because those are exactly the functions RocksDB removes. Instead, all options
go through `rocksdb_get_options_from_string`, which understands every option RocksDB has, including nested table
options and built-in merge operators, comparators and prefix extractors selected by name. The Perl layer turns hashes
into option strings. New RocksDB options work without any change to this module.

There are two exceptions. `statistics` cannot be enabled through a string, and `max_write_buffer_size_to_maintain` is
set for optimistic transaction databases (see "RocksDB behavior worth knowing" below).

Read and write options are the opposite case: a handful of stable setters that rarely change, parsed from a hash by
name. Unknown keys croak, so typos never silently do nothing.

## Layout

- `XS.xs` is a thin shim. Each XSUB forwards to a function in `rocksdbxs.c`.
- `rocksdbxs.c` holds all of the logic that touches both Perl and RocksDB.
- `lib/RocksDB/XS*.pm` contain argument handling that is not performance critical (opening, option strings), plus
  the documentation.

Inside `rocksdbxs.c` one rule matters most: **everything that can croak happens before any RocksDB object is
allocated, and RocksDB errors are only thrown after cleanup.** Argument checks, `SvPVbyte` (which croaks on wide
characters) and option parsing all run first. A croak therefore never leaks native memory. Temporary arrays use
`SAVEFREEPV` so they are freed even then.

Reading arguments can run Perl code (tied hashes, overloaded objects), which might close the database. So arguments are
read first, and only then is everything checked and the native handles fetched. Strings and option values are copied when
they are read, and arrays and hashes are kept alive, because reading a later argument could change or free them.

Some RocksDB functions return allocated memory even when they fail, for example `rocksdb_list_column_families`. Those
cases are commented where they are handled.

## Object lifetimes

Perl destroys objects in an unpredictable order during global destruction, while RocksDB requires that iterators,
snapshots, column family handles and transactions are released before their database is closed. So lifetimes are
managed in C, independently of Perl:

- Every Perl object that uses a database holds a C-level reference on the shared `rdbx_db` struct. The native database
  is closed when the last reference is dropped, whichever object that is.
- Iterators, snapshots and transactions also *pin* the database. An explicit `close` croaks while anything is pinned,
  because closing then would be unsafe, and an explicit close should be deterministic.
- Iterators hold references on their snapshot and transaction the same way.
- Iterators own copies of their bound keys, because RocksDB's `ReadOptions` only stores pointers.
- Write batches hold a reference on the database of the first column family they use. A batch only stores column
  family ids, which would silently mean another column family in another database.
- The native pointer is attached to the Perl object as magic, whose free callback releases it. So it is released exactly
  once, when Perl frees the object, and copies of an object (`Storable::dclone`) have no pointer and are refused.
  `DESTROY` does nothing. If it released the pointer, Perl code could call it while another method still uses the object.
- Objects passed to a call are kept alive until the end of the statement, because reading the other arguments can run
  Perl code that drops the last reference to them.

## Errors

The C API only returns `Status::ToString()`. The code (`Busy`, `Corruption`, ...) is recovered from the fixed prefix
of that message, using one table in `rocksdbxs.c`. Prefixes RocksDB adds later map to `Unknown` until the table is
updated.

Both errors from RocksDB and API misuse are raised by small Perl helpers in `RocksDB::XS::Error`. These report the
location of the first caller outside of `RocksDB::XS`, like Carp does, so errors point at user code even when they
pass through one of our Perl wrappers.

## Fork

This is the least obvious part of the module.

Opening a database starts RocksDB's process-wide thread pool (`Env::Default()`). A forked child inherits the pool but
not its threads, which causes two problems:

1. **Background work never runs in the child.** A child that opens its own database hangs forever on the first
   flush, and Perl's deferred signals cannot interrupt it.
2. **The child cannot exit.** At exit, the pool's static destructor tries to join threads that do not exist in the
   child. That aborts on macOS and can hang elsewhere, *even if the child never used RocksDB*. This breaks every
   preforking server or job queue whose parent opened a database.

The pool cannot be repaired from the C API, so the module makes the behavior predictable:

- Each object records the process id that created it. In another process it croaks instead of touching native
  state. Destroying such an object in a child does nothing at all, and the memory is leaked on purpose, since even
  freeing could take locks held by threads that no longer exist.
- A `pthread_atfork` child handler notes when the parent had opened a database (or repaired or destroyed one, which
  starts the pool too). It only sets a flag, because very
  little is safe to call between `fork` and `exec`. Opening a database in such a child croaks with an explanation.
- At the end of `perl_destruct()` in such a child, a hook records Perl's final exit status and registers an `atexit`
  handler. Handlers run in reverse order of registration, so this one runs before RocksDB's static destructors. It
  flushes stdio and calls `_exit()` with that status. Perl has fully shut down by then (END blocks, DESTROY, output
  flushed), and only the C++ static destructors are skipped.

`t/21-fork.t` covers exit statuses, `die`, END blocks changing `$?`, unflushed output and grandchildren.

## When to add a guard

RocksDB has hundreds of options and several kinds of databases, and many combinations quietly do less than they appear
to. We cannot cover them all, and every check has to be maintained. So a check for RocksDB behavior is only added if all
three are true:

1. Without it the process crashes, stored data or acknowledged writes are lost (that includes missed transaction
   conflicts), or the database stops accepting writes.
2. Documented use of this module, with features built into RocksDB, can trigger it.
3. The check is small and reliable, and needs no new parsing of RocksDB's options or files.

If only the third is false, document the danger in the POD. Permanent data loss in ordinary use can justify a bigger
check, with the reason recorded here. There is one so far: `open` and `repair` read stored `OPTIONS` files, because a
single forgotten merge operator destroys unrelated writes.

Everything else is RocksDB's behavior. Document it if users are likely to run into it, otherwise leave it alone.

This is only about RocksDB. Bugs in our own code (marshalling, lifetimes, fork, arguments) are always fixed.

Some older guards only prevent wrong results: tailing iterators with snapshots, prefix scans in transactions, snapshots
on secondary instances, reversed ranges in `compact_range` and `approximate_sizes`, and seeking again after writes in
transaction iterators. They are short and tested, so they stay, but they are no reason to add more like them.

**When to stop looking.** The binding is ready for release when `xt/random.t` passes with many new seeds on the oldest
and newest supported RocksDB, and one audit finds nothing that passes these rules. After that, audit changes, and the
whole module only for a new major RocksDB version.

## RocksDB behavior worth knowing

What the guards are for, and what can only be documented:

- **Range deletions and optimistic transactions.** RocksDB refuses `DeleteRange()` on optimistic transaction
  databases, and write batches that contain one, because they would defeat conflict detection. Batches are
  therefore written through the transaction database, never around it through the base database (single optimistic
  writes do use the base database, which is safe: commits find them in the memtables), and `delete_range` croaks with either
  kind of transaction. `ingest` croaks too: ingested files never pass through the memtables, where optimistic commits
  look for conflicting writes, so RocksDB silently lets a transaction overwrite ingested data.
- **Single deletes in batches.** TTL databases rebuild every batch and skip single deletes while doing so, and
  pessimistic transaction databases do not lock their keys. The binding remembers whether a batch contains one and
  refuses to write it there. Batches recreated from serialized data cannot be checked, the C API has no way to ask.
- **Writes that fail too late.** RocksDB checks for a merge operator, for dropped column families and for range
  deletions whose limit sorts before their start only after writing to the WAL, and then refuses every write until the
  database is reopened. Only direct merges on plain and optimistic databases are checked in time, those on TTL and
  pessimistic databases are not. The binding checks first: it remembers which column families have a merge operator or
  the reverse comparator (only option strings can set them) and which ones a batch uses. Batches recreated from
  serialized data cannot be checked. Range deletions with `PlainTable` and `CuckooTable` fail too late as well. That is only
  documented, because the table format would have to be guessed from the options, and nothing is lost after reopening.
- **Opening without the merge operator.** RocksDB replays the log until the first merge, silently drops everything after
  it, and keeps it that way. Merges that were already flushed crash `Get` with a null pointer. `repair` loses merges
  too. So `open` and `repair` read the merge operators from the newest `OPTIONS` file and refuse to continue if one is
  not given (`nullptr` is the way around it). Ingested files cannot be checked, the C API does not tell what is in them.
  `SstFileWriter` at least needs a merge operator to write merges.
- **Tailing iterators and snapshots.** Tailing iterators ignore the snapshot, so the combination is refused.
- **Comparators with timestamps.** The `.u64ts` comparators need a timestamp with every key, which the binding has no
  way to pass. Direct calls fail, but the C API drops the errors of batches, which would silently lose writes. So `open` and
  `create_column_family` refuse them.
- **Copies made by readers.** Checkpoints and backups of read-only and secondary instances silently lack everything
  that is only in the WAL, so both are refused.
- **Optimistic transactions and new column families.** RocksDB enables memtable history, which commits need to look for
  conflicts, only for column families that exist when the database is opened. The binding enables it in the options
  used for creating more, otherwise every flush during a transaction would fail its commit with `TryAgain`.
- **Writing while using transaction iterators.** Values can point into the transaction's write buffer, which the next
  write may reallocate. Transactions count their writes, and `value` croaks if there was one since the iterator last
  moved. Keys are safe, RocksDB looks those up again. Moving is not: RocksDB's iterator has already looked ahead, so it
  can return old values, miss new keys, or move forwards on `Prev()`. After a write, `next` and `prev` therefore seek to
  the current key again first.
- **Huge keys and values.** RocksDB computes the size of a memtable entry in 32 bits, but only refuses keys or values that
  are larger than that on their own (and the C API drops that error for batches). If both together are larger, it writes past
  its buffer and crashes, and does so again whenever the log is replayed, so the database cannot be opened anymore (seen with
  RocksDB 11.14). All writes check the combined size first. `xt/large.t` tests it, which needs a lot of memory.
- **Iterators of dropped column families.** They keep working, except for `refresh`, which croaks. RocksDB before 11.2
  uses the column family handle whenever they seek, so it is only destroyed together with the last of them.
- **Dropped column families on transaction databases.** Transaction iterators keep a raw pointer to the column
  family handle (for merges in the transaction's own writes), while RocksDB only deletes a dropped column family's
  data once its handle is destroyed. Keeping handles until close would never free the disk space of a long running
  process, so `drop_column_family` croaks while transaction iterators are open.
- **Ingestion and TTL.** TTL databases append a 4-byte timestamp to every value on write and strip it on read.
  Ingested files bypass the write path, so reads would silently return values missing their last 4 bytes (or
  `Corruption` for short ones). `ingest` croaks on TTL databases.
- **Snapshots on secondary instances.** Creating one succeeds, but reads ignore it (a TODO in
  `db_impl_secondary.cc`), so the binding refuses them. Read-only instances ignore snapshots in `Get` too, which is
  harmless there because their view never changes.
- **Snapshots and in-place updates.** If any column family uses `inplace_update_support`, `GetSnapshot()` returns NULL,
  but the C API wraps it in an object that looks valid. Reads would return current data, and `set_snapshot` would miss
  conflicts, so both are refused.
- **Optimistic transactions and in-place updates.** With `inplace_update_support` RocksDB overwrites values in the
  memtable and keeps their old sequence number, so commits do not see the conflict and overwrite acknowledged writes.
  Every column family is known when it is opened or created, so one flag is enough: `begin_transaction` refuses such
  databases, and `create_column_family` refuses to add such a column family to an optimistic database, where a
  transaction may be open.
- **Pessimistic transactions with `set_snapshot` and merges.** They look for newer versions of every key they lock.
  Once the memtable history no longer reaches back to the snapshot, that reads table files without a place for the
  value, and RocksDB 11.14 crashes with a null pointer when it finds a merge. Any flush can get there, so locking keys
  in column families with a merge operator is refused in such transactions. Both facts are already known, nothing is
  parsed.
- **Prefix scans in transactions.** RocksDB applies `prefix_same_as_start` only to committed data, not to the
  transaction's own writes, so a scan would return some keys with other prefixes. Transaction iterators refuse it.

`CompactRange()` errors are lost in the C API (the binding checks for reversed ranges itself), and it only verifies the file sizes of backups, not their checksums. Both
can only be documented.

Range deletions can be undone. If data was ingested, then deleted with `delete_range` while a snapshot exists, and
then merged to, compactions merge with the deleted value (seen with RocksDB 11.14). This loses a write, but no check
would be reliable: ingested files can contain range deletions too, and after reopening we no longer know what was
ingested. So it is only documented, and `xt/random.t` avoids it.

Opening a read-only instance while the writer replaces files can fail with `Corruption` or miss recent writes. Nothing
is lost and opening again works, so this is only documented too. Secondary instances did not show the problem.

Secondary instances catching up with RocksDB before 11.10 can replay writes that the primary has already flushed, and
then return merges applied twice or old values. The stored data is fine and a new secondary is right, so this is only
documented. `xt/random.t` opens a new one with these versions.

Tailing iterators can very rarely return a merge applied twice while RocksDB compacts in the background. The stored data
is fine and a new iterator is right, so there is no guard. `xt/random.t` allows it once.

Another surprise cannot be refused: RocksDB does not record whether a database uses TTL. Opening one that was written
without `ttl` with it strips 4 bytes from every value, and compactions then delete the values as expired. This can
also only be documented (in the `ttl` option).

The same goes for repairing. The C API only has `rocksdb_repair_db()` with one set of options for all column families, so
those with another comparator are rebuilt in the wrong order. Column families that were never flushed are lost, because
the repairer only learns about them from table files. Refusing databases with more than one column family would also
prevent repairs that work. `t/08-modes.t` notices if RocksDB changes this.

When adding features, read the RocksDB implementation for the instance types involved. The C API documentation does
not mention these limits.

## Threads

All classes define `CLONE_SKIP`, so objects appear as `undef` in new ithreads, and each thread opens its own databases.
RocksDB itself is thread-safe.

## No callbacks

Comparators, merge operators, compaction filters and event listeners are called from RocksDB's background threads,
where calling into a Perl interpreter would crash. Only built-in implementations are available, selected by name
through options. This is not likely to change.

## Testing

- `t/` has a test file per feature, plus lifetime, fork and thread tests. `t/30-pod-examples.t` runs every code
  block in the SYNOPSIS and RECIPES sections, so the documentation cannot go stale.
- `xt/random.t` runs random operations against every kind of database and compares the results with a model made of Perl
  hashes: all reads and writes, batches, snapshots, iterators, transactions, copies, and reopening, also with forgotten
  options. CI runs a few fixed seeds with every change, and many new ones once a week. A failure prints the last
  operations and the command to repeat it. The operations only depend on the seed, but RocksDB's background work does
  not, so it can take a few tries. Fix bugs of ours, and add a normal test to `t/`. If it is RocksDB's behavior, apply
  "When to add a guard". Without a guard, teach the model about the case and say why in a comment.
  New methods and options belong in there too. To see whether it would notice a broken guard, remove the guard and run it.
- Before a release, build and test with a threaded Perl too. Perls without threads compile code with a missing `aTHX`,
  and skip `t/22-threads.t`.
- C line coverage is measured with gcov. It was 99% for 0.01. Build with
  `perl Makefile.PL OPTIMIZE='-O0 -g --coverage' LDDLFLAGS="$(perl -MConfig -e 'print $Config{lddlflags}') --coverage"`,
  run the tests, then `gcov rocksdbxs.c`.
- `xt/leak-workload.pl` repeats the most common operations, including error paths, under valgrind in CI to find leaks.
  Its header explains how to run it with `leaks` on macOS.
- CI also runs the tests under valgrind, except for `t/21-fork.t`. That covers the rest of the API, but only looks for
  memory errors, because one leak is deliberate (see `rdbx_create_column_family`).

## Checking a new RocksDB release

CI builds against Leap 16.0 (the oldest supported version) and Tumbleweed (the newest), and runs weekly to catch new
releases early. When a release breaks something, it is usually a removed C function. To check proactively, compare
the prototypes of every function the binding calls:

```sh
grep -oE '\brocksdb_[A-Za-z0-9_]+\s*\(' rocksdbxs.c | tr -d ' (' | sort -u
```

Look each one up in the old and new `include/rocksdb/c.h`. It is also worth diffing their implementations in
`db/c.cc`, since behavior on error paths has changed in the past (see the comment in `rdbx_create_column_family`).
