package System::Tasks::Type::ansible;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use System::Tasks qw(find_in_path utf8_bytes);

=head1 NAME

System::Tasks::Type::ansible - ansible tasks, running a playbook against the local host

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Runs a command given in the job, see System::Tasks/TASK TYPES.
our $COMMAND = 1;

=head1 SYNOPSIS

    my $result = $tasks->run(
        task       => { id => 4, job_type => 'ansible', job_details => { yaml => $playbook } },
        output_dir => '/var/db/tasks/out/4',
    );

=head1 DESCRIPTION

Writes C<yaml> to the task's temp dir as C<ansible.yaml> and runs it with
C<ansible-playbook -i localhost, -c local>, the command being the
C<ansible_playbook> given to L<System::Tasks/new>. Exiting 0 is ok and
counts as a change, anything else fails it. The command not being found
makes the task errored.

The job details are...

- yaml :: The playbook.

- verbose :: If true, C<-v> is added.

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
			my $playbook = find_in_path( $tasks->{ansible_playbook} );
			if ( !defined($playbook) ) {
				die( '"' . $tasks->{ansible_playbook} . '" not found' . "\n" );
			}
			$write->( 'ansible.yaml', utf8_bytes( $details->{yaml} ), oct('0600') );
			my @command = ( $playbook, '-i', 'localhost,', '-c', 'local' );
			push( @command, '-v' ) if $details->{verbose};
			push( @command, 'ansible.yaml' );
			return \@command;
		}
	);
} ## end sub run

1;
