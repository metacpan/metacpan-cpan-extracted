use strict;
use warnings;
use Test::More;
use Config ();
plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};
use File::Temp qw(tempdir);
use File::Spec;

use Developer::Dashboard::GoRoutine qw(go wait_all channel choose waitgroup context);

# Q fix cycle, PR 178 (item 55): the engine handoff and first-use
# shapes. Amazon Q's two reviews of the pull request found a family
# of C-level defects in xlib/GoRoutineEngine.h and
# xlib/GoRoutine012.xs. This file pins the one finding a Perl test
# can observe functionally and guards two more; the rest are
# carried as inspection fixes, named here so the disposition of the
# whole set is on the record:
#
# PIN (the callback handoff): _eng_go parks the callback in the
# package global _ENG_CB outside any lock before eng_go clones the
# interpreter, and the worker reads the global from its clone at
# thread start. Two go calls in flight together - one from the main
# interpreter, one from inside a routine - can therefore deliver
# the wrong callback: a routine runs another call's sub. The block
# below fires bursts from two spawners at once and checks the
# multiset of identities that actually ran: a duplicated identity
# with another missing is the wrong-callback delivery, by name.
#
# GUARD (cold start): eng_ensure_registry, eng_ensure_any and
# eng_ctx_ensure each lazy-initialise a mutex or condvar behind a
# plain flag with no lock, and eng_running and eng_join_all walk
# the routine list without holding the registry mutex for the
# walk. A Perl test reaches those races only statistically, so the
# cold-start block is a guard, not a proof: the first engine uses
# in a fresh process land concurrently from 24 routines, and the
# block asserts clean completion with every value intact.
#
# GUARD (the sweeper): the context sweeper closes done channels
# while holding the context mutex, on a thread with no
# interpreter. The sweeper block runs deadline contexts expiring
# through live channel traffic and asserts every done channel
# closes; it is a bounded no-hang guard, not a proof.
#
# NOT PINNABLE from Perl, carried as inspection fixes: the
# eng_pool_calloc count-times-size overflow (its only call sites
# pass a count of one and a sizeof, so no test can drive the
# multiplication anywhere near wrapping), the NULL channel name
# when eng_pool_strdup fails (needs fault injection), the
# allocation inside eng_chan_find while the registry mutex is
# held (a lock-ordering shape, settled by reading), a blob leak
# on a raced close (one small allocation per race, below any
# memory signal a test can assert honestly), and the strncpy
# capacity point in eng_handle_materialise (the mode strings are
# engine-internal constants, too short to reach the cap from the
# Perl surface).
#
# Every scenario runs in a spawned helper process (this file
# re-invoked with a mode argument) under a hard deadline, so a
# wedged engine fails this file instead of hanging it.

my $HELPER_DEADLINE = 45;

if ( @ARGV && $ARGV[0] eq 'helper' ) {
    my ( $mode, $log ) = @ARGV[ 1, 2 ];
    my $ok = eval { _run_helper( $mode, $log ); 1 };
    if ( !$ok ) {
        my $err = $@ || 'unknown';
        if ( open my $fh, '>>', $log ) {
            print {$fh} "DIED $mode $err";
            close $fh;
        }
        exit 1;
    }
    exit 0;
}

sub _helper_log_line {
    my ( $mode, $log, $line ) = @_;
    if ( open my $fh, '>>', $log ) {
        print {$fh} "$line\n";
        close $fh;
    }
    return;
}

sub _run_helper {
    my ( $mode, $log ) = @_;
    if ( $mode eq 'callback' ) {
        channel( slot => 'cb-results', 100000 );
        my $bad = 0;
        my @badrounds;
        for my $round ( 1 .. 12 ) {
            go sub {
                for my $i ( 0 .. 15 ) {
                    my $id = "inner-$round-$i";
                    go sub { channel( send => 'cb-results', $id ) };
                }
            };
            for my $i ( 0 .. 15 ) {
                my $id = "outer-$round-$i";
                go sub { channel( send => 'cb-results', $id ) };
            }
            wait_all();
            my %seen;
            for ( 1 .. 32 ) {
                my $v = channel( receive => 'cb-results' );
                $seen{$v}++ if defined $v;
            }
            my $roundbad = 0;
            for my $i ( 0 .. 15 ) {
                $roundbad++ if ( $seen{"inner-$round-$i"} // 0 ) != 1;
                $roundbad++ if ( $seen{"outer-$round-$i"} // 0 ) != 1;
            }
            if ($roundbad) {
                $bad += $roundbad;
                push @badrounds, $round;
            }
        }
        wait_all();
        _helper_log_line( $mode, $log,
            "CALLBACK bad=$bad badrounds=" . join( ',', @badrounds ) );
        return;
    }

    if ( $mode eq 'coldstart' ) {
        channel( slot => 'cs-results', 1000 );
        waitgroup( add => 'cs-wg', 24 );
        for my $i ( 0 .. 23 ) {
            go sub {
                my $name = "cs-own-$i";
                channel( slot => $name, 1 );
                channel( send => $name, "v$i" );
                my $own = channel( receive => $name );
                context( with_cancel => "cs-ctx-$i" );
                context( cancel     => "cs-ctx-$i" );
                channel( send => 'cs-results', defined $own ? $own : 'undef' );
                waitgroup( done => 'cs-wg' );
            };
        }
        waitgroup( wait => 'cs-wg' );
        wait_all();
        my %seen;
        for ( 1 .. 24 ) {
            my $v = channel( receive => 'cs-results' );
            $seen{$v}++ if defined $v;
        }
        my $ok = 1;
        for my $i ( 0 .. 23 ) {
            $ok = 0 if ( $seen{"v$i"} // 0 ) != 1;
        }
        _helper_log_line( $mode, $log, "COLDSTART ok=$ok" );
        return;
    }

    if ( $mode eq 'sweeper' ) {
        channel( slot => 'sw-echo',      1 );
        channel( slot => 'sw-echo-back', 1 );
        go sub {
            for (;;) {
                my $v = channel( receive => 'sw-echo' );
                last if !defined $v || $v eq 'STOP';
                channel( send => 'sw-echo-back', $v );
            }
        };
        my $done    = 0;
        my $traffic = 0;
        for my $i ( 1 .. 40 ) {
            context( with_timeout => "sw-$i", seconds => 0.05 );
            for my $k ( 1 .. 5 ) {
                channel( send => 'sw-echo', "e$i-$k" );
                my $r = channel( receive => 'sw-echo-back' );
                $traffic++ if defined $r && $r eq "e$i-$k";
            }
            my $d = channel( receive => "sw-$i:done" );
            $done++ if !defined $d;
        }
        for my $i ( 1 .. 5 ) {
            context( with_cancel => "swc-$i" );
            context( cancel     => "swc-$i" );
            my $d = channel( receive => "swc-$i:done" );
            $done++ if !defined $d;
        }
        channel( send => 'sw-echo', 'STOP' );
        wait_all();
        _helper_log_line( $mode, $log, "SWEEPER done=$done traffic=$traffic" );
        return;
    }

    die "unknown helper mode $mode\n";
}

sub _run_mode {
    my ($mode) = @_;
    my $dir = tempdir( CLEANUP => 1 );
    my $log = File::Spec->catfile( $dir, 'helper.log' );
    my $script = File::Spec->rel2abs($0);
    my @inc = map { File::Spec->rel2abs($_) } @INC;
    my $started = time();
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, ( map { "-I$_" } @inc ), $script, 'helper', $mode, $log ], {} );
    my $exited = 0;
    while ( time() < $started + $HELPER_DEADLINE ) {
        if ( Developer::Dashboard::GoRoutine::process_exited($pid) ) {
            $exited = 1;
            last;
        }
        select undef, undef, undef, 0.25;
    }
    if ( !$exited ) {
        Developer::Dashboard::GoRoutine::terminate_process($pid);
    }
    Developer::Dashboard::GoRoutine::wait_process($pid);
    my $content = '';
    if ( open my $fh, '<', $log ) {
        local $/;
        $content = <$fh> // '';
        close $fh;
    }
    return ( $exited, $content );
}

my ( $cb_exited, $cb_log ) = _run_mode('callback');
ok( $cb_exited, 'the callback handoff helper completed inside its deadline' );
my ($cb_bad) = $cb_log =~ /CALLBACK bad=(\d+)/;
is( defined $cb_bad ? $cb_bad : -1, 0,
    'every spawned routine ran its own callback (the _ENG_CB handoff pin)' );

my ( $cs_exited, $cs_log ) = _run_mode('coldstart');
ok( $cs_exited, 'the cold-start helper completed inside its deadline' );
my ($cs_ok) = $cs_log =~ /COLDSTART ok=(\d+)/;
is( defined $cs_ok ? $cs_ok : -1, 1,
    'guard: concurrent first use of channels, contexts and waitgroups from 24 routines landed clean' );

my ( $sw_exited, $sw_log ) = _run_mode('sweeper');
ok( $sw_exited, 'the sweeper helper completed inside its deadline' );
my ( $sw_done, $sw_traffic ) = $sw_log =~ /SWEEPER done=(\d+) traffic=(\d+)/;
is( defined $sw_done ? $sw_done : -1, 45,
    'guard: all 45 context done channels closed while channel traffic ran' );
is( defined $sw_traffic ? $sw_traffic : -1, 200,
    'guard: the echo traffic delivered every value during the sweeper run' );

done_testing();

__END__

=head1 NAME

t/1033-goroutine-engine-handoff.t - pins for the PR 178 Q findings on the GoRoutine engine handoff

=head1 PURPOSE

Pins the callback handoff race Amazon Q found on PR 178 (a routine
can run another go call's callback) and guards the engine's
concurrent first use and its context sweeper, in one bounded file.

=head1 WHY IT EXISTS

Q's reviews on the item 55 pull request found the engine handoff
shapes recorded in this file's header comment. The callback race
is observable from Perl as a wrong result, so it is pinned
properly; the lazy-init, list-walk and sweeper shapes are C-level
races a Perl test reaches only statistically, so they are carried
as labelled guards; the remaining findings are not reachable from
the Perl surface at all and are carried as inspection fixes, named
in the header so the whole disposition is on the record.

=head1 WHEN TO USE

Run when the GoRoutine engine's spawn handoff, registry
initialisation, or context sweeper changes, and as part of the
PR 178 Q fix cycle's proof set.

=head1 HOW TO USE

Run it with prove like the other t/ files. Each scenario runs in
a spawned helper process under a 45 second deadline and reports
through a log file, so a wedged engine fails the file rather than
hanging it.

=head1 WHAT USES IT

The PR 178 Q fix cycle (pins first, then the engine fix, then the
re-proof and re-review), and the goroutine proof sets that
include the engine files.

=head1 EXAMPLES

The callback block fires bursts of go calls from the main
interpreter and from inside a routine at the same time, then
compares the multiset of callback identities that ran against
the multiset that was spawned.

=head1 EXPECTED STATE

Seven tests: the callback pin exact, both guards clean, and every
helper home inside its deadline. On the unfixed engine the
callback pin is expected to fail on the platforms where the
handoff global is shared between interpreters.

=cut
