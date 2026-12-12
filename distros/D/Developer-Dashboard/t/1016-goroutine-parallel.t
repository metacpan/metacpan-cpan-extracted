use strict;
use warnings;

use FindBin;
use File::Spec;

# Load the fresh checkout lib first, ahead of the node's blib build,
# so this process runs the tip's Perl modules. Same pattern as t/05.
use lib File::Spec->catdir( $FindBin::Bin, '..', 'lib' );

use File::Temp qw(tempdir);
use Test::More;
use Config ();
plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};
use Time::HiRes qw(time sleep);

use Developer::Dashboard;

# R590 pin, amended (Michael's ruling, 4 Dec 2026): go() MUST be
# parallel. The pin is written against the GoRoutine specification
# (G1 to G8 plus the addendum lists C1 to C7, X1 to X3, W1 to W3 and
# H1 to H3, saved with the ruling), requirement by requirement, and
# every test names the requirement it pins:
#   G1 launch returns immediately
#   G2 independent progress
#   G3 blocking isolation (the defining guarantee)
#   G4 concurrency in time (Michael's exact case)
#   G5 parallelism where the machine allows (coarse - see its block)
#   G6 cheap (smoke form - see its block)
#   G7 channels synchronise the two sides
#   G8 wait_all collects all, imposes no order, returns neither
#      early nor late
#   C1 to C7 the channel semantics, re-pinned by R626 to Michael's
#      named-channel contract: channel(send => 'name', value) and
#      my $v = channel(receive => 'name'), a channel existing by
#      its name when first used, nothing passed or captured. C2
#      (the handover) and C4 (send order) are pinned in that shape
#      below; C1 and C3 are pinned to the slot verb of Michael's
#      buffer ruling (channel(slot => 'name', number), dynamic,
#      never negative); C5, C6 and C7 (close) are pinned to
#      Michael's close ruling (R643): channel(close => 'name'),
#      Go shape - drain then undef, send on closed dies, a second
#      close dies.
#   X1 to X4 choose (the specification's select requirements, the
#      function named choose by Michael's ruling), on the confirmed
#      shape (descriptors, into, default, exported like go)
#   W1 to W3 the wait mechanism (W2 is pinned by the G4 block);
#      W4 to W6 pin Michael's waiting ruling (R629): go returns
#      nothing waitable, one routine is waited on by its channel,
#      a set is waited on by the named waitgroup counter
#   K the context contract (R630, specification section 5D):
#      named contexts carrying cancellation, deadlines and values
#      down a derivation chain, cancellation cooperative
#   H1 and H3 RETIRED by R626: share is eliminated entirely by
#      Michael's ruling, so the shared-variable pins are superseded
#      and remain below as trace comments only (H2 went with them,
#      unruled, as part of the same elimination).
# The R589 classification established that the current engine
# dispatches the callbacks one at a time on the main thread, so
# G2, G3, G4 and G5 fail on it, every X test fails because no
# choose exists yet, and the re-pinned C2 value assertion and C4
# fail because the named channel API does not exist yet; the rest
# pin behaviour the design must preserve.
#
# Callbacks record observations to files (numbers, drawn sleeps,
# timestamps) instead of printing: prints from parallel workers
# would interleave into the TAP stream and could not be asserted
# on. Files are observable under any mechanism the fix chooses.

my $dir = tempdir( CLEANUP => 1 );
my $seq = 0;

sub _record {
    my ( $name, $text ) = @_;
    my $path = File::Spec->catfile( $dir, $name );
    open my $fh, '>', $path or die "cannot record $name: $!";
    print {$fh} $text;
    close $fh;
    return;
}

sub _read_record {
    my ($name) = @_;
    my $path = File::Spec->catfile( $dir, $name );
    return undef unless -e $path;
    open my $fh, '<', $path or die "cannot read $name: $!";
    my $text = do { local $/; <$fh> };
    close $fh;
    return $text;
}

# A sub-second beat that really lasts: stock sleep truncates
# fractional arguments to whole seconds on this Perl (the R594
# measurement), in the main process as much as in a callback, so
# the beats in the channel blocks spin on the HiRes clock instead.
sub _spin {
    my ($seconds) = @_;
    my $until = time() + $seconds;
    my $x     = 0;
    while ( time() < $until ) {
        $x += sqrt($_) foreach 1 .. 2000;
    }
    return $x;
}

# --- G1: launch returns immediately --------------------------------
# Five routines whose bodies each sleep a full second: the launches
# themselves must come back in a small fraction of that.
{
    my $launch_start = time();
    foreach my $i ( 1 .. 5 ) {
        go sub {
            sleep 1;
            _record( "g1-$i.txt", 'done' );
            exit;
        };
    }
    my $launch_elapsed = time() - $launch_start;
    cmp_ok( $launch_elapsed, '<', 0.5,
        'G1: go returns immediately, without running the callback' );
    wait_all;
}

# --- G2: independent progress --------------------------------------
# A long routine, a progress routine marking six times, and a short
# routine, launched in that order. Under independent progress the
# short routine finishes and every progress mark lands before the
# long routine finishes.
{
    my $t0 = time();
    go sub {
        sleep 1.6;
        _record( 'g2-long.txt', sprintf( '%.3f', time() - $t0 ) );
        exit;
    };
    go sub {
        my $marks = '';
        foreach my $k ( 1 .. 6 ) {
            sleep 0.15;
            $marks .= sprintf( "%.3f\n", time() - $t0 );
        }
        _record( 'g2-progress.txt', $marks );
        exit;
    };
    go sub {
        sleep 0.3;
        _record( 'g2-short.txt', sprintf( '%.3f', time() - $t0 ) );
        exit;
    };
    wait_all;
    my $long_at  = _read_record('g2-long.txt');
    my $short_at = _read_record('g2-short.txt');
    my @marks    = split /\n/, _read_record('g2-progress.txt');
    cmp_ok( $short_at, '<', $long_at,
        'G2: a short routine finishes before an earlier long one' );
    cmp_ok( $marks[-1], '<', $long_at,
        'G2: progress marks all land before the long routine finishes' );
}

# --- G3: blocking isolation ----------------------------------------
# Routine A blocks in a 3 second sleep; routine B sleeps 0.2. B must
# finish on its own timescale, not after A. Sleep is the blocking
# call on purpose: a channel wait yields by design on the current
# engine, so it could not show the failure the specification names.
{
    my $t0 = time();
    go sub {
        sleep 3;
        _record( 'g3-a.txt', sprintf( '%.3f', time() - $t0 ) );
        exit;
    };
    go sub {
        sleep 0.2;
        _record( 'g3-b.txt', sprintf( '%.3f', time() - $t0 ) );
        exit;
    };
    wait_all;
    my $a_at = _read_record('g3-a.txt');
    my $b_at = _read_record('g3-b.txt');
    cmp_ok( $b_at, '<', 1.0,
        'G3: a routine blocked in sleep does not stall the others' );
    cmp_ok( $b_at, '<', $a_at,
        'G3: the unblocked routine finishes first' );
}

# --- G4: concurrency in time (Michael's exact case) ----------------
# Ten go callbacks, each sleeping a random time up to 2 seconds and
# reporting its number, then wait_all - with each completion
# recorded to a file, as the header explains.
my ( $g4_elapsed, $g4_max_slept, @g4_records );
{
    my $started = time();
    foreach my $i ( 1 .. 10 ) {
        go sub {
            # The sleep is MEASURED inside the callback and the
            # measurement is what gets recorded (R594): stock sleep
            # in this product truncates to whole seconds, so the
            # drawn fraction is not the sleep that happens, and
            # asserting order against the draw counts violations no
            # parallel mechanism could avoid. The draw stays
            # Michael's (rand 2); the assertions judge the measured
            # sleep, which is what governed the completion.
            my $drawn = rand 2;
            my $s0    = time();
            sleep $drawn;
            my $measured = time() - $s0;
            _record( "g4-$i.txt",
                "$measured " . sprintf( '%.3f', time() - $started ) );
            exit;
        };
    }
    wait_all;
    $g4_elapsed = time() - $started;
    foreach my $i ( 1 .. 10 ) {
        my ( $slept, $finished ) = split /\s+/, _read_record("g4-$i.txt");
        push @g4_records,
            { i => $i, slept => $slept + 0, finished => $finished + 0 };
    }
    $g4_max_slept = 0;
    my $sum_slept = 0;
    foreach my $rec (@g4_records) {
        $sum_slept += $rec->{slept};
        $g4_max_slept = $rec->{slept} if $rec->{slept} > $g4_max_slept;
    }

    # The wall clock is bounded by the longest single measured
    # sleep plus scheduling slack - never by the sum. The 2.5 second
    # slack is for worker startup on a slow leg; a serial dispatch
    # lands far outside this bound.
    cmp_ok( $g4_elapsed, '<=', $g4_max_slept + 2.5,
        "G4: elapsed $g4_elapsed tracks the longest measured sleep $g4_max_slept, not the sum $sum_slept"
    );

    # Completion order follows the sleeps: sorted by finish time,
    # the measured sleeps are non-decreasing, up to a 0.35 second
    # tolerance for scheduling jitter between close sleeps.
    my @by_finish = sort { $a->{finished} <=> $b->{finished} } @g4_records;
    my $order_violations = 0;
    foreach my $k ( 1 .. $#by_finish ) {
        $order_violations++
            if $by_finish[$k]{slept} < $by_finish[ $k - 1 ]{slept} - 0.35;
    }
    is( $order_violations, 0,
        'G4: completion order follows the sleeps, not the launch order' );

    # The serial engine always completes in launch order. When the
    # draws in launch order contain an inversion beyond the
    # tolerance, the completion order must not be the launch order.
    my @launch_sleeps = map { $_->{slept} } @g4_records;
    my $has_inversion = 0;
    foreach my $k ( 1 .. $#launch_sleeps ) {
        $has_inversion = 1
            if $launch_sleeps[$k] < $launch_sleeps[ $k - 1 ] - 0.35;
    }
    my @finish_order = map { $_->{i} } @by_finish;
    my $is_launch_order = join( ',', @finish_order ) eq join( ',', 1 .. 10 );
    ok( !$has_inversion || !$is_launch_order,
        'G4: completion order is not forced to launch order when the sleeps invert'
    );
}

# --- G8: wait_all collects all and waits properly -------------------
is( scalar(@g4_records), 10,
    'G8: wait_all collects completion of all started routines' );
cmp_ok( $g4_elapsed, '>=', $g4_max_slept - 0.35,
    'G8: wait_all does not return before the longest routine finishes' );

# --- G5: parallelism where the machine allows -----------------------
# Coarse and leg-sensitive, and the pin says so: this is not a
# precision gate. Four routines each burn about 1.2 seconds of CPU
# (a wall-bounded spin, so the serial total is a predictable 4.8).
# Spread across cores they finish in about the single workload;
# run one at a time they take the sum. The 3.0 bound sits between
# the two with room for a loaded leg on the parallel side.
{
    my $started = time();
    foreach my $i ( 1 .. 4 ) {
        go sub {
            my $until = time() + 1.2;
            my $x     = 0;
            while ( time() < $until ) {
                $x += sqrt($_) foreach 1 .. 2000;
            }
            _record( "g5-$i.txt", 'done' );
            exit;
        };
    }
    wait_all;
    my $elapsed = time() - $started;
    cmp_ok( $elapsed, '<', 3.0,
        "G5: four CPU-bound routines spread across cores (elapsed $elapsed against a serial 4.8)"
    );
}

# --- G6: cheap, smoke form ------------------------------------------
# The specification sets no performance budget for G6, so this pin
# asserts only what the words support without inventing a number:
# routines can be started at scale and every one completes under
# wait_all. It is a smoke assertion, named for what it is.
{
    foreach my $i ( 1 .. 200 ) {
        go sub {
            _record( "g6-$i.txt", 'done' );
            exit;
        };
    }
    wait_all;
    my $done = 0;
    foreach my $i ( 1 .. 200 ) {
        $done++ if defined _read_record("g6-$i.txt");
    }
    is( $done, 200,
        'G6: 200 routines launch and all complete (smoke form; the specification sets no budget)'
    );
}

# --- G7: channels synchronise the two sides --------------------------
# A receiver routine blocks on an unbuffered channel; the main
# thread sends after a beat. The value must arrive intact, and the
# receive must complete only after the send - send and receive
# synchronise the two sides.
{
    my $chan = channel();
    my $t0   = time();
    go sub {
        my $value = $chan->receive;
        _record( 'g7.txt',
            "$value " . sprintf( '%.3f', time() - $t0 ) );
        exit;
    };
    sleep 0.3;
    my $sent_at = time() - $t0;
    $chan->send(42);
    wait_all;
    my ( $value, $received_at ) = split /\s+/, _read_record('g7.txt');
    is( $value, 42, 'G7: a value crosses a channel intact' );
    cmp_ok( $received_at, '>=', $sent_at - 0.05,
        'G7: receive completes only after the send - the two sides synchronise'
    );
}

# --- C1: the slot verb sets the queue size ----------------------------
# Michael's buffer ruling (R625 as amended): channel(slot =>
# 'name', number) declares the queue size for a name - Go's
# make-time capacity, under the name slot. The slot is DYNAMIC, a
# deliberate difference from Go: it can be set at any time, even
# mid-flight, raised or lowered, with one rule only, never
# negative. No slot call at all means zero slots, the rendezvous
# C2 and C4 pin. C1 pins the behaviour, not an object: what a send
# does at, past, and after a change of the bounds.
#
# The slot and receive calls made on the main thread are wrapped
# in eval, here and in C3: on the current engine the named API
# does not exist and channel() dies on the verb word as an invalid
# capacity, and the eval keeps that death as the failed assertions
# below instead of killing the whole file; on the built engine
# the eval is a no-op. Calls inside routines need no wrap - a
# death there ends the routine before its record is written, and
# the assertions on the missing record fail, which is the same
# red. (The same is true of C2 and C4: their named calls die
# inside the routines today, so no value crosses by name.)
{
    eval { channel( slot => 'c1', 3 ) };
    go sub {
        channel( send => 'c1', $_ ) foreach 1 .. 3;
        _record( 'c1-three.txt', 'done' );
        channel( send => 'c1', 4 );
        _record( 'c1-four.txt', 'done' );
        exit;
    };
    _spin(0.4);
    ok( defined _read_record('c1-three.txt'),
        'C1: slot N lets N sends complete with no receiver waiting' );
    ok( !defined _read_record('c1-four.txt'),
        'C1: the send past the slot waits' );
    my $first = eval { channel( receive => 'c1' ) };
    is( $first, 1, 'C1: the first queued value is the first sent' );
    wait_all;
    ok( defined _read_record('c1-four.txt'),
        'C1: a receive frees the waiting send' );
    my @rest;
    foreach ( 1 .. 3 ) {
        my $value = eval { channel( receive => 'c1' ) };
        push @rest, $value;
    }
    is( join( ',', @rest ), '2,3,4',
        'C1: the queued values and the freed send arrive in order' );
}
{
    # A mid-flight raise frees a waiting send with no receive.
    eval { channel( slot => 'c1-raise', 1 ) };
    go sub {
        channel( send => 'c1-raise', 'a' );
        channel( send => 'c1-raise', 'b' );
        _record( 'c1-raise-b.txt', 'done' );
        exit;
    };
    _spin(0.4);
    ok( !defined _read_record('c1-raise-b.txt'),
        'C1: a send waits while the queue holds the slot number' );
    eval { channel( slot => 'c1-raise', 2 ) };
    wait_all;
    ok( defined _read_record('c1-raise-b.txt'),
        'C1: raising the slot mid-flight frees the waiting send' );
}
{
    # A decrease below the queue keeps the queued values; the new
    # number governs new sends, so a send waits while the queue
    # holds at least the new slot, until it drains below it.
    eval { channel( slot => 'c1-drop', 3 ) };
    go sub {
        channel( send => 'c1-drop', $_ ) foreach 1 .. 3;
        exit;
    };
    wait_all;
    eval { channel( slot => 'c1-drop', 1 ) };
    go sub {
        channel( send => 'c1-drop', 4 );
        _record( 'c1-drop-four.txt', 'done' );
        exit;
    };
    _spin(0.4);
    ok( !defined _read_record('c1-drop-four.txt'),
        'C1: after a decrease, a send waits while the queue holds the new slot' );
    my @kept;
    foreach ( 1 .. 3 ) {
        my $value = eval { channel( receive => 'c1-drop' ) };
        push @kept, $value;
    }
    is( join( ',', @kept ), '1,2,3',
        'C1: a decrease below the queue keeps the queued values in order' );
    wait_all;
    ok( defined _read_record('c1-drop-four.txt'),
        'C1: the waiting send completes once the queue drains below the new slot' );
    my $last = eval { channel( receive => 'c1-drop' ) };
    is( $last, 4, 'C1: the freed send delivers its value last' );
}
{
    my $died = eval { channel( slot => 'c1-neg', -1 ); 1 } ? 0 : 1;
    my $err  = $@;
    ok( $died && $err =~ /negat|slot/i, 'C1: a negative slot is refused clearly' );
}
{
    # Competing receivers: each queued value is taken by exactly
    # one receiver - the union of what they took is the queue,
    # with no value delivered twice and none lost.
    eval { channel( slot => 'c1-many', 3 ) };
    go sub {
        channel( send => 'c1-many', $_ ) foreach 1 .. 3;
        exit;
    };
    wait_all;
    foreach my $i ( 1 .. 3 ) {
        go sub {
            my $value = channel( receive => 'c1-many' );
            _record( "c1-many-$i.txt", $value );
            exit;
        };
    }
    wait_all;
    my @taken = sort map { _read_record("c1-many-$_.txt") } 1 .. 3;
    is( join( ',', @taken ), '1,2,3',
        'C1: competing receivers each take exactly one queued value' );
}

# --- C2 with G3: a channel handover is not frozen by a sleeper -------
# The specification's own instruction: pin channel behaviour with a
# routine that also blocks OUTSIDE a channel. A sleeper launched
# first blocks for 2 seconds; the sender and receiver launched after
# it must still meet at once. On the pump engine the sleeper holds
# the main thread, so the handover lands only after it wakes.
# R626 shape: the two sides name the channel, 'c2'; no channel
# variable exists anywhere. The ruled API carries no capacity, so
# the meeting is a rendezvous: send waits for the receive.
{
    my $t0 = time();
    go sub {
        sleep 2;
        _record( 'c2-sleeper.txt', sprintf( '%.3f', time() - $t0 ) );
        exit;
    };
    go sub {
        channel( send => 'c2', 'handed' );
        exit;
    };
    go sub {
        my $value = channel( receive => 'c2' );
        _record( 'c2-handover.txt',
            "$value " . sprintf( '%.3f', time() - $t0 ) );
        exit;
    };
    wait_all;
    my ( $value, $handover_at ) = split /\s+/, _read_record('c2-handover.txt');
    my $sleeper_at = _read_record('c2-sleeper.txt');
    is( $value, 'handed', 'C2: the named handover delivers the value' );
    cmp_ok( $handover_at, '<', 1.0,
        'C2: the handover completes at once, not after an unrelated sleep' );
    cmp_ok( $handover_at, '<', $sleeper_at,
        'C2: channel blocking never stalls unrelated routines (with G3)' );
}

# --- C3: a buffered channel blocks only at its bounds -----------------
# The old C3 shape on the name: slot 2 on 'c3', a sender fills the
# queue and attempts a third send; a receiver waits before taking
# one value. The first two sends complete at once; the third
# completes only after the receive.
{
    eval { channel( slot => 'c3', 2 ) };
    my $t0 = time();
    go sub {
        channel( send => 'c3', 1 );
        channel( send => 'c3', 2 );
        _record( 'c3-two.txt', sprintf( '%.3f', time() - $t0 ) );
        channel( send => 'c3', 3 );
        _record( 'c3-three.txt', sprintf( '%.3f', time() - $t0 ) );
        exit;
    };
    go sub {
        _spin(0.4);
        my $value = channel( receive => 'c3' );
        _record( 'c3-recv.txt', "$value " . sprintf( '%.3f', time() - $t0 ) );
        exit;
    };
    wait_all;
    my $two_at   = _read_record('c3-two.txt');
    my $three_at = _read_record('c3-three.txt');
    cmp_ok( $two_at, '<', 0.3,
        'C3: buffered sends complete while the queue has room' );
    cmp_ok( $three_at, '>=', 0.35,
        'C3: a buffered send blocks while the queue is full' );
}

# --- C4: values arrive in send order ----------------------------------
# R626 shape: a rendezvous chain on the name 'c4' - the sender's
# five sends each wait for the receiver, so no capacity is assumed
# anywhere, and the order the values arrive is still observable.
{
    go sub {
        channel( send => 'c4', $_ ) foreach 1 .. 5;
        exit;
    };
    go sub {
        my @got;
        foreach ( 1 .. 5 ) {
            my $value = channel( receive => 'c4' );
            push @got, $value;
        }
        _record( 'c4.txt', join( ',', @got ) );
        exit;
    };
    wait_all;
    is( _read_record('c4.txt'), '1,2,3,4,5', 'C4: values arrive in send order' );
}

# --- C5, C6, C7: close behaviour (R643) --------------------------------
# Michael ruled (R643): close is IN, in Go's shape, as a fourth
# channel verb - channel(close => 'name'). Receivers drain what is
# already queued, then receive undef; a receive on a closed, empty
# channel returns undef at once; a send on a closed channel dies
# loudly; closing an already-closed channel dies. The death
# assertions below are compound - each counts only when the first
# close itself succeeded - so on the current engine, where the
# named calls die in channel()'s capacity validation, nothing here
# passes vacuously.
{
    eval { channel( slot => 'c5', 1 ) };
    eval { channel( send => 'c5', 'x' ) };
    my $closed_ok = eval { channel( close => 'c5' ); 1 } ? 1 : 0;
    ok( $closed_ok, 'C5: closing an open channel succeeds' );
    my $send_died = eval { channel( send => 'c5', 'y' ); 1 } ? 0 : 1;
    ok( $closed_ok && $send_died, 'C5: a send on a closed channel dies' );
    my $second_died = eval { channel( close => 'c5' ); 1 } ? 0 : 1;
    ok( $closed_ok && $second_died,
        'C5: closing an already-closed channel dies' );
}
{
    eval { channel( slot => 'c6', 2 ) };
    eval { channel( send => 'c6', 'a' ) };
    eval { channel( send => 'c6', 'b' ) };
    eval { channel( close => 'c6' ) };
    my $first  = eval { channel( receive => 'c6' ) };
    my $second = eval { channel( receive => 'c6' ) };
    is( $first,  'a', 'C6: a closed channel drains its queue in order (1)' );
    is( $second, 'b', 'C6: a closed channel drains its queue in order (2)' );
    my $third = eval { channel( receive => 'c6' ) };
    ok( ( $first // '' ) eq 'a' && ( $second // '' ) eq 'b' && !defined $third,
        'C6: once drained, a receive on a closed channel returns undef' );
}
{
    # A receive on a closed, empty channel returns undef AT ONCE -
    # it does not wait for a send that can now never come. The
    # assertion counts only when the close itself succeeded, so
    # the named calls dying on the current engine cannot pass it.
    my $closed_ok = eval { channel( close => 'c6e' ); 1 } ? 1 : 0;
    my $started = time();
    my $value   = eval { channel( receive => 'c6e' ) };
    my $elapsed = time() - $started;
    ok( $closed_ok && !defined $value && $elapsed < 2,
        'C6: a receive on a closed, empty channel returns undef at once' );
}
{
    # Close wakes every waiting receiver: two routines wait on a
    # rendezvous channel (no slot); one close wakes both, and each
    # receives undef.
    foreach my $i ( 1 .. 2 ) {
        go sub {
            my $value = channel( receive => 'c7' );
            _record( "c7-$i.txt", defined $value ? $value : 'UNDEF' );
            exit;
        };
    }
    _spin(0.4);
    eval { channel( close => 'c7' ) };
    wait_all;
    is( _read_record('c7-1.txt'), 'UNDEF',
        'C7: close wakes a waiting receiver with undef (1)' );
    is( _read_record('c7-2.txt'), 'UNDEF',
        'C7: close wakes a waiting receiver with undef (2)' );
}

# --- X1 to X4: choose ---------------------------------------------------
# The confirmed shape (specification, as ruled): choose() takes case
# descriptors and returns the index of the case that fired; a receive
# case delivers its value through the descriptor's into reference as
# part of the choose itself; a default descriptor makes it
# non-blocking, returning at once with a distinguished result (not a
# case index); and choose is exported by use Developer::Dashboard
# alone, like go and channel. Under R626 the descriptors carry the
# channel NAME, never an object: { receive => 'name', into => \$v }
# and { send => ['name', value] }. The X names keep the
# specification's select trace; the function itself is named choose
# by Michael's ruling - no CORE clash anywhere, so the compile trap
# a bare select(...) call carried (it compiled against CORE::select's
# prototype while the export did not exist) does not arise. The
# calls still go through the coderef can() returns, so while no
# choose exists each X test fails under its own requirement name
# behind the guard instead of dying at the call.
my $choose_fn  = __PACKAGE__->can('choose');
my $has_choose = $choose_fn ? 1 : 0;
if ($has_choose) {

    # X4: the bare name in this package, imported by
    # use Developer::Dashboard with no list, is the export - which
    # every call below also demonstrates by using it.
    ok( $has_choose,
        'X4: choose is available after use Developer::Dashboard alone' );

    # X1: blocked until one is ready, then the first ready proceeds.
    {
        go sub {
            sleep 1;
            channel( send => 'x1-b', 'for-b' );
            exit;
        };
        my ( $got_a, $got_b );
        my $t0    = time();
        my $fired = $choose_fn->(
            { receive => 'x1-a', into => \$got_a },
            { receive => 'x1-b', into => \$got_b },
        );
        my $elapsed = time() - $t0;
        is( $fired, 1, 'X1: choose proceeds with the first case that becomes ready' );
        is( $got_b, 'for-b', 'X1: the fired receive delivers its value through into' );
        cmp_ok( $elapsed, '>=', 0.8,
            'X1: choose blocked until a case became ready' );
        wait_all;
    }

    # X1, send case: a choose whose send case is the ready one fires
    # it and the value lands with the waiting receiver. Under the
    # named contract a send case is ready when a receiver waits on
    # the name, so a receiver routine waits on 'x1-room' first.
    {
        go sub {
            my $value = channel( receive => 'x1-room' );
            _record( 'x1-send.txt', $value );
            exit;
        };
        _spin(0.2);
        my $got;
        my $fired = $choose_fn->(
            { receive => 'x1-empty', into => \$got },
            { send => [ 'x1-room', 'sent-by-choose' ] },
        );
        is( $fired, 1, 'X1: a ready send case fires like a receive case' );
        wait_all;
        is( _read_record('x1-send.txt'), 'sent-by-choose',
            'X1: the fired send delivers its value to the waiting receiver' );
    }

    # X2: several ready together - no fixed bias. Readiness is
    # built deterministically (R682): both channels are buffered
    # (slot 1) and both sends complete in the main thread BEFORE
    # choose runs, so both cases are genuinely ready together in
    # every condition. The old construction raced two sender
    # routines against a 0.05 second spin on rendezvous channels;
    # under CPU saturation the first-started sender was parked
    # first far oftener than not, so the pin measured a readiness
    # race, not dispatcher fairness (Nora's isolation: the skew
    # follows the first-started sender and flips when the sender
    # order swaps; the buffered shape is fair under the same load).
    # Over 40 calls each case must fire a fair share; a fixed-bias
    # choice fires one case 40 times. The case that did not fire
    # is drained by a direct receive before the next round.
    {
        channel( slot => 'x2-a', 1 );
        channel( slot => 'x2-b', 1 );
        my %counts;
        foreach ( 1 .. 40 ) {
            channel( send => 'x2-a', 'a' );
            channel( send => 'x2-b', 'b' );
            my ( $got_a, $got_b );
            my $fired = $choose_fn->(
                { receive => 'x2-a', into => \$got_a },
                { receive => 'x2-b', into => \$got_b },
            );
            $counts{$fired}++;
            if ( $fired == 0 ) { my $drain = channel( receive => 'x2-b' ); }
            else              { my $drain = channel( receive => 'x2-a' ); }
        }
        ok( $counts{0} >= 5 && $counts{1} >= 5,
            "X2: no fixed bias between ready cases (case 0 fired $counts{0} of 40, case 1 fired $counts{1})"
        );
    }

    # X3: the default form proceeds at once when nothing is ready,
    # with a distinguished result that is not a case index.
    {
        my ( $got_a, $got_b );
        my $t0    = time();
        my $fired = $choose_fn->(
            { receive => 'x3-a', into => \$got_a },
            { receive => 'x3-b', into => \$got_b },
            { default => 1 },
        );
        my $elapsed = time() - $t0;
        ok( ( !defined $fired || $fired < 0 ) && $elapsed < 0.3,
            'X3: the default form returns at once, with a distinguished result' );
    }
}
else {
    ok( 0, 'X4: choose is available after use Developer::Dashboard alone' );
    ok( 0, 'X1: choose proceeds with the first case that becomes ready' );
    ok( 0, 'X1: the fired receive delivers its value through into' );
    ok( 0, 'X1: choose blocked until a case became ready' );
    ok( 0, 'X1: a ready send case fires like a receive case' );
    ok( 0, 'X2: no fixed bias between ready cases' );
    ok( 0, 'X3: the default form returns at once, with a distinguished result' );
}

# --- W1: wait_all waits for every routine started before it ------------
{
    foreach my $i ( 1 .. 3 ) {
        go sub {
            # Wall-bounded spins, as in the C3 block: the elapsed
            # assertion below must rest on durations the engine
            # cannot cut short.
            my $until = time() + 0.3 * $i;
            my $x     = 0;
            while ( time() < $until ) {
                $x += sqrt($_) foreach 1 .. 2000;
            }
            _record( "w1-$i.txt", 'done' );
            exit;
        };
    }
    my $t0 = time();
    wait_all;
    my $elapsed = time() - $t0;
    my $done = 0;
    foreach my $i ( 1 .. 3 ) {
        $done++ if defined _read_record("w1-$i.txt");
    }
    is( $done, 3, 'W1: wait_all returns only after every started routine finished' );
    cmp_ok( $elapsed, '>=', 0.8,
        'W1: wait_all actually blocks for the slowest of them' );
}

# --- W2 is pinned by the G4 block: wait_all collects routines that
# finished out of launch order, so the wait imposes no order. --------

# --- W4 to W6: Michael's waiting ruling (R629) -------------------------
# Follow Go's standard and invent nothing. go returns nothing you
# can wait on - no PID, no name, no handle for waiting. Waiting
# for ONE routine is receiving on a channel it sends on when it
# finishes: the routine is identified by the channel it sends on,
# which is the whole of Go's answer to which one. GROUP waiting
# over a set is a shared counter in the WaitGroup shape, on
# Robin's designed surface (specification section 5C): waitgroup
# with the verbs add, done and wait, named like the channels,
# first use of a name creates the counter, a counter driven below
# zero dies loudly, a wait at zero returns at once. wait_all
# stays separately as the wait-for-everything case (W1 and W3
# above). The main-thread waitgroup calls are eval-wrapped for
# the same reason as the C1 slot calls: the surface does not
# exist on the current engine, and the wrap keeps its absence as
# failed assertions instead of a killed file.
{
    my $handle = go sub {
        _record( 'w4.txt', 'done' );
        exit;
    };
    ok( !defined $handle, 'W4: go returns nothing waitable - no handle, no PID, no name' );
    wait_all;
}
{
    go sub {
        _spin(0.3);
        _record( 'w5-work.txt', 'done' );
        channel( send => 'w5-done', 'finished' );
        exit;
    };
    my $value = eval { channel( receive => 'w5-done' ) };
    is( $value, 'finished',
        'W5: waiting for one routine is the receive on the channel it sends on when finished' );
    ok( defined _read_record('w5-work.txt'),
        'W5: the receive unblocks only after the routine has done its work' );
    wait_all;
}
{
    # The elapsed check is measured on the monotonic clock, not
    # the wall clock (ruled after the 51775c003 intermittency: a
    # backward wall step of about 0.13s on this box shrank a wall
    # measurement below the bound while the counter evidence all
    # passed; the margin is NOT widened). The clock starts BEFORE
    # the spawns (R665): each go() clones an interpreter (about
    # 30ms, worse under load) and the workers begin spinning
    # during that window, so a clock started after the spawns
    # under-reads the wait by the spawn cost - Robin's
    # counter-diagnosis, confirmed against Faye's probe record
    # (the counter was honestly at zero on every early return,
    # and the workers' own spins read a full 0.300). The 0.25
    # bound is unchanged.
    my $t0 = Time::HiRes::clock_gettime(Time::HiRes::CLOCK_MONOTONIC());
    eval { waitgroup( add => 'w6' ) };
    eval { waitgroup( add => 'w6' ) };
    foreach my $i ( 1 .. 2 ) {
        go sub {
            _spin(0.3);
            _record( "w6-$i.txt", 'done' );
            waitgroup( done => 'w6' );
            exit;
        };
    }
    go sub {
        _spin(1.2);
        _record( 'w6-other.txt', 'done' );
        exit;
    };
    eval { waitgroup( wait => 'w6' ) };
    my $elapsed = Time::HiRes::clock_gettime(Time::HiRes::CLOCK_MONOTONIC()) - $t0;
    my $done = 0;
    foreach my $i ( 1 .. 2 ) {
        $done++ if defined _read_record("w6-$i.txt");
    }
    is( $done, 2, 'W6: wait returns only after every routine in its set marked done' );
    cmp_ok( $elapsed, '>=', 0.25, 'W6: wait blocks while the counter is above zero' );
    ok( !defined _read_record('w6-other.txt'),
        'W6: wait collects only its own named set, not every routine' );
    wait_all;
}
{
    my $t0 = time();
    eval { waitgroup( wait => 'w6-zero' ) };
    my $elapsed = time() - $t0;
    cmp_ok( $elapsed, '<', 0.2, 'W6: a wait at zero returns at once' );
    my $died = eval { waitgroup( done => 'w6-neg' ); 1 } ? 0 : 1;
    ok( $died, 'W6: a counter driven below zero dies loudly' );
}

# --- K: context (R630, specification section 5D) -----------------------
# Go's full context specification in the family style: named
# contexts, verb first. A context carries cancellation, deadlines
# and request-scoped values down a derivation chain; cancellation
# is cooperative, exactly as in Go - a routine watches its context
# and stops itself, and a routine that never looks is never
# forced. The done signal is a channel in the named registry
# (section 5D); these pins watch through err, which is set exactly
# when the done channel closes, and the done channel's reserved
# name is Robin's to spell in the design before the receive watch
# is pinned. Every context call is eval-wrapped on the main
# thread, as with the slot and waitgroup calls: the surface does
# not exist on the current engine, and the wrap keeps its absence
# as failed assertions instead of a killed file.
{
    eval { context( background => 'kroot' ) };
    my $err = eval { context( err => 'kroot' ) };
    ok( !defined $err, 'K1: a background context is never done - err is undef' );
    my $missing = eval { context( get => 'kroot', 'user' ) };
    ok( !defined $missing, 'K1: a background context carries no values' );
    my ( $deadline, $has_deadline ) = eval { context( deadline => 'kroot' ) };
    ok( !$has_deadline, 'K1: a background context has no deadline' );
}
{
    eval { context( with_cancel => 'kjob', parent => 'kroot' ) };
    my $before = eval { context( err => 'kjob' ) };
    ok( !defined $before, 'K2: a derived context is live before its cancel' );
    eval { context( cancel => 'kjob' ) };
    my $after = eval { context( err => 'kjob' ) };
    is( $after, 'cancelled', 'K2: after cancel, err reports cancelled' );
}
{
    eval { context( with_cancel => 'kparent', parent => 'kroot' ) };
    eval { context( with_cancel => 'kchild',  parent => 'kparent' ) };
    eval { context( cancel => 'kparent' ) };
    my $child_err = eval { context( err => 'kchild' ) };
    is( $child_err, 'cancelled',
        'K3: cancelling a parent cancels the contexts derived from it' );
    my $root_err = eval { context( err => 'kroot' ) };
    ok( !defined $root_err, 'K3: the cascade runs down the chain, never up' );
}
{
    # Watched and acted on: the routine checks its context as it
    # works and stops itself at the signal, long before its work
    # would have finished.
    eval { context( with_cancel => 'kwatch', parent => 'kroot' ) };
    go sub {
        foreach my $beat ( 1 .. 40 ) {
            _spin(0.1);
            my $err = context( err => 'kwatch' );
            if ( defined $err ) {
                _record( 'k-watch-stopped.txt', $err );
                exit;
            }
        }
        _record( 'k-watch-full.txt', 'done' );
        exit;
    };
    _spin(0.3);
    eval { context( cancel => 'kwatch' ) };
    wait_all;
    my $stopped = _read_record('k-watch-stopped.txt');
    is( $stopped, 'cancelled',
        'K4: a routine watching its context stops at the cancellation' );
    ok( !defined _read_record('k-watch-full.txt'),
        'K4: the watching routine stops early - its full work never completes' );
}
{
    # Never forced: a routine that never looks at its context runs
    # on to completion after the cancel, exactly as in Go.
    eval { context( with_cancel => 'kignore', parent => 'kroot' ) };
    go sub {
        _spin(0.5);
        _record( 'k-ignore.txt', 'done' );
        exit;
    };
    eval { context( cancel => 'kignore' ) };
    wait_all;
    ok( defined _read_record('k-ignore.txt'),
        'K5: a routine that never looks at its context is never forced - it runs on' );
}
{
    eval { context( with_timeout => 'ktime', parent => 'kroot', seconds => 1 ) };
    my $before = eval { context( err => 'ktime' ) };
    ok( !defined $before, 'K6: a timeout context is live before its deadline' );
    _spin(1.3);
    my $after = eval { context( err => 'ktime' ) };
    is( $after, 'deadline', 'K6: past its deadline, err reports deadline' );
}
{
    eval { context( set => 'kroot', user => 'sam' ) };
    eval { context( with_cancel => 'kvals', parent => 'kroot' ) };
    my $through = eval { context( get => 'kvals', 'user' ) };
    is( $through, 'sam', 'K7: a child reads a value set on its parent, through the chain' );
    eval { context( set => 'kvals', user => 'max' ) };
    my $shadowed = eval { context( get => 'kvals', 'user' ) };
    is( $shadowed, 'max', 'K7: a nearer derivation shadows the parent value for itself' );
    my $parent_still = eval { context( get => 'kroot', 'user' ) };
    is( $parent_still, 'sam', 'K7: the shadowing set leaves the parent value untouched' );
}

# --- K8 to K13: the rest of section 5D (R630 at the full price) --------
{
    eval { context( todo => 'ktodo' ) };
    my $err = eval { context( err => 'ktodo' ) };
    ok( !defined $err, 'K8: a TODO context behaves as background - never done' );
    my $missing = eval { context( get => 'ktodo', 'user' ) };
    ok( !defined $missing, 'K8: a TODO context carries no values' );
}
{
    eval { context( with_cancel_cause => 'kcause', parent => 'kroot' ) };
    eval { context( cancel => 'kcause', cause => 'db gone' ) };
    my $cause = eval { context( cause => 'kcause' ) };
    is( $cause, 'db gone', 'K9: the cancellation cause reads back on the context' );
    my $err = eval { context( err => 'kcause' ) };
    is( $err, 'cancelled', 'K9: a caused cancel still reports err cancelled' );
    eval { context( with_cancel => 'kplain', parent => 'kroot' ) };
    eval { context( cancel => 'kplain' ) };
    my $plain_cause = eval { context( cause => 'kplain' ) };
    ok( defined $plain_cause,
        'K9: a plain cancel carries the plain cancellation reason as its cause' );
}
{
    eval { context( cancel => 'kjob' ) };
    my $err = eval { context( err => 'kjob' ) };
    is( $err, 'cancelled',
        'K10: cancelling twice is idempotent - the second cancel changes nothing' );
}
{
    eval { context( with_timeout => 'kearly', parent => 'kroot', seconds => 30 ) };
    eval { context( with_timeout => 'klate',  parent => 'kearly', seconds => 60 ) };
    my ( $parent_dl, $parent_has ) = eval { context( deadline => 'kearly' ) };
    my ( $child_dl,  $child_has )  = eval { context( deadline => 'klate' ) };
    ok( $child_has, 'K11: a derived context under a deadline reports a deadline' );
    ok( defined $child_dl && defined $parent_dl && abs( $child_dl - $parent_dl ) < 2,
        'K11: the reported deadline is the earlier of the parents - the parent wins' );
    eval { context( with_deadline => 'kpast', parent => 'kroot', at => time() - 1 ) };
    my $past_err = eval { context( err => 'kpast' ) };
    is( $past_err, 'deadline', 'K11: a deadline in the past cancels at once' );
}
{
    eval { context( set => 'kroot', tenant => 'acme' ) };
    eval { context( with_cancel => 'kdoomed', parent => 'kroot' ) };
    eval { context( without_cancel => 'ksafe', parent => 'kdoomed' ) };
    eval { context( cancel => 'kdoomed' ) };
    my $err = eval { context( err => 'ksafe' ) };
    ok( !defined $err,
        'K12: without_cancel - the derived context is not done when its parent cancels' );
    my $value = eval { context( get => 'ksafe', 'tenant' ) };
    is( $value, 'acme', 'K12: without_cancel keeps the parent chain values' );
    my ( $dl, $has ) = eval { context( deadline => 'ksafe' ) };
    ok( !$has, 'K12: without_cancel carries no deadline' );
}
{
    eval { context( with_cancel => 'kafter', parent => 'kroot' ) };
    eval {
        context(
            after => 'kafter',
            sub { _record( 'k-after.txt', 'ran' ); }
        );
    };
    eval { context( cancel => 'kafter' ) };
    wait_all;
    _spin(0.3);
    ok( defined _read_record('k-after.txt'),
        'K13: after runs its code when the context is done' );
    eval { context( with_cancel => 'kstopped', parent => 'kroot' ) };
    my $stop = eval {
        context(
            after => 'kstopped',
            sub { _record( 'k-after-stopped.txt', 'ran' ); }
        );
    };
    if ( ref $stop eq 'CODE' ) { $stop->(); }
    eval { context( cancel => 'kstopped' ) };
    wait_all;
    _spin(0.3);
    ok( !defined _read_record('k-after-stopped.txt'),
        'K13: calling the stop handle before the context is done prevents the run' );
}

# --- K14: the done channel watched directly (R630 follow-on) -----------
# Section 5D's name rule, spelled by Robin: the done channel of
# the context named N is the channel named 'N:done', and the
# ':done' suffix is reserved - refused at first use for ordinary
# channels, so a done channel can never collide with or be forged
# by a user channel. Cancellation closes the done channel, and a
# receive on a closed channel returns undef (section 5A).
{
    eval { context( with_cancel => 'kwatch2', parent => 'kroot' ) };
    go sub {
        my $value = channel( receive => 'kwatch2:done' );
        _record( 'k-done-watch.txt', defined $value ? "value:$value" : 'undef' );
        exit;
    };
    _spin(0.3);
    ok( !defined _read_record('k-done-watch.txt'),
        'K14: a receive on the done channel waits while the context is live' );
    eval { context( cancel => 'kwatch2' ) };
    wait_all;
    my $watch = _read_record('k-done-watch.txt');
    is( $watch, 'undef',
        'K14: at the cancel the done channel closes and the waiting receive returns undef' );
}
{
    eval { context( with_cancel => 'kchoose', parent => 'kroot' ) };
    if ($has_choose) {
        go sub {
            my ( $done_value, $other_value );
            my $fired = $choose_fn->(
                { receive => 'kchoose:done', into => \$done_value },
                { receive => 'kchoose-never', into => \$other_value },
            );
            _record( 'k-choose.txt', "fired:$fired" );
            exit;
        };
        _spin(0.3);
        eval { context( cancel => 'kchoose' ) };
        wait_all;
        my $choose_watch = _read_record('k-choose.txt');
        is( $choose_watch, 'fired:0',
            'K14: a choose case on the done channel fires at the cancel' );
    }
    else {
        ok( 0, 'K14: a choose case on the done channel fires at the cancel' );
    }
}
{
    my $slot_died = eval { channel( slot => 'kforge:done', 1 ); 1 } ? 0 : 1;
    ok( $slot_died, 'K14: a :done name is refused at first use as an ordinary channel (slot)' );
    my $send_died = eval { channel( send => 'kforge:done', 'forged' ); 1 } ? 0 : 1;
    ok( $send_died, 'K14: a :done name is refused at first use as an ordinary channel (send)' );
}

# --- W3: a routine started after wait_all returned is not its concern --
{
    go sub {
        sleep 0.2;
        _record( 'w3-a.txt', 'done' );
        exit;
    };
    wait_all;
    go sub {
        sleep 1.2;
        _record( 'w3-b.txt', 'done' );
        exit;
    };
    ok( !defined _read_record('w3-b.txt'),
        'W3: the returned wait_all did not wait for a routine started after it' );
    wait_all;
    ok( defined _read_record('w3-b.txt'),
        'W3: a later wait_all collects the later routine' );
}

# --- H1 and H3: RETIRED by R626 ----------------------------------------
# H1 pinned share as one variable visible to every routine; H3
# pinned a channel handover synchronising shared writes. Michael
# ruled share ELIMINATED entirely (R626): channels are the
# communication mechanism, nothing is shared user-side at all,
# and Go has no share because shared state makes routines
# interfere with each other. Both pins are superseded by that
# ruling and are retired, not rewritten; H2 (what unsynchronised
# concurrent writes promise) went unruled with the same
# elimination. These lines are the trace of the retirement.

done_testing();

__END__

=head1 NAME

t/1016-goroutine-parallel.t - go() routines run in parallel, pinned
requirement by requirement against the GoRoutine specification
G1 to G8 (R590).

=head1 PURPOSE

Michael ruled on 4 Dec 2026 that go() must be parallel: the whole
point of GoRoutine is parallel jobs, a replacement for fork and
threads, and an engine that runs the callbacks in sequence adds
nothing over writing the loop without go. The specification for
the change (G1 to G8) was written down before this pin was
amended, and every test in this file names the requirement it
pins: G1 launch returns immediately; G2 independent progress; G3
blocking isolation; G4 concurrency in time, which is Michael's
exact case of ten routines sleeping random times up to 2 seconds;
G5 parallelism across cores; G6 cheap, in the smoke form the
specification supports; G7 channels synchronise; G8 wait_all
collects all and waits properly.

=head1 WHY IT EXISTS

The R589 classification established from the source that the
current engine is a single-threaded event loop: go() registers a
callback, wait_all pumps, and the callbacks dispatch one at a time
on the main thread in registration order, so Michael's script
prints 1 to 10 in exact order. That classification stands as the
evidence base; Michael's ruling overturns the design, not the
evidence. This pin is the TDD half of the change: G2, G3, G4 and
G5 fail on the sequential engine, and G1, G6, G7 and G8 pin the
behaviour the new design must preserve.

=head1 WHEN TO USE

Run this file when changing the GoRoutine engine, the go and
wait_all implementation, channels, or anything that decides
whether routines run concurrently. It is part of the standard
test suite and runs wherever t/ runs.

=head1 HOW TO USE

Run it like any other test file:

    prove -Ilib t/1016-goroutine-parallel.t

Each block launches real routines and records observations
(numbers, drawn sleeps, timestamps, progress marks) to files in a
temporary directory, because prints from parallel workers would
interleave into the TAP stream and could not be asserted on. The
G5 block is deliberately coarse - four CPU spinners against a
generous bound - and is not a precision gate; the G6 block is the
smoke form, because the specification sets no performance budget
for it.

=head1 WHAT USES IT

The GoRoutine design work that follows R590 prices itself against
this pin, and the proof that carries the fix must show this file
passing on all five legs.

=head1 EXAMPLES

Michael's case, the shape the G4 block mirrors:

    foreach my $i (1..10) {
        go sub {
            sleep rand 2;
            print "$i\n";
            exit;
        };
    }
    wait_all;
    print "Done\n";

Under the ruled behaviour the numbers print out of order, in the
order the random sleeps end, and Done follows after roughly the
longest single sleep.

=head1 EXPECTED STATE

On the sequential engine this file fails at G2, G3, G4, G5, every
X test (no choose exists yet), the C2 value assertion and C4 (the
named channel API of R626 does not exist yet, so no value crosses
by name; C2's two timing assertions pass vacuously today because
the unimplemented named calls die inside the routines as an
invalid capacity, so no handover record is ever written). It
passes at
G1, G6, G7, G8, W1, W3, K5 and the vacuous parts of W4 to W6 and
K. C1 and C3 are pinned to the slot
verb of Michael's buffer ruling; C5 to C7 (close) are pinned to
Michael's close ruling (R643), and H1 and H3 are retired with
share's elimination. Once go() is genuinely
parallel, channels are built to the named contract and choose is
built to the confirmed shape, it passes in full, and it must keep
passing on every leg.

=cut
