[Home](index.html) &nbsp;|&nbsp; [About](EN.About_AmberDB.html) &nbsp;|&nbsp; [Tutorial](EN.AmberDB_User-Guide.html) &nbsp;|&nbsp; [Benchmark](EN.AmberDB-vs-SQLite_Benchmark.html) &nbsp;|&nbsp; [SQL Guide](EN.AmberDB-vs-SQL_User-Guide.html) &nbsp;|&nbsp; [FAQ](EN.AmberDB_FAQ.html) &nbsp;|&nbsp; [Türkçe](TR.AmberDB_FAQ.html)

---

# AmberDB - Questions & Answers (FAQ)

This document covers the most common technical and architectural questions about AmberDB, with direct answers grounded in production experience.

> **Türkçe:** [Sorular ve Cevaplar (`TR.AmberDB_FAQ.md`)](TR.AmberDB_FAQ.html)

---

## Table of Contents

- [Overview & Positioning](#overview--positioning)
- [Data Model, Schema & Relations](#data-model-schema--relations)
- [Storage Engine, Serialization & DBI](#storage-engine-serialization--dbi)
- [Concurrency, Durability & Backups](#concurrency-durability--backups)
- [Indexing, Bulk Import & Export](#indexing-bulk-import--export)

---

## Overview & Positioning

### 1. Why use AmberDB?

- **Embedded in Perl:** Works directly with native Perl structures without extra wrappers, drivers, or SQL layers.
- **Zero external service dependencies:** No separate database server, ORM, or extra CPAN dependency tree required.
- **Useful and feature-rich:** Ships with slug generation, AJAX query suggestions, facet filtering, and hot/cold tiering out of the box.
- **Fast:** In 600K-record benchmarks, narrow searches completed in under 1 ms, and deep offsets such as 400K avoided classic B-tree slowdowns.
- **Optional RAM-disk tiering:** Automatically synchronizes RAM and physical disk layers.
- **Strong Full-Text Search:** Automatically recognizes accents and apostrophe (`'`) suffixes across languages.
- **Multi-layered data safety:** Strict-2PL-Locking provides ACID transactions, and distributed files reduce corruption blast radius. Daily journal files protect committed writes, while `keep_deleted` retains deleted records in `.del` files for single-command recovery.

### 2. Is AmberDB reliable? Has it been used in production?

Yes. It has been developed and actively used since 2005 in real production systems including news portals, B2B/B2C e-commerce platforms, supply chain software, and accounting applications.

### 3. Why doesn't AmberDB run a daemon?

AmberDB is embedded directly in Perl. Calling `use AmberDB; my $adb = AmberDB->new();` makes `$adb` part of your application process. Every operation is also accessible from the standalone `amberdb` CLI (for example, `amberdb read table_name 154` fetches record `154` from `table_name`).

### 4. Can AmberDB be used as a network database server?

No. Built-in network server connections are not currently supported.

---

## Data Model, Schema & Relations

### 5. Is AmberDB "NoSQL" or relational?

AmberDB is NoSQL, though that does not mean it lacks relational capabilities. In table schemas, you can link columns to external tables (`rdbm`). AmberDB then treats foreign tables like native inline blocks across indexing and search, eliminating SQL `JOIN`s.

### 6. Is a schema required, or can I run schemaless?

A schema is optional; you can run CRUD operations schemaless from the start. You can attach a schema later as long as it matches the existing positional block layout, otherwise block offsets will shift.

### 7. Can I change a schema later?

It is not recommended. Appending new blocks at the end of a schema is generally safe, but shifting existing blocks requires a migration script to rewrite the data file to the new layout. If the schema uses `repeat_blocks`, even appending at the end is unsafe.

### 8. Why are records stored as Arrays instead of Hashes?

Array serialization is faster and produces smaller files. Storing records as hashes would repeat every field key alongside its value in every record, inflating database size unnecessarily.

### 9. What if I prefer working with Hashes instead of Arrays?

Use AmberDB's `inflate`/`deflate` helpers (instead of an ORM) to convert array records to and from hashes based on the schema block definitions.

### 10. Is automatic SEO/slug generation optional?

Yes. To enable slugs for a table, simply specify the block order in its schema, such as `slug_block => [ 2, 5, 4 ]`.

---

## Storage Engine, Serialization & DBI

### 11. Why choose Berkeley DB (`DB_File`)?

`DB_File` is a mature, standard module bundled with Perl. In benchmarks, AmberDB's low-level `table_readid` random point read was 8-10x faster than SQLite.

### 12. Which Berkeley DB version is used? Oracle or libc?

AmberDB uses **Berkeley DB 1.x (libc)**, as shipped in the standard Perl distribution.

### 13. Why write custom serialization instead of using `Storable`?

`Storable` is slightly faster for binary serialization, but the difference is in microseconds and negligible in practice. More importantly, `Storable` is tied to Perl versions and caused backup and cross-system migration incompatibilities in earlier production use.

### 14. Why not write a DBI driver (`DBD::AmberDB`)?

- **AmberDB is already Perl-native:** The purpose of DBI is to make various databases accessible within Perl. AmberDB is already integrated into your application as a Perl object.
- **It negates the speed advantage:** The strength of AmberDB lies in its direct `read_id` access via `DB_File` (which is why it is 8–10 times faster than SQLite for random point reads). Introducing an SQL parser, a `prepare`/`execute` cycle, and a DBI abstraction layer would unnecessarily slow down microsecond-level access.
- **May cause data loss:** AmberDB rows are not flat SQL columns; they contain native structures with no standard SQL equivalent, such as array blocks, repeat_blocks, slug_block, facet filters, RAM-disk tiers (R0-R4), keep_deleted, and accent-sensitive Full-Text Search. These cannot be converted to SQL and restored without data loss.

---

## Concurrency, Durability & Backups

### 15. What happens under concurrent writes (PSGI/Apache)?

Strict-2PL-Locking (Strict Two-Phase Locking) coordinates concurrent access and prevents write collisions.

### 16. What happens if power fails or a process crashes during a write?

Data remains consistent. On the next operation, incomplete journal entries are automatically rolled back in LIFO order.

### 17. Can I recover an accidentally deleted record?

Yes. Enable `keep_deleted => 1` in the table schema; deleted records are preserved in `.del` files instead of being permanently erased.

### 18. Are `cp`/`tar` backups safe?

They can be used, but AmberDB's own `dump`/`restore` commands (via the `amberdb` CLI) are safer. They also handle cross-platform migration, resolving `DB_File` incompatibilities when moving between Windows and Linux.

---

## Indexing, Bulk Import & Export

### 19. Are indexes updated on every write?

Yes, indexes are updated automatically on write. You can also rebuild them at any time with `set_index()`.

### 20. Is bulk CSV import/export slow?

It depends on direction and volume. Exporting is very fast because only primary data files are converted to CSV (indexes are skipped). Importing writes to both primary tables and schema indexes. In our benchmark, importing 600K IMDb records across 5 tables with indexes took 120 seconds on Linux Ubuntu (8 GB RAM, 4 cores).

### 21. Is it easy to export data (CSV, JSON, SQL)?

CSV import and export are built in. When paired with Misk Framework, Excel import/export is also supported (Misk converts Excel rows to CSV). Built-in XML, JSON, and SQL export are not currently available.

---

## Related Guides

- [About AmberDB](EN.About_AmberDB.html)
- [Tutorial & Developer Guide](EN.AmberDB_User-Guide.html)
- [Schema System Guide](EN.AmberDB_Schema_System.html)
- [AmberDB for SQL Developers](EN.AmberDB-vs-SQL_User-Guide.html)
- [Large-Scale Benchmark Report (600K Movies)](EN.AmberDB-vs-SQLite_Benchmark.html)
- [AmberDB::Locale Guide](EN.AmberDB-Locale_User-Guide.html)
