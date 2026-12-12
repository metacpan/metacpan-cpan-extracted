use strict;
use warnings;

use Test::More;
use File::Temp qw(tempdir);
use File::Spec;
use Time::HiRes ();

use Developer::Dashboard::GoRoutine qw(spawn wait_process process_exited terminate_process);

# Issue 291: on Windows, when a short-lived command sharing a
# connection ends, the serving routine's finalise of that
# command can block for seconds, and while it blocks the same
# routine cannot fan out the surviving subscription's ticks.
# The finalise lives in _tick_command, inside the serving
# slice: once process_exited has read true and the confirm
# window has passed, the slice calls wait_process - the
# blocking wait - inline, before it detaches subscribers and
# deletes the producer. On POSIX the gate makes that harmless:
# a child process_exited reads as exited is a zombie, and the
# wait returns at once. The Windows exposure is that
# exit-confirmation and waitability can diverge there, and the
# slice's promptness rests entirely on the platform keeping
# the POSIX promise.
#
# This pin stages exactly that divergence on the leg, through
# the product's own seam. A fabricated command producer stands
# at the finalise step - exit first seen three seconds ago, no
# output growth, an empty send queue - and its recorded pid is
# a live sleeper that will not exit, while the WebSocket
# module's imported process_exited is localised to report the
# pid as exited. The tick is driven in a spawned child, which
# leaves a marker file when the tick returns; the parent
# allows a deadline for the marker to land. Before the fix
# the tick blocks in the inline wait and no marker lands -
# the pin is red without the file hanging. Two controls keep
# the staging honest: with no localisation the tick returns at
# once (the producer reads as still running), and with a
# genuinely exited child the finalise completes at once (the
# zombie wait returns immediately). What the pin proves is
# structural - the serving slice holds a blocking wait
# reachable whenever exit-confirmation and waitability
# diverge. The Windows native wait itself is proven on the
# Windows machine, by the flow test there (t/1061).

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };

sub _write_file {
    my ( $path, $content ) = @_;
    open my $fh, '>', $path or die "Unable to write $path: $!";
    print {$fh} $content;
    close $fh or die "Unable to close $path: $!";
    return;
}

sub _slurp {
    my ($path) = @_;
    return undef if !-f $path;
    open my $fh, '<', $path or return undef;
    local $/;
    my $content = <$fh>;
    close $fh;
    return $content;
}

sub _wait_until {
    my ( $seconds, $cond ) = @_;
    my $deadline = Time::HiRes::time() + $seconds;
    while ( Time::HiRes::time() < $deadline ) {
        return 1 if $cond->();
        Time::HiRes::sleep(0.05);
    }
    return $cond->() ? 1 : 0;
}

my $dir = tempdir( CLEANUP => 1 );

my $sleeper = File::Spec->catfile( $dir, 'sleeper.pl' );
_write_file( $sleeper,
    "use strict;\nuse warnings;\nsleep 60;\n" );

# The child path: one staged tick per process, in the mode the
# D2_1103_CHILD environment names. The child spawns its own
# sleeper - wait_process can only wait on the caller's own
# children, so the sleeper must belong to the process that
# runs the tick - fabricates the producer around it, runs the
# tick, and records the outcome in the marker file. If the
# tick blocks, no marker is written and the parent's cleanup
# kills both processes by the pid files the child leaves
# before the tick.
if ( my $mode = $ENV{D2_1103_CHILD} ) {
    my $cdir = $ENV{D2_1103_DIR} or exit 2;
    exit 2 if !$LOADED;
    my $out_file = File::Spec->catfile( $cdir, "out-$mode.txt" );
    _write_file( $out_file, '' );
    my $pid = spawn( [ $^X, $sleeper ], {} );
    exit 2 if !$pid;
    _write_file( File::Spec->catfile( $cdir, "sleeper-$mode.pid" ), "$pid\n" );
    # The sleeper is this child's own, and every exit path of
    # the child owes it a death: a tick that returns (the
    # post-fix diverged shape above all) otherwise leaves the
    # sleeper orphaned to init for the rest of its sleep,
    # standing in a fixture home the parent has already
    # cleaned away. The END below fires on any normal or die
    # exit; the one exit it cannot cover, a SIGKILL of the
    # child, is the parent's pid-file cleanup's case.
    my $sleeper_pid = $pid;
    END {
        if ($sleeper_pid) {
            terminate_process($sleeper_pid);
            eval { wait_process($sleeper_pid) };
        }
    }
    if ( $mode eq 'zombie' ) {
        terminate_process($pid);
        my $gone = _wait_until( 5, sub { process_exited($pid) } );
        exit 2 if !$gone;
    }
    my $seen = Time::HiRes::time() - 3;
    my $producer = {
        kind            => 'cmd',
        name            => 'short.cmd',
        command         => 'short',
        identity        => 'ws:cmd@short',
        pid             => $pid,
        file            => $out_file,
        offset          => 0,
        partial         => '',
        subscribers     => {},
        last_empty_at   => undef,
        terminating_at  => undef,
        killed          => 0,
        exit_seen_at    => $seen,
        output_moved_at => $seen,
        escape_warned   => 0,
        read_failed     => 0,
        content_observed => 0,
        internal_status => undef,
        in_fifo         => undef,
        in_keeper       => undef,
        in_fh           => undef,
        in_pipe_pid     => undef,
        in_queue        => '',
    };
    my $state = { producers => { $producer->{identity} => $producer }, dirty => 0 };
    my $cfg   = { idle_seconds => 30 };
    my $started = Time::HiRes::time();
    if ( $mode eq 'diverged' ) {
        no warnings 'redefine';
        local *Developer::Dashboard::WebSocket::process_exited = sub { 1 };
        Developer::Dashboard::WebSocket::_tick_command( $cfg, $state, $producer );
    }
    else {
        Developer::Dashboard::WebSocket::_tick_command( $cfg, $state, $producer );
    }
    my $elapsed = Time::HiRes::time() - $started;
    my $gone = !exists $state->{producers}{ $producer->{identity} } ? 1 : 0;
    _write_file( File::Spec->catfile( $cdir, "marker-$mode.txt" ),
        sprintf( "returned elapsed=%.3f producer_gone=%d\n", $elapsed, $gone ) );
    if ( $mode eq 'honest' ) {
        terminate_process($pid);
        eval { wait_process($pid) };
    }
    exit 0;
}

ok( $LOADED, 'premise: the WebSocket module loads' )
  or BAIL_OUT 'the module under test did not load';

for my $mode (qw(diverged honest zombie)) {
    my $child = spawn(
        [ $^X, File::Spec->catfile( 't', '1103-websocket-reap-stall.t' ) ],
        { env => { D2_1103_CHILD => $mode, D2_1103_DIR => $dir } } );
    ok( $child, "$mode: the staged tick child spawns (premise)" );
    my $marker = File::Spec->catfile( $dir, "marker-$mode.txt" );
    my $landed = _wait_until( 3, sub { -f $marker } );
    if ( $mode eq 'diverged' ) {
        ok( $landed,
            'diverged: the finalise tick returns within the deadline when exit-confirmation and waitability diverge' );
        my $content = $landed ? _slurp($marker) : undef;
        ok( $content && $content =~ /producer_gone=1/,
            'diverged: the finalise completes - the producer is deleted' )
          or diag 'marker: ' . ( defined $content ? $content : 'absent' );
    }
    elsif ( $mode eq 'honest' ) {
        my $content = $landed ? _slurp($marker) : undef;
        ok( $landed && $content && $content =~ /producer_gone=0/,
            'honest: with the producer reading as still running, the tick returns at once and finalises nothing (control)' )
          or diag 'marker: ' . ( defined $content ? $content : 'absent' );
    }
    else {
        my $content = $landed ? _slurp($marker) : undef;
        ok( $landed && $content && $content =~ /producer_gone=1/,
            'zombie: a genuinely exited child finalises at once - the wait returns immediately (control)' )
          or diag 'marker: ' . ( defined $content ? $content : 'absent' );
    }
    if ( !$landed ) {
        # The tick is blocked in the child: kill the child and
        # its sleeper by pid, and collect the child.
        my $spid = _slurp( File::Spec->catfile( $dir, "sleeper-$mode.pid" ) );
        if ( defined $spid ) {
            chomp $spid;
            kill 'KILL', $spid if $spid =~ /^\d+$/;
        }
        kill 'KILL', $child;
        eval { wait_process($child) };
    }
    else {
        eval { wait_process($child) };
    }
}

done_testing();

__END__

=head1 NAME

t/1103-websocket-reap-stall.t - an ended command's reap must not stall the serving routine

=head1 PURPOSE

Pin issue 291: the finalise of an ended command producer,
which runs inside the serving slice, must not be able to
block that slice for seconds when the platform's
exit-confirmation and the wait's promptness diverge.

=head1 WHY IT EXISTS

On Windows, a short-lived command sharing a connection
ended, its refusal was delivered correctly, and the other
subscription's ticks then stopped for several seconds: the
reap of the ended command blocked the serving routine that
also fans out the ticks. The finalise calls the blocking
wait_process inline in the slice, gated only by
process_exited and a confirm window. On POSIX that gate is
enough, because an exited child is a zombie and the wait
returns at once; the pin stages the divergence the Windows
path presents, through the module's own imported seam, and
requires the tick to return within a deadline regardless.

=head1 WHEN TO USE

Run it whenever the producer finalise path in the WebSocket
serving routine changes, and as part of the websocket
neighbour set.

=head1 HOW TO USE

Run it with prove from the repository root, like the rest
of the websocket set: prove -Ilib t/1103-websocket-reap-stall.t

=head1 WHAT USES IT

Nothing in the product uses this file; it is a test. The
flow-level property it supports is pinned at the surface by
t/1061's send-after-end scenario, whose Windows machine
runs are the platform-side criterion for the same ticket.

=head1 EXAMPLES

A fabricated producer whose recorded pid is a live sleeper,
with process_exited localised to report it exited, is
finalised in a spawned child: the child leaves its marker
only when the tick returns, so a blocked tick shows as a
missing marker rather than a hung file.

=cut
