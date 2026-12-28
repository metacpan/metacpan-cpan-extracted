[Home](index.html) &nbsp;•&nbsp; [About](EN.About_AmberDB.html) &nbsp;•&nbsp; [Quick Start](#quick-start) &nbsp;•&nbsp; [Tutorial](EN.AmberDB_User-Guide.html) &nbsp;•&nbsp; [Benchmark](EN.AmberDB-vs-SQLite_Benchmark.html) &nbsp;•&nbsp; [Locale](EN.AmberDB-Locale_User-Guide.html) &nbsp;•&nbsp; [SQL Guide](EN.AmberDB-vs-SQL_User-Guide.html) &nbsp;•&nbsp; [FAQ](EN.AmberDB_FAQ.html) &nbsp;•&nbsp; [Changes](https://github.com/marufcetin/amberdb/blob/main/Changes) &nbsp;•&nbsp; [Wiki](wiki/Home.html) &nbsp;•&nbsp; [Türkçe](index_tr.html)

---

[![CPAN version](https://badge.fury.io/pl/AmberDB.svg)](https://metacpan.org/pod/AmberDB)
[![Perl Version](https://img.shields.io/badge/perl-5.16%2B-blue.svg)](https://www.perl.org)
[![License](https://img.shields.io/badge/license-Artistic_2.0-brightgreen.svg)](https://github.com/marufcetin/amberdb/blob/main/LICENSE)
[![CI](https://github.com/marufcetin/amberdb/actions/workflows/ci.yml/badge.svg)](https://github.com/marufcetin/amberdb/actions)
[![Documentation](https://img.shields.io/badge/docs-GitHub_Pages-blue.svg)](https://marufcetin.github.io/amberdb/)
[![GitHub Repository](https://img.shields.io/badge/GitHub-marufcetin%2Famberdb-181717?logo=github)](https://github.com/marufcetin/amberdb)

**AmberDB** is a high-performance, complete, all-in-one database platform built in Perl. Rather than acting as a driver for external services, it embeds transactional ACID storage, JOIN-free cross-table search, 1-to-N repeat blocks, AJAX autocomplete, faceted filtering, hot/cold priority ranking, TTL sessions/caches, localization, backups, and a standalone CLI into a single pure-Perl package-no external SQL, search, or cache server required.

---

## Documentation & Guides

| Section | Description | Link |
| :--- | :--- | :--- |
| **About AmberDB** | Architecture overview, design philosophy, why AmberDB, and core capabilities. | [Read About AmberDB](EN.About_AmberDB.html) |
| **Questions & Answers (FAQ)** | Common technical questions: `DB_File`, array storage, schemas, ACID/2PL, backups, and why no `DBD::AmberDB`. | [Open FAQ](EN.AmberDB_FAQ.html) |
| **Tutorial & Developer Guide** | Comprehensive manual covering CRUD operations, schemas, transactions, indexing, search, and best practices. | [Open Developer Guide](EN.AmberDB_User-Guide.html) |
| **Cache & Staging Buffer Guide** | In-memory L1 process cache (`get_cache` / `set_cache`), internal `_cache` namespaces, and disk staging buffers (`buffer_*`). | [Open Cache Guide](EN.AmberDB-Cache_User-Guide.html) |
| **Schema System Guide** | `.table` block definitions, 9 canonical field types, `.dbase` inheritance, hash inflate/deflate, and `use_simple`. | [Open Schema Guide](EN.AmberDB_Schema_System.html) |
| **CLI Administration Guide** | Stateless and 4-digit token sessions, `connect.pl` user management, queries, backup, and maintenance commands. | [Open CLI Guide](EN.AmberDB_Guide-CLI.html) |
| **AmberDB for SQL Developers** | Practical migration guide with side-by-side SQL vs. AmberDB code equivalents, relations without JOINs, and cheat sheet. | [Open SQL Guide](EN.AmberDB-vs-SQL_User-Guide.html) |
| **Large-Scale Benchmark Report (600K Movies)** | Extensive benchmark on 600,000 real IMDb records: AmberDB vs SQLite 3 deep pagination, multi-field filtering, search, and point reads. | [Read Benchmark Report](EN.AmberDB-vs-SQLite_Benchmark.html) |
| **AmberDB::Locale Guide** | Multilingual (10 languages with Global Base default) string processing, locale-aware case folding, accent/circumflex unfolding, and collation. | [Open Locale Guide](EN.AmberDB-Locale_User-Guide.html) |
| **Release Changes** | Version history, recent architectural updates, and changelog. | [View Changes](https://github.com/marufcetin/amberdb/blob/main/Changes) |
| **Project Wiki** | Method-by-method API documentation, concept deep-dives, flags, and file format references. | [Open Project Wiki](wiki/Home.html) |
| **Türkçe Dokümantasyon** | Türkçe ana sayfa, mimari makale, geliştirici kılavuzu ve dil kütüphanesi dokümanları. | [Türkçe Sayfaya Geç](index_tr.html) |

---

## Quick Start

### 1. Installation

Install AmberDB via CPAN or use the standalone Windows CLI:

```bash
# Via cpanm (Recommended)
cpanm AmberDB

# Or via standard CPAN shell
cpan AmberDB
```

On Windows without Perl installed, download `amberdb-win64.zip` from [GitHub Releases](https://github.com/marufcetin/amberdb/releases), extract it (e.g. `C:\amberdb`), and add it to your `PATH`:

```powershell
[Environment]::SetEnvironmentVariable("Path", $env:Path + ";C:\amberdb", "User")
```

---

### 2. Basic CRUD Example

Here is a complete, authentic CRUD walkthrough using AmberDB's array-based records:

```perl
use strict;
use warnings;
use AmberDB;

# 1. Initialize Database Instance
my $adb = AmberDB->new(
    cfg  => { user => 'admin', language => 'gb' },
    path => { dbase_dir => './dbstore' }
);

# 2. Define Record (Array-Based Document Structure)
my @product = (
    0,                          # [0] id (0 indicates auto-increment ID)
    "Wireless Headphones",      # [1] name
    149.99,                     # [2] price
    "Sony",                     # [3] brand
    "Electronics",              # [4] category
    { status => "In Stock" }    # [5] attributes (hash reference)
);

# 3. Insert Record
my $id = $product[0] = $adb->insert_id( "products", @product );

# 4. Read Record by ID
my @from_db = $adb->read_id( "products", $id );
print "Product: $from_db[1], Price: $from_db[2], Status: $from_db[5]->{status}\n";

# 5. Modify Record
$product[2] = 129.99; # Update price block
$adb->modify_id( "products", @product );

# 6. Full-Text Search
my @results = $adb->search_table( "products", "sony headphones" );
foreach my $p (@results) {
    print "ID: $p->[0] | Name: $p->[1] | Price: $p->[2]\n";
}

# 7. Delete Record
$adb->delete_id( "products", $id );
```

---

## Core Architecture & Capabilities

### 1. Custom Pure-Perl Database Architecture
AmberDB runs directly inside your Perl application and implements its own forward and reverse indexes, prefix/infix trees, sorting structures, facets, hot/cold streams, and query engine in pure Perl. `DB_File` is used minimally for fast key-value reads and writes-instead of relying on B-Tree, AmberDB builds its own indexing system.

### 2. Document-Oriented & Flexible (Array-First Storage)
Start schemaless with plain Perl arrays (recommended for faster processing, smaller storage footprint, and smooth transition when adding a schema later), while still supporting nested JSON-like hashes and lists where needed. Even with a schema attached for typed fields, validation, and multi-index querying-plus optional `inflate` / `deflate` hash mapping-AmberDB maps records to compact positional arrays internally.

### 3. JOIN-Free Relationships & Repeat Blocks
Schema `rdbm` links treat foreign tables as native blocks of the parent table across indexing and query execution, eliminating costly SQL `JOIN`s while keeping normalized references intact. For 1-to-N structures (like orders and order items), a small schema setting (`repeat_start` / `repeat_ids`) lets dynamic repeating child rows live inline inside the parent record while automatically collecting and indexing child IDs-no separate child tables or complex `JOIN`s needed.

### 4. 64-Bit Big-Endian Binary Indexing
Primary and secondary indexes use fixed 8-byte packed Big-Endian unsigned integer buffers (`Q*`). This guarantees $O(1)$ binary slicing, zero string-unpacking heuristics, and sub-millisecond pagination even across datasets scaling into millions of rows.

### 5. ACID Transactions with Strict 2PL
Full multi-table transaction support with a disk-backed undo journal (`dbstore/journal/txn_*`) and Strict Two-Phase Locking (Strict 2PL). Abnormal terminations trigger automatic LIFO rollbacks upon recovery.

### 6. High-Throughput Batch Ingestion, Facets & Hot/Cold Tiering
Bulk ETL methods (`insert_list`, `modify_list`, `delete_list`) merge indexes in a single pass for 50x–100x faster imports, columnar facet indexing (`.fac`) powers instant storefront filters, and hot/cold junk tiering (`.db` / `.jnk`) supports unified priority-ranked queries (`jnktype => 'A' | 'B' | 'AB' | 'BA'`).

---

## Feature Comparison

| Capability | AmberDB | SQLite | Traditional RDBMS (PostgreSQL/MySQL) |
| :--- | :--- | :--- | :--- |
| **Architecture** | Embedded (In-process Perl object) | Embedded C Library | Standalone Client-Server Daemon |
| **External Dependencies** | Standard Perl (`DB_File`) | C Library / DBI Driver | Server Daemon, Networking, ORM |
| **Record Model** | Extensible Array Document | Relational Rows & Columns | Relational Rows & Columns |
| **Relational JOINs** | JOIN-Free Nested Records | SQL `JOIN` | SQL `JOIN` |
| **Indexing Structure** | 64-bit Packed Binary (`Q*`) | B-Tree | B-Tree / GiST / GIN |
| **Full-Text Search** | Built-in (Locale & Accent-Aware) | SQLite FTS5 Module | Full-Text Engine / External (Elasticsearch) |
| **Faceted Filtering** | Built-in Columnar Bitwise (`.fac`) | Manual Queries | Manual Queries / External Engine |
| **ACID Transactions** | Undo Journal + Strict 2PL | WAL / Rollback Journal | WAL / MVCC |

---

## Resources & Community

* **GitHub Repository:** [https://github.com/marufcetin/amberdb](https://github.com/marufcetin/amberdb)
* **Comprehensive Wiki:** [https://github.com/marufcetin/amberdb/wiki](https://github.com/marufcetin/amberdb/wiki)
* **MetaCPAN Distribution:** [https://metacpan.org/pod/AmberDB](https://metacpan.org/pod/AmberDB)
* **Bug Tracker & Issues:** [https://github.com/marufcetin/amberdb/issues](https://github.com/marufcetin/amberdb/issues)
* **License:** [Artistic License 2.0](https://github.com/marufcetin/amberdb/blob/main/LICENSE)
