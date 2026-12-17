package Monitoring::Sneck::DangerNoodle::Schema::Result::Instance;

use strict;
use warnings;
use English qw(-no_match_vars);
use base 'Monitoring::Sneck::DangerNoodle::Schema::ResultBase';

=head1 NAME

Monitoring::Sneck::DangerNoodle::Schema::Result::Instance - DBIx::Class result class for an agent instance

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Maps the C<instances> table. See L<Monitoring::Sneck::DangerNoodle> for
what it holds.

=head1 COLUMNS

- id

- name

- slug_id

- group_id

- groups

- api_key

- api_key_pending

- api_key_mtime

- hostname

- lastseen

- agent_version

- agent_fatpacked

- agent_build_sha256

- previous_name

- paused

- pause_reason

- paused_until

- job_types

- keyring_job_id

- keyring_not_after

- boot_time :: When it last booted, as its agent sent on a poll. Only
changed when it moves by more than a minute, so clock steps do not count.

- signing_enforced :: Whether its agent enforces signing, as sent on
each poll. Null until an agent has said.

- signing_required :: How many signatures its agent needs, as sent with
signing_enforced.

- host_instance_id :: The instance it runs on, when a host's inventory
lists it as a VM or OSLVM. See WHERE THINGS RUN in
L<Monitoring::Sneck::DangerNoodle::Inventory>.

- host_kind :: The kind of VM or OSLVM it is there, such as C<libvirt>,
C<bhyve>, or C<jail>, or C<ambiguous> when more than one host lists it,
in which case host_instance_id is null.

- host_guest_name :: Its name on the host.

- last_ensure_ok :: When an ensure task last ended ok on it, not a dry
run.

- cmdb_pushed :: The revision of its CMDB config last handed out to it by
a cmdb_push job, or for one whose agent pulls it, the revision its agent
last said it has, see L<Monitoring::Sneck::DangerNoodle::CMDB/CMDB PUSH>.

- cmdb_pull :: True if its agent's last poll said it pulls its CMDB
config, so sync makes no cmdb_push job for it.

- ctime

- mtime

=cut

__PACKAGE__->table('instances');

__PACKAGE__->add_columns(
	id                 => { data_type => 'bigint',                   is_auto_increment => 1, is_nullable => 0 },
	name               => { data_type => 'text',                     is_nullable       => 0 },
	slug_id            => { data_type => 'bigint',                   is_nullable       => 0 },
	group_id           => { data_type => 'bigint',                   is_nullable       => 0 },
	groups             => { data_type => 'bigint[]',                 is_nullable       => 0, default_value => \"'{}'" },
	api_key            => { data_type => 'text',                     is_nullable       => 0 },
	api_key_pending    => { data_type => 'text',                     is_nullable       => 1 },
	api_key_mtime      => { data_type => 'timestamp with time zone', is_nullable => 0, default_value => \'now()' },
	hostname           => { data_type => 'text',                     is_nullable => 1 },
	lastseen           => { data_type => 'timestamp with time zone', is_nullable => 1 },
	agent_version      => { data_type => 'text',                     is_nullable => 1 },
	agent_fatpacked    => { data_type => 'boolean',                  is_nullable => 1 },
	agent_build_sha256 => { data_type => 'text',                     is_nullable => 1 },
	previous_name      => { data_type => 'text',                     is_nullable => 1 },
	paused             => { data_type => 'boolean',                  is_nullable => 0, default_value => \'false' },
	pause_reason       => { data_type => 'text',                     is_nullable => 1 },
	paused_until       => { data_type => 'timestamp with time zone', is_nullable => 1 },
	job_types          => { data_type => 'text[]',                   is_nullable => 1 },
	keyring_job_id     => { data_type => 'bigint',                   is_nullable => 1 },
	keyring_not_after  => { data_type => 'timestamp with time zone', is_nullable => 1 },
	boot_time          => { data_type => 'timestamp with time zone', is_nullable => 1 },
	signing_enforced   => { data_type => 'boolean',                  is_nullable => 1 },
	signing_required   => { data_type => 'integer',                  is_nullable => 1 },
	host_instance_id   => { data_type => 'bigint',                   is_nullable => 1 },
	host_kind          => { data_type => 'text',                     is_nullable => 1 },
	host_guest_name    => { data_type => 'text',                     is_nullable => 1 },
	last_ensure_ok     => { data_type => 'timestamp with time zone', is_nullable => 1 },
	cmdb_pushed        => { data_type => 'text',                     is_nullable => 1 },
	cmdb_pull          => { data_type => 'boolean',                  is_nullable => 0, default_value => \'false' },
	ctime              => { data_type => 'timestamp with time zone', is_nullable => 0, default_value => \'now()' },
	mtime              => { data_type => 'timestamp with time zone', is_nullable => 0, default_value => \'now()' },
);

__PACKAGE__->set_primary_key('id');

__PACKAGE__->add_unique_constraint( instances_name_slug_id_group_id => [ 'name', 'slug_id', 'group_id' ] );
__PACKAGE__->add_unique_constraint( instances_previous_name_key     => ['previous_name'] );

__PACKAGE__->belongs_to( slug  => 'Monitoring::Sneck::DangerNoodle::Schema::Result::Slug',  'slug_id' );
__PACKAGE__->belongs_to( group => 'Monitoring::Sneck::DangerNoodle::Schema::Result::Group', 'group_id' );
__PACKAGE__->has_many( tasks => 'Monitoring::Sneck::DangerNoodle::Schema::Result::Task', 'instance_id' );

1;
