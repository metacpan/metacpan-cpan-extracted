---
name: yath-ui-index-migration
description: Help a person bring the indexes of a long-lived Test2-Harness-UI (yath-ui) database up to the current schema with a migration tailored to that database, instead of applying the bare CREATE INDEX scripts under share/schema/changes/. Use when someone upgrades a yath-ui install, asks which upgrade SQL to apply, or shares the output of yath-ui-index-check.pl.
---

# Tailoring a yath-ui index migration

A long-lived yath-ui database often has indexes an admin added by hand, or
the schema's indexes under names an older release gave them. The upgrade SQL
under `schema/changes/` is bare `CREATE INDEX` statements, so applied as it
is, it adds duplicates or stops at a name already in use (MySQL 8.0 has no
`CREATE INDEX IF NOT EXISTS`). You write SQL tailored to the database. The
person reviews it and runs it.

Read as you go:

- `perldoc Test2::Harness::UI::Manual::IndexMigration`: the human version of
  this procedure. Point the person at it.
- `perldoc Test2::Harness::UI::Manual::Upgrading`: what each upgrade script
  under `schema/changes/` does, and the order to apply them in.

## Safety rules

1. **Read-only first.** Work from the output of `yath-ui-index-check.pl`,
   which only reads. Ask for anything else as a read-only query
   (`SHOW INDEX FROM events`, `\d events`), run by the person or with a user
   that can only read.
2. **Never run anything against production without the human.** Do not
   connect to a production database unless the person tells you to, and then
   only to read.
3. **Propose SQL for review, never run it.** You write the migration. The
   person and their DBA review it and apply it.
4. **Never drop an index** unless the person asks for that drop.
5. When a copy of the database exists, have the person apply the migration
   there first.

## Checklist

1. Have the person run the check and give you its output:

   ```
   yath-ui-index-check.pl 'dbi:MariaDB:database=yath_ui;host=HOST' READER "$PASSWORD" > index-check.txt
   ```

2. Decide per finding:

   | Report section | Action |
   |---|---|
   | Present under another name (rename candidates) | Rename to our name. Skip if the person wants to keep theirs. The UI never uses index names, but later upgrade SQL and guides refer to them. |
   | Covered by a longer index (counts as present) | Skip. |
   | Missing | Add. |
   | Name clashes (our name, other columns) | Ask the person: rename or drop their index, or give ours another name. |
   | Duplicates (same columns twice) | Tell the person. Dropping one is their call. |

3. For each upgrade script the person wants, keep only the statements the
   report or the database does not already cover. The check compares only the
   indexes the schema declares. It does not declare two optional indexes:
   `events (job_key, insert_ord)` in `event_poll_indexes/` and
   `run_fields (name, raw)` in `run_field_filter_indexes/`. Before adding
   either, look for an index on the same leading columns with a read-only
   query.
4. Write one file, one statement per change, each with a comment saying what
   it does and why. Say which statements touch large tables.
5. After the person applies it, have them run the check again. Only the
   findings they chose to keep should remain.

## Dropping unused indexes

`drop_unused_indexes/` drops indexes by the names older releases gave them.
When the person asks to apply `drop_unused_indexes/`, that request counts as
asking for these drops (safety rule 4). The check does not report indexes the schema no longer declares, so find
each one by its columns with a read-only query (`SHOW INDEX FROM reporting`,
`\d reporting`). Drop it by the name the database has, and skip any the
database lacks.

| Table | Columns | Drop only if the database has |
|---|---|---|
| runs | (project_id) | an index leading with (project_id, run_ord) |
| reporting | (run_id) | an index leading with (run_id, test_file_id, subtest) |
| sweeps | (run_id) | the unique key (run_id, name) |
| session_hosts | (session_id) | the unique key (session_id, address, agent) |
| events | (job_key) | an index leading with (job_key, nested, event_ord) |
| runs | (user_id) | an index leading with (user_id, run_ord) |
| reporting | (project_id, test_file_id, subtest, user_id) and the same plus run_ord | an index on (project_id, test_file_id, subtest), which stays |
| events | (trace_id), (is_subtest) | nothing |
| jobs | (fail) | nothing |

An index on the same columns plus more, which an admin added, is not one of
these. Leave it. Every drop is online: `ALTER TABLE t DROP INDEX name,
ALGORITHM=INPLACE, LOCK=NONE` on MySQL and MariaDB, `DROP INDEX CONCURRENTLY
name` on PostgreSQL. MySQL refuses to drop the last index a foreign key needs,
which is what the right-hand column guards against.

## Example

```sql
-- Tailored migration for yath_ui, from index-check.txt of 2026-12-07
-- Rename: same columns, keeps future upgrade SQL that names the index working
ALTER TABLE `runs` RENAME INDEX `my_run_status` TO `run_status`;
-- Add: build it without blocking writes
CREATE INDEX `run_fields_name` ON `run_fields` (`name`) ALGORITHM=INPLACE LOCK=NONE;
-- Skipped: reporting.reporting_job, covered by reporting_job_run
-- Left to you: runs.run_added clashes, and jobs.dup_job_file duplicates job_file
```

## Building indexes on a large database

- MySQL 8 and MariaDB: end `CREATE INDEX` with `ALGORITHM=INPLACE LOCK=NONE`
  (space separated, no comma). The server then builds it without blocking
  writes, or refuses rather than locking.
- PostgreSQL: `CREATE INDEX CONCURRENTLY`, outside a transaction.
- Renames (`ALTER TABLE t RENAME INDEX a TO b` on MySQL, `ALTER INDEX a RENAME
  TO b` on PostgreSQL) change only metadata and are quick. SQLite cannot
  rename an index.
