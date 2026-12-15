[Home](index.html) &nbsp;•&nbsp; [About](EN.About_AmberDB.html) &nbsp;•&nbsp; [Quick Start](index.html#quick-start) &nbsp;•&nbsp; [Tutorial](EN.AmberDB_User-Guide.html) &nbsp;•&nbsp; [Cache & Buffer](EN.AmberDB-Cache_User-Guide.html) &nbsp;•&nbsp; [Schema](EN.AmberDB_Schema_System.html) &nbsp;•&nbsp; [CLI](EN.AmberDB_Guide-CLI.html) &nbsp;•&nbsp; [Changes](https://github.com/marufcetin/amberdb/blob/main/Changes)

---

# AmberDB Command-Line Interface (`amberdb` / `amberdb_cli.pl`)

> **Subsystem:** `bin/amberdb_cli.pl`, `bin/amberdb` (POSIX), `bin/amberdb.bat` (Windows)  
> **Related Core Module:** `AmberDB::Base::Connect` (`connect`, `disconnect`, `user_*`)  
> **Topic Type:** Terminal Administration, Querying, Session & User Management Guide

---

## Table of Contents

1. [Overview & Execution Modes](#1-overview--execution-modes)
2. [Installation & Windows Standalone Setup](#2-installation--windows-standalone-setup)
3. [Workspace Setup & Session Lifecycle](#3-workspace-setup--session-lifecycle)
4. [Authentication & CLI User Management (`connect.pl`)](#4-authentication--cli-user-management-connectpl)
5. [Querying & CRUD Operations](#5-querying--crud-operations)
6. [Maintenance, Import/Export & Backup](#6-maintenance-importexport--backup)
7. [Global Flags & Output Formats](#7-global-flags--output-formats)

---

## 1. Overview & Execution Modes

The AmberDB CLI (`amberdb` or `perl bin/amberdb_cli.pl`) manages, queries, and maintains embedded AmberDB databases directly from the terminal with no external daemon or TCP port required.

It supports two distinct execution models:

1. **Direct (Stateless) Mode:** Omit the session token (`amberdb read products 10`). Targets `./dbstore` (or `--db=<path>`) directly with zero session files created. Read commands (`tables`, `read`, `search`, `count`, `info`) never create directories on disk if the target database does not exist; only write commands (`insert`) provision `./dbstore` on demand.
2. **Session Mode (4-Digit Token):** Connect once (`amberdb connect ...`) to receive a compact 4-digit token (e.g., `1245`), then prefix subsequent commands with the token (`amberdb 1245 read products 10`). Session state (`dbase_dir`, `config`, `path`, runtime `table_attr` overrides) persists in JSON format with `0600` file permissions under `~/.amberdb/session/sess_<token>` and `<dbase_dir>/session/cli_<token>`.

---

## 2. Installation & Windows Standalone Setup

On POSIX systems (Linux, macOS, MSYS2/WSL), invoke `bin/amberdb` or `perl -Ilib bin/amberdb_cli.pl`.

On Windows without Perl installed, you can run the standalone `amberdb.exe` binary:

1. Extract `amberdb-win64.zip` from [GitHub Releases](https://github.com/marufcetin/amberdb/releases) to a folder such as `C:\amberdb`.
2. Add the folder to your user `PATH`:
   ```powershell
   [Environment]::SetEnvironmentVariable("Path", $env:Path + ";C:\amberdb", "User")
   ```
3. Open a new terminal and run `amberdb tables` from anywhere.

---

## 3. Workspace Setup & Session Lifecycle

### 3.1 Provisioning Directories (`setup`)

```bash
# Initialize global CLI workspace under ~/.amberdb/ (session/, config/)
amberdb setup

# Provision a full AmberDB database skeleton at a specific path
amberdb setup ./dbstore
amberdb setup /var/data/amberdb
```

Provisioning creates the standard directory layout (`table/`, `schema/`, `journal/`, `lock/`, `session/`, `config/`, `backup/`, `ramdisk/`) and baseline `core.conf`.

### 3.2 Connecting & Resuming Sessions (`connect`, `disconnect`)

```bash
# Connect to a named database under the central ~/.amberdb/ pool
amberdb connect myproject

# Connect to a custom database directory (name@path)
amberdb connect myproject@./dbstore
amberdb connect myproject@C:/data/dbstore

# Connect using explicit path modifier and initial config
amberdb connect path-dbase_dir=./dbstore cfg-language=tr format=json
```

Typical output:

```text
[AMBERDB] Connected successfully.
Session Token : 1245
Database      : myproject
Data Dir      : C:/data/dbstore
Session File  : C:/Users/user/.amberdb/session/sess_1245
```

Because the resolved absolute path is stored in the session JSON file, commands invoked with the token work from any working directory:

```bash
amberdb 1245 tables
amberdb 1245 read products 10 json
amberdb 1245 disconnect
```

### 3.3 Session Configuration & Runtime Attributes (`config`, `path`, `attr`)

Session mutations persist across terminal calls until `disconnect`:

```bash
# Toggle read-only protection or language inside session 1245
amberdb 1245 config no_write=1
amberdb 1245 config language=tr
amberdb 1245 config

# Inspect or update session paths
amberdb 1245 path
amberdb 1245 path dbase_dir=/var/data/amberdb

# Apply in-memory runtime schema overrides for the session
amberdb 1245 attr catalog_product search_block=[1] keep_deleted=1
amberdb 1245 attr catalog_product
```

---

## 4. Authentication & CLI User Management (`connect.pl`)

Database connection profiles and local user credentials are managed by `AmberDB::Base::Connect` and stored in JSON format (`0600` permissions) at `<dbase_dir>/config/connect.pl`:

- Passwords are hashed using **128-bit CSPRNG salt + 100,000-round PBKDF2-HMAC-SHA256** (`pbkdf2_sha256$100000$<salt>$<hash>`).
- On first connection, if `connect.pl` does not exist, AmberDB initializes default `cli` and `web` profiles.
- Manage users directly from the CLI:

```bash
# List configured users (passwords are never displayed)
amberdb user list
amberdb --db=./dbstore user list json

# Add a user with password and optional role
amberdb --db=./dbstore user add operator1 "S3cretPass!" cli

# Change an existing user's password
amberdb --db=./dbstore user passwd operator1 "NewPass!2026"

# Remove a user
amberdb --db=./dbstore user del operator1
```

---

## 5. Querying & CRUD Operations

Commands follow natural positional arguments with optional `key=value` modifiers and a trailing output format keyword (`table`, `json`, `pretty`, `tsv`, `dumper`).

### 5.1 Inspecting Tables & Schemas (`tables`, `info`, `count`)

```bash
amberdb tables
amberdb tables json
amberdb info catalog_product
amberdb count catalog_product
```

### 5.2 Reading Records (`read`)

```bash
# Single record by ID
amberdb read member_users 10
amberdb 1245 read member_users 10 inflate=1 json

# Multiple IDs
amberdb read member_users 1,2,5,10 json

# Paged listing (offset, limit) with sorting and keys_only
amberdb read catalog_product all 0 20
amberdb read catalog_product all 40 10 dir=desc sort=-3 json
amberdb read catalog_product all 0 50 keys_only=1 time
```

### 5.3 Searching & Field Filtering (`search`, `fetch`)

```bash
# Full-text & phonetic search (AmberDB::Locale)
amberdb search catalog_product "wireless headphones" limit=10
amberdb search catalog_product "laptop" 0 10 keys_only=1 time

# Search combined with exact match filter (block:value)
amberdb search catalog_product "sony" filter=3:54 limit=5 json

# Exact field lookup via .fld / .fac index
amberdb fetch orders_cart 2 "completed" json
```

### 5.4 Writing Records (`insert`, `update`, `delete`)

```bash
# Insert with JSON payload (id=0 allocates auto-increment ID)
amberdb insert member_users 0 data='{"name":"Alice Smith","role":"Admin"}'

# Insert with positional columns
amberdb insert member_users 0 "Bob Jones" "bob@example.com" "Customer"

# Update specific fields
amberdb update member_users 10 data='{"status":2}'

# Delete record
amberdb delete member_users 10
```

---

## 6. Maintenance, Import/Export & Backup

| Task | Command Example | Description |
| :--- | :--- | :--- |
| **Rebuild Indexes** | `amberdb reindex catalog_product` / `amberdb reindex --all` | Rebuilds `.inx`, `.src`, `.fld`, `.fac`, `.unq`, and `.slg` files from `.db` |
| **Health Check** | `amberdb check catalog_product` | Verifies table integrity and index consistency |
| **Compact Storage** | `amberdb vacuum catalog_product` | Reclaims unused Berkeley DB pages after deletions |
| **CSV Export / Import** | `amberdb export catalog_product file=out.csv` / `amberdb import catalog_product file=in.csv` | Exports or imports CSV datasets |
| **Archive Backup** | `amberdb dump catalog_product file=backup.tar.gz` | Packs table and schema into a `.tar.gz` archive |
| **Restore Archive** | `amberdb restore file=backup.tar.gz force=1` | Restores a `.tar.gz` table backup |
| **Rename Table** | `amberdb rename from=temp_tbl to=live_tbl` | Renames table and associated index/schema files |
| **Drop Table** | `amberdb drop temp_tbl` / `amberdb drop temp_tbl --force` | Permanently removes table files (prompts unless `--force` is passed) |

---

## 7. Global Flags & Output Formats

| Flag | Description | Example |
| :--- | :--- | :--- |
| `usage` / `help` | Prints English CLI command reference | `amberdb usage` |
| `usage.tr` / `help.tr` | Prints Turkish CLI command reference | `amberdb usage.tr` |
| `--db=<path>` | Targets an explicit `dbase_dir` in stateless mode | `amberdb --db=/var/data read users 10` |
| `--token=<tok>` / `-k <tok>` | Selects a 4-digit session token explicitly | `amberdb --token=1245 read users 10` |
| `--format=<fmt>` or trailing keyword | Output format: `table` (default), `json`, `pretty`, `tsv`, `dumper` | `amberdb read users 10 json` |
| `--time` / `time` / `time=1` | Appends elapsed execution time at the bottom | `amberdb read products all 0 10 json time` |
| `--dry-run` | Simulates write/maintenance actions without modifying disk | `amberdb delete users 10 --dry-run` |
| `--force` | Skips interactive confirmation on destructive operations | `amberdb drop temp_tbl --force` |
