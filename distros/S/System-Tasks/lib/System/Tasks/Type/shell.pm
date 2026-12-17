package System::Tasks::Type::shell;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;

=head1 NAME

System::Tasks::Type::shell - shell tasks, running a command via /bin/sh

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Runs a command given in the job, see System::Tasks/TASK TYPES.
our $COMMAND = 1;

=head1 SYNOPSIS

    my $result = $tasks->run(
        task       => { id => 4, job_type => 'shell', job_details => { run => 'uptime' } },
        output_dir => '/var/db/tasks/out/4',
    );

=head1 DESCRIPTION

Runs C<run> with C</bin/sh -c> in the task's temp dir. Exiting 0 is ok
and counts as a change, anything else fails it.

The job details are...

- run :: The command. Required, a non-empty string.

- env :: Hash ref of env vars to set.

- files :: Hash ref of file names to base64 contents, written beside it,
see L<System::Tasks/run_command>.

=head1 METHODS

=head2 run

Runs the task, see L<System::Tasks/TASK TYPES>. Dies if C<run> is missing,
not a string, or empty, which L<System::Tasks/run> turns into errored.

=cut

sub run {
	my ( $class, $tasks, $task, $out, $opts ) = @_;

	my $details = $task->{job_details} // {};
	my $command = $details->{run};
	if ( !defined($command) || ref($command) || $command eq '' ) {
		die( 'no "run" given' . "\n" );
	}

	return $tasks->run_command( $task, $out, $opts, sub { return [ '/bin/sh', '-c', $command ] } );
} ## end sub run

1;
