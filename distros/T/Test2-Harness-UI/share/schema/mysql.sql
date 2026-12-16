CREATE TABLE `coverage_manager` (
    `coverage_manager_id`    binary(16),

    `package`                varchar(256) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin    NOT NULL    UNIQUE,

    PRIMARY KEY (`coverage_manager_id`)
) ROW_FORMAT=COMPRESSED;

CREATE TABLE `hosts` (
    `host_id`     binary(16),

    `hostname`    varchar(512)    NOT NULL    UNIQUE,

    PRIMARY KEY (`host_id`)
) ROW_FORMAT=COMPRESSED;

CREATE TABLE `log_files` (
    `log_file_id`    binary(16),

    `name`           text          NOT NULL,
    `local_file`     text,
    `data`           longblob,

    PRIMARY KEY (`log_file_id`),
    CHECK (local_file IS NOT NULL OR data IS NOT NULL)
) ROW_FORMAT=COMPRESSED;

CREATE TABLE `sessions` (
    `session_id`    binary(16),

    `active`        boolean       DEFAULT TRUE,
    `created`       timestamp     DEFAULT CURRENT_TIMESTAMP    NOT NULL,

    PRIMARY KEY (`session_id`)
) ROW_FORMAT=COMPRESSED;

CREATE TABLE `source_files` (
    `source_file_id`    binary(16),

    `filename`          varchar(512) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin    NOT NULL    UNIQUE,

    PRIMARY KEY (`source_file_id`)
) ROW_FORMAT=COMPRESSED;

CREATE TABLE `source_subs` (
    `source_sub_id`    binary(16),

    `subname`          varchar(512) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin    NOT NULL    UNIQUE,

    PRIMARY KEY (`source_sub_id`)
) ROW_FORMAT=COMPRESSED;

CREATE TABLE `test_files` (
    `test_file_id`    binary(16),

    `filename`        varchar(512) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin    NOT NULL    UNIQUE,

    PRIMARY KEY (`test_file_id`)
) ROW_FORMAT=COMPRESSED;

CREATE TABLE `users` (
    `user_id`     binary(16),

    `username`    varchar(64)                                NOT NULL    UNIQUE,
    `pw_hash`     varchar(128),
    `pw_salt`     varchar(64),
    `realname`    varchar(64),
    `role`        ENUM('admin', 'user')    DEFAULT 'user'    NOT NULL,

    PRIMARY KEY (`user_id`)
) ROW_FORMAT=COMPRESSED;

CREATE TABLE `api_keys` (
    `api_key_id`    binary(16),

    `user_id`       binary(16)                                                   NOT NULL,
    `name`          varchar(128)                                                 NOT NULL,
    `value`         varchar(36)                                                  NOT NULL    UNIQUE,
    `status`        ENUM('active', 'disabled', 'revoked')    DEFAULT 'active'    NOT NULL,

    PRIMARY KEY (`api_key_id`),
    FOREIGN KEY (`user_id`) REFERENCES `users` (`user_id`),
    INDEX `api_key_user` (`user_id`)
) ROW_FORMAT=COMPRESSED;

CREATE TABLE `email` (
    `email_id`    binary(16),

    `user_id`     binary(16)                       NOT NULL,
    `local`       varchar(128)                     NOT NULL,
    `domain`      varchar(128)                     NOT NULL,
    `verified`    boolean         DEFAULT FALSE    NOT NULL,

    PRIMARY KEY (`email_id`),
    UNIQUE (`local`, `domain`),
    FOREIGN KEY (`user_id`) REFERENCES `users` (`user_id`)
) ROW_FORMAT=COMPRESSED;

CREATE TABLE `projects` (
    `project_id`    binary(16),

    `name`          varchar(128)    NOT NULL    UNIQUE,
    `owner`         binary(16),

    PRIMARY KEY (`project_id`),
    FOREIGN KEY (`owner`) REFERENCES `users` (`user_id`)
) ROW_FORMAT=COMPRESSED;

CREATE TABLE `session_hosts` (
    `session_host_id`    binary(16),

    `session_id`         binary(16)                                   NOT NULL,
    `user_id`            binary(16),
    `created`            timestamp       DEFAULT CURRENT_TIMESTAMP    NOT NULL,
    `accessed`           timestamp       DEFAULT CURRENT_TIMESTAMP    NOT NULL,
    `address`            varchar(128)                                 NOT NULL,
    `agent`              varchar(128)                                 NOT NULL,

    PRIMARY KEY (`session_host_id`),
    UNIQUE (`session_id`, `address`, `agent`),
    FOREIGN KEY (`session_id`) REFERENCES `sessions` (`session_id`),
    FOREIGN KEY (`user_id`) REFERENCES `users` (`user_id`)
) ROW_FORMAT=COMPRESSED;

CREATE TABLE `email_verification_codes` (
    `evcode_id`    binary(16),

    `email_id`     binary(16)                                 NOT NULL    UNIQUE,
    `created`      timestamp     DEFAULT CURRENT_TIMESTAMP    NOT NULL,

    PRIMARY KEY (`evcode_id`),
    FOREIGN KEY (`email_id`) REFERENCES `email` (`email_id`)
) ROW_FORMAT=COMPRESSED;

CREATE TABLE `permissions` (
    `permission_id`    binary(16),

    `project_id`       binary(16)                                 NOT NULL,
    `user_id`          binary(16)                                 NOT NULL,
    `updated`          timestamp     DEFAULT CURRENT_TIMESTAMP    NOT NULL,
    `cpan_batch`       bigint,

    PRIMARY KEY (`permission_id`),
    UNIQUE (`project_id`, `user_id`),
    FOREIGN KEY (`project_id`) REFERENCES `projects` (`project_id`),
    FOREIGN KEY (`user_id`) REFERENCES `users` (`user_id`)
) ROW_FORMAT=COMPRESSED;

CREATE TABLE `primary_email` (
    `user_id`     binary(16),

    `email_id`    binary(16)    NOT NULL    UNIQUE,

    PRIMARY KEY (`user_id`),
    FOREIGN KEY (`user_id`) REFERENCES `users` (`user_id`),
    FOREIGN KEY (`email_id`) REFERENCES `email` (`email_id`)
) ROW_FORMAT=COMPRESSED;

CREATE TABLE `runs` (
    `run_id`          binary(16),

    `run_ord`         bigint                                                          AUTO_INCREMENT                           UNIQUE,
    `user_id`         binary(16)                                                                                   NOT NULL,
    `status`          ENUM('pending', 'running', 'complete', 'broken', 'canceled')    DEFAULT 'pending'            NOT NULL,
    `worker_id`       text,
    `error`           text,
    `project_id`      binary(16)                                                                                   NOT NULL,
    `pinned`          boolean                                                         DEFAULT FALSE                NOT NULL,
    `has_coverage`    boolean                                                         DEFAULT FALSE                NOT NULL,
    `added`           timestamp                                                       DEFAULT CURRENT_TIMESTAMP    NOT NULL,
    `duration`        text,
    `mode`            ENUM('summary', 'qvfds', 'qvfd', 'qvf', 'complete')             DEFAULT 'qvfd'               NOT NULL,
    `buffer`          ENUM('none', 'diag', 'job', 'run')                              DEFAULT 'job'                NOT NULL,
    `log_file_id`     binary(16),
    `passed`          integer,
    `failed`          integer,
    `retried`         integer,
    `concurrency`     integer,
    `parameters`      json,

    PRIMARY KEY (`run_id`),
    FOREIGN KEY (`user_id`) REFERENCES `users` (`user_id`),
    FOREIGN KEY (`project_id`) REFERENCES `projects` (`project_id`),
    FOREIGN KEY (`log_file_id`) REFERENCES `log_files` (`log_file_id`),
    INDEX `run_status` (`status`),
    INDEX `run_user_ord` (`user_id`, `run_ord`),
    INDEX `run_pinned_ord` (`pinned`, `run_ord`),
    INDEX `run_added` (`added`),
    INDEX `run_project_ord` (`project_id`, `run_ord`),
    INDEX `run_project_added` (`project_id`, `added`),
    INDEX `run_project_user_ord` (`project_id`, `user_id`, `run_ord`)
) ROW_FORMAT=COMPRESSED;

CREATE TABLE `coverage_exports` (
    `run_id`       binary(16)    NOT NULL,
    `chunk_ord`    integer       NOT NULL,

    `data`         longblob,

    PRIMARY KEY (`run_id`, `chunk_ord`),
    FOREIGN KEY (`run_id`) REFERENCES `runs` (`run_id`) ON DELETE CASCADE
);

CREATE TABLE `jobs` (
    `job_key`           binary(16),

    `job_id`            binary(16)                                                                           NOT NULL,
    `job_try`           integer                                                         DEFAULT '0'          NOT NULL,
    `job_ord`           bigint                                                                               NOT NULL,
    `run_id`            binary(16)                                                                           NOT NULL,
    `is_harness_out`    boolean                                                         DEFAULT FALSE        NOT NULL,
    `status`            ENUM('pending', 'running', 'complete', 'broken', 'canceled')    DEFAULT 'pending'    NOT NULL,
    `parameters`        json,
    `test_file_id`      binary(16),
    `name`              text,
    `fail`              boolean,
    `retry`             boolean,
    `exit_code`         integer,
    `launch`            timestamp,
    `start`             timestamp,
    `ended`             timestamp,
    `duration`          double precision,
    `pass_count`        bigint,
    `fail_count`        bigint,
    `stdout`            longtext,
    `stderr`            longtext,

    PRIMARY KEY (`job_key`),
    UNIQUE (`job_id`, `job_try`),
    FOREIGN KEY (`run_id`) REFERENCES `runs` (`run_id`),
    FOREIGN KEY (`test_file_id`) REFERENCES `test_files` (`test_file_id`),
    INDEX `job_run_duration` (`run_id`, `duration`, `test_file_id`),
    INDEX `job_file` (`test_file_id`)
) ROW_FORMAT=COMPRESSED;

CREATE TABLE `resource_batch` (
    `resource_batch_id`    binary(16),

    `run_id`               binary(16)      NOT NULL,
    `host_id`              binary(16)      NOT NULL,
    `stamp`                timestamp(4)    NOT NULL,

    PRIMARY KEY (`resource_batch_id`),
    FOREIGN KEY (`run_id`) REFERENCES `runs` (`run_id`),
    FOREIGN KEY (`host_id`) REFERENCES `hosts` (`host_id`),
    INDEX `resource_batch_run` (`run_id`)
) ROW_FORMAT=COMPRESSED;

CREATE TABLE `run_fields` (
    `run_field_id`    binary(16),

    `run_id`          binary(16)      NOT NULL,
    `name`            varchar(255)    NOT NULL,
    `data`            json,
    `details`         text,
    `raw`             text,
    `link`            text,

    PRIMARY KEY (`run_field_id`),
    UNIQUE (`run_id`, `name`),
    FOREIGN KEY (`run_id`) REFERENCES `runs` (`run_id`) ON DELETE CASCADE,
    INDEX `run_fields_name` (`name`)
) ROW_FORMAT=COMPRESSED;

CREATE TABLE `sweeps` (
    `sweep_id`    binary(16),

    `run_id`      binary(16)      NOT NULL,
    `name`        varchar(255)    NOT NULL,

    PRIMARY KEY (`sweep_id`),
    UNIQUE (`run_id`, `name`),
    FOREIGN KEY (`run_id`) REFERENCES `runs` (`run_id`) ON DELETE CASCADE
) ROW_FORMAT=COMPRESSED;

CREATE TABLE `coverage` (
    `coverage_id`            binary(16),

    `run_id`                 binary(16)    NOT NULL,
    `test_file_id`           binary(16)    NOT NULL,
    `source_file_id`         binary(16)    NOT NULL,
    `source_sub_id`          binary(16)    NOT NULL,
    `coverage_manager_id`    binary(16),
    `job_key`                binary(16),
    `metadata`               json,

    PRIMARY KEY (`coverage_id`),
    UNIQUE (`run_id`, `test_file_id`, `source_file_id`, `source_sub_id`, `job_key`),
    FOREIGN KEY (`run_id`) REFERENCES `runs` (`run_id`),
    FOREIGN KEY (`test_file_id`) REFERENCES `test_files` (`test_file_id`),
    FOREIGN KEY (`source_file_id`) REFERENCES `source_files` (`source_file_id`),
    FOREIGN KEY (`source_sub_id`) REFERENCES `source_subs` (`source_sub_id`),
    FOREIGN KEY (`coverage_manager_id`) REFERENCES `coverage_manager` (`coverage_manager_id`),
    FOREIGN KEY (`job_key`) REFERENCES `jobs` (`job_key`),
    INDEX `coverage_from_source` (`source_file_id`, `source_sub_id`),
    INDEX `coverage_from_run_source` (`run_id`, `source_file_id`, `source_sub_id`),
    INDEX `coverage_from_job` (`job_key`)
) ROW_FORMAT=COMPRESSED;

CREATE TABLE `events` (
    `event_id`       binary(16),

    `job_key`        binary(16)                      NOT NULL,
    `event_ord`      bigint                          NOT NULL,
    `insert_ord`     bigint        AUTO_INCREMENT,
    `is_subtest`     boolean       DEFAULT FALSE     NOT NULL,
    `is_diag`        boolean       DEFAULT FALSE     NOT NULL,
    `is_harness`     boolean       DEFAULT FALSE     NOT NULL,
    `is_time`        boolean       DEFAULT FALSE     NOT NULL,
    `has_binary`     boolean       DEFAULT FALSE     NOT NULL,
    `stamp`          timestamp,
    `parent_id`      binary(16),
    `trace_id`       binary(16),
    `nested`         integer       DEFAULT '0',
    `facets`         json,
    `facets_line`    bigint,
    `orphan`         json,
    `orphan_line`    bigint,

    PRIMARY KEY (`event_id`),
    FOREIGN KEY (`job_key`) REFERENCES `jobs` (`job_key`) ON DELETE CASCADE,
    UNIQUE INDEX `events_insert_ord_job_key` (`insert_ord`, `job_key`),
    INDEX `event_job_nested_ord` (`job_key`, `nested`, `event_ord`),
    INDEX `event_parent` (`parent_id`)
) ROW_FORMAT=COMPRESSED;

CREATE TABLE `job_fields` (
    `job_field_id`    binary(16),

    `job_key`         binary(16)      NOT NULL,
    `name`            varchar(512)    NOT NULL,
    `data`            json,
    `details`         text,
    `raw`             text,
    `link`            text,

    PRIMARY KEY (`job_field_id`),
    UNIQUE (`job_key`, `name`),
    FOREIGN KEY (`job_key`) REFERENCES `jobs` (`job_key`) ON DELETE CASCADE
) ROW_FORMAT=COMPRESSED;

CREATE TABLE `resources` (
    `resource_id`          binary(16),

    `resource_batch_id`    binary(16)      NOT NULL,
    `batch_ord`            integer         NOT NULL,
    `module`               varchar(512)    NOT NULL,
    `data`                 json            NOT NULL,

    PRIMARY KEY (`resource_id`),
    UNIQUE (`resource_batch_id`, `batch_ord`),
    FOREIGN KEY (`resource_batch_id`) REFERENCES `resource_batch` (`resource_batch_id`) ON DELETE CASCADE
) ROW_FORMAT=COMPRESSED;

CREATE TABLE `binaries` (
    `binary_id`      binary(16),

    `event_id`       binary(16)                       NOT NULL,
    `filename`       varchar(512)                     NOT NULL,
    `description`    text,
    `is_image`       boolean         DEFAULT FALSE    NOT NULL,
    `data`           longblob                         NOT NULL,

    PRIMARY KEY (`binary_id`),
    FOREIGN KEY (`event_id`) REFERENCES `events` (`event_id`) ON DELETE CASCADE,
    INDEX `binaries_event` (`event_id`)
);

CREATE TABLE `reporting` (
    `reporting_id`    binary(16),

    `run_ord`         bigint                             NOT NULL,
    `job_try`         integer,
    `subtest`         varchar(512),
    `duration`        double precision                   NOT NULL,
    `fail`            smallint            DEFAULT '0'    NOT NULL,
    `pass`            smallint            DEFAULT '0'    NOT NULL,
    `retry`           smallint            DEFAULT '0'    NOT NULL,
    `abort`           smallint            DEFAULT '0'    NOT NULL,
    `project_id`      binary(16)                         NOT NULL,
    `run_id`          binary(16)                         NOT NULL,
    `user_id`         binary(16)                         NOT NULL,
    `job_key`         binary(16),
    `test_file_id`    binary(16),
    `event_id`        binary(16),

    PRIMARY KEY (`reporting_id`),
    FOREIGN KEY (`project_id`) REFERENCES `projects` (`project_id`),
    FOREIGN KEY (`run_id`) REFERENCES `runs` (`run_id`),
    FOREIGN KEY (`user_id`) REFERENCES `users` (`user_id`),
    FOREIGN KEY (`job_key`) REFERENCES `jobs` (`job_key`),
    FOREIGN KEY (`test_file_id`) REFERENCES `test_files` (`test_file_id`),
    FOREIGN KEY (`event_id`) REFERENCES `events` (`event_id`) ON DELETE SET NULL,
    INDEX `reporting_user` (`user_id`),
    INDEX `reporting_b` (`project_id`, `user_id`),
    INDEX `reporting_c` (`project_id`, `test_file_id`, `subtest`),
    INDEX `reporting_job` (`job_key`),
    INDEX `reporting_run_analytics` (`run_id`, `test_file_id`, `subtest`, `pass`, `fail`, `duration`),
    INDEX `reporting_event` (`event_id`)
);
