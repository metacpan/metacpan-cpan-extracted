-- Migration: project report and durations indexes for MySQL and MariaDB
-- Apply to databases created before these indexes were added to share/schema/mysql.sql
--
-- On a large database, build them without blocking writes: end each statement with ALGORITHM=INPLACE LOCK=NONE.
-- New databases have job_run_duration in place of job_runs. Once job_run_duration is built, job_runs can be
-- dropped, since job_run_duration serves the jobs.run_id foreign key too.

-- 1. The runs of a project in a statistics date range
CREATE INDEX run_project_added ON runs(project_id, added);

-- 2. A user's runs in a project, newest first
CREATE INDEX run_project_user_ord ON runs(project_id, user_id, run_ord);

-- 3. Durations of the jobs of a set of runs, read from the index alone
CREATE INDEX job_run_duration ON jobs(run_id, duration, test_file_id);
