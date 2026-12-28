[Home](index.html) &nbsp;•&nbsp; [About](EN.About_AmberDB.html) &nbsp;•&nbsp; [Quick Start](index.html#quick-start) &nbsp;•&nbsp; [Tutorial](EN.AmberDB_User-Guide.html) &nbsp;•&nbsp; [Cache & Buffer](EN.AmberDB-Cache_User-Guide.html) &nbsp;•&nbsp; [Schema](EN.AmberDB_Schema_System.html) &nbsp;•&nbsp; [CLI](EN.AmberDB_Guide-CLI.html) &nbsp;•&nbsp; [Changes](https://github.com/marufcetin/amberdb/blob/main/Changes)

---

# AmberDB Schema System (`.table` & `.dbase`)

> **Subsystem:** `AmberDB::Base::Schema`  
> **Configuration Files:** `dbstore/schema/*.table` & `dbstore/schema/*.dbase`  
> **Topic Type:** Schema Definition, Type Enforcement, Group Inheritance & Runtime Mutation

---

## Table of Contents

1. [Overview](#1-overview)
2. [Table Schema Anatomy (`.table`)](#2-table-schema-anatomy-table)
3. [Canonical Field Types & Normalization Rules](#3-canonical-field-types--normalization-rules)
4. [Operational Flags & Index Mappings](#4-operational-flags--index-mappings)
5. [Group-Level Inheritance (`.dbase` → `.table`)](#5-group-level-inheritance-dbase--table)
6. [Hash Inflate / Deflate & Positional Mapping](#6-hash-inflate--deflate--positional-mapping)
7. [Runtime Schema Inspection & Mutation](#7-runtime-schema-inspection--mutation)
8. [Schemaless Simple Mode (`use_simple`)](#8-schemaless-simple-mode-use_simple)

---

## 1. Overview

In AmberDB, a **Table Schema** is a declarative Perl hash reference that defines how positional record arrays (`@record`) are validated, typed, indexed, archived, accelerated, and optionally inflated/deflated as Perl hashes.

Schemas live in `dbstore/schema/${table_name}.table` (or `path('schema_dir')`). They are loaded via `eval { do ... }` so syntax errors in an external schema file never crash a worker process. Applications can also create or alter schemas in memory or persist them programmatically without table locks or `ALTER TABLE` migrations.

---

## 2. Table Schema Anatomy (`.table`)

Every record in a standard AmberDB table is stored as an array whose **0-based index** maps directly to the **`blocks`** array in its schema:

- **`blocks->[0]`** is always the primary key ID (`id`).
- **`blocks->[1 .. N]`** are the data columns stored in `.db` and indexed according to the schema's block lists.

```perl
# dbstore/schema/catalog_product.table
{
    name         => "Product Catalog",
    record_index => 1,              # Enable primary .inx key list, count & lastid
    auto_id      => 1,              # Enable auto-incrementing 64-bit IDs
    keep_deleted => 1,              # Archive deleted records into .del
    log_owner    => 1,              # Track user audit trail in .aut
    # use_counter is no longer read from schema; pass { use_counter => 1 } to read_id() instead
    use_ramdisk  => 2,              # Tier 2: Full RAM-Disk mirror (dual-write)

    # 1-Based Block Index Mappings (referencing positions in blocks => [...]):
    match_block   => [ 2, 5 ],      # Exact-match inverted index (.fld)
    search_block  => [ 1 ],         # Full-text & phonetic search index (.src)
    facet_block   => [ 2 ],         # Columnar multi-dimensional facet index (.fac)
    sort_block    => [ 3 ],         # Pre-sorted binary index (.inx $blk:keys)
    slug_block    => [ 1, 4, 2 ],   # Bidirectional URL slug map (.slg)
    suggest_block => [ 1, 2 ],      # Prefix autocomplete index (.ajw)
    suggest_join  => [ [ 1, 2 ] ],  # Compound phrase transition index (.ajn)

    # Column / Block Definitions (0-indexed array):
    blocks => [
        { id => "id",         name => "Product ID",   type => "auto_id", input => "hidden" },   # 0
        { id => "title",      name => "Title",        type => "text",    input => "text",     req => 1 },  # 1
        { id => "category",   name => "Category",     type => "text",    input => "select",   rdbm => "catalog_category;1" }, # 2
        { id => "price",      name => "Price",        type => "num",     input => "text",     req => 1 },  # 3
        { id => "slug",       name => "Slug",         type => "ascii",   input => "text" },      # 4
        { id => "sku",        name => "SKU Code",     type => "ascii",   input => "text" },      # 5
        { id => "brand",      name => "Brand",        type => "text",    input => "text" },      # 6
        { id => "created_at", name => "Created Date", type => "date",    valid => "auto_date" }, # 7
        { id => "variants",   name => "Variants",     type => "array",   input => "textarea" },  # 8
        { id => "metadata",   name => "Metadata",     type => "hash",    input => "textarea" },  # 9
    ],
}
```

---

## 3. Canonical Field Types & Normalization Rules

`AmberDB::Base::Schema` enforces field typing through `enc_field` / `enc_validate` on writes and `dec_field` / `dec_validate` on reads. The engine recognizes **9 canonical types** (plus common aliases):

| Canonical Type | Accepted Aliases | Write Sanitization (`enc_field`) & Storage Rules |
| :--- | :--- | :--- |
| **`auto_id`** | `autoid` | Primary key column at block `0`, managed by `table_autoid` (64-bit integer; `2^63-1` on 64-bit Perl, `2^53-1` on 32-bit Perl). |
| **`text`** | `string`, `tinytext`, `html` | UTF-8 text scalar. Undefined values normalize to `""`. |
| **`num`** | `number`, `numeric`, `int`, `float`, `decimal` | Trims surrounding whitespace; signed integers/floats (`^[+-]?[0-9]+(?:\.[0-9]+)?$`) cast to numeric (`0 + $val`). Invalid or empty values normalize to `0`. |
| **`ascii`** | - | Transliterates accented and Unicode text to clean 7-bit ASCII via `to_ascii()`. Empty/undef values normalize to `""`. |
| **`date`** | `datetime`, `date_short`, `date_long` | Date or timestamp string. When `valid => "auto_date"` is set and the value is empty, defaults to today's `YYYY-MM-DD`. |
| **`array`** | `list` | Preserves `ARRAY` refs; wraps other refs into `[$val]`; splits non-empty comma/pipe strings (`[,|]`) into an `ARRAY` ref; empty/undef becomes `[]`. |
| **`repeat`** | `repeats`, `loop` | Repeating 1-to-N child rows starting at `repeat_start` (with optional `repeat_ids`, `repeat_field`, and `repeat_search` projections). |
| **`hash`** | `dict`, `json` | Preserves `HASH` refs; non-hash or undefined values normalize to `{}`. |
| **`binary`** | `base64` | Raw octet buffer or Base64 payload (`undef` becomes `""`). |

> [!TIP]
> **Repeating Columns (`repeat_start`):** When a schema defines `repeat_start => $idx` and a record extends past `$idx`, `enc_validate` automatically applies the block definition at `blocks->[$repeat_start]` (or the last defined block) to every repeating column beyond `$repeat_start`.

---

## 4. Operational Flags & Index Mappings

### 4.1 Indexing Directives

| Directive | Target File | Purpose |
| :--- | :--- | :--- |
| `record_index => 1` | `.inx` | Maintains `keys`, `count`, and `lastid` (plus `A:`/`B:` streams when `use_junk => 1`). |
| `match_block => [...]` | `.fld`, `.unq` | Exact-match inverted index for `fetch_field` and `filter` queries. |
| `search_block => [...]` | `.src` | Full-text inverted word index. Accepts `[ $blk ]` or `[ $blk, $rdbm_table, $disp_blk ]` to index foreign display names. |
| `facet_block => [...]` | `.fac` | Columnar forward/faceted filtering index. Works with `use_facet => 1` and optional `facet_rules`. |
| `sort_block => [...]` | `.inx` | Pre-sorted binary key lists (`$blk:keys`) and sorted distinct values (`$blk:vals`) for fast `sort` and `range_slice`. Supports `{ blk => 3, type => 'num' }`. |
| `slug_block => [...]` | `.slg` | Bidirectional URL slug mapping (`0:$rid` ↔ `1:$slug`). |
| `suggest_block => [...]` | `.ajw` | Word-prefix autocomplete suggestions. |
| `suggest_join => [...]` | `.ajn` | Cross-block phrase transition autocomplete. |
| `stop_word => "..."` | - | Space/comma-separated words excluded from `search_block` tokenization. |

### 4.2 Relational Foreign Keys (`rdbm`)

A block definition can declare a foreign-key relation without SQL `JOIN`s:

```perl
{ id => "category", name => "Category", type => "num", rdbm => "catalog_category;1" }
# Or hashref form:
{ id => "category", name => "Category", type => "num", rdbm => { table => "catalog_category", display => 1 } }
```

When `search_block`, `slug_block`, `junk_rules`, or `_resolve_field_value` resolves a relational field (`"2->1"`), AmberDB pre-fetches and caches target records automatically.

### 4.3 Lifecycle, Safety & Storage Flags

| Flag | Purpose |
| :--- | :--- |
| `keep_deleted => 1` | Copies deleted records into `.del` recycle archive on `delete_id` / `delete_list`. |
| `log_owner => 1` | Logs write/modify/delete actor audit entries into `.aut`. |
| `use_counter` *(deprecated in schema)* | No longer read from schema. Pass `{ use_counter => 1 }` explicitly to `read_id()` to increment `.cnt` and cache the latest value (`read_count()` reads/populates the same cache). |
| `use_junk => 1` | Splits records into active (`A:` / `.db`) and cold/archived (`B:` / `.jnk`) tiers using `junk_rules`. |
| `use_ramdisk => 0..4` | Assigns RAM-disk acceleration tier (`none`, `index`, `dual`, `temp`, `async`), with `ramdisk_ttl` for Tier 3. |
| `parent_table => $name` | Marks a Tier 3 (`use_ramdisk => 3`) volatile table as derived from `$name`; writes/deletes on `$name` auto-truncate the child table. |
| `table_dir => $sub` | Overrides the default `table/` subdirectory under `dbase_dir` (and `ramdisk_dir`). |
| `use_section => 1` / `section` | Prefixes table/buffer/journal slots by logical section (e.g. multi-store or multi-warehouse isolation). |
| `no_transact => 1` | Exempts the table from triggering transaction rollbacks on write errors. |
| `no_backup => 1` | Disables daily Base64-TSV `.backup` journal logging (`recs_back`). Automatically set on Tier 3 (`use_ramdisk => 3`). |
| `use_simple => 1` | Switches the table to schemaless key-value mode (see Section 8). |

---

## 5. Group-Level Inheritance (`.dbase` → `.table`)

Tables follow a `group_tablename` naming convention (e.g., `catalog_product`, `catalog_category`, `catalog_brand` all belong to group `catalog`). Placing a `dbstore/schema/catalog.dbase` file allows all tables in that group to inherit shared operational defaults automatically:

```perl
# dbstore/schema/catalog.dbase
{
    use_ramdisk  => 2,
    keep_deleted => 1,
    log_owner    => 1,
    use_section  => 1,
}
```

Only the safe operational keys listed in `%AmberDB::Base::Schema::INHERITABLE_DBASE_KEYS` cascade from `.dbase` to `.table`:

- `use_ramdisk`, `ramdisk_ttl`, `use_cache`, `cache_ttl`
- `keep_deleted`, `log_owner`, `use_counter`
- `use_section`, `section`, `use_year`, `year`
- `use_language`, `lang`
- `no_transact`, `no_backup`, `table_dir`, `use_junk`, `use_simple`

Table-specific `blocks`, `match_block`, `search_block`, and `sort_block` never leak across tables, and any key explicitly set inside a `.table` file overrides the `.dbase` default.

---

## 6. Hash Inflate / Deflate & Positional Mapping

AmberDB natively stores records as arrays, while applications can seamlessly pass or request keyed hashes whenever a schema defines `blocks`:

```perl
# Deflate hash -> positional record array (used automatically by insert_id/update_id when schema matches)
my $id = $adb->insert_id( 'catalog_product', {
    id       => 0,
    title    => 'Wireless Headphones',
    category => 12,
    price    => 149.90,
} );

# Read back and inflate into a hash
my $product = $adb->read_id( 'catalog_product', $id, inflate => 1 );
print $product->{title};   # Wireless Headphones

# Direct conversion helpers
my $arr_ref = $adb->deflate( 'catalog_product', \%hash );
my $hash    = $adb->inflate( 'catalog_product', \@record );
```

`schema_matches_hash($tableid, \%hash)` checks whether the keys in `\%hash` correspond to valid block `id`/`name` entries before auto-deflating, so arbitrary `use_simple` hash payloads are not unintentionally reshaped.

---

## 7. Runtime Schema Inspection & Mutation

Schemas can be read, created, or modified dynamically at runtime via `AmberDB::Base::Schema` methods:

```perl
# Check if a schema exists
if ( $adb->has_schema('catalog_product') ) { ... }

# Read resolved schema (includes .dbase inheritance)
my $info = $adb->table_info('catalog_product');

# Modify schema in memory without touching .table on disk
$adb->table_attr( 'catalog_product', search_block => [ 1, 2 ], use_ramdisk => 1 );

# Persist a full schema definition to disk (schema/catalog_product.table)
$adb->table_infset( 'catalog_product', $schema_hashref );
```

---

## 8. Schemaless Simple Mode (`use_simple`)

When `use_simple => 1` is enabled (either globally via `cfg => { use_simple => 1 }`, on a `.dbase` group, or per-table in `.table` / `table_attr`):

- **Arbitrary String Keys:** Primary keys can be UUIDs, emails, tokens, or slugs (up to 255 bytes, trimmed of surrounding whitespace, with binary control characters `[\x00-\x1f\x7f]` rejected by `id_check`).
- **Zero Index Overhead:** Secondary indexes (`.inx`, `.fld`, `.src`, `.fac`, `.slg`) and `blocks` validation are bypassed for raw key-value speed.
- **Direct Key-Value Storage:** Ideal for sessions, ephemeral caches, and configuration stores.
