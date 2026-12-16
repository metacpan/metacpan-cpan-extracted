-- Migration: drop indexes nothing uses, for PostgreSQL
-- Apply to databases created before these indexes were removed from share/schema/postgresql.sql
--
-- Optional. This release and older ones both work with or without these indexes. Dropping them saves space and a
-- write per row on large tables.
--
-- Apply lookup_indexes/, analytics_indexes/, item 1 of event_poll_indexes/, and item 2 of
-- run_field_filter_indexes/ first. Items 1 to 6 drop an index whose columns lead a longer one, and are safe only
-- once that longer index exists: yath-ui-index-check.pl confirms run_project_ord, reporting_run_analytics,
-- event_job_nested_ord, and run_user_ord are present. The check does not see the indexes below, since the schema
-- no longer declares them. Your database may name them differently, so find them by their columns first (\d
-- <table> in psql for each table below), and drop them by the names it has. A statement for an index your database
-- lacks does nothing. Each statement runs without blocking writes, so run the file outside a transaction (psql
-- does by default).

-- 1. runs.run_projects (project_id): run_project_ord (project_id, run_ord) covers it
DROP INDEX CONCURRENTLY IF EXISTS run_projects;

-- 2. reporting.reporting_run (run_id): reporting_run_analytics (run_id, ...) covers it
DROP INDEX CONCURRENTLY IF EXISTS reporting_run;

-- 3. sweeps.sweep_runs (run_id): the unique key (run_id, name) covers it
DROP INDEX CONCURRENTLY IF EXISTS sweep_runs;

-- 4. session_hosts.session_hosts_session (session_id): the unique key (session_id, address, agent) covers it
DROP INDEX CONCURRENTLY IF EXISTS session_hosts_session;

-- 5. events.event_job (job_key): event_job_nested_ord (job_key, nested, event_ord) covers it
DROP INDEX CONCURRENTLY IF EXISTS event_job;

-- 6. runs.run_user (user_id): run_user_ord (user_id, run_ord) covers it
DROP INDEX CONCURRENTLY IF EXISTS run_user;

-- 7. reporting_d and reporting_e extend reporting_c (project_id, test_file_id, subtest), which stays. No query
--    seeks on their extra columns.
DROP INDEX CONCURRENTLY IF EXISTS reporting_d;
DROP INDEX CONCURRENTLY IF EXISTS reporting_e;

-- 8. No query looks events up by trace_id, or by is_subtest alone
DROP INDEX CONCURRENTLY IF EXISTS event_trace;
DROP INDEX CONCURRENTLY IF EXISTS is_subtest;

-- 9. No query looks jobs up by fail alone
DROP INDEX CONCURRENTLY IF EXISTS job_fail;
