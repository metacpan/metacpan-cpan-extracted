package System::Tasks::Type::api_key_update;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English       qw(-no_match_vars);
use Time::HiRes   qw(time);
use System::Tasks qw(write_output);

=head1 NAME

System::Tasks::Type::api_key_update - rotating the DangerNoodle agent's API key

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Changes nothing on the host, so has nothing to confirm.
our $NO_CONFIRM = 1;

=head1 SYNOPSIS

    my $result = $tasks->run( task => { id => 4, job_type => 'api_key_update' }, output_dir => $output_dir );
    # { state => 'ok', exit => 0, new_api_key => '9f86d0...', ... }

=head1 DESCRIPTION

Rotates the agent's API key. It makes a new key, which is returned in
the result as C<new_api_key>, not written to the output.
L<Monitoring::Sneck::DangerNoodle::Agent> saves it and switches to it
once the server has it. It takes no job details.

It changes nothing on the host to put back, so a C<confirm> window is
refused, making the task errored.

=head1 METHODS

=head2 run

Runs the task, see L<System::Tasks/TASK TYPES>. Its result also has
C<new_api_key>, from L</generate_key>. It fails with exit 1 if no key
could be made.

=cut

sub run {
	my ( $class, $tasks, $task, $out, $opts ) = @_;

	my $start_time = time;
	my $key        = eval { generate_key() };
	if ( !defined($key) ) {
		write_output( $out, 'stderr', $EVAL_ERROR );
		return { state => 'failed', exit => 1, start_time => $start_time, end_time => time };
	}
	write_output( $out, 'stdout', "new API key generated\n" );

	return { state => 'ok', exit => 0, new_api_key => $key, start_time => $start_time, end_time => time };
} ## end sub run

=head1 FUNCTIONS

=head2 generate_key

Returns a new random key, 64 hex characters read from C</dev/urandom>.
Dies if it can not be read.

    my $key = System::Tasks::Type::api_key_update::generate_key();

=cut

sub generate_key {
	open( my $fh, '<:raw', '/dev/urandom' ) or die( 'failed to open /dev/urandom: ' . $OS_ERROR );
	my $bytes = '';
	while ( length($bytes) < 32 ) {
		my $chunk;
		my $read = read( $fh, $chunk, 32 - length($bytes) );
		if ( !$read ) {
			my $why = $OS_ERROR;
			if ( !$why ) {
				$why = 'EOF';
			}
			die( 'failed to read /dev/urandom: ' . $why );
		}
		$bytes .= $chunk;
	} ## end while ( length($bytes) < 32 )
	close($fh);

	return unpack( 'H*', $bytes );
} ## end sub generate_key

1;
