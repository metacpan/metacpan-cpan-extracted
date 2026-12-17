package System::Tasks::Type::reboot;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use Time::HiRes   qw(time);
use System::Tasks qw(find_in_path write_output);

=head1 NAME

System::Tasks::Type::reboot - reboot tasks, scheduling a reboot

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    my $result = $tasks->run(
        task       => { id => 4, job_type => 'reboot', job_details => { delay => 5 } },
        output_dir => '/var/db/tasks/out/4',
    );

=head1 DESCRIPTION

Runs C<shutdown -r +DELAY> with a message naming the task. It returns
once the reboot is scheduled, so the task can be reported before the
host goes down. Holding off other tasks until then is up to the caller.

The job details are...

- delay :: Minutes, 1 to 1440. Default :: 1

- dry_run :: If true, only says what it would run, after checking the
delay and finding C<shutdown>.

=head1 METHODS

=head2 run

Runs the task, see L<System::Tasks/TASK TYPES>.
Dies if the delay is not
1 to 1440 or C<shutdown> is not found.

=cut

sub run {
	my ( $class, $tasks, $task, $out, $opts ) = @_;

	my $details = $task->{job_details} // {};

	my $delay = $details->{delay} // 1;
	if ( ref($delay) || $delay !~ /\A[0-9]{1,4}\z/ || $delay < 1 || $delay > 1440 ) {
		die( 'reboot delay is not 1 to 1440 minutes' . "\n" );
	}
	my $shutdown = find_in_path('shutdown') // find_in_path('/sbin/shutdown');
	if ( !defined($shutdown) ) {
		die( '"shutdown" not found' . "\n" );
	}
	my @command = ( $shutdown, '-r', '+' . $delay, 'Task ' . $task->{id} );

	if ( $details->{dry_run} ) {
		my $start_time = time;
		write_output( $out, 'stdout', 'dry run, would run ' . join( ' ', @command ) . "\n" );
		return { state => 'ok', exit => 0, start_time => $start_time, end_time => time };
	}

	return $tasks->run_command( $task, $out, $opts, sub { return \@command } );
} ## end sub run

1;
