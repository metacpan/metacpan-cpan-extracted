package Monitoring::Sneck::DangerNoodle::Schema::Result::Cron;

use strict;
use warnings;
use English qw(-no_match_vars);
use base 'Monitoring::Sneck::DangerNoodle::Schema::ResultBase';

=head1 NAME

Monitoring::Sneck::DangerNoodle::Schema::Result::Cron - DBIx::Class result class for a cron

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Maps the C<crons> table. See L<Monitoring::Sneck::DangerNoodle> for
what it holds.

C<job_details> is inflated from JSON to a hash ref.

When C<template_id> is set, an undef column takes the template's
value. See L<Monitoring::Sneck::DangerNoodle::Cron/effective>.

=head1 COLUMNS

- id

- name

- description

- note

- ticket_id

- schedule

- timezone

- enabled

- catch_up

- allow_overlap

- job_type

- job_details

- slug_targets

- group_targets

- instance_targets

- os_targets

- os_release_targets

- kernel_targets

- var_targets

- inventory_targets

- group_targets_primary_only

- stream

- skip_offline

- needs_reboot

- canary

- canary_count

- batch

- spread_by

- max_failures

- sneckary

- sneckary_timeout

- verify_gate

- soak

- soak_fail

- cmdb_files

- cmdb_env

- cmdb_env_prefix

- allow_missing_cmdb

- default_cmdb

- links :: Chain links, inflated from JSON. See
L<Monitoring::Sneck::DangerNoodle::Templates/LINKS>.

- pickup_timeout

- run_timeout

- created_by

- next_run

- last_run

- last_job_id

- last_status

- template_id

- min_interval

- sign_until

- signed_payload

- signing

- source :: C<cli> or C<repo>. See L<Monitoring::Sneck::DangerNoodle::RepoJobs>.

- source_sha256

- ctime

- mtime

=cut

__PACKAGE__->table('crons');

__PACKAGE__->add_columns(
	id                         => { data_type => 'bigint',  is_auto_increment => 1, is_nullable => 0 },
	name                       => { data_type => 'text',    is_nullable       => 0 },
	description                => { data_type => 'text',    is_nullable       => 1 },
	note                       => { data_type => 'text',    is_nullable       => 1 },
	ticket_id                  => { data_type => 'text',    is_nullable       => 1 },
	schedule                   => { data_type => 'text',    is_nullable       => 0 },
	timezone                   => { data_type => 'text',    is_nullable       => 0, default_value => 'UTC' },
	enabled                    => { data_type => 'boolean', is_nullable       => 0, default_value => \'true' },
	catch_up                   => { data_type => 'boolean', is_nullable       => 0, default_value => \'true' },
	allow_overlap              => { data_type => 'boolean', is_nullable       => 0, default_value => \'false' },
	job_type                   => { data_type => 'text',                     is_nullable => 1 },
	job_details                => { data_type => 'jsonb',                    is_nullable => 1 },
	slug_targets               => { data_type => 'text[]',                   is_nullable => 1 },
	group_targets              => { data_type => 'text[]',                   is_nullable => 1 },
	instance_targets           => { data_type => 'text[]',                   is_nullable => 1 },
	os_targets                 => { data_type => 'text[]',                   is_nullable => 1 },
	os_release_targets         => { data_type => 'text[]',                   is_nullable => 1 },
	kernel_targets             => { data_type => 'text[]',                   is_nullable => 1 },
	var_targets                => { data_type => 'jsonb',                    is_nullable => 1 },
	inventory_targets          => { data_type => 'text[]',                   is_nullable => 1 },
	group_targets_primary_only => { data_type => 'boolean',                  is_nullable => 1 },
	stream                     => { data_type => 'boolean',                  is_nullable => 1 },
	skip_offline               => { data_type => 'boolean',                  is_nullable => 1 },
	needs_reboot               => { data_type => 'boolean',                  is_nullable => 1 },
	canary                     => { data_type => 'text[]',                   is_nullable => 1 },
	canary_count               => { data_type => 'text',                     is_nullable => 1 },
	batch                      => { data_type => 'text',                     is_nullable => 1 },
	spread_by                  => { data_type => 'text',                     is_nullable => 1 },
	max_failures               => { data_type => 'text',                     is_nullable => 1 },
	sneckary                   => { data_type => 'text[]',                   is_nullable => 1 },
	sneckary_timeout           => { data_type => 'integer',                  is_nullable => 1 },
	verify_gate                => { data_type => 'boolean',                  is_nullable => 1 },
	soak                       => { data_type => 'integer',                  is_nullable => 1 },
	soak_fail                  => { data_type => 'text',                     is_nullable => 1 },
	cmdb_files                 => { data_type => 'jsonb',                    is_nullable => 1 },
	cmdb_env                   => { data_type => 'boolean',                  is_nullable => 1 },
	cmdb_env_prefix            => { data_type => 'text',                     is_nullable => 1 },
	allow_missing_cmdb         => { data_type => 'boolean',                  is_nullable => 1 },
	default_cmdb               => { data_type => 'text',                     is_nullable => 1 },
	links                      => { data_type => 'jsonb',                    is_nullable => 1 },
	pickup_timeout             => { data_type => 'integer',                  is_nullable => 1 },
	run_timeout                => { data_type => 'integer',                  is_nullable => 1 },
	created_by                 => { data_type => 'text',                     is_nullable => 1 },
	next_run                   => { data_type => 'timestamp with time zone', is_nullable => 1 },
	last_run                   => { data_type => 'timestamp with time zone', is_nullable => 1 },
	last_job_id                => { data_type => 'bigint',                   is_nullable => 1 },
	last_status                => { data_type => 'text',                     is_nullable => 1 },
	template_id                => { data_type => 'bigint',                   is_nullable => 1 },
	min_interval               => { data_type => 'integer',                  is_nullable => 0, default_value => 3600 },
	sign_until                 => { data_type => 'timestamp with time zone', is_nullable => 1 },
	signed_payload             => { data_type => 'text',                     is_nullable => 1 },
	signing                    => { data_type => 'jsonb', is_nullable => 0, default_value => \"'[]'" },
	source                     => { data_type => 'text',  is_nullable => 0, default_value => 'cli' },
	source_sha256              => { data_type => 'text',  is_nullable => 1 },
	ctime => { data_type => 'timestamp with time zone', is_nullable => 0, default_value => \'now()' },
	mtime => { data_type => 'timestamp with time zone', is_nullable => 0, default_value => \'now()' },
);

__PACKAGE__->set_primary_key('id');

__PACKAGE__->add_unique_constraint( crons_name => ['name'] );

__PACKAGE__->json_columns(qw(job_details var_targets cmdb_files signing links));

__PACKAGE__->has_many( jobs => 'Monitoring::Sneck::DangerNoodle::Schema::Result::Job', 'cron_id' );

__PACKAGE__->belongs_to(
	template => 'Monitoring::Sneck::DangerNoodle::Schema::Result::Template',
	'template_id', { join_type => 'left' }
);

1;
