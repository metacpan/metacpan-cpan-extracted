package Monitoring::Sneck::DangerNoodle::Schema::Result::Task;

use strict;
use warnings;
use English qw(-no_match_vars);
use base 'Monitoring::Sneck::DangerNoodle::Schema::ResultBase';

=head1 NAME

Monitoring::Sneck::DangerNoodle::Schema::Result::Task - DBIx::Class result class for a task, the part of a job run on a single instance

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Maps the C<tasks> table. See L<Monitoring::Sneck::DangerNoodle> for
what it holds.

C<step_results> and C<verify_detail> are inflated from JSON to array refs.

=head1 COLUMNS

- id

- job_id

- instance_id

- state

- exit

- stdout_size

- stderr_size

- combined_size

- pickup_time

- start_time

- end_time

- notify_time

- stage

- released_at

- sneckary

- sneckary_detail

- step_results

- rolled_back

- rollback_detail

- changed :: 1 if the task changed something, as the agent says, such as
installing a package or writing a file. Undef if it did not say.

- verify :: For a config task, C<pending>, C<verified>, C<drifted>, or
C<unknown>, see VERIFYING in L<Monitoring::Sneck::DangerNoodle::Jobs>.

- verify_detail :: The drift rows that were not ok.

- verify_time :: When it was verified.

- soak :: For a canary of a job with a soak, C<soaking>, C<passed>,
C<failed>, or C<skipped> when C<job release> went on without it. See
SOAK in L<Monitoring::Sneck::DangerNoodle::Jobs>.

- soak_started :: When its first inventory after the task came, the end
of the window whose changes must hold.

- soak_since :: When its soak clock started, moved on when it restarts.

- soak_detail :: Why it failed or is held.

- soak_rows :: What its task changed that must hold, as a hash of
inventory types to row IDs to the fields and values they must keep.

- parent_task_id :: For a task of a chain link, the task before it on the
same instance, see L<Monitoring::Sneck::DangerNoodle::Jobs/CHAINS>.

- chain_reason :: Why the chain held, canceled, or failed it.

- for_instance_id :: For a task of a delegated chain link, the instance
it acts for; C<instance_id> is the one it runs on. See
L<Monitoring::Sneck::DangerNoodle::Jobs/DELEGATES>.

- ctime

- mtime

=cut

__PACKAGE__->table('tasks');

__PACKAGE__->add_columns(
	id              => { data_type => 'bigint',                   is_auto_increment => 1, is_nullable => 0 },
	job_id          => { data_type => 'bigint',                   is_nullable       => 0 },
	instance_id     => { data_type => 'bigint',                   is_nullable       => 1 },
	state           => { data_type => 'task_state',               is_nullable       => 0, default_value => 'pending' },
	exit            => { data_type => 'integer',                  is_nullable       => 1 },
	stdout_size     => { data_type => 'bigint',                   is_nullable       => 1 },
	stderr_size     => { data_type => 'bigint',                   is_nullable       => 1 },
	combined_size   => { data_type => 'bigint',                   is_nullable       => 1 },
	pickup_time     => { data_type => 'timestamp with time zone', is_nullable       => 1 },
	start_time      => { data_type => 'timestamp with time zone', is_nullable       => 1 },
	end_time        => { data_type => 'timestamp with time zone', is_nullable       => 1 },
	notify_time     => { data_type => 'timestamp with time zone', is_nullable       => 1 },
	stage           => { data_type => 'integer',                  is_nullable       => 0, default_value => 0 },
	released_at     => { data_type => 'timestamp with time zone', is_nullable       => 1, default_value => \'now()' },
	sneckary        => { data_type => 'text',                     is_nullable       => 1 },
	sneckary_detail => { data_type => 'text',                     is_nullable       => 1 },
	step_results    => { data_type => 'jsonb',                    is_nullable       => 1 },
	rolled_back     => { data_type => 'boolean',                  is_nullable       => 1 },
	rollback_detail => { data_type => 'text',                     is_nullable       => 1 },
	changed         => { data_type => 'boolean',                  is_nullable       => 1 },
	verify          => { data_type => 'text',                     is_nullable       => 1 },
	verify_detail   => { data_type => 'jsonb',                    is_nullable       => 1 },
	verify_time     => { data_type => 'timestamp with time zone', is_nullable       => 1 },
	soak            => { data_type => 'text',                     is_nullable       => 1 },
	soak_started    => { data_type => 'timestamp with time zone', is_nullable       => 1 },
	soak_since      => { data_type => 'timestamp with time zone', is_nullable       => 1 },
	soak_detail     => { data_type => 'text',                     is_nullable       => 1 },
	soak_rows       => { data_type => 'jsonb',                    is_nullable       => 1 },
	parent_task_id  => { data_type => 'bigint',                   is_nullable       => 1 },
	chain_reason    => { data_type => 'text',                     is_nullable       => 1 },
	for_instance_id => { data_type => 'bigint',                   is_nullable       => 1 },
	ctime           => { data_type => 'timestamp with time zone', is_nullable       => 0, default_value => \'now()' },
	mtime           => { data_type => 'timestamp with time zone', is_nullable       => 0, default_value => \'now()' },
);

__PACKAGE__->set_primary_key('id');

__PACKAGE__->json_columns(qw(step_results verify_detail soak_rows));

__PACKAGE__->add_unique_constraint(
	tasks_job_id_instance_id_for_instance_id => [ 'job_id', 'instance_id', 'for_instance_id' ] );

__PACKAGE__->belongs_to( job => 'Monitoring::Sneck::DangerNoodle::Schema::Result::Job', 'job_id' );
__PACKAGE__->belongs_to(
	instance => 'Monitoring::Sneck::DangerNoodle::Schema::Result::Instance',
	'instance_id', { join_type => 'left' }
);
__PACKAGE__->belongs_to(
	for_instance => 'Monitoring::Sneck::DangerNoodle::Schema::Result::Instance',
	'for_instance_id', { join_type => 'left' }
);
__PACKAGE__->belongs_to(
	parent_task => 'Monitoring::Sneck::DangerNoodle::Schema::Result::Task',
	'parent_task_id', { join_type => 'left' }
);

1;
