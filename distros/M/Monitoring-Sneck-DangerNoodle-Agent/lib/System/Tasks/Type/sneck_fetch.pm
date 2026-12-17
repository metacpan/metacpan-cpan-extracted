package System::Tasks::Type::sneck_fetch;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English       qw(-no_match_vars);
use File::Slurp   qw(read_file);
use Time::HiRes   qw(time);
use System::Tasks qw(write_output);

=head1 NAME

System::Tasks::Type::sneck_fetch - handing the DangerNoodle server the Sneck results

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Changes nothing, so has nothing to confirm.
our $NO_CONFIRM = 1;

=head1 SYNOPSIS

    my $tasks  = System::Tasks->new( tmp_dir => $tmp_dir, sneck_cache => '/var/cache/sneck.cache' );
    my $result = $tasks->run( task => { id => 4, job_type => 'sneck_fetch' }, output_dir => $output_dir );

=head1 DESCRIPTION

Hands the DangerNoodle server the host's Sneck results by writing the
sneck cache to stdout, as is. The cache is the C<sneck_cache> given to
L<System::Tasks/new>, else C</var/cache/sneck.cache>. It takes no job
details.

It changes nothing on the host to put back, so a C<confirm> window is
refused, making the task errored.

=head1 METHODS

=head2 run

Runs the task, see L<System::Tasks/TASK TYPES>. It fails with exit 1 if
the cache can not be read.

=cut

sub run {
	my ( $class, $tasks, $task, $out, $opts ) = @_;

	my $start_time = time;
	my $cache      = $tasks->{sneck_cache} // '/var/cache/sneck.cache';
	my $data       = read_file( $cache, binmode => ':raw', err_mode => 'quiet' );
	if ( !defined($data) ) {
		write_output( $out, 'stderr', 'failed to open the sneck cache "' . $cache . '": ' . $OS_ERROR . "\n" );
		return { state => 'failed', exit => 1, start_time => $start_time, end_time => time };
	}
	write_output( $out, 'stdout', $data );

	return { state => 'ok', exit => 0, start_time => $start_time, end_time => time };
} ## end sub run

1;
