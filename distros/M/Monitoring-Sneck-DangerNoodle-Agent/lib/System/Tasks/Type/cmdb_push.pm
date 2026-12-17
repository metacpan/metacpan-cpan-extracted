package System::Tasks::Type::cmdb_push;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English       qw(-no_match_vars);
use Time::HiRes   qw(time);
use System::Tasks qw(write_output);

=head1 NAME

System::Tasks::Type::cmdb_push - keeping the CMDB config the DangerNoodle server pushes

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Only stores config for others to use, so has nothing to confirm.
our $NO_CONFIRM = 1;

=head1 SYNOPSIS

    my $tasks = System::Tasks->new(
        tmp_dir    => $tmp_dir,
        cmdb_dir     => '/var/db/dangernoodle_agent/cmdb',
        cmdb_group   => 'wheel',
        cmdb_mode    => '0640',
        cmdb_own_dir => 1,
    );
    my $result = $tasks->run( task => { id => 4, job_id => 2, job_type => 'cmdb_push', job_details => { ... } },
        output_dir => $output_dir );

=head1 DESCRIPTION

Keeps the CMDB config the DangerNoodle server pushes for the host, so
checks and the like on it can read the host's vars, see
L<Monitoring::Sneck::DangerNoodle::Agent::CMDB>. It is stored, or
removed, via L<Monitoring::Sneck::DangerNoodle::Agent::CMDB/store>, in
the C<cmdb_dir> given to L<System::Tasks/new>, with its C<cmdb_group>
and C<cmdb_mode>. C<cmdb_own_dir> is true if the dir is the agent's
own, so its mode and group are kept in step, see C<own_dir> of
L<Monitoring::Sneck::DangerNoodle::Agent::CMDB/store>. What was stored
or removed is written to stdout.

The job details are...

- files :: Hash ref of the CMDB files, such as C<cmdb.json>, to their
base64.

- full_name :: The CMDB system's full name, such as C<www:web:web-01>.

- revision :: The SHA256 of C<cmdb.json>.

- remove :: True if the host no longer has a CMDB system, removing
the files instead.

- dry_run :: If true, nothing is stored or removed. It is checked the
same, and what would be stored or removed is written to stdout.

It changes nothing on the host to put back, so a C<confirm> window is
refused, making the task errored.

=head1 METHODS

=head2 run

Runs the task, see L<System::Tasks/TASK TYPES>. It fails with exit 1 if
there is no C<cmdb_dir>, or storing it dies.

=cut

sub run {
	my ( $class, $tasks, $task, $out, $opts ) = @_;

	my $start_time = time;
	my $stored     = eval {
		die("cmdb_dir is not set, so the CMDB config can not be kept\n") if !defined( $tasks->{cmdb_dir} );
		require Monitoring::Sneck::DangerNoodle::Agent::CMDB;
		my $details = $task->{job_details} // {};
		my $dry_run = 0;
		if ( $details->{dry_run} ) {
			$dry_run = 1;
		}
		my @done = Monitoring::Sneck::DangerNoodle::Agent::CMDB::store(
			dir     => $tasks->{cmdb_dir},
			details => $details,
			job_id  => $task->{job_id},
			group   => $tasks->{cmdb_group},
			mode    => $tasks->{cmdb_mode},
			own_dir => $tasks->{cmdb_own_dir},
			dry_run => $dry_run,
		);
		my $did = 'stored ';
		if ( $details->{remove} ) {
			$did = 'removed ';
		}
		if ($dry_run) {
			$did = 'would have ' . $did;
		}
		write_output( $out, 'stdout', $did . $_ . ' in ' . $tasks->{cmdb_dir} . "\n" ) foreach @done;
		1;
	};
	if ( !$stored ) {
		write_output( $out, 'stderr', $EVAL_ERROR );
		return { state => 'failed', exit => 1, start_time => $start_time, end_time => time };
	}

	return { state => 'ok', exit => 0, start_time => $start_time, end_time => time };
} ## end sub run

1;
