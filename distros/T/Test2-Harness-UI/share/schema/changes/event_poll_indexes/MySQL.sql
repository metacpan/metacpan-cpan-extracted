-- Migration: event poll indexes for MySQL and MariaDB
-- Item 1 brings databases created before it was added to share/schema/mysql.sql up to date. Item 2 is optional:
-- apply it only if live job pages poll slowly on a large running job, as when EXPLAIN shows the poll walking the
-- (insert_ord, job_key) index or sorting the job's events.

-- 1. A finished job's top level events, in event order. It replaces event_job (job_key), which
--    drop_unused_indexes/ drops once this exists.
CREATE INDEX event_job_nested_ord ON events(job_key, nested, event_ord);

-- 2. A running job's events after its insert_ord cursor
CREATE INDEX event_job_insert_ord ON events(job_key, insert_ord);
