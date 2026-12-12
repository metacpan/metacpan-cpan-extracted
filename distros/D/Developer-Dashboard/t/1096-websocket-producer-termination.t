use strict;
use warnings;
use Test::More;
use Config ();
use File::Path qw(make_path);
use File::Spec;
use FindBin qw($Bin);
use Time::HiRes ();

$SIG{PIPE} = 'IGNORE';

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use JSON::PP ();
my $JSON = JSON::PP->new->allow_nonref;

# Issue 266: a command producer's termination must be
# trustworthy at both ends.
#
# (a) Exit confirmation: process_exited reads true both for an
# exited child and for a pid that no longer exists. When the
# recorded pid has already been reaped by another waiter in the
# serving process, the wait that follows the check throws
# "unable to wait for GoRoutine child process: No child
# processes" - and the throw lands before the pid is cleared and
# the record deleted, so the producer stands at terminating
# forever, the contained error repeats every serving cycle, and
# the kill escalation behind that branch is never reached. The
# pins below hold, at the levels named on each: the termination
# still completes (record cleared, producer gone, no repeating
# error, escalation unblocked), and the same identity then
# restarts fresh (the issue 267 case against the wedged state).
# The reap call site is pinned at unit level in re-exec'd child
# processes; at integration level the already-reaped state is
# staged by running the cell under a SIGCHLD disposition of
# IGNORE, under which the kernel reaps every child of the
# process the instant it dies - so whichever wait the serving
# loop makes first, the tick's or the reap's, finds the
# recorded pid already reaped.
#
# (b) The re-parenting escape: a command that forks, lets its
# recorded parent exit and moves its real work into its own
# process group is outside supervision. The ticket's ruling:
# output growth after the recorded pid's exit is the detection
# (work survives outside supervision); the producer is never
# presented as finished or terminated while surviving output is
# detected (no stream-ended frame, the surviving output keeps
# streaming while a receiver remains, the status stream keeps
# the producer standing in a non-completed state); a warning
# naming the producer identity and the shutdown failure goes to
# the serving loop's stderr when the escape is first detected;
# the record is freed as completed only when the recorded pid
# has exited AND the output has been quiet for the idle window.
#
# The guards from the issue stand around both: a producer with
# a remaining receiver keeps running, the final receiver leaving
# stops the producer and its descendants within the bounded
# interval (the configured idle window, the one-second kill
# grace and the reap cadence), and repeated cycles leave no
# orphans or stale records. Integration cells run against
# servers built with a shortened idle window through the
# constructor's documented test seam (idle_seconds), so the
# bound is assertable in seconds; the production default is
# untouched.

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };
die "the WebSocket module did not load: $@" if !$LOADED;

# Serving-loop warnings are captured by redirecting this
# process's stderr to a file before the integration cells: the
# serving routine shares the process's stderr, which is where
# its warn output goes, and Test::Builder's TAP handles are
# separate duplicates taken at load, so the redirection does
# not touch the TAP stream. (A __WARN__ handler doing file IO
# is not used: warnings firing inside the serving clone's
# startup make that path unreliable in this environment.)
my $WARNLOG = File::Spec->catfile( $home, 'warnings.log' );

sub _warn_tail {
    my ($offset) = @_;
    open my $fh, '<', $WARNLOG or return '';
    seek $fh, $offset, 0;
    local $/;
    my $text = <$fh>;
    close $fh;
    return $text // '';
}

sub _warn_size {
    return -s $WARNLOG // 0;
}

# Fixture skill: three long-running commands.
# pulse:     prints its pid and its forked child's pid, pulses.
# stubborn:  ignores TERM, pulses.
# daemonize: forks; the parent (the recorded pid) exits at
#            once; the child setsids into its own group and
#            keeps pulsing into the inherited output.
{
    my $skill_dir = $paths->skill_root('wsfixture');
    my $cli_dir   = File::Spec->catdir( $skill_dir, 'cli' );
    make_path($cli_dir);
    my %scripts = (
        pulse =>
"my \$child = fork();\nif (\$child == 0) { sleep 600; exit 0; }\nprint 'pid ', \$\$, ' child ', \$child, \"\\n\";\nfor my \$i ( 1 .. 600 ) { print 'pulse ', \$i, \"\\n\"; sleep 1; }\n",
        stubborn =>
"\$SIG{TERM} = 'IGNORE';\nprint 'pid ', \$\$, \"\\n\";\nfor my \$i ( 1 .. 600 ) { print 'stubborn ', \$i, \"\\n\"; sleep 1; }\n",
        daemonize =>
"use POSIX ();\nmy \$kid = fork();\nexit 0 if \$kid;\nPOSIX::setsid();\nprint 'daemon ', \$\$, \"\\n\";\nfor my \$i ( 1 .. 600 ) { print 'pulse ', \$i, \"\\n\"; sleep 1; }\n",
    );
    for my $cmd ( keys %scripts ) {
        my $file = File::Spec->catfile( $cli_dir, $cmd );
        open my $fh, '>', $file or die "cannot write fixture command: $!";
        print {$fh} "#!$^X\nuse strict; use warnings;\n\$| = 1;\n";
        print {$fh} $scripts{$cmd};
        close $fh;
        chmod 0755, $file;
    }
}

my @daemon_pids;
END { for my $pid (@daemon_pids) { kill 'TERM', $pid if $pid && kill 0, $pid } }

sub _payloads {
    my ( $sock, $identity, $seconds ) = @_;
    my @texts = Local::WebSocketProbe::ws_collect_text( $sock, $seconds );
    my @out;
    for my $text (@texts) {
        my $env = eval { $JSON->decode($text) };
        next if !$env || ref $env ne 'HASH';
        next if ( $env->{identity} // '' ) ne $identity;
        push @out, $env->{payload};
    }
    return @out;
}

sub _status_row {
    my ( $stsock, $identity, $seconds ) = @_;
    my @rows = _payloads( $stsock, 'ws:cmd@d2.ws.status', $seconds // 1 );
    my ($mine) = grep { ref $_ eq 'HASH' && ( $_->{identity} // '' ) eq $identity } @rows;
    return $mine;
}

sub _alive { my ($pid) = @_; return ( $pid && kill( 0, $pid ) ) ? 1 : 0 }

sub _start_server {
    my ($idle) = @_;
    plan skip_all => 'this perl is built without interpreter threads'
      if !$Config::Config{useithreads};
    my $port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
    my $server = Developer::Dashboard::WebSocket->new(
        paths        => $paths,
        idle_seconds => $idle,
    );
    $server->start;
    my ( $stsock, undef ) = Local::WebSocketProbe::ws_handshake( $port, host => '127.0.0.1' );
    Local::WebSocketProbe::ws_send_text( $stsock, 'ws:cmd@d2.ws.status' );
    return ( $server, $port, $stsock );
}

sub _subscribe {
    my ( $port, $identity ) = @_;
    my ( $sock, undef ) = Local::WebSocketProbe::ws_handshake( $port, host => '127.0.0.1' );
    Local::WebSocketProbe::ws_send_text( $sock, $identity );
    return $sock;
}

sub _wait_until {
    my ( $seconds, $code ) = @_;
    my $deadline = Time::HiRes::time() + $seconds;
    while ( Time::HiRes::time() < $deadline ) {
        return 1 if $code->();
        Time::HiRes::sleep(0.1);
    }
    return $code->() ? 1 : 0;
}

# ----------------------------------------------------------------
# (a) at unit level: the already-reaped pid, staged for real.
# A child of this process is spawned, killed and collected by
# the test itself - the test is the other waiter - so the pid
# the record carries is dead and already reaped before the
# shipped code is driven at it directly.
# ----------------------------------------------------------------

sub _already_reaped_pid {
    my $pid = spawn( [ $^X, '-e', 'sleep 30' ], {} );
    die "cannot spawn staging child" if !$pid;
    kill 'TERM', $pid;
    my $deadline = Time::HiRes::time() + 5;
    while ( !process_exited($pid) ) {
        die "staging child did not exit" if Time::HiRes::time() > $deadline;
        Time::HiRes::sleep(0.01);
    }
    my $got = waitpid( $pid, 0 );
    die "the test's own wait failed" if $got != $pid;
    return $pid;
}

# A real child of this process that has exited and stands
# unreaped (a zombie): the state an escape-warned producer's
# recorded pid is in at shutdown - dead, but never collected.
sub _zombie_pid {
    my $pid = spawn( [ $^X, '-e', 'sleep 30' ], {} );
    die "cannot spawn staging child" if !$pid;
    kill 'TERM', $pid;
    my $deadline = Time::HiRes::time() + 5;
    while ( !process_exited($pid) ) {
        die "staging child did not exit" if Time::HiRes::time() > $deadline;
        Time::HiRes::sleep(0.01);
    }
    return $pid;
}

sub _producer_rec {
    my ( $identity, $pid, %extra ) = @_;
    return {
        kind           => 'cmd',
        name           => 'demo',
        command        => 'wsfixture.pulse',
        args           => '',
        identity       => $identity,
        pid            => $pid,
        file           => undef,
        offset         => 0,
        partial        => '',
        subscribers    => {},
        last_empty_at  => undef,
        terminating_at => undef,
        killed         => 0,
        in_fifo        => undef,
        in_keeper      => undef,
        in_fh          => undef,
        in_queue       => '',
        %extra,
    };
}

# The unit scenarios run in a re-exec of this file (see
# _run_unit_scenario): driving the shipped reap and tick at a
# wedged record throws from the XS wait in this interpreter
# today, and repeated throws in one process leave the engine
# unstable, so each scenario gets a pristine interpreter and
# the parent asserts on its TAP. The scenario is the pin; the
# isolation is only about keeping the parent's integration
# cells in a clean process.
sub _unit_scenarios {
    return {
        reap => sub {
            my $id  = 'ws:cmd:demo:wsfixture.pulse';
            my $rec = _producer_rec( $id, _already_reaped_pid(), terminating_at => time() );
            my $state = { producers => { $id => $rec }, clients => {}, dirty => 0 };
            my $err = eval { Developer::Dashboard::WebSocket::_reap_idle( { idle_seconds => 30 }, $state ); undef } || $@;
            ok( !$err, 'the reap completes without throwing' ) or diag "threw: $err";
            ok( !exists $state->{producers}{$id}, 'the producer record is removed from the registry' );
        },
        reap_deadline => sub {
            my $id  = 'ws:cmd:demo:wsfixture.pulse';
            my $rec = _producer_rec( $id, _already_reaped_pid(),
                terminating_at => time() - 10, killed => 0 );
            my $state = { producers => { $id => $rec }, clients => {}, dirty => 0 };
            my $cfg = { idle_seconds => 30 };
            my $err1 = eval { Developer::Dashboard::WebSocket::_reap_idle( $cfg, $state ); undef } || $@;
            ok( !$err1, 'the first reap past the deadline completes without throwing' )
              or diag "threw: $err1";
            ok( !exists $state->{producers}{$id}, 'the producer record is removed' );
            my $err2 = eval { Developer::Dashboard::WebSocket::_reap_idle( $cfg, $state ); undef } || $@;
            ok( !$err2, 'a second reap over the cleared state also completes' )
              or diag "threw: $err2";
        },
        shutdown_collect => sub {
            # The Q finding on the implementation (PR 270): the
            # serving loop's shutdown block runs _terminate_command
            # over every live command producer, but for an
            # escape-warned producer whose recorded pid has
            # already exited, the escape early return skips the
            # wait - so the pid is never collected and stands as
            # a zombie until the serving process itself exits.
            my $id  = 'ws:cmd:demo:wsfixture.daemonize';
            my $pid = _zombie_pid();
            my $rec = _producer_rec( $id, $pid, escape_warned => 1 );
            my $err = eval { Developer::Dashboard::WebSocket::_terminate_command($rec); undef } || $@;
            ok( !$err, 'shutdown termination completes without throwing' )
              or diag "threw: $err";
            my $got = waitpid( $pid, 1 );    # WNOHANG is 1
            is( $got, -1,
                'the exited pid is collected by the termination, not left as a zombie' )
              or diag "the scenario's own wait still found the pid (waitpid returned $got): it was never collected";
        },
        escape_not_freed => sub {
            # The other half of the same finding: collecting the
            # pid must not free the record early during normal
            # serving. The idle reap over a listener-less
            # escape-warned producer past the idle window calls
            # the same termination; the record must still stand
            # afterwards - it is freed by its tick under the
            # quiet-output rule, not here.
            my $id  = 'ws:cmd:demo:wsfixture.daemonize';
            my $rec = _producer_rec( $id, _zombie_pid(),
                escape_warned => 1, last_empty_at => time() - 100 );
            my $state = { producers => { $id => $rec }, clients => {}, dirty => 0 };
            my $err = eval { Developer::Dashboard::WebSocket::_reap_idle( { idle_seconds => 30 }, $state ); undef } || $@;
            ok( !$err, 'the idle reap completes without throwing' ) or diag "threw: $err";
            ok( exists $state->{producers}{$id},
                'the escape-warned record is not freed early during normal serving' );
        },
    };
}

sub _run_unit_scenario {
    my ($mode) = @_;
    require Developer::Dashboard::GoRoutine;
    Developer::Dashboard::GoRoutine->import(qw(spawn process_exited wait_process));
    my $scenarios = _unit_scenarios();
    my $scenario = $scenarios->{$mode} or die "unknown unit scenario $mode";
    $scenario->();
    done_testing();
    exit 0;
}

# In the parent, one scenario per child process: the child is
# this file again, spawned through the product's own
# GoRoutine::spawn with the scenario named in the environment
# and its TAP captured to a file, with a deadline on the
# child. The parent judges the child by its TAP, not its
# exit status: a process that has driven the GoRoutine engine
# hard can die during interpreter teardown after its work is
# done, so the TAP (the plan line and every assertion present,
# none failed) is the record.
sub _run_unit_child {
    my ($mode) = @_;
    my $out    = File::Spec->catfile( $home, "unit-$mode.tap" );
    my $errf   = $out . '.err';
    my $script = File::Spec->catfile( $Bin, '1096-websocket-producer-termination.t' );
    require Developer::Dashboard::GoRoutine;
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, '-Ilib', '-Iblib/lib', '-Iblib/arch', $script ],
        { env => { D2_1096_UNIT => $mode }, stdout => $out, stderr => $errf } );
    die "cannot spawn the unit child" if !$pid;
    my $deadline = Time::HiRes::time() + 30;
    my $status;
    while (1) {
        if ( Developer::Dashboard::GoRoutine::process_exited($pid) ) {
            $status = eval { Developer::Dashboard::GoRoutine::wait_process($pid) };
            $status = -1 if !defined $status;
            last;
        }
        if ( Time::HiRes::time() > $deadline ) {
            kill 'KILL', $pid;
            $status = eval { Developer::Dashboard::GoRoutine::wait_process($pid) };
            $status = -1 if !defined $status;
            last;
        }
        Time::HiRes::sleep(0.05);
    }
    my $tap = do {
        open my $fh, '<', $out or return ( 0, '', $status );
        local $/;
        <$fh> // '';
    };
    my ($plan)   = $tap =~ /^1\.\.(\d+)\s*$/m;
    my $ok_count = () = $tap =~ /^ok /mg;
    my $not_ok   = () = $tap =~ /^not ok /mg;
    my $pass = ( defined $plan && $plan > 0 && $ok_count == $plan && $not_ok == 0 ) ? 1 : 0;
    return ( $pass, $tap, $status );
}

sub _unit_subtest {
    my ( $mode, $name ) = @_;
    subtest $name => sub {
        my ( $pass, $tap, $status ) = _run_unit_child($mode);
        ok( $pass, "the $mode scenario passes in its own process" )
          or diag "child wait status: $status\n$tap";
    };
}

if ( my $mode = $ENV{D2_1096_UNIT} ) {
    _run_unit_scenario($mode);
}

_unit_subtest( 'reap', '(a) unit: the wedged reap completes for an already-reaped pid' );

_unit_subtest( 'reap_deadline', '(a) unit: past the kill deadline the wedged branch completes, twice' );

_unit_subtest( 'shutdown_collect', '(a) unit: shutdown termination collects the exited pid of an escape-warned producer' );

_unit_subtest( 'escape_not_freed', 'guard unit: the idle reap does not free an escape-warned producer early' );

# ----------------------------------------------------------------
# Guards at integration level: the issue's own criteria on the
# healthy path (shortened idle window through the seam).
# ----------------------------------------------------------------

open my $saved_stderr, '>&', \*STDERR or die "cannot save stderr: $!";
open STDERR, '>>', $WARNLOG or die "cannot redirect stderr: $!";

subtest 'guards: receivers, the bounded stop, the escalation, clean cycles' => sub {
    my ( $server, $port, $stsock ) = _start_server(2);
    my $ID = 'ws:cmd:demo:wsfixture.pulse';

    # Two receivers: one leaves, the producer lives for the other.
    my $c1 = _subscribe( $port, $ID );
    my $c2 = _subscribe( $port, $ID );
    my @f1 = _payloads( $c1, $ID, 3 );
    my ($pid, $child) = ( $f1[0] // '' ) =~ /pid (\d+) child (\d+)/;
    ok( $pid && _alive($pid), 'the producer is running for two receivers' );
    Local::WebSocketProbe::ws_send_text( $c1, "unsubscribe $ID" );
    close $c1;
    my @f2 = _payloads( $c2, $ID, 3 );
    ok( ( grep { /^pulse / } @f2 ) >= 1, 'output keeps streaming to the remaining receiver' );
    is( $server->producer_count($ID), 1, 'the producer stands while a receiver remains' );
    ok( _alive($pid), 'the producer process is alive while a receiver remains' );

    # The final receiver leaves: producer and child stop inside
    # the bounded interval.
    my $t0 = Time::HiRes::time();
    Local::WebSocketProbe::ws_send_text( $c2, "unsubscribe $ID" );
    close $c2;
    ok( _wait_until( 15, sub { $server->producer_count($ID) == 0 } ),
        'the producer leaves the registry after the final receiver' );
    ok( !_alive($pid) && !_alive($child),
        'the producer and its child are dead inside the bounded interval' );
    diag sprintf 'final-receiver stop took %.1fs (idle window 2s)',
      Time::HiRes::time() - $t0;

    # The escalation on the healthy path: a TERM-ignoring
    # producer is still stopped inside the interval.
    my $ID2 = 'ws:cmd:demo:wsfixture.stubborn';
    my $c3 = _subscribe( $port, $ID2 );
    my @f3 = _payloads( $c3, $ID2, 3 );
    my ($spid) = ( $f3[0] // '' ) =~ /pid (\d+)/;
    Local::WebSocketProbe::ws_send_text( $c3, "unsubscribe $ID2" );
    close $c3;
    ok( _wait_until( 15, sub { $server->producer_count($ID2) == 0 && !_alive($spid) } ),
        'a TERM-ignoring producer is stopped inside the bounded interval' );

    # Repeated cycles leave no orphans and no stale records.
    my @pids;
    for my $cycle ( 1 .. 3 ) {
        my $c = _subscribe( $port, $ID );
        my @f = _payloads( $c, $ID, 2 );
        my ( $p, $k ) = ( $f[0] // '' ) =~ /pid (\d+) child (\d+)/;
        push @pids, $p, $k;
        Local::WebSocketProbe::ws_send_text( $c, "unsubscribe $ID" );
        close $c;
        _wait_until( 15, sub { $server->producer_count($ID) == 0 } );
    }
    is( $server->producer_count($ID), 0, 'no stale record after three cycles' );
    ok( !( grep { _alive($_) } @pids ), 'no orphaned producer processes after three cycles' );
    ok( _wait_until( 6, sub { !_status_row( $stsock, $ID ) } ),
        'no status row stands after the cycles' );

    eval { $server->stop };
};

# ----------------------------------------------------------------
# (a) at integration level: the wedge staged against a live
# server. The test plays the other waiter: the moment the
# producer becomes a zombie under the reap's kill, the test
# reaps it first. The staging race has two distinguishable
# outcomes (the wedged record stands, or the serving loop's own
# wait wins and the record clears cleanly); a lost race is
# retried on a fresh server, and the pin fails rather than
# passes if the wedge never stages.
# ----------------------------------------------------------------

sub _stage_wedge {
    my ( $server, $port, $identity ) = @_;
    # The caller runs this under a SIGCHLD disposition of
    # IGNORE (see the subtests): the kernel then reaps every
    # child of this process the instant it dies, so the
    # recorded pid is always already reaped before the serving
    # loop's wait reaches it - the already-reaped state, staged
    # at integration level with no race. The producer is the
    # TERM-ignoring fixture, so its death comes from the
    # reap's own kill escalation inside the window.
    my $client = _subscribe( $port, $identity );
    my @f = _payloads( $client, $identity, 3 );
    my ($pid) = ( $f[0] // '' ) =~ /pid (\d+)/;
    return ( undef, undef ) if !$pid;
    Local::WebSocketProbe::ws_send_text( $client, "unsubscribe $identity" );
    close $client;
    my $gone = _wait_until( 20, sub { !_alive($pid) } );
    return ( $pid, $gone );
}

subtest '(a) integration: a wedged termination still completes, with no repeating error' => sub {
    my $ID = 'ws:cmd:demo:wsfixture.stubborn';
    local $SIG{CHLD} = 'IGNORE';
    my ( $server, $port, $stsock ) = _start_server(2);
    my $offset = _warn_size();
    my ( $pid, $gone ) = _stage_wedge( $server, $port, $ID );
    ok( $gone, 'the producer process died under the reap escalation' );
    my $cleared = _wait_until( 12, sub { $server->producer_count($ID) == 0 } );
    ok( $cleared, 'the wedged producer leaves the registry' );
    my $count_at_clear = () = _warn_tail($offset) =~ /unable to wait for GoRoutine child process/g;
    Time::HiRes::sleep(3);
    my $count_later = () = _warn_tail($offset) =~ /unable to wait for GoRoutine child process/g;
    is( $count_later, $count_at_clear,
        'the contained wait error does not repeat once termination completes' );
    diag "wait-error occurrences in this cell: $count_later";
    eval { $server->stop };
};

subtest '(a) integration: after a wedged termination clears, the same identity restarts fresh' => sub {
    my $ID = 'ws:cmd:demo:wsfixture.stubborn';
    local $SIG{CHLD} = 'IGNORE';
    my ( $server, $port, $stsock ) = _start_server(2);
    my ( $old_pid, $gone ) = _stage_wedge( $server, $port, $ID );
    ok( $gone, 'the producer process died under the reap escalation' );
    _wait_until( 12, sub { $server->producer_count($ID) == 0 } );
    my $c = _subscribe( $port, $ID );
    my @f = _payloads( $c, $ID, 6 );
    my ($new_pid) = ( $f[0] // '' ) =~ /pid (\d+)/;
    ok( $new_pid && $new_pid != $old_pid,
        'resubscribing starts a fresh producer with a new pid' );
    ok( ( grep { /^stubborn / } @f ) >= 1, 'the fresh producer streams output' );
    close $c;
    eval { $server->stop };
};

# ----------------------------------------------------------------
# (b) at integration level: the real setsid escape.
# ----------------------------------------------------------------

subtest '(b) integration: surviving output is not presented as terminated, and the failure is reported' => sub {
    my ( $server, $port, $stsock ) = _start_server(2);
    my $ID = 'ws:cmd:demo:wsfixture.daemonize';
    my $offset = _warn_size();
    my $client = _subscribe( $port, $ID );
    my @frames = _payloads( $client, $ID, 7 );
    my ($dpid) = map { /daemon (\d+)/ ? $1 : () } @frames;
    push @daemon_pids, $dpid if $dpid;
    my @pulses = grep { /^pulse (\d+)$/ } @frames;
    my @later = grep { /^pulse (\d+)$/ && $1 >= 3 } @frames;
    ok( @later >= 1, 'output from the surviving work keeps streaming after the recorded pid exits' )
      or diag 'frames seen: ' . join( ' | ', @frames );
    ok( !( grep { /finished - stream ended/ } @frames ),
        'no stream-ended frame while surviving output is detected' );
    is( $server->producer_count($ID), 1, 'the producer record still stands' );
    my $row = _status_row( $stsock, $ID, 2 );
    ok( $row && ( $row->{producer_state} // '' ) ne 'ended',
        'the status stream keeps the producer in a non-completed state' );
    my $tail = _warn_tail($offset);
    ok( $tail =~ /ws:cmd:demo:wsfixture\.daemonize/ && $tail =~ /shutdown/i,
        'a warning naming the identity and the shutdown failure reaches stderr' );

    # Completion: once the surviving work stops and the output
    # has been quiet for the idle window, the record is freed.
    kill 'TERM', $dpid if $dpid;
    ok( _wait_until( 15, sub { $server->producer_count($ID) == 0 } ),
        'the record is freed as completed after the output stays quiet for the idle window' );
    close $client;
    eval { $server->stop };
};

done_testing();

__END__

=head1 NAME

t/1096-websocket-producer-termination.t - issue 266: a command producer's termination completes at both ends

=head1 PURPOSE

Pins the producer termination contract of issue 266: exit
confirmation that survives the recorded pid having been reaped
by another waiter, and the re-parenting escape reported rather
than presented as terminated.

=head1 WHY IT EXISTS

Issue 266: a long-running command producer was reported
terminating with zero receivers while its process remained
alive, the serving loop's stderr repeating the contained wait
error "unable to wait for GoRoutine child process: No child
processes". Replication showed two separable causes: the exit
confirmation wedges when another waiter reaps the recorded pid
first, and a command whose work re-parents out of the recorded
pid and its process group escapes supervision entirely.

=head1 WHEN TO USE

Run when changing the WebSocket producer lifecycle: the
subscription routing, the producer tick, the idle reap,
termination signalling, or the exit-confirmation path.

=head1 HOW TO USE

Run with prove as part of the suite. The unit subtests drive
the shipped reap directly over hand-built state with real
already-reaped pids, each in a re-exec of this file; the
integration subtests run real servers built with a shortened
idle window through the constructor's idle_seconds seam, the
wedged cells under a SIGCHLD disposition of IGNORE so the
recorded pid is always already reaped before the serving
loop's wait.

=head1 WHAT USES IT

The test suite; the issue 266 fix verifies against it, and
issue 267's restart case is pinned here against the wedged
state.

=head1 EXAMPLES

    prove -Ilib -Iblib/lib -Iblib/arch t/1096-websocket-producer-termination.t

=head1 EXPECTED STATE

At the pre-fix head the (a) unit subtests threw the wait error
and left the record standing, the wedged integration cells
left the producer in the registry, and the (b) cell presented
the escaped producer as finished while its daemon keeps
running; the implementation head passes all of those. At that
head one pin still fails: shutdown termination leaves an
escape-warned producer's exited pid uncollected, standing as
a zombie until the serving process exits. The guard beside
it - the idle reap must not free an escape-warned record
early - passes there and must stay green.

=cut
