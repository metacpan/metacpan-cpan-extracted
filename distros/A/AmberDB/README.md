# AmberDB

[![CPAN version](https://badge.fury.io/pl/AmberDB.svg)](https://metacpan.org/pod/AmberDB)
[![Perl Version](https://img.shields.io/badge/perl-5.16%2B-blue.svg)](https://www.perl.org)
[![License](https://img.shields.io/badge/license-Artistic_2.0-brightgreen.svg)](LICENSE)
[![CI](https://github.com/marufcetin/amberdb/actions/workflows/ci.yml/badge.svg)](https://github.com/marufcetin/amberdb/actions)
[![Documentation](https://img.shields.io/badge/docs-GitHub_Pages-blue.svg)](https://marufcetin.github.io/amberdb/)
[![Platform](https://img.shields.io/badge/platform-Linux%20%7C%20Windows%20%7C%20macOS-lightgrey.svg)](https://github.com/marufcetin/amberdb)

**AmberDB is a complete, all-in-one database platform built in Perl.**

Contrary to common practice, where database libraries act as drivers or wrappers for external servers, AmberDB is a high-performance, complete, end-to-end database platform written in Perl. It is designed around a single goal: **satisfying every database need of an application without requiring any external database server.**

With AmberDB, you don't need to install, configure, or connect a separate SQL server, search engine, session store, or cache daemon. One embedded package gives your application everything out of the box.

---

## What You Get in One Platform

| Application Need | What AmberDB Provides | Typically Requires |
| :--- | :--- | :--- |
| **ACID Transactions & Safe Physical Storage** | Atomic multi-step transactions with undo journaling, automatic rollback, crash recovery, file-locked writes, and durable disk flushing | SQL database / Transaction coordinator |
| **Object / Hash Mapping** | Optional `inflate` / `deflate` layer maps schema fields and foreign links into Perl hashes | ORM |
| **Cross-Table Search Without JOINs** | Schema-defined relationships allow fields from foreign tables to be searched and indexed as if they were native blocks in the parent record | SQL JOINs, application-side data merging, or denormalization |
| **1-to-N Master-Detail Records (Repeat Blocks)** | Store dynamic repeating child rows (e.g. order items) directly inside the parent record with automatic child-ID extraction and indexing via `repeat_start` / `repeat_ids` | Separate child tables + complex SQL JOINs |
| **Search & AJAX Autocomplete** | Built-in multilingual full-text search, instant prefix/phrase suggestions, and sorting | Elasticsearch / Meilisearch / Apache Solr |
| **Faceted Storefront Filtering** | Sidebar filter menus with live counts, multi-field filters, and numeric ranges | Elasticsearch / Meilisearch / Apache Solr |
| **Priority & Relevance Ranking (Hot / Cold)** | Rule-based result ordering that promotes matching records and pushes lower-priority ones to the back | Complex `ORDER BY CASE` queries or search boosts |
| **Sessions, Caches & Ephemeral Data** | Schemaless key-value storage with automatic expiration (TTL) and RAM acceleration | Redis / Memcached |
| **Everyday Web App Features** | Built-in URL slug generation, hit counters, soft-delete trash, and audit logs | Custom application boilerplate |
| **Multilingual Text & Locale** | 10-language case folding, collation sorting, date/currency formatting, and accent folding | External i18n / locale libraries |
| **Bulk Data Imports** | Fast batch insert, update, and delete for large imports | Custom ETL scripts |
| **Backups & Recovery** | `dump` / `restore` - Single-command compressed database backups, verification, and daily audit trails | `mysqldump` + backup scripts |
| **Standalone CLI Console** | `amberdb` - Query tables, manage users/sessions, inspect health, and run maintenance from your terminal | `mysql` / `psql` / `redis-cli` / `sqlite3` |

AmberDB is built for high-performance indexed data operations. See the [600K-record SQLite benchmark](docs/EN.AmberDB-vs-SQLite_Benchmark.md) for measured real-world comparisons.

---

## Architecture & Data Model


- **Custom Pure-Perl Database Architecture:** AmberDB runs directly inside your Perl application and implements its own forward and reverse indexes, prefix/infix trees, sorting structures, facets, hot/cold streams, and query engine in pure Perl. `DB_File` is used minimally for fast persistent key-value reads and writes; AmberDB does not use B-Tree and builds its own indexing system.
- **Document-Oriented & Flexible (Array-First Storage):** Start schemaless with plain Perl arrays (recommended for faster processing, smaller storage footprint, and smooth transition when adding a schema later), while still supporting nested JSON-like hashes and lists where needed. Even with a schema attached for typed fields, validation, and multi-index querying, AmberDB maps records to compact positional arrays internally.
- **Schema-Driven Relationships Without SQL `JOIN`s:** Schema `rdbm` links treat foreign tables as native blocks of the parent table across indexing and query execution. For example, if a `books` table stores only a foreign key in its author block linked to an `authors` table, searching `books` for `"George Orwell Animal Farm"` matches `"George Orwell"` from `authors` alongside `"Animal Farm"` from `books` automatically, as if the foreign name were stored inline in that block.
- **1-to-N Repeat Blocks Without Child Tables:** Where SQL databases require separate normalized child tables and complex `JOIN`s (such as `orders` + `order_items`), a small schema configuration (`repeat_start` and `repeat_ids`) lets a parent record carry dynamic repeating child rows inline. AmberDB automatically extracts, joins, and indexes the child IDs on every write for instant lookup and single-read retrieval.

---

## Installation

### Via CPAN (Linux, macOS, Windows Strawberry / MSYS2)

```bash
cpanm AmberDB
# or
cpan AmberDB
```

### Standalone Windows CLI (`amberdb.exe`)

To inspect or manage databases on Windows without installing Perl, download `amberdb-win64.zip` from [GitHub Releases](https://github.com/marufcetin/amberdb/releases), extract it (e.g. `C:\amberdb`), and add it to your `PATH`:

```powershell
[Environment]::SetEnvironmentVariable("Path", $env:Path + ";C:\amberdb", "User")
```

---

## What You Can Do With AmberDB

### 1. Store and Retrieve Records Immediately

No server to start, no connection pool, no SQL migrations:

```perl
use strict;
use warnings;
use AmberDB;

my $adb = AmberDB->new(
    cfg  => { user => 'admin', language => 'gb' },
    path => { dbase_dir => './dbstore' }
);

# Create (0 = auto-generate ID: title, category, price, brand, status)
my $id = $adb->insert_id(
    "products", 0,
    "Wireless Headphones", "Electronics", 149.99, "AudioTech", 1
);

# Read
my @product = $adb->read_id( "products", $id );
print "Title: $product[1] | Price: $product[3]\n";

# Update
$product[3] = 129.99;
$adb->update_id( "products", @product );

# Delete
$adb->delete_id( "products", $id );
```

### 2. Use Named Fields & Hashes When You Want Structure

Define fields for a table (either in a schema file or at runtime) to work directly with Perl hashes and type validation:

```perl
$adb->table_attr( "products", {
    auto_id => 1,
    blocks  => [
        { id => 'id',       type => 'auto_id' },
        { id => 'title',    type => 'text'    },
        { id => 'category', type => 'text'    },
        { id => 'price',    type => 'num'     },
        { id => 'brand',    type => 'text'    },
        { id => 'status',   type => 'num'     },
    ],
} );

my $id = $adb->insert_id( "products", {
    id       => 0,
    title    => "Mechanical Keyboard",
    category => "Accessories",
    price    => 119.50,
    brand    => "KeyCraft",
    status   => 1,
} );

my $item = $adb->read_id( "products", $id, inflate => 1 );
print "$item->{title}: \$$item->{price}\n";
```

### 3. Search, Filter, Sort, and Paginate

> **Important:** In `read_all`, `field_fetch`, and `search_table`, passing `limit > 0` returns `($total_count, @records)` where the first item is the total match count. Without `limit` (or `limit => 0`), `@records` is returned directly. `field_filter` always returns a hashref `{ count => $total, ids => \@ids }`.

```perl
# Full-text search (accent-insensitive & locale-aware)
my ($total, @hits) = $adb->search_table( "products", "wireless headphone", {
    offset => 0,
    limit  => 20,
} );
print "Matched: $total\n";

# Multi-field filtering, price range, and sorting
my $res = $adb->field_filter( "products", {
    type   => "and",
    filter => {
        category => "Electronics",
        price    => { min => 50, max => 300 },
    },
    sort   => { blk => "price", reverse => 0 },
    offset => 0,
    limit  => 20,
} );
print "Matched: $res->{count}\n";

# Fast paginated listing
my ($count, @page) = $adb->read_all( "products", {
    offset => 0,
    limit  => 50,
    sort   => -3,
} );
print "Matched: $count\n";
```

### 4. Power AJAX Autocomplete & Faceted Storefront Filters

Deliver live search-box suggestions and e-commerce sidebar filters with real item counts right from the same database:

```perl
# Live AJAX autocomplete (single-word prefixes and multi-word phrase completions)
my @suggestions = $adb->suggest_table( "products", "wireless h" );

# Faceted filter menu with live counts per category, brand, or attribute
my $menu = $adb->facet_menu(
    "products",
    { 2 => "Electronics" },     # currently selected filters
    [ { blk => 2, id => 'cat', label => 'Category' },
      { blk => 4, id => 'brand', label => 'Brand' } ],
    { sort => 'count' }
);
print "Matching products: $menu->{count}\n";
```

### 5. Rank Results Automatically With Hot / Cold Rules

Automatically prioritize records in listings and search results based on rules evaluated against the record's own fields (or linked records), without writing custom sorting or scoring logic:

```perl
$adb->table_attr( "products", {
    use_junk   => 1,
    junk_rules => [
        [ 3, "==", 0 ], # zero-price items pushed to the back
        [ 5, "ne", 1 ], # out-of-stock / inactive items pushed to the back
    ],
} );

my @ranked      = $adb->search_table( "products", "headphones", { jnktype => 'AB' } ); # sellable first, others after
my @sellable    = $adb->search_table( "products", "headphones", { jnktype => 'A'  } ); # sellable only
my @deprioritized = $adb->read_all( "products", { jnktype => 'B' } );                  # pushed-back items only
```

### 6. Store Sessions, Caches, and Key-Value Data

Need a session store, shopping cart, or key-value cache with automatic expiration?

```perl
$adb->table_attr( "sessions", {
    use_simple  => 1,
    use_ramdisk => 3,     # fast in-memory storage
    ramdisk_ttl => 1800,  # expires automatically after 30 minutes of inactivity
} );

$adb->insert_id( "sessions", "sess_abc123", { user_id => 42, role => "customer" } );
my ( undef, $sess ) = $adb->read_id( "sessions", "sess_abc123" );
```

### 7. Keep Multi-Table Changes Atomic

Protect critical workflows like checkout, invoicing, or inventory updates with automatic rollback on failure:

```perl
$adb->transact_start();

my @account = $adb->read_id( "user_account", $user_id );
if ( $account[2] < 100.00 ) {
    $adb->transact_error( "user_account", "Insufficient balance" );
}
else {
    $account[2] -= 100.00;
    $adb->update_id( "user_account", @account );
    $adb->insert_id( "order_master", 0, $user_id, 100.00, "COMPLETED" );
}

my $tx = $adb->transact_end(); # commits if clean, rolls back automatically on error
```

### 8. Import Large Batches & Back Up Everything

```perl
# Batch insert
my $created = $adb->insert_list( "products",
    [ 0, "Mechanical Keyboard", "Accessories", 129.99, "KeyCraft",  1 ],
    [ 0, "Ergonomic Chair",     "Furniture",   349.50, "ErgoWorks", 1 ],
    [ 0, "4K Monitor",          "Electronics", 799.00, "ViewPro",   1 ],
);

# Backup & restore
use AmberDB::Tools;

my $tools   = AmberDB::Tools->new($adb);
my $archive = $tools->dump();

$tools->restore( file => $archive, force => 1, reindex => 1 );
```

---

## Built-In Command-Line Tool

Query records, inspect tables, manage users, check data health, and create backups straight from your terminal:

```bash
amberdb tables
amberdb read products 10 inflate=1 json
amberdb search products "wireless" limit=10
amberdb check products
amberdb dump products file=backup/products.amberdb
```

Background sync service for asynchronous RAM acceleration:

```bash
amberdb_daemon.pl start
amberdb_daemon.pl status
amberdb_daemon.pl stop
```

---

## Multilingual Text & Locale Support (`AmberDB::Locale`)

Built-in support for **10 languages** (`gb` default, `en`, `tr`, `de`, `fr`, `es`, `ja`, `ru`, `ar`, `az`) covering accurate casing, accent-tolerant search, sorting, dates, and currency formatting:

```perl
use AmberDB::Locale;
my $locale = AmberDB::Locale->new('tr');
print $locale->uc('istanbul');                     # İSTANBUL
print $locale->lc('IĞDIR');                        # ığdır
print $locale->format_currency(1425.50, 'TRY');    # ₺1.425,50
```
or 
```perl
my $locale = AmberDB::Locale->new('gb');
print $locale->normalize_word("Dostoevsky's Demons");    # dostoevsky demons (read/search mode)
print $locale->normalize_word("Dostoevsky's Demons", 1); # dostoevsky dostoevskys demons (write/index mode)
print $locale->format_currency(1250.50, 'USD');          # $1,250.50
```

Because `AmberDB` inherits directly from `AmberDB::Locale`, all localization methods can also be called on an `$adb` object (`$adb->uc(...)`, `$adb->normalize_word(...)`, `$adb->format_currency(...)`) using its configured `language`.

---

## Documentation

For deep architectural details, internals, benchmarks, and API references, see the guides in [`docs/`](docs/) and [`wiki/`](wiki/):

- [About AmberDB](docs/EN.About_AmberDB.md)
- [AmberDB Database System & Developer Guide](docs/EN.AmberDB_User-Guide.md)
- [In-Memory Cache & Staging Buffer Guide](docs/EN.AmberDB-Cache_User-Guide.md)
- [Table Schema System Guide](docs/EN.AmberDB_Schema_System.md)
- [Command-Line Interface (CLI) User Guide](docs/EN.AmberDB_Guide-CLI.md)
- [AmberDB vs SQL Comparison Guide](docs/EN.AmberDB-vs-SQL_User-Guide.md)
- [AmberDB vs SQLite Benchmark Report (600K Movies)](docs/EN.AmberDB-vs-SQLite_Benchmark.md)
- [AmberDB::Locale User Guide](docs/EN.AmberDB-Locale_User-Guide.md)

---

## Running Tests

```bash
# Run core unit & integration test suite
prove -l t/

# Run extended RAM-disk & concurrency stress tests
prove -l xt/
```

---

## Contributing

Contributions, bug reports, and pull requests are welcome! Please see [CONTRIBUTING.md](CONTRIBUTING.md) for guidelines.

---

## Author

**Maruf Cetin**  
Email: [marufcetin@gmail.com](mailto:marufcetin@gmail.com)  
GitHub: [@marufcetin](https://github.com/marufcetin)

---

## License and Copyright

Copyright (C) 2005-2026 Maruf Cetin.

This library is free software; you can redistribute it and/or modify it under the terms of the Artistic License 2.0. See [LICENSE](LICENSE) for details.
