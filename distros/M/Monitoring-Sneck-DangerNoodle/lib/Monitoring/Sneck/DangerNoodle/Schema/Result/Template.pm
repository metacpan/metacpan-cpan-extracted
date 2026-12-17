package Monitoring::Sneck::DangerNoodle::Schema::Result::Template;

use strict;
use warnings;
use English qw(-no_match_vars);
use base 'Monitoring::Sneck::DangerNoodle::Schema::ResultBase';

=head1 NAME

Monitoring::Sneck::DangerNoodle::Schema::Result::Template - DBIx::Class result class for a job template

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Maps the C<templates> table. See L<Monitoring::Sneck::DangerNoodle> for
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

- source :: C<cli> or C<repo>. See L<Monitoring::Sneck::DangerNoodle::RepoJobs>.

- source_sha256

- sign_until

- min_interval

- signing_salt

- signed_payload

- signing

- ctime

- mtime

=cut

__PACKAGE__->table('templates');

__PACKAGE__->add_columns(
	id                         => { data_type => 'bigint',   is_auto_increment => 1, is_nullable => 0 },
	name                       => { data_type => 'text',     is_nullable       => 0 },
	description                => { data_type => 'text',     is_nullable       => 1 },
	note                       => { data_type => 'text',     is_nullable       => 1 },
	ticket_id                  => { data_type => 'text',     is_nullable       => 1 },
	job_type                   => { data_type => 'text',     is_nullable       => 0 },
	job_details                => { data_type => 'jsonb',    is_nullable       => 0, default_value => \"'{}'" },
	slug_targets               => { data_type => 'text[]',   is_nullable       => 0, default_value => \"'{}'" },
	group_targets              => { data_type => 'text[]',   is_nullable       => 0, default_value => \"'{}'" },
	instance_targets           => { data_type => 'text[]',   is_nullable       => 0, default_value => \"'{}'" },
	os_targets                 => { data_type => 'text[]',   is_nullable       => 0, default_value => \"'{}'" },
	os_release_targets         => { data_type => 'text[]',   is_nullable       => 0, default_value => \"'{}'" },
	kernel_targets             => { data_type => 'text[]',   is_nullable       => 0, default_value => \"'{}'" },
	var_targets                => { data_type => 'jsonb',    is_nullable       => 0, default_value => \"'{}'" },
	inventory_targets          => { data_type => 'text[]',   is_nullable       => 0, default_value => \"'{}'" },
	group_targets_primary_only => { data_type => 'boolean',  is_nullable       => 0, default_value => \'false' },
	stream                     => { data_type => 'boolean',  is_nullable       => 0, default_value => \'false' },
	skip_offline               => { data_type => 'boolean',  is_nullable       => 0, default_value => \'false' },
	needs_reboot               => { data_type => 'boolean',  is_nullable       => 0, default_value => \'false' },
	canary                     => { data_type => 'text[]',   is_nullable       => 0, default_value => \"'{}'" },
	canary_count               => { data_type => 'text',     is_nullable       => 1 },
	batch                      => { data_type => 'text',     is_nullable       => 1 },
	spread_by                  => { data_type => 'text',     is_nullable       => 1 },
	max_failures               => { data_type => 'text',     is_nullable       => 1 },
	sneckary                   => { data_type => 'text[]',   is_nullable       => 0, default_value => \"'{}'" },
	sneckary_timeout           => { data_type => 'integer',  is_nullable       => 1 },
	verify_gate                => { data_type => 'boolean',  is_nullable       => 0, default_value => 0 },
	soak                       => { data_type => 'integer',  is_nullable       => 1 },
	soak_fail                  => { data_type => 'text',     is_nullable       => 1 },
	cmdb_files                 => { data_type => 'jsonb',    is_nullable       => 0, default_value => \"'{}'" },
	cmdb_env                   => { data_type => 'boolean',  is_nullable       => 0, default_value => \'false' },
	cmdb_env_prefix            => { data_type => 'text',     is_nullable       => 1 },
	allow_missing_cmdb         => { data_type => 'boolean',  is_nullable       => 0, default_value => \'false' },
	default_cmdb               => { data_type => 'text',     is_nullable       => 1 },
	links                      => { data_type => 'jsonb',    is_nullable       => 0, default_value => \"'[]'" },
	pickup_timeout             => { data_type => 'integer',  is_nullable       => 1 },
	run_timeout                => { data_type => 'integer',  is_nullable       => 1 },
	created_by                 => { data_type => 'text',     is_nullable       => 1 },
	source                     => { data_type => 'text',     is_nullable       => 0, default_value => 'cli' },
	source_sha256              => { data_type => 'text',                     is_nullable => 1 },
	sign_until                 => { data_type => 'timestamp with time zone', is_nullable => 1 },
	min_interval               => { data_type => 'integer',                  is_nullable => 0, default_value => 0 },
	signing_salt               => { data_type => 'text',                     is_nullable => 1 },
	signed_payload             => { data_type => 'text',                     is_nullable => 1 },
	signing => { data_type => 'jsonb',                    is_nullable => 0, default_value => \"'[]'" },
	ctime   => { data_type => 'timestamp with time zone', is_nullable => 0, default_value => \'now()' },
	mtime   => { data_type => 'timestamp with time zone', is_nullable => 0, default_value => \'now()' },
);

__PACKAGE__->set_primary_key('id');

__PACKAGE__->add_unique_constraint( templates_name => ['name'] );

__PACKAGE__->json_columns(qw(job_details var_targets cmdb_files signing links));

__PACKAGE__->has_many( crons => 'Monitoring::Sneck::DangerNoodle::Schema::Result::Cron', 'template_id' );
__PACKAGE__->has_many( jobs  => 'Monitoring::Sneck::DangerNoodle::Schema::Result::Job',  'template_id' );

1;
