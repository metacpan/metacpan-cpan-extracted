[Home](index.html) &nbsp;•&nbsp; [About](EN.About_AmberDB.html) &nbsp;•&nbsp; [Quick Start](index.html#quick-start) &nbsp;•&nbsp; [Tutorial](EN.AmberDB_User-Guide.html) &nbsp;•&nbsp; [Benchmark](EN.AmberDB-vs-SQLite_Benchmark.html) &nbsp;•&nbsp; [Locale](EN.AmberDB-Locale_User-Guide.html) &nbsp;•&nbsp; [SQL Guide](EN.AmberDB-vs-SQL_User-Guide.html) &nbsp;•&nbsp; [Changes](https://github.com/marufcetin/amberdb/blob/main/Changes) &nbsp;•&nbsp; [Wiki](https://github.com/marufcetin/amberdb/wiki) &nbsp;•&nbsp; [Türkçe](TR.AmberDB-Hakkinda.html)

---

# About

**AmberDB** is a high-performance, complete, all-in-one database platform built in Perl.

Most database libraries only act as thin drivers or wrappers around an external database server. AmberDB takes the opposite path: it embeds the entire data stack directly inside your Perl application so you don't need to install, wire up, or maintain separate SQL servers, search engines, session stores, or cache daemons.

Under the hood, AmberDB implements its own forward and reverse indexes, prefix/infix trees, sorting structures, facets, hot/cold priority streams, transaction manager, and query engine in pure Perl. `DB_File` is used minimally for fast persistent key-value reads and writes, while AmberDB builds its own indexing system rather than using B-Tree.

---

## Why AmberDB?

Everything a modern application normally pieces together from multiple services comes built into one embedded Perl package:

* **Zero External Servers:** Runs in-process with no daemon, socket, or connection pool to manage.
* **ACID Transactions & Crash Recovery:** Multi-table undo journaling, automatic LIFO rollback, Strict 2PL file locking, and durable disk flushing.
* **Array-First Document Storage & Hash Mapping:** Start schemaless with compact Perl arrays (supporting nested JSON-like lists and hashes), or attach schemas for typed validation and optional `inflate` / `deflate` hash mapping.
* **Cross-Table Search Without SQL `JOIN`s:** Schema `rdbm` links let fields from foreign tables be indexed and searched as if they were native blocks of the parent record.
* **1-to-N Repeat Blocks Without Child Tables:** Instead of splitting master-detail records (such as orders and order items) across separate tables with complex SQL `JOIN`s, a small schema configuration (`repeat_start` / `repeat_ids`) stores dynamic repeating child rows inline in the parent record and automatically indexes child IDs.
* **Built-In Full-Text Search & AJAX Autocomplete:** Multilingual accent-tolerant search, instant prefix/phrase suggestions, and multi-field range/sorting queries.
* **Faceted Storefront Filtering & Hot/Cold Ranking:** Live-count category filters plus rule-based priority tiering (`.db` / `.jnk`) that promotes active matches and pushes lower-priority records back.
* **Sessions, Caches & Everyday Web App Tools:** Schemaless key-value storage with TTL expiration and OS-level RAM-Disk acceleration (`tmpfs`, `APFS`, `ImDisk`), alongside automatic URL slugs, hit counters, soft-delete trash, and audit logs.
* **10-Language Localization, Bulk ETL & Portable Backups:** Built-in `AmberDB::Locale` (10 languages), single-pass batch ingestion (`insert_list`, `modify_list`, `delete_list`), SHA-256 verified `.amberdb` backups (`dump`/`restore`), and a standalone `amberdb` CLI console.

> **Core Principle:**  
> One embedded platform should handle storage, search, filtering, caching, and transactions simply, fast, and predictably.

---

## Quick Introductory Example

```perl
use strict;
use warnings;
use AmberDB;

# 1. Create AmberDB instance
my $adb = AmberDB->new(
    cfg  => { user => 'admin', language => 'gb' },
    path => { dbase_dir => './dbstore' }
);

# 2. Define product record
my @product = (
    0,                       # id (0 for auto-increment)
    "Wireless Headphones",   # name
    149.99,                  # price
    "Sony",                  # brand
    "Electronics",              # category
    { status => "In Stock" }    # status hash ref
);

# 3. Insert the product record into the "products" table
my $id = $product[0] = $adb->insert_id(
    "products",              # table
    @product                 # record
);

# 4. Reading the record back:
my @product_fromdb = $adb->read_id("products", $id);

# Print the record read from the database
print "Price: $product_fromdb[2], Status: $product_fromdb[5]->{status}\n";

# 5. Modification:
$product[2] = 129.99; # Assign a new value to block #2 and update the record using modify_id
$adb->modify_id("products", @product);

# 6. Search:
# AmberDB's `search_table` method locates terms appearing deep within lists, hash keys, and values.
my @search_result = $adb->search_table("products", "sony electronics headphones");
foreach my $product (@search_result) {
    print "Product ID : $product->[0]\n";
    print "Name       : $product->[1]\n";
    print "Price      : $product->[2]\n";
    print "Status     : $product->[5]->{status}\n";
}

# 7. And deletion:
$adb->delete_id("products", $id);
```

This is an example of the basic CRUD API. No SQL queries are used, no ORM is needed, and there is no separate query language between the Perl application and the database. Consequently, database access inside your application looks very much like working with an ordinary Perl object.

---

## Using Schemas for Advanced Applications

AmberDB runs without schema definitions. This can be practical for small tables (e.g., 10K records), but if you are dealing with large and relational tables scaling into millions, you must attach indexes via table schemas. Schemas can significantly boost the engine's capabilities by defining a table's structure and dictating how its data should be indexed and queried.

When you instantiate an AmberDB object, it will create a directory named `schema` under the path you provided as `dbase_dir`. You should create your `.table` extension schemas here:

```perl
my $adb = AmberDB->new( path => { dbase_dir => './dbstore' } );
# "dbstore/schema" will be created automatically.
```

Each table has a schema bearing the same name. In the example above, the schema for the `products` table must reside under `dbstore/schema/products.table`. There is no separate indexing system to configure. Once the schema is defined, AmberDB builds the necessary indexes automatically.

For example:

```perl
# dbstore/schema/products.table
{
    name         => "Products Table",
    record_index => 1,                  # all record keys will be indexed
    search_block => [2, 4, 5, 8],        # search keywords in these blocks will be indexed
    match_block  => [1, 3, 8],           # exact match indexes for these blocks
    sort_block   => [1, 3, 5, 7],        # sorting indexes for these blocks
}
```

AmberDB automatically builds inverted indexes for the blocks defined by the table schema. These indexes ensure exceptionally fast search and filtering operations even on massive datasets.

---

## Indexed Reads Instead of Scanning Records

AmberDB's index system is designed to perform the bulk of the work when data is inserted or when indexes are rebuilt, rather than repeatedly carrying out expensive workloads during queries.

This makes tasks such as filtering, sorting, pagination, and searching across large datasets feasible and straightforward without requiring an external search server.

```perl
my ($total, @products) = $adb->search_table(
    "products",              # table id
    "wireless headphones",   # query string
    {
        offset => 0,              # offset for pagination
        limit  => 20              # number of records per page
    }
);
```

In this example, all data for the first 0-20 slice matching the string `"wireless headphones"` in the `products` table is returned as an array of arrays within `@products`. Thanks to indexing, the result arrives within milliseconds even if the database holds millions of records.

> **Important Note:** If `limit` parameter is passed to `search_table`, it prepends `$total` to the return list. `$total` reports how many matching records exist in the table, which is essential for pagination.

---

## AmberDB Does Not Perform Joins

A record can contain or link to relational data from other tables. For instance, an order record may contain customer details, payment information, shipping and delivery details, various dates, and an order line items collection that includes product ID, title, unit price at purchase, applied discounts, and other metadata.

AmberDB treats these structures as part of the record model itself and leverages engine-level specialized indexes in the background to make querying straightforward.

This is especially advantageous when the application's natural domain model looks like this:

```
Order
├── Order ID
├── Customer ID
├── Address
├── Dates [as an array: order date, shipping date, delivery date]
├── Payment
├── Status
└── Products (repeating rows, each row being an array)
    ├── Product ID
    ├── Product Name
    ├── Quantity
    ├── Price
    └── Discount
```

Instead of distributing information across multiple tables and reconstructing it via joins at read time as in SQL, the application retains it directly as a single variable (array), matching Perl's native data model much more closely.

---

## Transactions and ACID Compliance

Despite being a performance-oriented NoSQL engine, AmberDB provides multi-table ACID transactions using an undo log and Strict Two-Phase Locking (Strict 2PL). AmberDB also supports concurrent access via OS-level file locking, making it suitable for multi-process Perl applications. The AmberDB Transaction API is straightforward to use, and its underlying mechanisms ensure atomicity, consistency, isolation, and durability across related operations.

```perl
$adb->transact_start();

# 1. Update order status
# 2. Update customer account
# 3. Update inventory
# 4. Insert payment record

$adb->transact_end();
```

If an error occurs, the entire transaction - including associated index changes - is rolled back. The undo log also ensures recovery following an unexpected process or system failure.

---

## Batch Operations for Large Imports

AmberDB utilizes batch operations for bulk data ingestion and processing. It provides dedicated methods for loading bulk records via imports such as XML, ETL, and CSV, updating existing records (e.g., updating a price list), or performing bulk deletions. Batch operations update all corresponding indexes in a single pass while refreshing the records.

AmberDB provides the following batch methods:

```perl
$adb->insert_list("products", @records); # batch insert
$adb->modify_list("products", @records); # batch modify
$adb->delete_list("products", @ids);     # batch delete
```

For instance, when inserting a list of one thousand records using `insert_list`, AmberDB creates the records and their indexes in a single batch process. Similarly, a massive price list can be modified within a single batch operation. This makes batch methods particularly useful for imports, migrations, synchronization tasks, and other high-volume data operations.

---

## Portable Backups

Because AmberDB is file-based, it is fully portable. It also includes safer native database tools for backup and restoration.

A database can be exported into a portable `.amberdb` archive containing the authoritative database state and schema. Integrity is verified using SHA-256, and derived indexes are rebuilt during restoration. This makes it possible to migrate or archive a complete database without requiring a separate database server. This process is also exceptionally well-suited for chronological backups and archiving.

---

## Epilogue

AmberDB is a complete, all-in-one database platform built in Perl—delivering transactional storage, full-text search, AJAX autocomplete, faceted filtering, priority ranking, TTL sessions/caches, localization, backups, and a standalone CLI in a single embedded package with minimal footprint and cost. It requires no standalone server installation, embeds directly into your application, consumes minimal system resources, and scales cleanly from tiny workloads to multi-million-record projects.

AmberDB is released under the **Artistic License 2.0**. Source code, documentation, and examples are available and actively maintained on CPAN and GitHub.

* **GitHub Issues:** [https://github.com/marufcetin/amberdb/issues](https://github.com/marufcetin/amberdb/issues)
* **MetaCPAN:** [https://metacpan.org/pod/AmberDB](https://metacpan.org/pod/AmberDB)

If you are interested in database systems or are a Perl developer, explore AmberDB and give it a try!
