-- Migration: drop indexes nothing uses, for MySQL and MariaDB
-- Apply to databases created before these indexes were removed from share/schema/mysql.sql
--
-- Optional. This release and older ones both work with or without these indexes. Dropping them saves space and a
-- write per row on large tables.
--
-- Apply lookup_indexes/, analytics_indexes/, item 1 of event_poll_indexes/, and item 2 of
-- run_field_filter_indexes/ first. Items 1 to 6 drop an index whose columns lead a longer one, and are safe only
-- once that longer index exists: yath-ui-index-check.pl confirms run_project_ord, reporting_run_analytics,
-- event_job_nested_ord, and run_user_ord are present. The check does not see the indexes below, since the schema
-- no longer declares them. Your database may name them differently, so find them by their columns first (SHOW
-- INDEX FROM <table> for each table below), and drop them by the names it has. MySQL has no DROP INDEX IF EXISTS,
-- so remove the statements for indexes your database lacks before running the file, or it stops at the first one.
-- Each statement runs without blocking writes.

-- 1. runs.run_projects (project_id): run_project_ord (project_id, run_ord) covers it
ALTER TABLE runs DROP INDEX run_projects, ALGORITHM=INPLACE, LOCK=NONE;

-- 2. reporting.reporting_run (run_id): reporting_run_analytics (run_id, ...) covers it
ALTER TABLE reporting DROP INDEX reporting_run, ALGORITHM=INPLACE, LOCK=NONE;

-- 3. sweeps.sweep_runs (run_id): the unique key (run_id, name) covers it
ALTER TABLE sweeps DROP INDEX sweep_runs, ALGORITHM=INPLACE, LOCK=NONE;

-- 4. session_hosts.session_hosts_session (session_id): the unique key (session_id, address, agent) covers it
ALTER TABLE session_hosts DROP INDEX session_hosts_session, ALGORITHM=INPLACE, LOCK=NONE;

-- 5. events.event_job (job_key): event_job_nested_ord (job_key, nested, event_ord) covers it
ALTER TABLE events DROP INDEX event_job, ALGORITHM=INPLACE, LOCK=NONE;

-- 6. runs.run_user (user_id): run_user_ord (user_id, run_ord) covers it
ALTER TABLE runs DROP INDEX run_user, ALGORITHM=INPLACE, LOCK=NONE;

-- 7. reporting_d and reporting_e extend reporting_c (project_id, test_file_id, subtest), which stays. No query
--    seeks on their extra columns.
ALTER TABLE reporting DROP INDEX reporting_d, ALGORITHM=INPLACE, LOCK=NONE;
ALTER TABLE reporting DROP INDEX reporting_e, ALGORITHM=INPLACE, LOCK=NONE;

-- 8. No query looks events up by trace_id, or by is_subtest alone
ALTER TABLE events DROP INDEX event_trace, ALGORITHM=INPLACE, LOCK=NONE;
ALTER TABLE events DROP INDEX is_subtest, ALGORITHM=INPLACE, LOCK=NONE;

-- 9. No query looks jobs up by fail alone
ALTER TABLE jobs DROP INDEX job_fail, ALGORITHM=INPLACE, LOCK=NONE;
