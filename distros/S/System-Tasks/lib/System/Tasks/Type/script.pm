package System::Tasks::Type::script;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use File::Spec;
use System::Tasks qw(utf8_bytes);

=head1 NAME

System::Tasks::Type::script - script tasks, writing a script and running it

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Runs a command given in the job, see System::Tasks/TASK TYPES.
our $COMMAND = 1;

=head1 SYNOPSIS

    my $result = $tasks->run(
        task       => { id => 4, job_type => 'script', job_details => { script => "#!/bin/sh\nuptime\n" } },
        output_dir => '/var/db/tasks/out/4',
    );

=head1 DESCRIPTION

Writes C<script> to the task's temp dir as C<script>, mode 0700, and runs
it, so it needs a C<#!> line. Exiting 0 is ok and counts as a change,
anything else fails it. One that can not be run, such as having no
C<#!> line, makes the task errored.

The job details are...

- script :: The script.

- env :: Hash ref of env vars to set.

- files :: Hash ref of file names to base64 contents, written beside it,
see L<System::Tasks/run_command>.

=head1 METHODS

=head2 run

Runs the task, see L<System::Tasks/TASK TYPES>.

=cut

sub run {
	my ( $class, $tasks, $task, $out, $opts ) = @_;

	my $details = $task->{job_details} // {};

	return $tasks->run_command(
		$task, $out, $opts,
		sub {
			my ( $dir, $write ) = @_;
			$write->( 'script', utf8_bytes( $details->{script} ), oct('0700') );
			return [ File::Spec->catfile( $dir, 'script' ) ];
		}
	);
} ## end sub run

1;
