-- Migration: the coverage_exports table for MySQL and MariaDB
-- Optional, but the coverage route reads every coverage row of a run on each request without it.
-- It holds a finished run's coverage as the coverage route sends it. Restart the UI after applying it.

CREATE TABLE IF NOT EXISTS coverage_exports (
    run_id       BINARY(16)    NOT NULL,
    chunk_ord    INTEGER       NOT NULL,

    data         LONGBLOB,

    PRIMARY KEY (run_id, chunk_ord),
    FOREIGN KEY (run_id) REFERENCES runs (run_id) ON DELETE CASCADE
);
