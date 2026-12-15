[Home](index.html) &nbsp;•&nbsp; [About](EN.About_AmberDB.html) &nbsp;•&nbsp; [Quick Start](index.html#quick-start) &nbsp;•&nbsp; [Tutorial](EN.AmberDB_User-Guide.html) &nbsp;•&nbsp; [Cache & Buffer](EN.AmberDB-Cache_User-Guide.html) &nbsp;•&nbsp; [Schema](EN.AmberDB_Schema_System.html) &nbsp;•&nbsp; [CLI](EN.AmberDB_Guide-CLI.html) &nbsp;•&nbsp; [Changes](https://github.com/marufcetin/amberdb/blob/main/Changes)

---

# AmberDB::Base::Cache - In-Memory L1 Cache & Staging Buffer Guide

> **Subsystem:** `AmberDB::Base::Cache`  
> **Scope:** Per-Process L1 Object Cache (`$adb->{_cache}`) & Persistent Disk Staging Buffers (`dbstore/buffer/`)  
> **Inherited By:** `AmberDB` (all methods are called directly on `$adb`)

---

## Table of Contents

1. [Overview & Layer Separation](#1-overview--layer-separation)
2. [In-Memory L1 Object Cache (`set_cache`, `get_cache`, `clear_cache`)](#2-in-memory-l1-object-cache-set_cache-get_cache-clear_cache)
3. [How AmberDB Core Uses `_cache` Internally](#3-how-amberdb-core-uses-_cache-internally)
4. [Persistent Disk Staging Buffer (`buffer_write`, `buffer_read`, `buffer_delete`)](#4-persistent-disk-staging-buffer-buffer_write-buffer_read-buffer_delete)
5. [Real-World Application Patterns](#5-real-world-application-patterns)
6. [Operational Boundaries & Caveats](#6-operational-boundaries--caveats)
7. [API Quick Reference](#7-api-quick-reference)

---

## 1. Overview & Layer Separation

`AmberDB::Base::Cache` provides two distinct performance and staging mechanisms that solve very different problems:

1. **L1 In-Memory Process Cache (`_cache`):** A fast Perl hash-reference cache scoped strictly to the current `$adb` instance / Perl process.
2. **Persistent Disk Staging Buffer (`dbstore/buffer/`):** A file-backed temporary storage slot for application-level working datasets (for example, precomputed eligible items in a multi-step workflow).

Neither should be confused with **Physical RAM-Disk Acceleration (`use_ramdisk`)** or **Transaction Undo Journals (`AmberDB::Base::Transact`)**:

| Mechanism | Scope & Lifetime | Storage Engine | Primary Purpose |
| :--- | :--- | :--- | :--- |
| **L1 Process Cache** (`get_cache` / `set_cache`) | Single Perl process / request / worker | In-memory Perl hash (`$adb->{_cache}`) | Eliminate repeated disk/index/word-normalization work inside a process |
| **Disk Staging Buffer** (`buffer_write` / `buffer_read`) | Cross-request, persists on disk until deleted | ABR-encoded `.tmp` file under `dbstore/buffer/` | Stage precomputed application working sets across steps |
| **Physical RAM-Disk** (`use_ramdisk` Tiers 1–4) | Cross-process, OS shared memory (`tmpfs` / `ImDisk` / APFS) | Native `DB_File` tables & indexes in RAM | Accelerate all table & index reads/writes transparently |
| **Transaction Journal** (`transact_start` / `transact_commit`) | Active transaction duration | Base64 undo journal under `dbstore/journal/` | Atomic multi-table ACID rollback & crash recovery |

---

## 2. In-Memory L1 Object Cache (`set_cache`, `get_cache`, `clear_cache`)

The L1 cache organizes entries in a two-level namespace: **`$group`** and **`$key`**.

### 2.1 Writing Entries (`set_cache`)

```perl
# Store a scalar value
$adb->set_cache( 'app_settings', 'currency', 'TRY' );

# Store multiple values (automatically stored as an ARRAY ref)
$adb->set_cache( 'app_dashboard', 'featured_ids', 101, 205, 309 );

# Store an explicit ARRAY ref or HASH ref
$adb->set_cache( 'app_dashboard', 'top_brands', [ 'Sony', 'Bosch' ] );
$adb->set_cache( 'app_dashboard', 'counters',   { orders => 12, returns => 1 } );
```

### 2.2 Reading Entries (`get_cache`)

`get_cache` is context-sensitive when the stored value is an `ARRAY` reference:

```perl
# Scalar lookup
my $currency = $adb->get_cache( 'app_settings', 'currency' );

# List context dereferences stored ARRAY refs
my @ids = $adb->get_cache( 'app_dashboard', 'featured_ids' );

# Scalar context returns the ARRAY ref itself
my $ids_ref = $adb->get_cache( 'app_dashboard', 'featured_ids' );

# Group lookup (omit $key to get the group HASH ref)
my $settings = $adb->get_cache('app_settings');
if ( $settings && exists $settings->{currency} ) {
    print $settings->{currency};
}
```

### 2.3 Invalidating & Deleting Entries (`clear_cache` or `set_cache`)

Both `clear_cache` and `set_cache` (when omitting values or passing `undef`) share the same three-level invalidation rules:

```perl
# 1. Delete a single key
$adb->clear_cache( 'app_settings', 'currency' );
# Equivalent via set_cache:
$adb->set_cache( 'app_settings', 'currency' );
$adb->set_cache( 'app_settings', 'currency', undef );

# 2. Delete an entire group
$adb->clear_cache('app_dashboard');
# Equivalent:
$adb->set_cache('app_dashboard');

# 3. Reset the entire L1 cache across all groups
$adb->clear_cache();
# Equivalent:
$adb->set_cache();
```

> [!NOTE]
> **Cascading `keys` Invalidation:** When clearing or setting `undef` on `$key` equal to `'keys'` or matching `/^keys_/`, AmberDB automatically clears all three key-list cache slots (`keys`, `keys_desc`, and `keys_asc`) in that group so directional pagination caches never go stale.

### 2.4 Backward-Compatibility Aliases

Legacy helper names remain supported and forward directly to the L1 cache API:

- `cache_read(...)` → `get_cache(...)`
- `cache_write(...)` → `set_cache(...)`
- `cache_delete(...)` → `clear_cache(...)`

---

## 3. How AmberDB Core Uses `_cache` Internally

AmberDB itself uses `_cache` heavily during normal execution. Knowing these reserved namespaces prevents accidental key collisions in application code:

| Group Name | Stored Keys & Purpose | Automatic Invalidation |
| :--- | :--- | :--- |
| **`<tableid>`** | `count`, `lastid`, `last_autoid`, `keys`, `keys_asc`, `keys_desc`, plus `.unq` keys (`"$blk:$val"`, `"$blk:lastid"`) and RDBM record lookups (`$rid`) | `insert_id`, `update_id`, `delete_id`, `insert_list`, `update_list`, `delete_list` invalidate or sync affected keys |
| **`nw`** | `normalize_word($word, $mode)` results | Process lifetime (or manual `clear_cache('nw')`) |
| **`gw`** | `get_words` per-word tokenization results (including `''` for filtered `minchar` / `stop_word` tokens) | Process lifetime (or manual `clear_cache('gw')`) |
| **`ramdisk`** | `mount` status hashref and `is_mounted` boolean | `clear_cache('ramdisk')` on `ramdisk_setup` / `set_datadir` |

> [!TIP]
> **Namespace Hygiene:** When storing application-level cache data on `$adb`, always prefix your `$group` name (for example, `'app_menu'` or `'report_summary'`) instead of using raw table names or short internal names like `'nw'`, `'gw'`, or `'ramdisk'`.

---

## 4. Persistent Disk Staging Buffer (`buffer_write`, `buffer_read`, `buffer_delete`)

The `buffer_*` methods manage **temporary, file-backed staging tables** under `dbstore/buffer/` (or `path('buffer_dir')`).

### 4.1 Slot Naming & Directory Resolution (`buffer_slot`)

```perl
my ( $buffer_dir, $buffer_file ) = $adb->buffer_slot('return_order_4821');
```

- **Directory:** Uses `$adb->path('buffer_dir')`, defaulting to `$dbase_dir/buffer`.
- **Filename:** `${prefix}${tableid}.tmp`.
- **Section Prefixing:** If `use_section` is enabled globally and either the database group (inferred from the prefix before `_` in `$tableid`) or the table schema defines `section`, the filename is prefixed with `${section}-` (default section `'center'`).

### 4.2 Writing, Reading, and Deleting Buffers

```perl
# Stage an array of record arrays (or scalars, auto-wrapped into [ $scalar ])
my @eligible_items = (
    [ 101, 'SKU-A', 2, 149.90 ],
    [ 102, 'SKU-B', 1,  89.50 ],
);
$adb->buffer_write( 'return_4821', @eligible_items );

# Read staged records back on a later HTTP request or worker step
my @staged = $adb->buffer_read('return_4821');
for my $row (@staged) {
    my ( $item_id, $sku, $qty, $price ) = @$row;
    ...
}

# Remove the staging file when the workflow completes or is cancelled
$adb->buffer_delete('return_4821');
```

### 4.3 Atomic Write Guarantee

`buffer_write` serializes each record with `db_encode`, writes to `${target_path}.tmp.$$` (process-scoped temporary file), closes the filehandle, and performs an atomic `rename($tmp_path, $target_path)`. Concurrent readers never observe a half-written staging file.

---

## 5. Real-World Application Patterns

### Pattern A: Multi-Step Order Return Workflow (Staging Buffer)

In e-commerce return or supplier-claim workflows, calculating which order items are eligible for return (subtracting previously returned quantities, cancelled items, and campaign bundles) can require multiple table scans. Instead of re-running that calculation on every step or button click:

1. When the user starts the return process for order `#4821`, compute the eligible items once and persist them via `buffer_write("iade-out-4821", @eligible)`.
2. On subsequent form steps or quantity validation checks, call `buffer_read("iade-out-4821")` directly in O(1) file read time.
3. Once the return invoice is finalized or discarded, call `buffer_delete("iade-out-4821")`.

### Pattern B: Request-Scoped Lookup Memoization (L1 Cache)

In long-running PSGI workers or batch scripts, remember that `$adb->{_cache}` lives as long as the `$adb` object:
- In **short-lived CGI requests**, `set_cache` is naturally scoped to the single request.
- In **persistent PSGI/daemon processes**, call `$adb->clear_cache('app_...')` between requests (or keep only static/bounded data in `_cache`) so worker memory does not grow unboundedly.

---

## 6. Operational Boundaries & Caveats

1. **`buffer_dir` Must Exist:** `buffer_write`, `buffer_read`, and `buffer_delete` return immediately if `$buffer_dir` does not exist on disk. `set_datadir()` creates `dbase_dir/buffer` automatically unless `no_mkdir` or `test` is active.
2. **Overwrite Semantics:** `buffer_write` replaces the entire slot file on each call (`>` + `rename`); it is not an append queue.
3. **Line-Delimited ABR Framing:** Internally, `buffer_write` writes `"$encoded\n"` per record and `buffer_read` reads lines via `<$TMP>`. Keep staged payloads to normal text/numeric/structured application fields and avoid embedding raw binary blobs containing literal `0x0A` (`\n`) bytes.
4. **Not a Replacement for `Transact` or Index Batching:** Do not use `buffer_*` to stage raw database mutations or defer index writes; use `AmberDB::Base::Transact` (`transact_start` / `transact_commit`) for ACID rollback safety and `insert_list` / `update_list` / `delete_list` for high-throughput bulk operations.

---

## 7. API Quick Reference

| Method | Signature | Returns | Description |
| :--- | :--- | :--- | :--- |
| **`set_cache`** | `$adb->set_cache($group, $key, @vals)` | Stored value or `1` | Sets key (or deletes key/group/all when args omitted or `undef`) |
| **`get_cache`** | `$adb->get_cache($group, [$key])` | Value / list / hashref | Reads cached key or entire group hashref |
| **`clear_cache`** | `$adb->clear_cache([$group], [$key])` | `1` | Deletes specific key, entire group, or resets all `_cache` |
| **`cache_write`** | `$adb->cache_write(...)` | Same as `set_cache` | Backward-compatibility alias for `set_cache` |
| **`cache_read`** | `$adb->cache_read(...)` | Same as `get_cache` | Backward-compatibility alias for `get_cache` |
| **`cache_delete`** | `$adb->cache_delete(...)` | Same as `clear_cache` | Backward-compatibility alias for `clear_cache` |
| **`buffer_slot`** | `$adb->buffer_slot($tableid)` | `($dir, $filename)` | Resolves target `buffer/` directory and sectioned `.tmp` filename |
| **`buffer_write`** | `$adb->buffer_write($tableid, @records)` | `1` or `undef` | Atomically writes ABR-encoded records to `buffer/${prefix}${tableid}.tmp` |
| **`buffer_read`** | `$adb->buffer_read($tableid)` | `@records` (list of arrayrefs) | Reads and decodes all staged records from buffer file |
| **`buffer_delete`** | `$adb->buffer_delete($tableid)` | `1` or `undef` | Removes staging buffer file from disk |
