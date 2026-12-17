package Monitoring::Sneck::DangerNoodle::App::Command::task;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Monitoring::Sneck::DangerNoodle::App -command;
use JSON         ();
use MIME::Base64 qw(decode_base64);

=head1 NAME

Monitoring::Sneck::DangerNoodle::App::Command::task - list and show tasks

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    dangernoodle task list [--state <state>] [--failed] [--job <id>] [-t <type>]
        [--since <time|age>] [--until <time|age>]
        [-s <slug>] [-g <group>] [-i <instance>] [-O <os>] [-R <os release>] [-K <kernel>] [--var <name=pattern>] [--iwhere <type=filter>] [-A <agent version>] [-V <virtualization>]
        [--offline|--online] [--not-seen <age>] [--paused|--not-paused] [--needs-reboot|--no-needs-reboot] [--cmdb|--no-cmdb]
        [--limit <count>] [--offset <count>]
    dangernoodle task show <id>
    dangernoodle task history <id>
    dangernoodle task output <id> [--which <stdout|stderr|combined>] [-F]

=head1 DESCRIPTION

A task is one instance's part of a job. These are also under C<job>, as
C<job task-show>, C<job task-history>, and C<job output>.

=head1 LIST

list shows tasks across every job, newest first, 50 by default. Only
tasks on instances the ACL lets you list jobs for are shown. Every
filter given must match.

- --state :: Task states, more than once or comma separated. One of
pending, picked_up, ok, failed, errored, canceled, pickup_timed_out,
run_timed_out, lost, or no_reboot.

- --failed :: Tasks that failed, errored, timed out, were lost, or never
saw the reboot their chain link waited for.

- --job, -t :: Tasks of that job ID, or of jobs of that type.

- --since, --until :: Created at or after, or at or before, a time such
as C<2026-10-01> or an age such as C<7d>, a plain number being seconds.

- -s, -g, -i, -O, -R, -K, --var, --iwhere, -A, -V, --offline, --online,
--not-seen, --paused, --not-paused, --needs-reboot, --no-needs-reboot,
--cmdb, --no-cmdb ::
Tasks on a matching instance. The instance filter is the same as for
C<instance list>.

- --limit, --offset :: How many to show, and how many to skip first, for
paging.

    dangernoodle task list --failed --since 1d -g web
    dangernoodle task list -i web-01 --limit 20
    dangernoodle task list --state picked_up

=head1 SHOW

show shows one task, along with the name, type, and state of its job,
how long it waited to be picked up after being released, and how long it
ran.

    dangernoodle task show 1337

=head1 HISTORY

history shows every change to a task and who made it.

    dangernoodle task history 1337

=head1 OUTPUT

output prints a task's output. --which picks stdout, stderr, or
combined, the last being both interleaved in the order they were
written.

-F follows the output while the task runs, like C<tail -f>, and exits
once the task is done. Output only shows up as it runs if the job was
created with --stream and the agent allows it, otherwise it all shows
up when the task finishes. See L<Monitoring::Sneck::DangerNoodle::Web>.

    dangernoodle task output 1337 --which stderr
    dangernoodle task output 1337 -F

=cut

sub abstract { return 'list and show tasks' }

sub usage_desc { return '%c task <list|show|history|output> [id] %o' }

sub opt_spec {
	my ($class) = @_;

	return (
		[ 'state=s@', 'task states, for list' ],
		[ 'failed',   'only tasks that did not succeed, for list' ],
		[ 'job=i',    'job ID, for list' ],
		[ 'type|t=s', 'job type, for list' ],
		[ 'since=s',  'created at or after this time or age, for list' ],
		[ 'until=s',  'created at or before this time or age, for list' ],
		[ 'limit=i',  'max tasks to list, default 50, for list' ],
		[ 'offset=i', 'tasks to skip, for list' ],
		$class->filter_opt_spec(', for list'),
		[ 'which=s',  'stdout, stderr, or combined, for output, default combined' ],
		[ 'follow|F', 'keep printing output as it arrives until the task is done, for output' ],
	);
} ## end sub opt_spec

sub actions {
	return {
		list    => 'action_list',
		show    => 'action_show',
		history => 'action_history',
		output  => 'action_output',
	};
}

# See option_actions in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_actions {
	my ($self) = @_;

	my %option_actions = (
		which  => ['output'],
		follow => ['output'],
	);
	foreach my $option ( $self->filter_options, qw(state failed job type since until limit offset) ) {
		$option_actions{$option} = ['list'];
	}

	return \%option_actions;
} ## end sub option_actions

# See option_values in Monitoring::Sneck::DangerNoodle::App::Command. The
# states are those of the task_state enum. --type completes the job types
# via option_names.
sub option_values {
	return {
		state => [
			'pending', 'picked_up', 'ok',               'failed',
			'errored', 'canceled',  'pickup_timed_out', 'run_timed_out',
			'lost',    'no_reboot'
		],
		which => [ 'stdout', 'stderr', 'combined' ],
	};
} ## end sub option_values

# See option_names in Monitoring::Sneck::DangerNoodle::App::Command.
sub option_names {
	my ($self) = @_;

	return { %{ $self->SUPER::option_names }, job => 'job' };
}

# See arg_names in Monitoring::Sneck::DangerNoodle::App::Command.
sub arg_names {
	return {
		show    => 'task',
		history => 'task',
		output  => 'task',
	};
}

sub action_list {
	my ( $self, $opt ) = @_;

	my %args = %{ $self->instance_filter($opt) };
	foreach my $pair ( [ job => 'job_id' ], [ type => 'job_type' ], [ limit => 'limit' ], [ offset => 'offset' ] ) {
		my ( $option_name, $arg_name ) = @{$pair};
		$args{$arg_name} = $opt->{$option_name} if defined( $opt->{$option_name} );
	}
	$args{states} = $self->split_list( $opt->{state} )    if defined( $opt->{state} );
	$args{failed} = JSON::true()                          if $opt->{failed};
	$args{since}  = $self->time_from_age( $opt->{since} ) if defined( $opt->{since} );
	$args{until}  = $self->time_from_age( $opt->{until} ) if defined( $opt->{until} );

	my $result = $self->call( 'task.list', \%args );
	my @rows;
	foreach my $task ( @{ $result->{rows} } ) {
		my %row = %{$task};
		$row{job_name} = $task->{job}{name};
		$row{job_type} = $task->{job}{job_type};
		$row{stage}    = $self->stage_label( $task->{job}, $task->{stage} );
		$row{ran}      = $self->format_age( $task->{ran} );
		push( @rows, \%row );
	}

	$self->print_table(
		columns => [
			'id',    'job_id', 'job_name',    'job_type', 'full_name',  'stage',
			'state', 'exit',   'rolled_back', 'ran',      'start_time', 'end_time'
		],
		rows => \@rows,
		raw  => $result->{rows},
	);

	return;
} ## end sub action_list

sub action_show {
	my ( $self, $opt, $id ) = @_;

	my $result = $self->call( 'task.show', { id => $self->need_arg( $id, 'task ID' ) } );
	if ( $self->json_mode ) {
		$self->print_json($result);
		return;
	}

	my $task      = $result->{row};
	my $job       = $result->{job};
	my $job_state = $job->{state};
	if ( $job->{halted} ) {
		$job_state = $job_state . ' halted';
	}
	# Steps are shown as a table of their own.
	my %shown = %{$task};
	delete( $shown{step_results} );
	$self->print_row(
		row => {
			%shown,
			stage     => $self->stage_label( $job, $task->{stage} ),
			job_name  => $job->{name},
			job_type  => $job->{job_type},
			job_state => $job_state,
			waited    => $self->format_age( $task->{waited} ),
			ran       => $self->format_age( $task->{ran} ),
		},
		order => [
			'id',          'job_id',          'job_name',      'job_type',
			'job_state',   'full_name',       'instance_id',   'stage',
			'state',       'exit',            'sneckary',      'sneckary_detail',
			'changed', 'rolled_back', 'rollback_detail', 'verify', 'verify_time',
			'stdout_size', 'stderr_size',     'combined_size', 'released_at',
			'pickup_time', 'start_time',      'end_time',      'notify_time',
			'waited',      'ran',             'ctime',         'mtime',
		],
	);

	# How each step of a multi or ensure task went.
	if ( ref( $task->{step_results} ) eq 'ARRAY' && defined( $task->{step_results}[0] ) ) {
		print "\n";
		my @rows;
		foreach my $step ( @{ $task->{step_results} } ) {
			my $changed = 'no';
			if ( $step->{changed} ) {
				$changed = 'yes';
			}
			my $ran;
			if ( defined( $step->{start_time} ) && defined( $step->{end_time} ) ) {
				$ran = $self->format_age( int( $step->{end_time} - $step->{start_time} ) );
			}
			push( @rows, { %{$step}, changed => $changed, ran => $ran } );
		} ## end foreach my $step ( @{ $task->{step_results} } )
		$self->print_table(
			columns => [ 'name', 'job_type', 'state', 'exit', 'changed', 'ran', 'why' ],
			rows    => \@rows,
		);
	} ## end if ( ref( $task->{step_results} ) eq 'ARRAY'...)

	return;
} ## end sub action_show

sub action_history {
	my ( $self, $opt, $id ) = @_;

	$self->print_history( $self->call( 'task.history', { id => $self->need_arg( $id, 'task ID' ) } ) );

	return;
}

sub action_output {
	my ( $self, $opt, $id ) = @_;

	my %args = (
		id     => $self->need_arg( $id, 'task ID' ),
		stream => $opt->{which} // 'combined',
	);

	if ( !$opt->{follow} ) {
		my $result = $self->call( 'task.output', \%args );
		if ( $self->json_mode ) {
			$self->print_json($result);
			return;
		}
		binmode( STDOUT, ':raw' );
		print decode_base64( $result->{data} );
		return;
	} ## end if ( !$opt->{follow} )

	# Ask for new bytes once a second until the task is done and all of
	# its output has been printed.
	binmode( STDOUT, ':raw' );
	local $OUTPUT_AUTOFLUSH = 1;
	my $offset = 0;
	while (1) {
		my $result = $self->call( 'task.output', { %args, offset => $offset, length => 1048576 } );
		my $data   = decode_base64( $result->{data} );
		print $data;
		$offset += length($data);
		# The upload when it finishes may replace streamed output that was
		# short of what it ended up being.
		if ( $result->{size} < $offset ) {
			$offset = $result->{size};
		}
		if ( $result->{done} && $offset >= $result->{size} ) {
			last;
		}
		sleep(1) if length($data) == 0;
	} ## end while (1)

	return;
} ## end sub action_output

1;
