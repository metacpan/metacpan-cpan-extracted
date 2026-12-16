-- Migration: run list filter indexes for PostgreSQL
-- Items 2 and 3 add to an older database the indexes that share/schema/postgresql.sql now creates. Item 1 is
-- optional: apply it only if the machine or branch filters are slow on your database, as when EXPLAIN shows them
-- reading every sys or git run field. It speeds up a filter on a rare value and slows the first page of a filter
-- on a common machine.

-- 1. Runs by machine (run field sys) or branch (run field git), and the values offered for them.
--    Only those two fields are indexed: a btree entry cannot hold a long raw value, which other
--    run fields may have, and inserting one would fail. text_pattern_ops lets the type-ahead
--    search (raw LIKE 'prefix%') use the index under any collation.
CREATE INDEX IF NOT EXISTS run_fields_name_raw ON run_fields(name, raw text_pattern_ops) WHERE name IN ('sys', 'git');

-- 2. A user's runs, newest first. It replaces run_user (user_id), which drop_unused_indexes/ drops once this
--    exists.
CREATE INDEX IF NOT EXISTS run_user_ord ON runs(user_id, run_ord);

-- 3. Pinned runs (or runs not pinned), newest first. Pinned runs are rare, so without this
--    the pinned filter reads runs newest first until it finds enough.
CREATE INDEX IF NOT EXISTS run_pinned_ord ON runs(pinned, run_ord);
