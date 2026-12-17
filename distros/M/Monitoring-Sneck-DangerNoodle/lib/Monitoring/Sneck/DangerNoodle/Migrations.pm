package Monitoring::Sneck::DangerNoodle::Migrations;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Mojo::Pg::Migrations;

=head1 NAME

Monitoring::Sneck::DangerNoodle::Migrations - PostgreSQL migrations for Monitoring::Sneck::DangerNoodle

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Mojo::Pg;
    use Monitoring::Sneck::DangerNoodle::Migrations;

    my $pg = Mojo::Pg->new('postgresql://dangernoodle@/dangernoodle');
    Monitoring::Sneck::DangerNoodle::Migrations->migrate($pg);

=head1 DESCRIPTION

Holds the SQL used by L<Mojo::Pg::Migrations> to create and upgrade the
database. The migrations are kept in the C<__DATA__> section of this
module under the name C<migrations>.

The tables of inventory sections are not here. They are made and kept
in line with the System::InvAndConf areas installed by
L<Monitoring::Sneck::DangerNoodle/migrate>, after these, see
L<Monitoring::Sneck::DangerNoodle::Sections>.

Besides the tables, it sets up the following.

- C<dn_valid_name> :: SQL function used by CHECK constraints for slug,
group, instance, cron, and template names.

- C<dn_set_mtime> :: Trigger function that updates C<mtime> on change.
Args are columns whose changes do not count.

- C<dn_history> :: Trigger function that writes the old and new row as
JSON to a history table. The first arg is the history table, the second
the ID column in it, and the rest are columns whose changes do not
count. C<changed_by> is taken from the C<dangernoodle.user> setting.
Nothing is written while C<dangernoodle.prune> or
C<dangernoodle.skip_history> is C<1>, as set by C<SET LOCAL> for pruning
and for moving or rewriting rows that are not real changes.

- C<dn_task_counts> :: Trigger function that keeps the per state task
counts and the state of jobs up to date.

=head1 METHODS

=head2 migrate

Migrates the database to the latest version, or the version given.

    Monitoring::Sneck::DangerNoodle::Migrations->migrate($pg);
    Monitoring::Sneck::DangerNoodle::Migrations->migrate( $pg, 0 );

=cut

sub migrate {
	my ( $class, $pg, $version ) = @_;

	my $migrations = $pg->migrations->name('dangernoodle')->from_data( __PACKAGE__, 'migrations' );
	$migrations->migrate($version);

	return $migrations->active;
}

=head2 latest

Returns the latest migration version.

=cut

sub latest {
	my ($class) = @_;

	return Mojo::Pg::Migrations->new->from_data( __PACKAGE__, 'migrations' )->latest;
}

1;

__DATA__
@@ migrations
-- 1 up
-- no_reboot is for tasks whose chain link waits for a reboot that never
-- came, counted as failed.
CREATE TYPE task_state AS ENUM (
	'pending',
	'picked_up',
	'ok',
	'failed',
	'errored',
	'pickup_timed_out',
	'run_timed_out',
	'lost',
	'canceled',
	'no_reboot'
);

CREATE TYPE job_state AS ENUM ( 'pending', 'in_progress', 'done', 'no_targets' );

CREATE TYPE check_state AS ENUM ( 'ok', 'warning', 'critical', 'unknown', 'errored' );

CREATE FUNCTION dn_valid_name(name text) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
	SELECT name ~ '^[A-Za-z0-9]([A-Za-z0-9_.-]*[A-Za-z0-9])?$' AND name !~ '[.-][.-]';
$$;

CREATE FUNCTION dn_set_mtime() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
	ignored text[] := array_append( coalesce( TG_ARGV::text[], '{}' ), 'mtime' );
BEGIN
	IF ( to_jsonb(NEW) - ignored ) IS DISTINCT FROM ( to_jsonb(OLD) - ignored ) THEN
		NEW.mtime := now();
	END IF;
	RETURN NEW;
END
$$;

-- Pruning sets dangernoodle.prune for its transaction, so deleting old
-- rows does not copy them into the history tables.
CREATE FUNCTION dn_history() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
	ignored  text[] := array_append( coalesce( TG_ARGV[2:TG_NARGS - 1], '{}' ), 'mtime' );
	old_json jsonb;
	new_json jsonb;
	row_id   bigint;
BEGIN
	IF current_setting( 'dangernoodle.prune', true ) = '1' THEN
		RETURN NULL;
	END IF;
	-- Rows moved or rewritten that are not real changes, such as by
	-- inventory tables --create.
	IF current_setting( 'dangernoodle.skip_history', true ) = '1' THEN
		RETURN NULL;
	END IF;
	IF TG_OP <> 'INSERT' THEN
		old_json := to_jsonb(OLD);
		row_id   := OLD.id;
	END IF;
	IF TG_OP <> 'DELETE' THEN
		new_json := to_jsonb(NEW);
		row_id   := NEW.id;
	END IF;
	IF TG_OP = 'UPDATE' AND ( old_json - ignored ) IS NOT DISTINCT FROM ( new_json - ignored ) THEN
		RETURN NULL;
	END IF;
	EXECUTE format(
		'INSERT INTO %I ( %I, "time", "old", "new", changed_by ) VALUES ( $1, now(), $2, $3, $4 )',
		TG_ARGV[0], TG_ARGV[1]
	) USING row_id, old_json, new_json, nullif( current_setting( 'dangernoodle.user', true ), '' );
	RETURN NULL;
END
$$;

CREATE TABLE slugs (
	id          bigserial PRIMARY KEY,
	name        text NOT NULL UNIQUE CHECK ( dn_valid_name(name) ),
	description text,
	ctime       timestamptz NOT NULL DEFAULT now(),
	mtime       timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE slugs_history (
	id         bigserial PRIMARY KEY,
	slug_id    bigint NOT NULL,
	"time"     timestamptz NOT NULL DEFAULT now(),
	"old"      jsonb,
	"new"      jsonb,
	changed_by text
);
CREATE INDEX slugs_history_slug_id ON slugs_history (slug_id);

CREATE TABLE "groups" (
	id          bigserial PRIMARY KEY,
	name        text NOT NULL UNIQUE CHECK ( dn_valid_name(name) ),
	description text,
	ctime       timestamptz NOT NULL DEFAULT now(),
	mtime       timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE groups_history (
	id         bigserial PRIMARY KEY,
	group_id   bigint NOT NULL,
	"time"     timestamptz NOT NULL DEFAULT now(),
	"old"      jsonb,
	"new"      jsonb,
	changed_by text
);
CREATE INDEX groups_history_group_id ON groups_history (group_id);

-- previous_name is the full name before a move, accepted until the agent
-- switches. job_types is the only job types the agent will run, NULL for
-- all of them. keyring_job_id and keyring_not_after are the
-- keyring_update job each agent last installed, and when it runs out.
-- boot_time is when it last booted, as its agent sends with each poll.
-- host_instance_id, host_kind, and host_guest_name are where it runs,
-- worked out from the inventory of the host that lists it as a VM or
-- OSLVM, see WHERE THINGS RUN in Monitoring::Sneck::DangerNoodle::Inventory.
-- last_ensure_ok is when an ensure task last ended ok on it, see ENSURE in
-- Monitoring::Sneck::DangerNoodle::Jobs. cmdb_pushed is the CMDB revision
-- last pushed to it and cmdb_pull whether its agent pulls its CMDB config
-- via polls, see Monitoring::Sneck::DangerNoodle::CMDB/CMDB PUSH.
-- agent_fatpacked and agent_build_sha256 are whether the agent runs as a
-- fatpacked file, and that file's SHA-256, as it last said on a poll.
CREATE TABLE instances (
	id                 bigserial PRIMARY KEY,
	name               text NOT NULL CHECK ( dn_valid_name(name) ),
	slug_id            bigint NOT NULL REFERENCES slugs (id) ON DELETE RESTRICT,
	group_id           bigint NOT NULL REFERENCES "groups" (id) ON DELETE RESTRICT,
	"groups"           bigint[] NOT NULL DEFAULT '{}',
	api_key            text NOT NULL,
	api_key_pending    text,
	api_key_mtime      timestamptz NOT NULL DEFAULT now(),
	hostname           text,
	lastseen           timestamptz,
	ctime              timestamptz NOT NULL DEFAULT now(),
	mtime              timestamptz NOT NULL DEFAULT now(),
	agent_version      text,
	previous_name      text UNIQUE,
	paused             boolean NOT NULL DEFAULT false,
	pause_reason       text,
	paused_until       timestamptz,
	job_types          text[],
	keyring_job_id     bigint,
	keyring_not_after  timestamptz,
	boot_time          timestamptz,
	signing_enforced   boolean,
	signing_required   integer,
	host_instance_id   bigint REFERENCES instances (id) ON DELETE SET NULL,
	host_kind          text,
	host_guest_name    text,
	last_ensure_ok     timestamptz,
	cmdb_pushed        text,
	cmdb_pull          boolean NOT NULL DEFAULT false,
	agent_fatpacked    boolean,
	agent_build_sha256 text,
	UNIQUE ( name, slug_id, group_id )
);
CREATE INDEX instances_host_instance_id ON instances (host_instance_id);

CREATE TABLE instances_history (
	id          bigserial PRIMARY KEY,
	instance_id bigint NOT NULL,
	"time"      timestamptz NOT NULL DEFAULT now(),
	"old"       jsonb,
	"new"       jsonb,
	changed_by  text
);
CREATE INDEX instances_history_instance_id ON instances_history (instance_id);

-- Job types are text, so the config units of System::InvAndConf areas
-- from other distros, as agents report them, can be jobs too. The server
-- checks which are known, the database only their form.
--
-- Templates and crons may be synced from files_dir, source repo, and
-- signed templates' jobs carry the template's signatures. links are the
-- chain links, the jobs each job they make is followed by.
CREATE TABLE templates (
	id                         bigserial PRIMARY KEY,
	name                       text NOT NULL UNIQUE CHECK ( dn_valid_name(name) ),
	description                text,
	note                       text,
	ticket_id                  text,
	job_type                   text NOT NULL CONSTRAINT templates_job_type_form CHECK ( job_type ~ '^[a-z][a-z0-9_]{0,62}$' ),
	job_details                jsonb NOT NULL DEFAULT '{}',
	slug_targets               text[] NOT NULL DEFAULT '{}',
	group_targets              text[] NOT NULL DEFAULT '{}',
	instance_targets           text[] NOT NULL DEFAULT '{}',
	group_targets_primary_only boolean NOT NULL DEFAULT false,
	pickup_timeout             integer CHECK ( pickup_timeout > 0 ),
	run_timeout                integer CHECK ( run_timeout > 0 ),
	created_by                 text,
	ctime                      timestamptz NOT NULL DEFAULT now(),
	mtime                      timestamptz NOT NULL DEFAULT now(),
	stream                     boolean NOT NULL DEFAULT false,
	os_targets                 text[] NOT NULL DEFAULT '{}',
	os_release_targets         text[] NOT NULL DEFAULT '{}',
	kernel_targets             text[] NOT NULL DEFAULT '{}',
	skip_offline               boolean NOT NULL DEFAULT false,
	canary                     text[] NOT NULL DEFAULT '{}',
	canary_count               text,
	batch                      text,
	max_failures               text,
	sneckary                   text[] NOT NULL DEFAULT '{}',
	sneckary_timeout           integer CHECK ( sneckary_timeout > 0 ),
	cmdb_files                 jsonb NOT NULL DEFAULT '{}',
	cmdb_env                   boolean NOT NULL DEFAULT false,
	cmdb_env_prefix            text,
	allow_missing_cmdb         boolean NOT NULL DEFAULT false,
	default_cmdb               text,
	var_targets                jsonb NOT NULL DEFAULT '{}',
	needs_reboot               boolean NOT NULL DEFAULT false,
	source                     text NOT NULL DEFAULT 'cli' CHECK ( source IN ( 'cli', 'repo' ) ),
	source_sha256              text,
	sign_until                 timestamptz,
	min_interval               integer NOT NULL DEFAULT 0 CHECK ( min_interval >= 0 ),
	signing_salt               text,
	signed_payload             text,
	signing                    jsonb NOT NULL DEFAULT '[]',
	links                      jsonb NOT NULL DEFAULT '[]',
	inventory_targets          text[] NOT NULL DEFAULT '{}',
	spread_by                  text,
	verify_gate                boolean NOT NULL DEFAULT false,
	soak                       integer CHECK ( soak > 0 ),
	soak_fail                  text CHECK ( soak_fail IN ( 'halt', 'hold' ) )
);

CREATE TABLE templates_history (
	id          bigserial PRIMARY KEY,
	template_id bigint NOT NULL,
	"time"      timestamptz NOT NULL DEFAULT now(),
	"old"       jsonb,
	"new"       jsonb,
	changed_by  text
);
CREATE INDEX templates_history_template_id ON templates_history (template_id);

-- For crons using a template, a NULL job column means use the template's
-- value. min_interval, sign_until, signed_payload, and signing are for
-- signed crons, see Monitoring::Sneck::DangerNoodle::Cron, the payload
-- encrypted with the secret key. last_job_id gets its foreign key once
-- jobs exists.
CREATE TABLE crons (
	id                         bigserial PRIMARY KEY,
	name                       text NOT NULL UNIQUE CHECK ( dn_valid_name(name) ),
	description                text,
	note                       text,
	ticket_id                  text,
	schedule                   text NOT NULL,
	timezone                   text NOT NULL DEFAULT 'UTC',
	enabled                    boolean NOT NULL DEFAULT true,
	catch_up                   boolean NOT NULL DEFAULT true,
	allow_overlap              boolean NOT NULL DEFAULT false,
	job_type                   text CONSTRAINT crons_job_type_form CHECK ( job_type ~ '^[a-z][a-z0-9_]{0,62}$' ),
	job_details                jsonb,
	slug_targets               text[],
	group_targets              text[],
	instance_targets           text[],
	group_targets_primary_only boolean,
	pickup_timeout             integer CHECK ( pickup_timeout > 0 ),
	run_timeout                integer CHECK ( run_timeout > 0 ),
	created_by                 text,
	next_run                   timestamptz,
	last_run                   timestamptz,
	last_job_id                bigint,
	last_status                text,
	ctime                      timestamptz NOT NULL DEFAULT now(),
	mtime                      timestamptz NOT NULL DEFAULT now(),
	template_id                bigint REFERENCES templates (id) ON DELETE RESTRICT,
	stream                     boolean,
	os_targets                 text[],
	os_release_targets         text[],
	kernel_targets             text[],
	skip_offline               boolean,
	canary                     text[],
	canary_count               text,
	batch                      text,
	max_failures               text,
	sneckary                   text[],
	sneckary_timeout           integer CHECK ( sneckary_timeout > 0 ),
	cmdb_files                 jsonb,
	cmdb_env                   boolean,
	cmdb_env_prefix            text,
	allow_missing_cmdb         boolean,
	default_cmdb               text,
	var_targets                jsonb,
	needs_reboot               boolean,
	min_interval               integer NOT NULL DEFAULT 3600 CHECK ( min_interval > 0 ),
	sign_until                 timestamptz,
	signed_payload             text,
	signing                    jsonb NOT NULL DEFAULT '[]',
	source                     text NOT NULL DEFAULT 'cli' CHECK ( source IN ( 'cli', 'repo' ) ),
	source_sha256              text,
	links                      jsonb,
	inventory_targets          text[],
	spread_by                  text,
	verify_gate                boolean,
	soak                       integer CHECK ( soak > 0 ),
	soak_fail                  text CHECK ( soak_fail IN ( 'halt', 'hold' ) ),
	CONSTRAINT crons_job_type_or_template CHECK ( template_id IS NOT NULL OR job_type IS NOT NULL )
);
CREATE INDEX crons_next_run ON crons (next_run) WHERE enabled;
CREATE INDEX crons_template_id ON crons (template_id);

CREATE TABLE crons_history (
	id         bigserial PRIMARY KEY,
	cron_id    bigint NOT NULL,
	"time"     timestamptz NOT NULL DEFAULT now(),
	"old"      jsonb,
	"new"      jsonb,
	changed_by text
);
CREATE INDEX crons_history_cron_id ON crons_history (cron_id);

-- var_targets is CMDB var names to arrays of patterns, every name having
-- to match. inventory_targets is the --iwhere inventory filters, each
-- TYPE=FILTER with a leading ! for none matching. signed_payload is the
-- exact JSON signed, see Monitoring::Sneck::DangerNoodle::Signing.
-- cron_payload, cron_signing, template_payload, and template_signing are
-- the cron's or template's payload and signatures the job was made under.
-- chain_head_id, chain_position, and chain_link are job chains, follow-up
-- jobs made along with a job, each a link whose tasks are held until the
-- task before them on the same instance ends. chain_held is a barrier
-- link's job, held as a whole until what is before it in its chain is
-- done. spread_by is what stages are spread over, so one never holds two
-- targets sharing a host, chassis, or CMDB var, see STAGES in
-- Monitoring::Sneck::DangerNoodle::Jobs. drifted is a job made only for
-- the instances whose drift for its vars was not ok, see TARGETING BY
-- DRIFT there. soak and soak_fail are soak gates, the canaries holding the
-- next stage until their change has lasted, see SOAK there.
CREATE TABLE jobs (
	id                         bigserial PRIMARY KEY,
	name                       text,
	description                text,
	note                       text,
	ticket_id                  text,
	job_type                   text NOT NULL CONSTRAINT jobs_job_type_form CHECK ( job_type ~ '^[a-z][a-z0-9_]{0,62}$' ),
	job_details                jsonb NOT NULL DEFAULT '{}',
	start                      timestamptz,
	expire                     timestamptz,
	cancel                     boolean NOT NULL DEFAULT false,
	state                      job_state NOT NULL DEFAULT 'pending',
	slug_targets               text[] NOT NULL DEFAULT '{}',
	group_targets              text[] NOT NULL DEFAULT '{}',
	instance_targets           text[] NOT NULL DEFAULT '{}',
	group_targets_primary_only boolean NOT NULL DEFAULT false,
	pickup_timeout             integer CHECK ( pickup_timeout > 0 ),
	run_timeout                integer CHECK ( run_timeout > 0 ),
	created_by                 text,
	pending_tasks              integer NOT NULL DEFAULT 0,
	pickedup_tasks             integer NOT NULL DEFAULT 0,
	ok_tasks                   integer NOT NULL DEFAULT 0,
	failed_tasks               integer NOT NULL DEFAULT 0,
	errored_tasks              integer NOT NULL DEFAULT 0,
	canceled_tasks             integer NOT NULL DEFAULT 0,
	pickup_timedout_tasks      integer NOT NULL DEFAULT 0,
	run_timedout_tasks         integer NOT NULL DEFAULT 0,
	lost_tasks                 integer NOT NULL DEFAULT 0,
	ctime                      timestamptz NOT NULL DEFAULT now(),
	mtime                      timestamptz NOT NULL DEFAULT now(),
	cron_id                    bigint REFERENCES crons (id) ON DELETE SET NULL,
	template_id                bigint REFERENCES templates (id) ON DELETE SET NULL,
	stream                     boolean NOT NULL DEFAULT false,
	os_targets                 text[] NOT NULL DEFAULT '{}',
	os_release_targets         text[] NOT NULL DEFAULT '{}',
	kernel_targets             text[] NOT NULL DEFAULT '{}',
	skip_offline               boolean NOT NULL DEFAULT false,
	rerun_of                   bigint REFERENCES jobs (id) ON DELETE SET NULL,
	canary                     text[] NOT NULL DEFAULT '{}',
	canary_count               text,
	batch                      text,
	max_failures               text,
	stage                      integer NOT NULL DEFAULT 0,
	stages                     integer NOT NULL DEFAULT 1,
	halted                     boolean NOT NULL DEFAULT false,
	include_paused             boolean NOT NULL DEFAULT false,
	sneckary                   text[] NOT NULL DEFAULT '{}',
	sneckary_timeout           integer CHECK ( sneckary_timeout > 0 ),
	cmdb_files                 jsonb NOT NULL DEFAULT '{}',
	cmdb_env                   boolean NOT NULL DEFAULT false,
	cmdb_env_prefix            text,
	allow_missing_cmdb         boolean NOT NULL DEFAULT false,
	default_cmdb               text,
	var_targets                jsonb NOT NULL DEFAULT '{}',
	needs_reboot               boolean NOT NULL DEFAULT false,
	signed_payload             text,
	signed_until               timestamptz,
	signing                    jsonb NOT NULL DEFAULT '[]',
	signatures_required        integer NOT NULL DEFAULT 0,
	awaiting_signatures        boolean NOT NULL DEFAULT false,
	cron_payload               text,
	cron_signing               jsonb NOT NULL DEFAULT '[]',
	template_payload           text,
	template_signing           jsonb NOT NULL DEFAULT '[]',
	chain_head_id              bigint REFERENCES jobs (id) ON DELETE SET NULL,
	chain_position             integer,
	chain_link                 jsonb,
	chain_held                 boolean NOT NULL DEFAULT false,
	inventory_targets          text[] NOT NULL DEFAULT '{}',
	spread_by                  text,
	verify_gate                boolean NOT NULL DEFAULT false,
	drifted                    boolean NOT NULL DEFAULT false,
	soak                       integer CHECK ( soak > 0 ),
	soak_fail                  text CHECK ( soak_fail IN ( 'halt', 'hold' ) )
);
CREATE INDEX jobs_state ON jobs (state);
CREATE INDEX jobs_cron_id ON jobs (cron_id);
CREATE INDEX jobs_template_id ON jobs (template_id);
CREATE INDEX jobs_rerun_of ON jobs (rerun_of);
CREATE INDEX jobs_chain_head_id ON jobs (chain_head_id) WHERE chain_head_id IS NOT NULL;

ALTER TABLE crons ADD FOREIGN KEY (last_job_id) REFERENCES jobs (id) ON DELETE SET NULL;

CREATE TABLE jobs_history (
	id         bigserial PRIMARY KEY,
	job_id     bigint NOT NULL,
	"time"     timestamptz NOT NULL DEFAULT now(),
	"old"      jsonb,
	"new"      jsonb,
	changed_by text
);
CREATE INDEX jobs_history_job_id ON jobs_history (job_id);
CREATE INDEX jobs_history_time ON jobs_history ("time");

-- Tasks of later stages are held, with released_at NULL, until the stage
-- before them finishes. sneckary is how the sneck checks a canary was told
-- to wait for turned out. step_results is how each step of a multi or
-- ensure job went. rolled_back is whether a confirm window ended in a
-- rollback, NULL for a task without one. for_instance_id is for delegated
-- chain links, run on another instance once per instance coming through,
-- so a job may have more than one task per instance, if each is for a
-- different one. verify is whether a config task left its var free of
-- drift, by the inventory its agent sent after, see VERIFYING in
-- Monitoring::Sneck::DangerNoodle::Jobs. changed is whether it changed
-- something, as the agent reports it, NULL if it did not say.
CREATE TABLE tasks (
	id              bigserial PRIMARY KEY,
	job_id          bigint NOT NULL REFERENCES jobs (id) ON DELETE CASCADE,
	instance_id     bigint REFERENCES instances (id) ON DELETE SET NULL,
	state           task_state NOT NULL DEFAULT 'pending',
	exit            integer,
	stdout_size     bigint,
	stderr_size     bigint,
	combined_size   bigint,
	pickup_time     timestamptz,
	start_time      timestamptz,
	end_time        timestamptz,
	notify_time     timestamptz,
	ctime           timestamptz NOT NULL DEFAULT now(),
	mtime           timestamptz NOT NULL DEFAULT now(),
	stage           integer NOT NULL DEFAULT 0,
	released_at     timestamptz DEFAULT now(),
	sneckary        text CHECK ( sneckary IN ( 'passed', 'failed', 'timed_out' ) ),
	sneckary_detail text,
	step_results    jsonb,
	rolled_back     boolean,
	rollback_detail text,
	parent_task_id  bigint REFERENCES tasks (id) ON DELETE SET NULL,
	chain_reason    text,
	for_instance_id bigint REFERENCES instances (id) ON DELETE SET NULL,
	verify          text CHECK ( verify IN ( 'pending', 'verified', 'drifted', 'unknown' ) ),
	verify_detail   jsonb,
	verify_time     timestamptz,
	soak            text CHECK ( soak IN ( 'soaking', 'passed', 'failed', 'skipped' ) ),
	soak_started    timestamptz,
	soak_since      timestamptz,
	soak_detail     text,
	soak_rows       jsonb,
	changed         boolean
);
CREATE INDEX tasks_instance_id_state ON tasks (instance_id, state);
CREATE INDEX tasks_state ON tasks (state);
CREATE INDEX tasks_job_id_stage ON tasks (job_id, stage);
CREATE INDEX tasks_parent_task_id ON tasks (parent_task_id) WHERE parent_task_id IS NOT NULL;
CREATE UNIQUE INDEX tasks_job_id_instance_id ON tasks (job_id, instance_id) WHERE for_instance_id IS NULL;
CREATE UNIQUE INDEX tasks_job_id_instance_id_for_instance_id ON tasks (job_id, instance_id, for_instance_id)
	WHERE for_instance_id IS NOT NULL;
CREATE INDEX tasks_verify_pending ON tasks (id) WHERE verify = 'pending';
CREATE INDEX tasks_soaking ON tasks (job_id) WHERE soak = 'soaking';

CREATE TABLE tasks_history (
	id         bigserial PRIMARY KEY,
	task_id    bigint NOT NULL,
	"time"     timestamptz NOT NULL DEFAULT now(),
	"old"      jsonb,
	"new"      jsonb,
	changed_by text
);
CREATE INDEX tasks_history_task_id ON tasks_history (task_id);
CREATE INDEX tasks_history_time ON tasks_history ("time");

CREATE TABLE acl (
	id          bigserial PRIMARY KEY,
	permission  text NOT NULL,
	slugs       text[] NOT NULL DEFAULT '{}',
	"groups"    text[] NOT NULL DEFAULT '{}',
	instances   text[] NOT NULL DEFAULT '{}',
	nss_groups  text[] NOT NULL DEFAULT '{}',
	nss_users   text[] NOT NULL DEFAULT '{}',
	description text,
	ctime       timestamptz NOT NULL DEFAULT now(),
	mtime       timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX acl_permission ON acl (permission);

CREATE TABLE acl_history (
	id         bigserial PRIMARY KEY,
	acl_id     bigint NOT NULL,
	"time"     timestamptz NOT NULL DEFAULT now(),
	"old"      jsonb,
	"new"      jsonb,
	changed_by text
);
CREATE INDEX acl_history_acl_id ON acl_history (acl_id);

CREATE TABLE registration_keys (
	id          bigserial PRIMARY KEY,
	key         text NOT NULL UNIQUE,
	description text,
	slugs       text[] NOT NULL DEFAULT '{}',
	"groups"    text[] NOT NULL DEFAULT '{}',
	instances   text[] NOT NULL DEFAULT '{}',
	reregister  boolean NOT NULL DEFAULT false,
	remaining   integer CHECK ( remaining >= 0 ),
	expire      timestamptz,
	ctime       timestamptz NOT NULL DEFAULT now(),
	mtime       timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE registration_keys_history (
	id                  bigserial PRIMARY KEY,
	registration_key_id bigint NOT NULL,
	"time"              timestamptz NOT NULL DEFAULT now(),
	"old"               jsonb,
	"new"               jsonb,
	changed_by          text
);
CREATE INDEX registration_keys_history_registration_key_id ON registration_keys_history (registration_key_id);

-- The inventory sections with a table of their own, invarea_SECTION, each
-- with its definition as when made or last updated. Their tables are made
-- by Monitoring::Sneck::DangerNoodle::Sections, from the System::InvAndConf
-- areas installed, after these migrations.
CREATE TABLE inventory_tables (
	id                bigserial PRIMARY KEY,
	section           text NOT NULL UNIQUE,
	area              text NOT NULL,
	table_name        text NOT NULL UNIQUE,
	definition        jsonb NOT NULL,
	definition_sha256 text NOT NULL,
	area_version      text,
	created           timestamptz NOT NULL DEFAULT now(),
	updated           timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE sneck_status (
	id                  bigserial PRIMARY KEY,
	instance_id         bigint NOT NULL UNIQUE REFERENCES instances (id) ON DELETE CASCADE,
	ok                  integer NOT NULL DEFAULT 0,
	warning             integer NOT NULL DEFAULT 0,
	critical            integer NOT NULL DEFAULT 0,
	unknown             integer NOT NULL DEFAULT 0,
	errored             integer NOT NULL DEFAULT 0,
	alert               boolean NOT NULL DEFAULT false,
	compliance_ok       integer NOT NULL DEFAULT 0,
	compliance_warning  integer NOT NULL DEFAULT 0,
	compliance_critical integer NOT NULL DEFAULT 0,
	compliance_unknown  integer NOT NULL DEFAULT 0,
	compliance_errored  integer NOT NULL DEFAULT 0,
	compliance_waived   integer NOT NULL DEFAULT 0,
	compliance_alert    boolean NOT NULL DEFAULT false,
	compliance_score    numeric(5,2),
	received_at         timestamptz NOT NULL DEFAULT now(),
	ctime               timestamptz NOT NULL DEFAULT now(),
	mtime               timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE sneck_checks (
	id          bigserial PRIMARY KEY,
	instance_id bigint NOT NULL REFERENCES instances (id) ON DELETE CASCADE,
	name        text NOT NULL,
	state       check_state NOT NULL,
	exit        integer,
	output      text,
	error       text,
	command     text,
	run_time    double precision,
	present     boolean NOT NULL DEFAULT true,
	removed_at  timestamptz,
	first_seen  timestamptz NOT NULL DEFAULT now(),
	last_seen   timestamptz NOT NULL DEFAULT now(),
	ctime       timestamptz NOT NULL DEFAULT now(),
	mtime       timestamptz NOT NULL DEFAULT now(),
	UNIQUE ( instance_id, name )
);
CREATE INDEX sneck_checks_state ON sneck_checks (state) WHERE present;

CREATE TABLE sneck_checks_history (
	id             bigserial PRIMARY KEY,
	sneck_check_id bigint NOT NULL,
	"time"         timestamptz NOT NULL DEFAULT now(),
	"old"          jsonb,
	"new"          jsonb,
	changed_by     text
);
CREATE INDEX sneck_checks_history_sneck_check_id ON sneck_checks_history (sneck_check_id);
CREATE INDEX sneck_checks_history_time ON sneck_checks_history ("time");

CREATE TABLE compliance_waivers (
	id          bigserial PRIMARY KEY,
	description text NOT NULL CHECK ( description <> '' ),
	ticket_id   text,
	checks      text[] NOT NULL DEFAULT '{}',
	controls    text[] NOT NULL DEFAULT '{}',
	framework   text,
	slugs       text[] NOT NULL DEFAULT '{}',
	"groups"    text[] NOT NULL DEFAULT '{}',
	instances   text[] NOT NULL DEFAULT '{}',
	"until"     timestamptz NOT NULL,
	created_by  text,
	ctime       timestamptz NOT NULL DEFAULT now(),
	mtime       timestamptz NOT NULL DEFAULT now(),
	os          text[] NOT NULL DEFAULT '{}',
	os_releases text[] NOT NULL DEFAULT '{}',
	kernels     text[] NOT NULL DEFAULT '{}',
	vars        jsonb NOT NULL DEFAULT '{}',
	CHECK ( cardinality(checks) > 0 OR cardinality(controls) > 0 )
);

CREATE TABLE compliance_waivers_history (
	id                   bigserial PRIMARY KEY,
	compliance_waiver_id bigint NOT NULL,
	"time"               timestamptz NOT NULL DEFAULT now(),
	"old"                jsonb,
	"new"                jsonb,
	changed_by           text
);
CREATE INDEX compliance_waivers_history_compliance_waiver_id ON compliance_waivers_history (compliance_waiver_id);

CREATE TABLE compliance_results (
	id           bigserial PRIMARY KEY,
	instance_id  bigint NOT NULL REFERENCES instances (id) ON DELETE CASCADE,
	name         text NOT NULL,
	control      text,
	framework    text,
	severity     text,
	state        check_state NOT NULL,
	exit         integer,
	output       text,
	error        text,
	command      text,
	run_time     double precision,
	last_ran     timestamptz,
	cached       boolean NOT NULL DEFAULT false,
	sneck_waived boolean NOT NULL DEFAULT false,
	waived_until date,
	waiver       text,
	waived_by    text CHECK ( waived_by IN ( 'sneck', 'central' ) ),
	waiver_id    bigint REFERENCES compliance_waivers (id) ON DELETE SET NULL,
	present      boolean NOT NULL DEFAULT true,
	removed_at   timestamptz,
	first_seen   timestamptz NOT NULL DEFAULT now(),
	last_seen    timestamptz NOT NULL DEFAULT now(),
	ctime        timestamptz NOT NULL DEFAULT now(),
	mtime        timestamptz NOT NULL DEFAULT now(),
	UNIQUE ( instance_id, name )
);
CREATE INDEX compliance_results_control ON compliance_results (control);
CREATE INDEX compliance_results_state ON compliance_results (state) WHERE present;
CREATE INDEX compliance_results_waiver_id ON compliance_results (waiver_id);

CREATE TABLE compliance_results_history (
	id                   bigserial PRIMARY KEY,
	compliance_result_id bigint NOT NULL,
	"time"               timestamptz NOT NULL DEFAULT now(),
	"old"                jsonb,
	"new"                jsonb,
	changed_by           text
);
CREATE INDEX compliance_results_history_compliance_result_id ON compliance_results_history (compliance_result_id);
CREATE INDEX compliance_results_history_time ON compliance_results_history ("time");

-- framework is NULL for the overall score of the instance.
CREATE TABLE compliance_scores (
	id          bigserial PRIMARY KEY,
	instance_id bigint NOT NULL REFERENCES instances (id) ON DELETE CASCADE,
	framework   text,
	ok          integer NOT NULL,
	warning     integer NOT NULL,
	critical    integer NOT NULL,
	unknown     integer NOT NULL,
	errored     integer NOT NULL,
	waived      integer NOT NULL,
	score       numeric(5,2),
	"time"      timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX compliance_scores_instance_id_framework ON compliance_scores (instance_id, framework, id);
CREATE INDEX compliance_scores_time ON compliance_scores ("time");

CREATE TABLE secrets (
	id          bigserial PRIMARY KEY,
	name        text NOT NULL UNIQUE CHECK ( dn_valid_name(name) ),
	description text,
	slugs       text[] NOT NULL DEFAULT '{}',
	"groups"    text[] NOT NULL DEFAULT '{}',
	instances   text[] NOT NULL DEFAULT '{}',
	value_mtime timestamptz NOT NULL DEFAULT now(),
	created_by  text,
	ctime       timestamptz NOT NULL DEFAULT now(),
	mtime       timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE secrets_history (
	id         bigserial PRIMARY KEY,
	secret_id  bigint NOT NULL,
	"time"     timestamptz NOT NULL DEFAULT now(),
	"old"      jsonb,
	"new"      jsonb,
	changed_by text
);
CREATE INDEX secrets_history_secret_id ON secrets_history (secret_id);

-- Kept apart from secrets, with no history, so values never end up in a
-- history table. Encrypted, see Monitoring::Sneck::DangerNoodle::Secrets.
CREATE TABLE secret_values (
	secret_id bigint PRIMARY KEY REFERENCES secrets (id) ON DELETE CASCADE,
	value     text NOT NULL
);

-- Every system from the CMDB's json_confs, by the full name in its vars,
-- matched to a instance or not. revision is the SHA256 of its JSON, kept
-- at sync so polls need not hash it. The generated files are bytea, kept as
-- the bytes the generator wrote and handed out as is.
CREATE TABLE cmdb_systems (
	id          bigserial PRIMARY KEY,
	instance_id bigint UNIQUE REFERENCES instances (id) ON DELETE SET NULL,
	match_note  text,
	vars        jsonb NOT NULL DEFAULT '{}',
	json        bytea,
	yaml        bytea,
	toml        bytea,
	shell       bytea,
	ctime       timestamptz NOT NULL DEFAULT now(),
	mtime       timestamptz NOT NULL DEFAULT now(),
	full_name   text NOT NULL UNIQUE,
	revision    text
);

CREATE TABLE cmdb_systems_history (
	id             bigserial PRIMARY KEY,
	cmdb_system_id bigint NOT NULL,
	"time"         timestamptz NOT NULL DEFAULT now(),
	"old"          jsonb,
	"new"          jsonb,
	changed_by     text
);
CREATE INDEX cmdb_systems_history_cmdb_system_id ON cmdb_systems_history (cmdb_system_id);
CREATE INDEX cmdb_systems_history_time ON cmdb_systems_history ("time");

-- images is patterns for the image a container finding came from.
CREATE TABLE vuln_exceptions (
	id            bigserial PRIMARY KEY,
	description   text NOT NULL CHECK ( description <> '' ),
	ticket_id     text,
	state         text NOT NULL DEFAULT 'accepted' CHECK ( state IN ( 'accepted', 'not_affected' ) ),
	justification text CHECK ( justification IS NULL OR state = 'not_affected' ),
	vuln_ids      text[] NOT NULL DEFAULT '{}',
	cves          text[] NOT NULL DEFAULT '{}',
	packages      text[] NOT NULL DEFAULT '{}',
	targets       text[] NOT NULL DEFAULT '{}',
	slugs         text[] NOT NULL DEFAULT '{}',
	"groups"      text[] NOT NULL DEFAULT '{}',
	instances     text[] NOT NULL DEFAULT '{}',
	os            text[] NOT NULL DEFAULT '{}',
	os_releases   text[] NOT NULL DEFAULT '{}',
	kernels       text[] NOT NULL DEFAULT '{}',
	vars          jsonb NOT NULL DEFAULT '{}',
	"until"       timestamptz NOT NULL,
	created_by    text,
	ctime         timestamptz NOT NULL DEFAULT now(),
	mtime         timestamptz NOT NULL DEFAULT now(),
	oslvms        text[] NOT NULL DEFAULT '{}',
	images        text[] NOT NULL DEFAULT '{}',
	CHECK ( cardinality(vuln_ids) > 0 OR cardinality(cves) > 0 OR cardinality(packages) > 0 OR cardinality(targets) > 0 )
);

CREATE TABLE vuln_exceptions_history (
	id                bigserial PRIMARY KEY,
	vuln_exception_id bigint NOT NULL,
	"time"            timestamptz NOT NULL DEFAULT now(),
	"old"             jsonb,
	"new"             jsonb,
	changed_by        text
);
CREATE INDEX vuln_exceptions_history_vuln_exception_id ON vuln_exceptions_history (vuln_exception_id);

-- SSH keys users sign jobs with, see Monitoring::Sneck::DangerNoodle::Keys.
CREATE TABLE user_keys (
	id           bigserial PRIMARY KEY,
	user_name    text NOT NULL CHECK ( user_name <> '' ),
	public_key   text NOT NULL,
	fingerprint  text NOT NULL UNIQUE,
	key_type     text NOT NULL,
	bits         integer NOT NULL,
	comment      text,
	valid_before timestamptz,
	added_by     text,
	ctime        timestamptz NOT NULL DEFAULT now(),
	mtime        timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX user_keys_user_name ON user_keys (user_name);

CREATE TABLE user_keys_history (
	id          bigserial PRIMARY KEY,
	user_key_id bigint NOT NULL,
	"time"      timestamptz NOT NULL DEFAULT now(),
	"old"       jsonb,
	"new"       jsonb,
	changed_by  text
);
CREATE INDEX user_keys_history_user_key_id ON user_keys_history (user_key_id);

-- Static files and templates synced from files_dir, by kind and their
-- path under its dir.
CREATE TABLE managed_sources (
	id          bigserial PRIMARY KEY,
	kind        text NOT NULL CHECK ( kind IN ( 'file', 'template' ) ),
	path        text NOT NULL,
	content     bytea NOT NULL,
	sha256      text NOT NULL,
	size        bigint NOT NULL,
	ctime       timestamptz NOT NULL DEFAULT now(),
	mtime       timestamptz NOT NULL DEFAULT now(),
	UNIQUE ( kind, path )
);

CREATE TABLE managed_sources_history (
	id                bigserial PRIMARY KEY,
	managed_source_id bigint NOT NULL,
	"time"            timestamptz NOT NULL DEFAULT now(),
	"old"             jsonb,
	"new"             jsonb,
	changed_by        text
);
CREATE INDEX managed_sources_history_managed_source_id ON managed_sources_history (managed_source_id);
CREATE INDEX managed_sources_history_time ON managed_sources_history ("time");

-- Evidence documents, kept as made, gzipped, so what was handed out can be
-- shown again. Never changed but for being signed, so no history, the
-- audit log having each one's hash.
CREATE TABLE evidence (
	id           bigserial PRIMARY KEY,
	format       text NOT NULL CHECK ( format IN ( 'json', 'markdown', 'text' ) ),
	label        text,
	sha256       text,
	size         bigint,
	content      bytea,
	instance_ids bigint[] NOT NULL DEFAULT '{}',
	instances    text[] NOT NULL DEFAULT '{}',
	filter       jsonb NOT NULL DEFAULT '{}',
	sections     text[] NOT NULL DEFAULT '{}',
	since        timestamptz,
	signing      jsonb NOT NULL DEFAULT '[]',
	created_by   text,
	ctime        timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX evidence_sha256 ON evidence (sha256);
CREATE INDEX evidence_ctime ON evidence (ctime);

-- The rows of the inventory sections of System::InvAndConf areas from
-- other distros, each held whole as JSON, keyed by section and the
-- fields the area says tell its rows apart.
CREATE TABLE inventory_area_rows (
	id          bigserial PRIMARY KEY,
	instance_id bigint NOT NULL REFERENCES instances (id) ON DELETE CASCADE,
	key         text NOT NULL,
	area        text NOT NULL,
	section     text NOT NULL,
	data        jsonb NOT NULL,
	present     boolean NOT NULL DEFAULT true,
	removed_at  timestamptz,
	first_seen  timestamptz NOT NULL DEFAULT now(),
	last_seen   timestamptz NOT NULL DEFAULT now(),
	ctime       timestamptz NOT NULL DEFAULT now(),
	mtime       timestamptz NOT NULL DEFAULT now(),
	UNIQUE ( instance_id, key )
);
CREATE INDEX inventory_area_rows_section ON inventory_area_rows (section);
CREATE INDEX inventory_area_rows_section_instance ON inventory_area_rows ( section, instance_id ) WHERE present;
-- For find, one index for every section, its lower cased JSON searched
-- by @> for each field and value, see cmd_inventory_find in
-- Monitoring::Sneck::DangerNoodle::Daemon, which must use the same
-- expression.
CREATE INDEX inventory_area_rows_find ON inventory_area_rows
	USING gin ( ( lower( data::text )::jsonb ) jsonb_path_ops );

CREATE TABLE inventory_area_rows_history (
	id                    bigserial PRIMARY KEY,
	inventory_area_row_id bigint NOT NULL,
	"time"                timestamptz NOT NULL DEFAULT now(),
	"old"                 jsonb,
	"new"                 jsonb,
	changed_by            text
);
CREATE INDEX inventory_area_rows_history_inventory_area_row_id
	ON inventory_area_rows_history (inventory_area_row_id);
CREATE INDEX inventory_area_rows_history_time ON inventory_area_rows_history ("time");

-- What each area section's rows are told apart and found by, as its
-- agents last said, for inventory find.
CREATE TABLE inventory_area_sections (
	id         bigserial PRIMARY KEY,
	section    text NOT NULL UNIQUE,
	area       text NOT NULL,
	key        jsonb NOT NULL,
	find       jsonb NOT NULL DEFAULT '[]',
	first_seen timestamptz NOT NULL DEFAULT now(),
	last_seen  timestamptz NOT NULL DEFAULT now()
);

-- Fatpacked agents built on the server, kept as
-- $base_dir/agent_builds/$sha256.fat, and handed out by agent_update
-- jobs. sha256 and bytes are filled in once the build is done.
CREATE TABLE agent_builds (
	id                 bigserial PRIMARY KEY,
	state              text NOT NULL DEFAULT 'building' CHECK ( state IN ( 'building', 'ok', 'failed' ) ),
	sha256             text UNIQUE CHECK ( sha256 ~ '^[0-9a-f]{64}$' ),
	bytes              bigint,
	agent_version      text,
	invandconf_version text,
	perl_version       text,
	min_perl           text,
	packed             integer,
	host_needs         jsonb NOT NULL DEFAULT '[]',
	not_core_at_min    jsonb NOT NULL DEFAULT '[]',
	error              text,
	note               text,
	created_by         text,
	ctime              timestamptz NOT NULL DEFAULT now(),
	done_at            timestamptz
);
CREATE INDEX agent_builds_ctime ON agent_builds (ctime);

-- Args to dn_set_mtime and past the first two of dn_history are columns
-- whose changes do not count.
CREATE TRIGGER slugs_mtime BEFORE UPDATE ON slugs FOR EACH ROW EXECUTE FUNCTION dn_set_mtime();
CREATE TRIGGER groups_mtime BEFORE UPDATE ON "groups" FOR EACH ROW EXECUTE FUNCTION dn_set_mtime();
CREATE TRIGGER instances_mtime BEFORE UPDATE ON instances FOR EACH ROW EXECUTE FUNCTION dn_set_mtime('lastseen');
CREATE TRIGGER templates_mtime BEFORE UPDATE ON templates FOR EACH ROW EXECUTE FUNCTION dn_set_mtime();
CREATE TRIGGER crons_mtime BEFORE UPDATE ON crons
	FOR EACH ROW EXECUTE FUNCTION dn_set_mtime('next_run', 'last_run', 'last_job_id', 'last_status');
CREATE TRIGGER jobs_mtime BEFORE UPDATE ON jobs FOR EACH ROW EXECUTE FUNCTION dn_set_mtime();
CREATE TRIGGER tasks_mtime BEFORE UPDATE ON tasks FOR EACH ROW EXECUTE FUNCTION dn_set_mtime();
CREATE TRIGGER acl_mtime BEFORE UPDATE ON acl FOR EACH ROW EXECUTE FUNCTION dn_set_mtime();
CREATE TRIGGER registration_keys_mtime BEFORE UPDATE ON registration_keys FOR EACH ROW EXECUTE FUNCTION dn_set_mtime();
CREATE TRIGGER sneck_status_mtime BEFORE UPDATE ON sneck_status FOR EACH ROW EXECUTE FUNCTION dn_set_mtime('received_at');
CREATE TRIGGER sneck_checks_mtime BEFORE UPDATE ON sneck_checks
	FOR EACH ROW EXECUTE FUNCTION dn_set_mtime('last_seen', 'output', 'error', 'command', 'run_time');
CREATE TRIGGER compliance_waivers_mtime BEFORE UPDATE ON compliance_waivers FOR EACH ROW EXECUTE FUNCTION dn_set_mtime();
CREATE TRIGGER compliance_results_mtime BEFORE UPDATE ON compliance_results
	FOR EACH ROW EXECUTE FUNCTION dn_set_mtime('last_seen', 'output', 'error', 'command', 'run_time', 'last_ran', 'cached');
CREATE TRIGGER secrets_mtime BEFORE UPDATE ON secrets FOR EACH ROW EXECUTE FUNCTION dn_set_mtime();
CREATE TRIGGER cmdb_systems_mtime BEFORE UPDATE ON cmdb_systems FOR EACH ROW EXECUTE FUNCTION dn_set_mtime();
CREATE TRIGGER vuln_exceptions_mtime BEFORE UPDATE ON vuln_exceptions FOR EACH ROW EXECUTE FUNCTION dn_set_mtime();
CREATE TRIGGER user_keys_mtime BEFORE UPDATE ON user_keys FOR EACH ROW EXECUTE FUNCTION dn_set_mtime();
CREATE TRIGGER managed_sources_mtime BEFORE UPDATE ON managed_sources FOR EACH ROW EXECUTE FUNCTION dn_set_mtime();
CREATE TRIGGER inventory_area_rows_mtime BEFORE UPDATE ON inventory_area_rows
	FOR EACH ROW EXECUTE FUNCTION dn_set_mtime('last_seen');

CREATE TRIGGER slugs_history AFTER INSERT OR UPDATE OR DELETE ON slugs
	FOR EACH ROW EXECUTE FUNCTION dn_history('slugs_history', 'slug_id');
CREATE TRIGGER groups_history AFTER INSERT OR UPDATE OR DELETE ON "groups"
	FOR EACH ROW EXECUTE FUNCTION dn_history('groups_history', 'group_id');
-- last_ensure_ok is left out, as the tasks say it.
CREATE TRIGGER instances_history AFTER INSERT OR UPDATE OR DELETE ON instances
	FOR EACH ROW EXECUTE FUNCTION dn_history('instances_history', 'instance_id', 'lastseen', 'last_ensure_ok');
CREATE TRIGGER templates_history AFTER INSERT OR UPDATE OR DELETE ON templates
	FOR EACH ROW EXECUTE FUNCTION dn_history('templates_history', 'template_id');
CREATE TRIGGER crons_history AFTER INSERT OR UPDATE OR DELETE ON crons
	FOR EACH ROW EXECUTE FUNCTION dn_history('crons_history', 'cron_id', 'next_run', 'last_run', 'last_job_id', 'last_status');
CREATE TRIGGER jobs_history AFTER INSERT OR UPDATE OR DELETE ON jobs
	FOR EACH ROW EXECUTE FUNCTION dn_history(
		'jobs_history', 'job_id',
		'pending_tasks', 'pickedup_tasks', 'ok_tasks', 'failed_tasks', 'errored_tasks',
		'canceled_tasks', 'pickup_timedout_tasks', 'run_timedout_tasks', 'lost_tasks'
	);
CREATE TRIGGER tasks_history AFTER INSERT OR UPDATE OR DELETE ON tasks
	FOR EACH ROW EXECUTE FUNCTION dn_history('tasks_history', 'task_id');
CREATE TRIGGER acl_history AFTER INSERT OR UPDATE OR DELETE ON acl
	FOR EACH ROW EXECUTE FUNCTION dn_history('acl_history', 'acl_id');
CREATE TRIGGER registration_keys_history AFTER INSERT OR UPDATE OR DELETE ON registration_keys
	FOR EACH ROW EXECUTE FUNCTION dn_history('registration_keys_history', 'registration_key_id');
CREATE TRIGGER sneck_checks_history AFTER INSERT OR UPDATE OR DELETE ON sneck_checks
	FOR EACH ROW EXECUTE FUNCTION dn_history('sneck_checks_history', 'sneck_check_id', 'last_seen', 'output', 'error', 'command', 'run_time');
CREATE TRIGGER compliance_waivers_history AFTER INSERT OR UPDATE OR DELETE ON compliance_waivers
	FOR EACH ROW EXECUTE FUNCTION dn_history('compliance_waivers_history', 'compliance_waiver_id');
CREATE TRIGGER compliance_results_history AFTER INSERT OR UPDATE OR DELETE ON compliance_results
	FOR EACH ROW EXECUTE FUNCTION dn_history('compliance_results_history', 'compliance_result_id', 'last_seen', 'output', 'error', 'command', 'run_time', 'last_ran', 'cached');
CREATE TRIGGER secrets_history AFTER INSERT OR UPDATE OR DELETE ON secrets
	FOR EACH ROW EXECUTE FUNCTION dn_history('secrets_history', 'secret_id');
-- The generated files repeat vars, so only changes to vars and the match
-- make a history row, though the row still holds them.
CREATE TRIGGER cmdb_systems_history AFTER INSERT OR UPDATE OR DELETE ON cmdb_systems
	FOR EACH ROW EXECUTE FUNCTION dn_history('cmdb_systems_history', 'cmdb_system_id', 'json', 'yaml', 'toml', 'shell');
CREATE TRIGGER vuln_exceptions_history AFTER INSERT OR UPDATE OR DELETE ON vuln_exceptions
	FOR EACH ROW EXECUTE FUNCTION dn_history('vuln_exceptions_history', 'vuln_exception_id');
CREATE TRIGGER user_keys_history AFTER INSERT OR UPDATE OR DELETE ON user_keys
	FOR EACH ROW EXECUTE FUNCTION dn_history('user_keys_history', 'user_key_id');
CREATE TRIGGER managed_sources_history AFTER INSERT OR UPDATE OR DELETE ON managed_sources
	FOR EACH ROW EXECUTE FUNCTION dn_history('managed_sources_history', 'managed_source_id');
CREATE TRIGGER inventory_area_rows_history AFTER INSERT OR UPDATE OR DELETE ON inventory_area_rows
	FOR EACH ROW EXECUTE FUNCTION dn_history('inventory_area_rows_history', 'inventory_area_row_id', 'last_seen');

CREATE FUNCTION dn_task_counts() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
	job_ids bigint[];
BEGIN
	IF TG_OP = 'INSERT' THEN
		job_ids := ARRAY[NEW.job_id];
	ELSIF TG_OP = 'DELETE' THEN
		job_ids := ARRAY[OLD.job_id];
	ELSE
		IF OLD.state IS NOT DISTINCT FROM NEW.state AND OLD.job_id = NEW.job_id THEN
			RETURN NULL;
		END IF;
		job_ids := ARRAY[OLD.job_id, NEW.job_id];
	END IF;

	UPDATE jobs j SET
		pending_tasks         = c.pending,
		pickedup_tasks        = c.picked_up,
		ok_tasks              = c.ok,
		failed_tasks          = c.failed,
		errored_tasks         = c.errored,
		canceled_tasks        = c.canceled,
		pickup_timedout_tasks = c.pickup_timed_out,
		run_timedout_tasks    = c.run_timed_out,
		lost_tasks            = c.lost,
		state                 = CASE
			WHEN c.pending = c.total THEN 'pending'::job_state
			WHEN c.pending + c.picked_up = 0 THEN 'done'::job_state
			ELSE 'in_progress'::job_state
		END
	FROM (
		SELECT
			job_id,
			count(*) AS total,
			count(*) FILTER ( WHERE state = 'pending' ) AS pending,
			count(*) FILTER ( WHERE state = 'picked_up' ) AS picked_up,
			count(*) FILTER ( WHERE state = 'ok' ) AS ok,
			count(*) FILTER ( WHERE state::text IN ( 'failed', 'no_reboot' ) ) AS failed,
			count(*) FILTER ( WHERE state = 'errored' ) AS errored,
			count(*) FILTER ( WHERE state = 'canceled' ) AS canceled,
			count(*) FILTER ( WHERE state = 'pickup_timed_out' ) AS pickup_timed_out,
			count(*) FILTER ( WHERE state = 'run_timed_out' ) AS run_timed_out,
			count(*) FILTER ( WHERE state = 'lost' ) AS lost
		FROM tasks
		WHERE job_id = ANY (job_ids)
		GROUP BY job_id
	) c
	WHERE j.id = c.job_id;

	RETURN NULL;
END
$$;

CREATE TRIGGER tasks_counts AFTER INSERT OR UPDATE OR DELETE ON tasks
	FOR EACH ROW EXECUTE FUNCTION dn_task_counts();

-- 1 down
-- The tables of the inventory sections, made after these migrations.
DO $$
DECLARE
	section_table text;
BEGIN
	FOR section_table IN SELECT tablename FROM pg_tables WHERE schemaname = current_schema() AND tablename LIKE 'invarea\_%' LOOP
		EXECUTE format( 'DROP TABLE IF EXISTS %I CASCADE', section_table );
	END LOOP;
END
$$;
-- In one statement, as jobs and crons reference each other.
DROP TABLE IF EXISTS
	agent_builds,
	inventory_area_sections,
	inventory_area_rows_history,
	inventory_area_rows,
	evidence,
	managed_sources_history,
	managed_sources,
	user_keys_history,
	user_keys,
	vuln_exceptions_history,
	vuln_exceptions,
	cmdb_systems_history,
	cmdb_systems,
	secret_values,
	secrets_history,
	secrets,
	compliance_scores,
	compliance_results_history,
	compliance_results,
	compliance_waivers_history,
	compliance_waivers,
	sneck_checks_history,
	sneck_checks,
	sneck_status,
	inventory_tables,
	registration_keys_history,
	registration_keys,
	acl_history,
	acl,
	tasks_history,
	tasks,
	jobs_history,
	jobs,
	crons_history,
	crons,
	templates_history,
	templates,
	instances_history,
	instances,
	groups_history,
	"groups",
	slugs_history,
	slugs;
DROP FUNCTION IF EXISTS dn_task_counts();
DROP FUNCTION IF EXISTS dn_history();
DROP FUNCTION IF EXISTS dn_set_mtime();
DROP FUNCTION IF EXISTS dn_valid_name(text);
DROP TYPE IF EXISTS check_state;
DROP TYPE IF EXISTS job_state;
DROP TYPE IF EXISTS task_state;
