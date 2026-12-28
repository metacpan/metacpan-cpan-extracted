#!perl
# restarts... that the backoff is waited for, grows, and starts over, and that
# one that is waiting can be called off
use 5.006;
use strict;
use warnings;
use Test::More;
use Time::HiRes qw( time );
use POE;
use POE::Wheel::Run::DaemonHelper;

# runs a program till it has exited the passed number of times. returns what
# exit_cb was told each restart would wait, and how long each was in coming
sub restarts_of {
	my ( $exits, %opts ) = @_;

	my ( @said, @waited, $exited_at );
	my $dh = POE::Wheel::Run::DaemonHelper->new(
		status_syslog => 0,
		%opts,
		start_cb => sub {
			if ( defined($exited_at) ) {
				push( @waited, time - $exited_at );
			}
		},
		exit_cb => sub {
			my ( $self, $pid, $exit, $secs ) = @_;
			$exited_at = time;
			push( @said, $secs );
			if ( @said == $exits ) {
				$self->restart_ctl( restart_ctl => 0 );
			}
		},
	);
	$dh->create_session;
	my $started = time;
	POE::Kernel->run;

	return ( \@said, \@waited, time - $exited_at );
} ## end sub restarts_of

my ( $said, $waited, $after ) = restarts_of( 4, program => 'exit 1', initial_delay => 1, max_delay => 3 );
is_deeply( $said, [ 1, 2, 3, 3 ], 'the wait doubles, up to max_delay' );
is( scalar( @{$waited} ), 3, 'it was restarted each time but the last' );
foreach my $number ( 0 .. 2 ) {
	cmp_ok( $waited->[$number], '>=', $said->[$number] - 0.1, 'restart ' . $number . ' was not early' );
	cmp_ok( $waited->[$number], '<',  $said->[$number] + 0.9, 'nor late' );
}
cmp_ok( $after, '<', 2, 'a restart called off from exit_cb does not hold things up' );

( $said, $waited ) = restarts_of( 3, program => 'exit 0', initial_delay => 1, max_delay => 2 );
is_deeply( $said, [ 1, 2, 2 ], 'one that exits cleanly is no different' );

( $said, $waited ) = restarts_of( 3, program => 'sleep 2', initial_delay => 1, max_delay => 9, reset_after => 0 );
is_deeply( $said, [ 1, 1, 1 ], 'it starts over once it has run for longer than reset_after' );

( $said, $waited ) = restarts_of( 3, program => 'exit 1', initial_delay => 0, max_delay => 9 );
is_deeply( $said, [ 0, 1, 2 ], 'a initial_delay of 0 is only for the first' );

# the default, with out waiting for all of it
( $said, $waited ) = restarts_of( 1, program => 'exit 1' );
is_deeply( $said, [2], 'the default is to start at 2' );

# called off from another session, well before it is due
{
	my $starts = 0;
	my $dh     = POE::Wheel::Run::DaemonHelper->new(
		program       => 'exit 1',
		status_syslog => 0,
		initial_delay => 30,
		start_cb      => sub { $starts++; },
	);
	my $left;
	POE::Session->create(
		inline_states => {
			_start => sub { $_[KERNEL]->delay( off => 1 ); },
			off    => sub { $left = $dh->restart_ctl( restart_ctl => 0 ); },
		}
	);
	$dh->create_session;
	my $started = time;
	POE::Kernel->run;
	cmp_ok( time - $started, '<', 10, 'a waiting restart can be called off from any session' );
	is( $starts,          1, 'and it is not started again' );
	is( $dh->restart_ctl, 0, 'restart_ctl being false' );
	is( $left,            0, 'as it returned' );
	$dh->restart_ctl( restart_ctl => 0 );
	pass('nor does setting it once the session is gone hurt');
}

# the program changed between runs
{
	my @lines;
	my $dh = POE::Wheel::Run::DaemonHelper->new(
		program       => [ 'echo', 'one' ],
		status_syslog => 0,
		initial_delay => 1,
		stdout_cb     => sub { push( @lines, $_[1] ); },
		exit_cb       => sub {
			my ($self) = @_;
			$self->program( program => 'echo two' );
			if ( @lines == 2 ) {
				$self->restart_ctl( restart_ctl => 0 );
			}
		},
	);
	is_deeply( $dh->program, [ 'echo', 'one' ], 'program returns what it is' );
	$dh->create_session;
	POE::Kernel->run;
	is_deeply( \@lines, [ 'one', 'two' ], 'one set from exit_cb is what is run next' );
	local $SIG{__WARN__} = sub { };
	ok( !eval { $dh->program( program => {} ); 1 }, 'one that is not a string or array is refused' );
	is( $dh->program, 'echo two', 'and what it was left as it was' );
}

done_testing();
