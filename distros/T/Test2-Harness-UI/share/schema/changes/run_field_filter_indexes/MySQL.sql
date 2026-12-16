-- Migration: run list filter indexes for MySQL and MariaDB
-- Items 2 and 3 add to an older database the indexes that share/schema/mysql.sql now creates. Item 1 is
-- optional: apply it only if the machine or branch filters are slow on your database, as when EXPLAIN shows them
-- reading every sys or git run field. It speeds up a filter on a rare value and slows the first page of a filter
-- on a common machine.

-- 1. Runs by machine (run field sys) or branch (run field git), and the values offered for them.
--    raw is text, so the index takes its first 191 characters.
CREATE INDEX run_fields_name_raw ON run_fields(name, raw(191));

-- 2. A user's runs, newest first. It replaces run_user (user_id), which drop_unused_indexes/ drops once this
--    exists.
CREATE INDEX run_user_ord ON runs(user_id, run_ord);

-- 3. Pinned runs (or runs not pinned), newest first. Pinned runs are rare, so without this
--    the pinned filter reads runs newest first until it finds enough.
CREATE INDEX run_pinned_ord ON runs(pinned, run_ord);
