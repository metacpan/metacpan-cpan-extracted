-- Migration: lookup indexes for PostgreSQL
-- Apply to databases created before these indexes were added to share/schema/postgresql.sql

-- 1. Deleting an event sets reporting.event_id to NULL, which scans all of reporting without this index
CREATE INDEX IF NOT EXISTS reporting_event ON reporting(event_id);

-- 2. Sync and the sweeper find runs by when they were added
CREATE INDEX IF NOT EXISTS run_added ON runs(added);

-- 3. A project's latest runs
CREATE INDEX IF NOT EXISTS run_project_ord ON runs(project_id, run_ord);
