-- Migration: lookup indexes for MySQL and MariaDB
-- Apply to databases created before these indexes were added to share/schema/mysql.sql
--
-- reporting.event_id needs no index here, because InnoDB already made one for its foreign key.

-- 1. Sync and the sweeper find runs by when they were added
CREATE INDEX run_added ON runs(added);

-- 2. A project's latest runs
CREATE INDEX run_project_ord ON runs(project_id, run_ord);
