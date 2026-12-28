#!perl
# what each callback is passed and when, and the PID kept with it
use 5.006;
use strict;
use warnings;
use Test::More;
use POE;
use POE::Wheel::Run::DaemonHelper;

# refused
{
	local $SIG{__WARN__} = sub { };
	foreach my $name ( 'start_cb', 'stdout_cb', 'stderr_cb', 'exit_cb' ) {
		my $made = eval { POE::Wheel::Run::DaemonHelper->new( program => 'true', $name => 'a string' ); };
		ok( !defined($made), $name . ' has to be a code ref' );
		like( $@, qr/ref for $name is "", but should be "CODE"/, 'and it says so' );
	}
}

# each run is the program, and the exit it is to be seen as having had
my @runs = (
	[ [ 'sh', '-c', 'echo out; echo err >&2; exit 3' ], 3 << 8 ],
	[ [ 'sh', '-c', 'echo out; echo err >&2' ],         0 ],
	[ [ 'sh', '-c', 'echo out; echo err >&2; kill -9 $$' ], 9 ],
	[ 'echo out; echo err >&2; exit 2',                 2 << 8 ],
);
my @seen;
foreach my $number ( 0 .. $#runs ) {
	my %saw = ( first => [], lines => [] );
	push( @seen, \%saw );
	my $dh = POE::Wheel::Run::DaemonHelper->new(
		program       => $runs[$number][0],
		restart_ctl   => 0,
		status_syslog => 0,
		start_cb      => sub { my ( $self, @args ) = @_; $saw{start} = [@args]; $saw{pid_at_start} = $self->pid; },
		stdout_cb     => sub { my ( $self, @args ) = @_; push( @{ $saw{lines} }, [ 'out', @args ] ); },
		stderr_cb     => sub { my ( $self, @args ) = @_; push( @{ $saw{lines} }, [ 'err', @args ] ); },
		exit_cb       => sub {
			my ( $self, @args ) = @_;
			$saw{exit}        = [@args];
			$saw{pid_at_exit} = $self->pid;
			$saw{pids}        = [ $self->pids ];
			$saw{killed}      = $self->kill( signal => 0 );
		},
	);
	is( $dh->pid, undef, 'there is no PID before it is started' );
	$dh->create_session;
	ok( $dh->pid, 'and there is after' );
} ## end foreach my $number ( 0 .. $#runs )
POE::Kernel->run;

foreach my $number ( 0 .. $#runs ) {
	my $saw = $seen[$number];
	my $pid = $saw->{start}[0];
	like( $pid, qr/^[0-9]+$/, 'start_cb gets the PID' );
	is( $saw->{pid_at_start}, $pid, 'which is what pid is by then' );
	is_deeply( [ sort { $a->[0] cmp $b->[0] } @{ $saw->{lines} } ], [ [ 'err', 'err' ], [ 'out', 'out' ] ], 'each line goes to the one it is for' );
	is_deeply( $saw->{exit}, [ $pid, $runs[$number][1], undef ], 'exit_cb gets the PID, the exit, and no restart' );
	is( $saw->{pid_at_exit}, undef, 'there is no PID once it has exited' );
	is_deeply( $saw->{pids}, [], 'nor any for pids' );
	is( $saw->{killed}, undef, 'and so nothing for kill to signal' );
}

# with none of them, and with logging, all still works
my @printed;
{
	my $dh = POE::Wheel::Run::DaemonHelper->new( program => 'echo out; echo err >&2; exit 1', restart_ctl => 0, status_syslog => 0 );
	no warnings 'redefine';
	local *POE::Wheel::Run::DaemonHelper::log_message = sub { my ( $self, %opts ) = @_; push( @printed, $opts{status} ); };
	$dh->create_session;
	my $pid = $dh->pid;
	POE::Kernel->run;
	foreach my $wanted ( 'Child pid ' . $pid . ' started', $pid . ' Out: out', $pid . ' Err: err', $pid . ' exited with 256', 'restart_ctl false... not restarting' ) {
		is( scalar( grep { $_ eq $wanted } @printed ), 1, 'logged... ' . $wanted );
	}
}

done_testing();
