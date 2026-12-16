-- Migration: event poll indexes for PostgreSQL
-- Item 1 brings databases created before it was added to share/schema/postgresql.sql up to date. Item 2 is
-- optional: apply it only if live job pages poll slowly on a large running job, as when EXPLAIN shows the poll
-- sorting the job's events.

-- 1. A finished job's top level events, in event order. It replaces event_job (job_key), which
--    drop_unused_indexes/ drops once this exists.
CREATE INDEX IF NOT EXISTS event_job_nested_ord ON events(job_key, nested, event_ord);

-- 2. A running job's events after its insert_ord cursor
CREATE INDEX IF NOT EXISTS event_job_insert_ord ON events(job_key, insert_ord);
