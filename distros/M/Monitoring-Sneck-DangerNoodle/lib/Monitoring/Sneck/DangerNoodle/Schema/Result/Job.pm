package Monitoring::Sneck::DangerNoodle::Schema::Result::Job;

use strict;
use warnings;
use English qw(-no_match_vars);
use base 'Monitoring::Sneck::DangerNoodle::Schema::ResultBase';

=head1 NAME

Monitoring::Sneck::DangerNoodle::Schema::Result::Job - DBIx::Class result class for a job

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Maps the C<jobs> table. See L<Monitoring::Sneck::DangerNoodle> for
what it holds.

C<job_details> is inflated from JSON to a hash ref.

=head1 COLUMNS

- id

- name

- description

- note

- ticket_id

- job_type

- job_details

- start

- expire

- cancel

- state

- slug_targets

- group_targets

- instance_targets

- os_targets

- os_release_targets

- kernel_targets

- var_targets

- inventory_targets

- group_targets_primary_only

- pickup_timeout

- run_timeout

- created_by

- cron_id

- template_id

- stream

- skip_offline

- needs_reboot

- rerun_of

- canary

- canary_count

- batch

- spread_by

- max_failures

- stage

- stages

- halted

- include_paused

- sneckary

- sneckary_timeout

- verify_gate

- soak

- soak_fail

- drifted

- cmdb_files

- cmdb_env

- cmdb_env_prefix

- allow_missing_cmdb

- default_cmdb

- signed_payload

- signed_until

- signing

- signatures_required

- awaiting_signatures

- cron_payload

- cron_signing

- template_payload

- template_signing

- pending_tasks

- pickedup_tasks

- ok_tasks

- failed_tasks

- errored_tasks

- canceled_tasks

- pickup_timedout_tasks

- run_timedout_tasks

- lost_tasks

- chain_head_id :: For a job in a chain, the first job of its chain. See
L<Monitoring::Sneck::DangerNoodle::Jobs/CHAINS>.

- chain_position :: Its place in the chain, 0 for the first.

- chain_link :: How its tasks follow the job before it, inflated from
JSON.

- chain_held :: True for a barrier link's job still waiting on what is
before it in its chain.

- ctime

- mtime

=cut

__PACKAGE__->table('jobs');

__PACKAGE__->add_columns(
	id                         => { data_type => 'bigint',   is_auto_increment => 1, is_nullable => 0 },
	name                       => { data_type => 'text',     is_nullable       => 1 },
	description                => { data_type => 'text',     is_nullable       => 1 },
	note                       => { data_type => 'text',     is_nullable       => 1 },
	ticket_id                  => { data_type => 'text',     is_nullable       => 1 },
	job_type                   => { data_type => 'text',     is_nullable       => 0 },
	job_details                => { data_type => 'jsonb',    is_nullable       => 0, default_value => \"'{}'" },
	start                      => { data_type => 'timestamp with time zone', is_nullable => 1 },
	expire                     => { data_type => 'timestamp with time zone', is_nullable => 1 },
	cancel                     => { data_type => 'boolean',   is_nullable => 0, default_value => \'false' },
	state                      => { data_type => 'job_state', is_nullable => 0, default_value => 'pending' },
	slug_targets               => { data_type => 'text[]',    is_nullable => 0, default_value => \"'{}'" },
	group_targets              => { data_type => 'text[]',    is_nullable => 0, default_value => \"'{}'" },
	instance_targets           => { data_type => 'text[]',    is_nullable => 0, default_value => \"'{}'" },
	os_targets                 => { data_type => 'text[]',    is_nullable => 0, default_value => \"'{}'" },
	os_release_targets         => { data_type => 'text[]',    is_nullable => 0, default_value => \"'{}'" },
	kernel_targets             => { data_type => 'text[]',    is_nullable => 0, default_value => \"'{}'" },
	var_targets                => { data_type => 'jsonb',     is_nullable => 0, default_value => \"'{}'" },
	inventory_targets          => { data_type => 'text[]',    is_nullable => 0, default_value => \"'{}'" },
	group_targets_primary_only => { data_type => 'boolean',   is_nullable => 0, default_value => \'false' },
	pickup_timeout             => { data_type => 'integer',   is_nullable => 1 },
	run_timeout                => { data_type => 'integer',   is_nullable => 1 },
	created_by                 => { data_type => 'text',      is_nullable => 1 },
	cron_id                    => { data_type => 'bigint',    is_nullable => 1 },
	template_id                => { data_type => 'bigint',    is_nullable => 1 },
	stream                     => { data_type => 'boolean',   is_nullable => 0, default_value => \'false' },
	skip_offline               => { data_type => 'boolean',   is_nullable => 0, default_value => \'false' },
	needs_reboot               => { data_type => 'boolean',   is_nullable => 0, default_value => \'false' },
	rerun_of                   => { data_type => 'bigint',    is_nullable => 1 },
	canary                     => { data_type => 'text[]',    is_nullable => 0, default_value => \"'{}'" },
	canary_count               => { data_type => 'text',      is_nullable => 1 },
	batch                      => { data_type => 'text',      is_nullable => 1 },
	spread_by                  => { data_type => 'text',      is_nullable => 1 },
	max_failures               => { data_type => 'text',      is_nullable => 1 },
	stage                      => { data_type => 'integer',   is_nullable => 0, default_value => 0 },
	stages                     => { data_type => 'integer',   is_nullable => 0, default_value => 1 },
	halted                     => { data_type => 'boolean',   is_nullable => 0, default_value => \'false' },
	include_paused             => { data_type => 'boolean',   is_nullable => 0, default_value => \'false' },
	sneckary                   => { data_type => 'text[]',    is_nullable => 0, default_value => \"'{}'" },
	sneckary_timeout           => { data_type => 'integer',   is_nullable => 1 },
	verify_gate                => { data_type => 'boolean',   is_nullable => 0, default_value => 0 },
	soak                       => { data_type => 'integer',   is_nullable => 1 },
	soak_fail                  => { data_type => 'text',      is_nullable => 1 },
	drifted                    => { data_type => 'boolean',   is_nullable => 0, default_value => 0 },
	cmdb_files                 => { data_type => 'jsonb',     is_nullable => 0, default_value => \"'{}'" },
	cmdb_env                   => { data_type => 'boolean',   is_nullable => 0, default_value => \'false' },
	cmdb_env_prefix            => { data_type => 'text',      is_nullable => 1 },
	allow_missing_cmdb         => { data_type => 'boolean',   is_nullable => 0, default_value => \'false' },
	default_cmdb               => { data_type => 'text',                     is_nullable => 1 },
	signed_payload             => { data_type => 'text',                     is_nullable => 1 },
	signed_until               => { data_type => 'timestamp with time zone', is_nullable => 1 },
	signing                    => { data_type => 'jsonb',   is_nullable => 0, default_value => \"'[]'" },
	signatures_required        => { data_type => 'integer', is_nullable => 0, default_value => 0 },
	awaiting_signatures        => { data_type => 'boolean', is_nullable => 0, default_value => \'false' },
	cron_payload               => { data_type => 'text',    is_nullable => 1 },
	cron_signing               => { data_type => 'jsonb',   is_nullable => 0, default_value => \"'[]'" },
	template_payload           => { data_type => 'text',    is_nullable => 1 },
	template_signing           => { data_type => 'jsonb',   is_nullable => 0, default_value => \"'[]'" },
	pending_tasks              => { data_type => 'integer', is_nullable => 0, default_value => 0 },
	pickedup_tasks             => { data_type => 'integer', is_nullable => 0, default_value => 0 },
	ok_tasks                   => { data_type => 'integer', is_nullable => 0, default_value => 0 },
	failed_tasks               => { data_type => 'integer', is_nullable => 0, default_value => 0 },
	errored_tasks              => { data_type => 'integer', is_nullable => 0, default_value => 0 },
	canceled_tasks             => { data_type => 'integer', is_nullable => 0, default_value => 0 },
	pickup_timedout_tasks      => { data_type => 'integer', is_nullable => 0, default_value => 0 },
	run_timedout_tasks         => { data_type => 'integer', is_nullable => 0, default_value => 0 },
	lost_tasks                 => { data_type => 'integer', is_nullable => 0, default_value => 0 },
	chain_head_id              => { data_type => 'bigint',  is_nullable => 1 },
	chain_position             => { data_type => 'integer', is_nullable => 1 },
	chain_link                 => { data_type => 'jsonb',   is_nullable => 1 },
	chain_held => { data_type => 'boolean',                  is_nullable => 0, default_value => \'false' },
	ctime      => { data_type => 'timestamp with time zone', is_nullable => 0, default_value => \'now()' },
	mtime      => { data_type => 'timestamp with time zone', is_nullable => 0, default_value => \'now()' },
);

__PACKAGE__->set_primary_key('id');

__PACKAGE__->json_columns(qw(job_details var_targets cmdb_files signing cron_signing template_signing chain_link));

__PACKAGE__->has_many( tasks => 'Monitoring::Sneck::DangerNoodle::Schema::Result::Task', 'job_id' );

__PACKAGE__->belongs_to(
	cron => 'Monitoring::Sneck::DangerNoodle::Schema::Result::Cron',
	'cron_id', { join_type => 'left' }
);

__PACKAGE__->belongs_to(
	template => 'Monitoring::Sneck::DangerNoodle::Schema::Result::Template',
	'template_id', { join_type => 'left' }
);

1;
