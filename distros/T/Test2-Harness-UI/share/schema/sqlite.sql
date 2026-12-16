CREATE TABLE "coverage_manager" (
    "coverage_manager_id"    uuid,

    "package"                varchar(256)    NOT NULL    UNIQUE,

    PRIMARY KEY ("coverage_manager_id")
);

CREATE TABLE "hosts" (
    "host_id"     uuid,

    "hostname"    varchar(512)    NOT NULL    UNIQUE,

    PRIMARY KEY ("host_id")
);

CREATE TABLE "log_files" (
    "log_file_id"    uuid,

    "name"           text    NOT NULL,
    "local_file"     text,
    "data"           blob,

    PRIMARY KEY ("log_file_id"),
    CHECK (local_file IS NOT NULL OR data IS NOT NULL)
);

CREATE TABLE "sessions" (
    "session_id"    uuid,

    "active"        boolean      DEFAULT TRUE,
    "created"       timestamp    DEFAULT CURRENT_TIMESTAMP    NOT NULL,

    PRIMARY KEY ("session_id")
);

CREATE TABLE "source_files" (
    "source_file_id"    uuid,

    "filename"          varchar(512)    NOT NULL    UNIQUE,

    PRIMARY KEY ("source_file_id")
);

CREATE TABLE "source_subs" (
    "source_sub_id"    uuid,

    "subname"          varchar(512)    NOT NULL    UNIQUE,

    PRIMARY KEY ("source_sub_id")
);

CREATE TABLE "test_files" (
    "test_file_id"    uuid,

    "filename"        varchar(255)    NOT NULL    UNIQUE,

    PRIMARY KEY ("test_file_id")
);

CREATE TABLE "users" (
    "user_id"     uuid,

    "username"    text COLLATE NOCASE                      NOT NULL    UNIQUE,
    "pw_hash"     varchar(128),
    "pw_salt"     varchar(64),
    "realname"    text,
    "role"        text                   DEFAULT 'user'    NOT NULL,

    PRIMARY KEY ("user_id"),
    CHECK ("role" IN ('admin', 'user'))
);

CREATE TABLE "api_keys" (
    "api_key_id"    uuid,

    "user_id"       uuid                                NOT NULL,
    "name"          varchar(128)                        NOT NULL,
    "value"         varchar(36)                         NOT NULL    UNIQUE,
    "status"        text            DEFAULT 'active'    NOT NULL,

    PRIMARY KEY ("api_key_id"),
    CHECK ("status" IN ('active', 'disabled', 'revoked')),
    FOREIGN KEY ("user_id") REFERENCES "users" ("user_id")
);
CREATE INDEX "api_key_user" ON "api_keys" ("user_id");

CREATE TABLE "email" (
    "email_id"    uuid,

    "user_id"     uuid                                    NOT NULL,
    "local"       text COLLATE NOCASE                     NOT NULL,
    "domain"      text COLLATE NOCASE                     NOT NULL,
    "verified"    boolean                DEFAULT FALSE    NOT NULL,

    PRIMARY KEY ("email_id"),
    UNIQUE ("local", "domain"),
    FOREIGN KEY ("user_id") REFERENCES "users" ("user_id")
);

CREATE TABLE "projects" (
    "project_id"    uuid,

    "name"          text COLLATE NOCASE    NOT NULL    UNIQUE,
    "owner"         uuid,

    PRIMARY KEY ("project_id"),
    FOREIGN KEY ("owner") REFERENCES "users" ("user_id")
);

CREATE TABLE "session_hosts" (
    "session_host_id"    uuid,

    "session_id"         uuid                                      NOT NULL,
    "user_id"            uuid,
    "created"            timestamp    DEFAULT CURRENT_TIMESTAMP    NOT NULL,
    "accessed"           timestamp    DEFAULT CURRENT_TIMESTAMP    NOT NULL,
    "address"            text                                      NOT NULL,
    "agent"              text                                      NOT NULL,

    PRIMARY KEY ("session_host_id"),
    UNIQUE ("session_id", "address", "agent"),
    FOREIGN KEY ("session_id") REFERENCES "sessions" ("session_id"),
    FOREIGN KEY ("user_id") REFERENCES "users" ("user_id")
);

CREATE TABLE "email_verification_codes" (
    "evcode_id"    uuid,

    "email_id"     uuid                                      NOT NULL    UNIQUE,
    "created"      timestamp    DEFAULT CURRENT_TIMESTAMP    NOT NULL,

    PRIMARY KEY ("evcode_id"),
    FOREIGN KEY ("email_id") REFERENCES "email" ("email_id")
);

CREATE TABLE "permissions" (
    "permission_id"    uuid,

    "project_id"       uuid                                      NOT NULL,
    "user_id"          uuid                                      NOT NULL,
    "updated"          timestamp    DEFAULT CURRENT_TIMESTAMP    NOT NULL,
    "cpan_batch"       bigint,

    PRIMARY KEY ("permission_id"),
    UNIQUE ("project_id", "user_id"),
    FOREIGN KEY ("project_id") REFERENCES "projects" ("project_id"),
    FOREIGN KEY ("user_id") REFERENCES "users" ("user_id")
);

CREATE TABLE "primary_email" (
    "user_id"     uuid,

    "email_id"    uuid    NOT NULL    UNIQUE,

    PRIMARY KEY ("user_id"),
    FOREIGN KEY ("user_id") REFERENCES "users" ("user_id"),
    FOREIGN KEY ("email_id") REFERENCES "email" ("email_id")
);

CREATE TABLE "runs_run_ord_seq_c700ab0d" ("n" integer PRIMARY KEY AUTOINCREMENT);

CREATE TABLE "runs" (
    "run_id"          uuid,

    "run_ord"         bigint                                                UNIQUE,
    "user_id"         uuid                                      NOT NULL,
    "status"          text         DEFAULT 'pending'            NOT NULL,
    "worker_id"       text,
    "error"           text,
    "project_id"      uuid                                      NOT NULL,
    "pinned"          boolean      DEFAULT FALSE                NOT NULL,
    "has_coverage"    boolean      DEFAULT FALSE                NOT NULL,
    "added"           timestamp    DEFAULT CURRENT_TIMESTAMP    NOT NULL,
    "duration"        text,
    "mode"            text         DEFAULT 'qvfd'               NOT NULL,
    "buffer"          text         DEFAULT 'job'                NOT NULL,
    "log_file_id"     uuid,
    "passed"          integer,
    "failed"          integer,
    "retried"         integer,
    "concurrency"     integer,
    "parameters"      json,

    PRIMARY KEY ("run_id"),
    CHECK ("status" IN ('pending', 'running', 'complete', 'broken', 'canceled')),
    CHECK ("mode" IN ('summary', 'qvfds', 'qvfd', 'qvf', 'complete')),
    CHECK ("buffer" IN ('none', 'diag', 'job', 'run')),
    FOREIGN KEY ("user_id") REFERENCES "users" ("user_id"),
    FOREIGN KEY ("project_id") REFERENCES "projects" ("project_id"),
    FOREIGN KEY ("log_file_id") REFERENCES "log_files" ("log_file_id")
);
CREATE INDEX "run_status" ON "runs" ("status");
CREATE INDEX "run_user_ord" ON "runs" ("user_id", "run_ord");
CREATE INDEX "run_pinned_ord" ON "runs" ("pinned", "run_ord");
CREATE INDEX "run_added" ON "runs" ("added");
CREATE INDEX "run_project_ord" ON "runs" ("project_id", "run_ord");
CREATE INDEX "run_project_added" ON "runs" ("project_id", "added");
CREATE INDEX "run_project_user_ord" ON "runs" ("project_id", "user_id", "run_ord");

CREATE TRIGGER "runs_run_ord_identity_c700ab0d" AFTER INSERT ON "runs"
FOR EACH ROW WHEN NEW."run_ord" IS NULL
BEGIN
    INSERT INTO "runs_run_ord_seq_c700ab0d" ("n") VALUES (NULL);
    UPDATE "runs" SET "run_ord" = last_insert_rowid() WHERE rowid = NEW.rowid;
    DELETE FROM "runs_run_ord_seq_c700ab0d";
END;

CREATE TABLE "coverage_exports" (
    "run_id"       uuid       NOT NULL,
    "chunk_ord"    integer    NOT NULL,

    "data"         blob,

    PRIMARY KEY ("run_id", "chunk_ord"),
    FOREIGN KEY ("run_id") REFERENCES "runs" ("run_id") ON DELETE CASCADE
);

CREATE TABLE "jobs" (
    "job_key"           uuid,

    "job_id"            uuid                                     NOT NULL,
    "job_try"           integer             DEFAULT '0'          NOT NULL,
    "job_ord"           bigint                                   NOT NULL,
    "run_id"            uuid                                     NOT NULL,
    "is_harness_out"    boolean             DEFAULT FALSE        NOT NULL,
    "status"            text                DEFAULT 'pending'    NOT NULL,
    "parameters"        json,
    "test_file_id"      uuid,
    "name"              text,
    "fail"              boolean,
    "retry"             boolean,
    "exit_code"         integer,
    "launch"            timestamp,
    "start"             timestamp,
    "ended"             timestamp,
    "duration"          double precision,
    "pass_count"        bigint,
    "fail_count"        bigint,
    "stdout"            text,
    "stderr"            text,

    PRIMARY KEY ("job_key"),
    UNIQUE ("job_id", "job_try"),
    CHECK ("status" IN ('pending', 'running', 'complete', 'broken', 'canceled')),
    FOREIGN KEY ("run_id") REFERENCES "runs" ("run_id"),
    FOREIGN KEY ("test_file_id") REFERENCES "test_files" ("test_file_id")
);
CREATE INDEX "job_run_duration" ON "jobs" ("run_id", "duration", "test_file_id");
CREATE INDEX "job_file" ON "jobs" ("test_file_id");

CREATE TABLE "resource_batch" (
    "resource_batch_id"    uuid,

    "run_id"               uuid            NOT NULL,
    "host_id"              uuid            NOT NULL,
    "stamp"                timestamp(4)    NOT NULL,

    PRIMARY KEY ("resource_batch_id"),
    FOREIGN KEY ("run_id") REFERENCES "runs" ("run_id"),
    FOREIGN KEY ("host_id") REFERENCES "hosts" ("host_id")
);
CREATE INDEX "resource_batch_run" ON "resource_batch" ("run_id");

CREATE TABLE "run_fields" (
    "run_field_id"    uuid,

    "run_id"          uuid            NOT NULL,
    "name"            varchar(255)    NOT NULL,
    "data"            json,
    "details"         text,
    "raw"             text,
    "link"            text,

    PRIMARY KEY ("run_field_id"),
    UNIQUE ("run_id", "name"),
    FOREIGN KEY ("run_id") REFERENCES "runs" ("run_id") ON DELETE CASCADE
);
CREATE INDEX "run_fields_name" ON "run_fields" ("name");

CREATE TABLE "sweeps" (
    "sweep_id"    uuid,

    "run_id"      uuid            NOT NULL,
    "name"        varchar(255)    NOT NULL,

    PRIMARY KEY ("sweep_id"),
    UNIQUE ("run_id", "name"),
    FOREIGN KEY ("run_id") REFERENCES "runs" ("run_id") ON DELETE CASCADE
);

CREATE TABLE "coverage" (
    "coverage_id"            uuid,

    "run_id"                 uuid    NOT NULL,
    "test_file_id"           uuid    NOT NULL,
    "source_file_id"         uuid    NOT NULL,
    "source_sub_id"          uuid    NOT NULL,
    "coverage_manager_id"    uuid,
    "job_key"                uuid,
    "metadata"               json,

    PRIMARY KEY ("coverage_id"),
    UNIQUE ("run_id", "test_file_id", "source_file_id", "source_sub_id", "job_key"),
    FOREIGN KEY ("run_id") REFERENCES "runs" ("run_id"),
    FOREIGN KEY ("test_file_id") REFERENCES "test_files" ("test_file_id"),
    FOREIGN KEY ("source_file_id") REFERENCES "source_files" ("source_file_id"),
    FOREIGN KEY ("source_sub_id") REFERENCES "source_subs" ("source_sub_id"),
    FOREIGN KEY ("coverage_manager_id") REFERENCES "coverage_manager" ("coverage_manager_id"),
    FOREIGN KEY ("job_key") REFERENCES "jobs" ("job_key")
);
CREATE INDEX "coverage_from_source" ON "coverage" ("source_file_id", "source_sub_id");
CREATE INDEX "coverage_from_run_source" ON "coverage" ("run_id", "source_file_id", "source_sub_id");
CREATE INDEX "coverage_from_job" ON "coverage" ("job_key");

CREATE TABLE "events_insert_ord_seq_da34d465" ("n" integer PRIMARY KEY AUTOINCREMENT);

CREATE TABLE "events" (
    "event_id"       uuid,

    "job_key"        uuid                          NOT NULL,
    "event_ord"      bigint                        NOT NULL,
    "insert_ord"     bigint,
    "is_subtest"     boolean      DEFAULT FALSE    NOT NULL,
    "is_diag"        boolean      DEFAULT FALSE    NOT NULL,
    "is_harness"     boolean      DEFAULT FALSE    NOT NULL,
    "is_time"        boolean      DEFAULT FALSE    NOT NULL,
    "has_binary"     boolean      DEFAULT FALSE    NOT NULL,
    "stamp"          timestamp,
    "parent_id"      uuid,
    "trace_id"       uuid,
    "nested"         integer      DEFAULT '0',
    "facets"         json,
    "facets_line"    bigint,
    "orphan"         json,
    "orphan_line"    bigint,

    PRIMARY KEY ("event_id"),
    FOREIGN KEY ("job_key") REFERENCES "jobs" ("job_key") ON DELETE CASCADE
);
CREATE INDEX "event_job_nested_ord" ON "events" ("job_key", "nested", "event_ord");
CREATE INDEX "event_parent" ON "events" ("parent_id");

CREATE TRIGGER "events_insert_ord_identity_da34d465" AFTER INSERT ON "events"
FOR EACH ROW WHEN NEW."insert_ord" IS NULL
BEGIN
    INSERT INTO "events_insert_ord_seq_da34d465" ("n") VALUES (NULL);
    UPDATE "events" SET "insert_ord" = last_insert_rowid() WHERE rowid = NEW.rowid;
    DELETE FROM "events_insert_ord_seq_da34d465";
END;

CREATE TABLE "job_fields" (
    "job_field_id"    uuid,

    "job_key"         uuid            NOT NULL,
    "name"            varchar(512)    NOT NULL,
    "data"            json,
    "details"         text,
    "raw"             text,
    "link"            text,

    PRIMARY KEY ("job_field_id"),
    UNIQUE ("job_key", "name"),
    FOREIGN KEY ("job_key") REFERENCES "jobs" ("job_key") ON DELETE CASCADE
);

CREATE TABLE "resources" (
    "resource_id"          uuid,

    "resource_batch_id"    uuid            NOT NULL,
    "batch_ord"            integer         NOT NULL,
    "module"               varchar(512)    NOT NULL,
    "data"                 json            NOT NULL,

    PRIMARY KEY ("resource_id"),
    UNIQUE ("resource_batch_id", "batch_ord"),
    FOREIGN KEY ("resource_batch_id") REFERENCES "resource_batch" ("resource_batch_id") ON DELETE CASCADE
);

CREATE TABLE "binaries" (
    "binary_id"      uuid,

    "event_id"       uuid                             NOT NULL,
    "filename"       varchar(512)                     NOT NULL,
    "description"    text,
    "is_image"       boolean         DEFAULT FALSE    NOT NULL,
    "data"           blob                             NOT NULL,

    PRIMARY KEY ("binary_id"),
    FOREIGN KEY ("event_id") REFERENCES "events" ("event_id") ON DELETE CASCADE
);
CREATE INDEX "binaries_event" ON "binaries" ("event_id");

CREATE TABLE "reporting" (
    "reporting_id"    uuid,

    "run_ord"         bigint                             NOT NULL,
    "job_try"         integer,
    "subtest"         varchar(512),
    "duration"        double precision                   NOT NULL,
    "fail"            smallint            DEFAULT '0'    NOT NULL,
    "pass"            smallint            DEFAULT '0'    NOT NULL,
    "retry"           smallint            DEFAULT '0'    NOT NULL,
    "abort"           smallint            DEFAULT '0'    NOT NULL,
    "project_id"      uuid                               NOT NULL,
    "run_id"          uuid                               NOT NULL,
    "user_id"         uuid                               NOT NULL,
    "job_key"         uuid,
    "test_file_id"    uuid,
    "event_id"        uuid,

    PRIMARY KEY ("reporting_id"),
    FOREIGN KEY ("project_id") REFERENCES "projects" ("project_id"),
    FOREIGN KEY ("run_id") REFERENCES "runs" ("run_id"),
    FOREIGN KEY ("user_id") REFERENCES "users" ("user_id"),
    FOREIGN KEY ("job_key") REFERENCES "jobs" ("job_key"),
    FOREIGN KEY ("test_file_id") REFERENCES "test_files" ("test_file_id"),
    FOREIGN KEY ("event_id") REFERENCES "events" ("event_id") ON DELETE SET NULL
);
CREATE INDEX "reporting_user" ON "reporting" ("user_id");
CREATE INDEX "reporting_b" ON "reporting" ("project_id", "user_id");
CREATE INDEX "reporting_c" ON "reporting" ("project_id", "test_file_id", "subtest");
CREATE INDEX "reporting_job" ON "reporting" ("job_key");
CREATE INDEX "reporting_run_analytics" ON "reporting" ("run_id", "test_file_id", "subtest", "pass", "fail", "duration");
CREATE INDEX "reporting_event" ON "reporting" ("event_id");
