use strict;
use warnings;

# A socket send on a connection the peer has already closed must
# not kill this test process before the assertion that names the
# failure runs.
$SIG{PIPE} = 'IGNORE';

use Test::More;
use Config ();
plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};
use File::Path qw(make_path);
use File::Spec;
use FindBin qw($Bin);
use IO::Socket::INET ();
use lib File::Spec->catdir( $Bin, 'lib' );
use lib File::Spec->catdir( $Bin, '..', 'lib' );
use Time::HiRes qw(sleep time);

use Local::WebSocketProbe ();

require Developer::Dashboard::Collector;
require Developer::Dashboard::CollectorRunner;
require Developer::Dashboard::FileRegistry;
require Developer::Dashboard::IndicatorStore;
require Developer::Dashboard::RuntimeManager;
require Developer::Dashboard::WebSocket;

# Scope guard for planted seam files: however the subtest that
# planted them ends - including dying before its own unlink - the
# files are removed when the guard goes out of scope, so a seam
# can never stand into a later subtest sharing this fixture home.
package Local::SeamFileGuard;

sub new {
    my ( $class, @paths ) = @_;
    return bless { paths => \@paths }, $class;
}

sub DESTROY {
    my ($self) = @_;
    unlink grep { -e } @{ $self->{paths} };
}

package main;

# ----------------------------------------------------------------
# Item 103. Pins over the dashboard's background-mode start
# (RuntimeManager::start_web in background mode, which spawns the
# staged web-foreground helper as a detached child):
#
# 1. The AC4 guard: on a clean fixture home the companion serves
#    - a client handshake completes with 101 and the first status
#    frame arrives. Green today; it holds the healthy startup
#    order the issue contrasts against.
#
# 2. The failure-visibility pin, against the ruled seam: a file
#    named ws-setup-fail in the sessions root of the server's own
#    paths makes the serving routine's setup die before it adopts
#    the listener, for as long as the file stands. While it
#    stands, the companion must not serve, and the issue's
#    signature - a successful start report standing over a bound,
#    accepting, unserved listener - must not stand either: the
#    start reports the failure, or the listener is not left bound
#    and accepting, or serving actually happens. With the file
#    removed, a fresh background start serves. At the master this
#    item opened on, no seam exists, the file is ignored and the
#    companion serves with it standing - the does-not-serve
#    assertion is the red one.
#
# 3. The restart half of the visibility pin: a service that is
#    already up is forced to restart (the item 100 ws-force-exit
#    seam) with the setup seam standing, so the restart's setup
#    fails. The ruled shape is three warned retries at the
#    supervisor's pause and then a stop, warned once as down:
#    serving must not resume, the failure warnings must reach
#    three and then stop growing, and removing the seam must not
#    revive serving - only a fresh start serves. At master the
#    supervisor retries forever at a 0.25s pause and the seam is
#    ignored, so the restart serves again: the does-not-resume
#    assertion is the red one.
#
# 4. The same-object pin: on ONE WebSocket object, a start with
#    the seam standing fails, and start again on the same object
#    with the seam removed serves, then stops clean. The other
#    pins use a fresh manager per start, so a failed start leaving
#    the object itself spent - a waitgroup count never drained, a
#    listener half-held - is visible only here.
#
# 5. The timeout-path pin: a setup that blocks past a short
#    setup_seconds (the ws-setup-block seam: the setup waits the
#    seconds the file's content carries, 10 by default) fails the
#    start with the timeout named, the listener is closed, and
#    when the blocked setup returns its cancelled generation
#    never serves; a fresh start on the same object then serves
#    once the seam is removed.
#
# 6. The corrupt-config guard: a global config that does not
#    decode makes the start report the failure and leaves nothing
#    bound. Green at master by measurement - every start path
#    re-reads the global config before anything binds - and kept
#    as a guard, never as the visibility pin.
#
# One fixture home serves the whole file: the folder registry is
# a process-wide singleton, so a second home in the same process
# would poison the first one's paths. The parent process's
# app_builder is never invoked on the background path - the
# child builds its own web stack inside the staged helper - so
# the builder here only has to exist.
# ----------------------------------------------------------------

my $REPO = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );

my %FIXTURE;

sub _fixture {
    return \%FIXTURE if $FIXTURE{paths};
    my $home = Local::WebSocketProbe::make_home();
    # The registry binds to $ENV{HOME} at construction, so the
    # fixture home must be the ambient home while it is built.
    local $ENV{HOME} = $home;
    my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
    my $files  = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $runner = Developer::Dashboard::CollectorRunner->new(
        collectors => Developer::Dashboard::Collector->new( paths => $paths ),
        files      => $files,
        indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
        paths      => $paths,
    );
    %FIXTURE = (
        home   => $home,
        paths  => $paths,
        config => $config,
        files  => $files,
        runner => $runner,
    );
    return \%FIXTURE;
}

sub _manager {
    my ($f) = @_;
    return Developer::Dashboard::RuntimeManager->new(
        app_builder => sub { die "the background path never builds in the parent\n" },
        config      => $f->{config},
        files       => $f->{files},
        paths       => $f->{paths},
        runner      => $f->{runner},
    );
}

# Polls the companion for up to $seconds: returns (handshake_ok,
# first_status_frame). The status command from a loopback peer
# needs no session (item 92); its first snapshot is the first
# status frame. A completed handshake whose first frame has not
# arrived inside the inner window does not end the check: polling
# continues within the outer deadline, and only the deadline
# expiring settles the answer.
sub _serve_check {
    my ( $ws_port, $seconds ) = @_;
    my $deadline = time() + $seconds;
    my $handshake_seen = 0;
    while ( time() < $deadline ) {
        my ( $sock, $status ) = Local::WebSocketProbe::ws_handshake($ws_port);
        if ( $sock && defined $status && $status =~ /101/ ) {
            $handshake_seen = 1;
            Local::WebSocketProbe::ws_send_text( $sock, 'ws:cmd@d2.ws.status' );
            my $until = time() + 3;
            $until = $deadline if $deadline < $until;
            while ( time() < $until ) {
                my ( $op, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, 1 );
                next if !defined $op;
                if ( defined $payload && $payload =~ /d2\.ws\.status/ ) {
                    close $sock;
                    return ( 1, $payload );
                }
            }
            close $sock;
        }
        else {
            close $sock if $sock;
        }
        sleep 0.25;
    }
    return ( $handshake_seen ? 1 : 0, undef );
}

sub _accepting {
    my ($port) = @_;
    my $sock = IO::Socket::INET->new(
        PeerAddr => '127.0.0.1', PeerPort => $port, Proto => 'tcp', Timeout => 2,
    );
    return 0 if !$sock;
    close $sock;
    return 1;
}

sub _start {
    my ( $f, $http_port, $ws_port ) = @_;
    Local::WebSocketProbe::set_web_config( $f->{config},
        { host => '127.0.0.1', port => $http_port, websocket_port => $ws_port } );
    my $runtime = _manager($f);
    my $pid     = eval { $runtime->start_web( host => '127.0.0.1', port => $http_port, workers => 1 ) };
    return ( $runtime, $pid, $@ );
}

subtest 'background-mode start: handshake and first status frame' => sub {
    my $f = _fixture();
    local $ENV{HOME} = $f->{home};
    local $ENV{DEVELOPER_DASHBOARD_REPO_LIB} = File::Spec->catdir( $REPO, 'lib' );
    my $http_port = Local::WebSocketProbe::free_port();
    my $ws_port   = Local::WebSocketProbe::free_port();

    my ( $runtime, $pid, $start_error ) = _start( $f, $http_port, $ws_port );
    ok( $pid, 'the background start reports a running service' )
      or diag "start_web failed: $start_error";

    # The companion starts inside the child before its HTTP
    # service runs, and start_web returns once the HTTP port
    # accepts, so the websocket handshake should complete at
    # once; the deadline only absorbs process startup jitter.
    my ( $handshake, $frame ) = $pid ? _serve_check( $ws_port, 30 ) : ( 0, undef );
    ok( $handshake, 'a client handshake completes with 101 against the background service' );
    ok( $frame,     'the first status frame arrives from the background service' );

    # Teardown always runs: the background child must not outlive
    # the test.
    eval { $runtime->stop_web };
    ok( !$pid || !kill( 0, $pid ), 'the background service is stopped at the end' );
};

subtest 'a setup failure leaves no bound, accepting, unserved listener' => sub {
    my $f = _fixture();
    local $ENV{HOME} = $f->{home};
    local $ENV{DEVELOPER_DASHBOARD_REPO_LIB} = File::Spec->catdir( $REPO, 'lib' );
    my $http_port = Local::WebSocketProbe::free_port();
    my $ws_port   = Local::WebSocketProbe::free_port();

    # The ruled seam: while this file stands in the sessions root
    # of the server's own paths, the serving routine's setup dies
    # before it adopts the listener.
    my $sessions_root = $f->{paths}->sessions_root;
    make_path($sessions_root) if !-d $sessions_root;
    my $seam = File::Spec->catfile( $sessions_root, 'ws-setup-fail' );
    open my $sf, '>', $seam or die "plant the seam file: $!";
    close $sf;
    my $seam_guard = Local::SeamFileGuard->new($seam);

    my ( $runtime, $pid, $start_error ) = _start( $f, $http_port, $ws_port );
    my $start_failed = !$pid || $start_error ? 1 : 0;

    # The observation window: long enough for a healthy companion
    # to be answering (the guard above answers at once) and for a
    # failed first setup to settle under the ruled design.
    my ( $handshake, $frame ) = _serve_check( $ws_port, 15 );
    my $served    = $handshake && $frame ? 1 : 0;
    my $accepting = _accepting($ws_port);

    ok( !$served, 'while ws-setup-fail stands, the companion does not serve' );
    ok( $start_failed || !$accepting || $served,
        'the issue signature does not stand: no successful start report over a bound, accepting, unserved listener' );

    eval { $runtime->stop_web } if $pid;
    ok( !_accepting($ws_port),
        'after the stop, the websocket port does not remain bound and accepting' );

    # With the file removed, the guard shape serves.
    unlink $seam;
    my $http2 = Local::WebSocketProbe::free_port();
    my $ws2   = Local::WebSocketProbe::free_port();
    my ( $runtime2, $pid2, $error2 ) = _start( $f, $http2, $ws2 );
    ok( $pid2, 'with ws-setup-fail removed, a fresh background start reports a running service' )
      or diag "start_web failed: $error2";
    my ( $handshake2, $frame2 ) = $pid2 ? _serve_check( $ws2, 30 ) : ( 0, undef );
    ok( $handshake2, 'with ws-setup-fail removed, the handshake completes with 101' );
    ok( $frame2,     'with ws-setup-fail removed, the first status frame arrives' );
    eval { $runtime2->stop_web } if $pid2;
    ok( !$pid2 || !kill( 0, $pid2 ), 'the recovery service is stopped at the end' );
};

subtest 'a restart whose setup fails retries three times and stops as down' => sub {
    my $f = _fixture();
    local $ENV{HOME} = $f->{home};
    local $ENV{DEVELOPER_DASHBOARD_REPO_LIB} = File::Spec->catdir( $REPO, 'lib' );
    my $http_port = Local::WebSocketProbe::free_port();
    my $ws_port   = Local::WebSocketProbe::free_port();

    my ( $runtime, $pid, $start_error ) = _start( $f, $http_port, $ws_port );
    ok( $pid, 'restart pin: the background start reports a running service' )
      or diag "start_web failed: $start_error";
    my ( $handshake, $frame ) = $pid ? _serve_check( $ws_port, 30 ) : ( 0, undef );
    ok( $handshake && $frame, 'restart pin: the service serves before the restart is forced' );

    # The serving loop's failure warnings land in the background
    # child's stderr log; baseline the count before forcing
    # anything.
    my $stderr_log = $f->{files}->dashboard_log . '.stderr';
    my $fail_count = sub {
        return 0 if !-f $stderr_log;
        open my $lf, '<', $stderr_log or return 0;
        my $n = 0;
        while ( my $line = <$lf> ) { $n++ if $line =~ /^websocket serving loop failed:/; }
        close $lf;
        return $n;
    };
    my $baseline = $fail_count->();

    # Force the restart's setup to fail: the item 100 exit seam
    # ends the current routine, and the setup seam stands in the
    # restart's way.
    my $sessions_root = $f->{paths}->sessions_root;
    make_path($sessions_root) if !-d $sessions_root;
    my $exit_seam  = File::Spec->catfile( $sessions_root, 'ws-force-exit' );
    my $setup_seam = File::Spec->catfile( $sessions_root, 'ws-setup-fail' );
    for my $seam ( $exit_seam, $setup_seam ) {
        open my $sf, '>', $seam or die "plant the seam file: $!";
        close $sf;
    }
    my $seam_guard = Local::SeamFileGuard->new( $exit_seam, $setup_seam );

    # Serving stops: the current routine exits on its seam.
    my $down = 0;
    my $deadline = time() + 20;
    while ( time() < $deadline ) {
        my ( $sock, $status ) = Local::WebSocketProbe::ws_handshake($ws_port);
        if ( !$sock || !defined $status || $status !~ /101/ ) { $down = 1; close $sock if $sock; last; }
        close $sock;
        sleep 0.5;
    }
    ok( $down, 'restart pin: serving stops when the routine is forced out' );

    # Release the exit seam only: the restart now runs, and its
    # setup meets the setup seam. The ruled shape is three warned
    # retries at the supervisor's pause and then a stop, warned
    # once as down - so serving must never resume, the failure
    # warnings must reach three past the baseline, and then they
    # must stop growing while serving stays down.
    unlink $exit_seam;
    my $resumed = 0;
    my $settled = 0;
    $deadline = time() + 75;
    my $last_count = -1;
    my $stable_reads = 0;
    while ( time() < $deadline ) {
        my ( $sock, $status ) = Local::WebSocketProbe::ws_handshake($ws_port);
        if ( $sock && defined $status && $status =~ /101/ ) { $resumed = 1; close $sock; last; }
        close $sock if $sock;
        my $count = $fail_count->();
        if ( $count >= $baseline + 3 ) {
            if ( $count == $last_count ) {
                $stable_reads++;
                if ( $stable_reads >= 2 ) { $settled = 1; last; }
            }
            else { $stable_reads = 0; }
            $last_count = $count;
        }
        sleep 3;
    }
    ok( !$resumed, 'restart pin: serving does not resume into the failing setup' );
    ok( $fail_count->() >= $baseline + 3,
        'restart pin: the setup failure is warned through its retries' );
    ok( $settled, 'restart pin: after the retries the supervisor stops - the warnings stop growing and serving stays down' );

    # The supervisor has stopped as down: removing the setup seam
    # does not revive serving on its own.
    unlink $setup_seam;
    my $revived = 0;
    $deadline = time() + 15;
    while ( time() < $deadline ) {
        my ( $sock, $status ) = Local::WebSocketProbe::ws_handshake($ws_port);
        if ( $sock && defined $status && $status =~ /101/ ) { $revived = 1; close $sock; last; }
        close $sock if $sock;
        sleep 0.5;
    }
    ok( !$revived, 'restart pin: with the supervisor down, removing the seam does not revive serving' );

    eval { $runtime->stop_web } if $pid;
    my $http2 = Local::WebSocketProbe::free_port();
    my $ws2   = Local::WebSocketProbe::free_port();
    my ( $runtime2, $pid2, $error2 ) = _start( $f, $http2, $ws2 );
    ok( $pid2, 'restart pin: a fresh background start reports a running service' )
      or diag "start_web failed: $error2";
    my ( $handshake2, $frame2 ) = $pid2 ? _serve_check( $ws2, 30 ) : ( 0, undef );
    ok( $handshake2 && $frame2, 'restart pin: the fresh start serves' );
    eval { $runtime2->stop_web } if $pid2;
};

subtest 'the same websocket object starts again after a failed start' => sub {
    my $f = _fixture();
    local $ENV{HOME} = $f->{home};
    local $ENV{DEVELOPER_DASHBOARD_REPO_LIB} = File::Spec->catdir( $REPO, 'lib' );
    my $ws_port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $f->{config},
        { host => '127.0.0.1', websocket_port => $ws_port } );

    my $sessions_root = $f->{paths}->sessions_root;
    make_path($sessions_root) if !-d $sessions_root;
    my $seam = File::Spec->catfile( $sessions_root, 'ws-setup-fail' );
    open my $sf, '>', $seam or die "plant the seam file: $!";
    close $sf;
    my $seam_guard = Local::SeamFileGuard->new($seam);

    # The sequence is bounded: if a failed start leaves the object
    # in a state where a later start or stop blocks, the bound
    # names the phase instead of hanging the file.
    my $phase = 'construct';
    my ( $first_error, $second_error, $handshake, $frame );
    eval {
        local $SIG{ALRM} = sub { die "same-object sequence bound reached during: $phase\n" };
        alarm 90;
        my $server = Developer::Dashboard::WebSocket->new( paths => $f->{paths} );

        $phase = 'first start, seam standing';
        eval { $server->start };
        $first_error = $@;

        $phase = 'second start, seam removed';
        unlink $seam;
        eval { $server->start };
        $second_error = $@;

        $phase = 'serve check';
        ( $handshake, $frame ) = !$second_error ? _serve_check( $ws_port, 30 ) : ( 0, undef );

        $phase = 'stop';
        eval { $server->stop };
        alarm 0;
    };
    my $sequence_error = $@;
    ok( !$sequence_error, 'same object: the start, start-again, serve and stop sequence completes inside its bound' )
      or diag $sequence_error;
    ok( $first_error, 'same object: the first start, with ws-setup-fail standing, dies carrying the setup error' );
    ok( !$second_error, 'same object: with the seam removed, start on the same object succeeds' )
      or diag "second start failed: $second_error";
    ok( $handshake && $frame, 'same object: the same object serves after the failed start' );
    ok( !_accepting($ws_port), 'same object: after the stop, the websocket port does not remain bound and accepting' );
};

subtest 'a setup that outlasts setup_seconds fails the start and its generation never serves' => sub {
    my $f = _fixture();
    local $ENV{HOME} = $f->{home};
    local $ENV{DEVELOPER_DASHBOARD_REPO_LIB} = File::Spec->catdir( $REPO, 'lib' );
    my $ws_port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $f->{config},
        { host => '127.0.0.1', websocket_port => $ws_port } );

    # The blocking seam: while ws-setup-block stands in the
    # sessions root, the serving routine's setup waits the
    # seconds its content carries (10 when the content is empty
    # or unparsable) before proceeding. Four seconds here: safely
    # past this object's one-second setup wait, short enough to
    # observe the setup return.
    my $sessions_root = $f->{paths}->sessions_root;
    make_path($sessions_root) if !-d $sessions_root;
    my $block = File::Spec->catfile( $sessions_root, 'ws-setup-block' );
    open my $bf, '>', $block or die "plant the block seam file: $!";
    print {$bf} "4\n";
    close $bf;
    my $seam_guard = Local::SeamFileGuard->new($block);

    my $phase = 'construct';
    my ( $start_error, $second_error, $handshake, $frame, $served_after_return );
    eval {
        local $SIG{ALRM} = sub { die "timeout-path sequence bound reached during: $phase\n" };
        alarm 90;
        my $server = Developer::Dashboard::WebSocket->new(
            paths         => $f->{paths},
            setup_seconds => 1,
        );

        $phase = 'start against the blocking setup';
        my $began = time();
        eval { $server->start };
        $start_error = $@;

        $phase = 'the cancelled generation stays dark';
        ok( !_accepting($ws_port),
            'timeout path: after the timed-out start, the websocket port does not accept' );
        # Wait until the blocked setup has returned (the block is
        # four seconds from the setup's start), then give the
        # cancelled generation a window in which serving would
        # show if it were ever going to.
        my $wait = $began + 6 - time();
        sleep $wait if $wait > 0;
        my ( $late_handshake, $late_frame ) = _serve_check( $ws_port, 5 );
        $served_after_return = ( $late_handshake && $late_frame ) ? 1 : 0;

        $phase = 'fresh start on the same object';
        unlink $block;
        eval { $server->start };
        $second_error = $@;
        ( $handshake, $frame ) = !$second_error ? _serve_check( $ws_port, 30 ) : ( 0, undef );

        $phase = 'stop';
        eval { $server->stop };
        alarm 0;
    };
    my $sequence_error = $@;
    ok( !$sequence_error, 'timeout path: the sequence completes inside its bound' )
      or diag $sequence_error;
    ok( $start_error && $start_error =~ /did not complete within 1 seconds/,
        'timeout path: start dies naming the setup timeout' )
      or diag "start error: $start_error";
    ok( !$served_after_return,
        'timeout path: the cancelled generation never serves after its setup returns' );
    ok( !$second_error, 'timeout path: with the seam removed, start on the same object succeeds' )
      or diag "second start failed: $second_error";
    ok( $handshake && $frame, 'timeout path: the fresh start on the same object serves' );
    ok( !_accepting($ws_port),
        'timeout path: after the stop, the websocket port does not remain bound and accepting' );
};

subtest 'a corrupt global config makes the start report the failure' => sub {
    my $f = _fixture();
    local $ENV{HOME} = $f->{home};
    local $ENV{DEVELOPER_DASHBOARD_REPO_LIB} = File::Spec->catdir( $REPO, 'lib' );
    my $http_port = Local::WebSocketProbe::free_port();
    my $ws_port   = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $f->{config},
        { host => '127.0.0.1', port => $http_port, websocket_port => $ws_port } );

    # Runs last in the file: it corrupts the fixture's shared
    # global config, and nothing after it needs the config.
    my $gfile = $f->{config}->_global_config_file;
    open my $out, '>', $gfile or die "corrupt the global config: $!";
    print {$out} "{ this is not json ";
    close $out;

    # Not through _start: its set_web_config would meet the
    # corrupt file outside the eval. The start itself is what
    # must report the failure.
    my $runtime = _manager($f);
    my $pid     = eval { $runtime->start_web( host => '127.0.0.1', port => $http_port, workers => 1 ) };
    my $start_error = $@;
    ok( !$pid && $start_error, 'a corrupt global config makes the start report the failure' );
    ok( !_accepting($ws_port),   'the websocket port is not left bound' );
    ok( !_accepting($http_port), 'the HTTP port is not left bound' );
    eval { $runtime->stop_web };
};

done_testing();

__END__

=pod

=head1 NAME

t/1084-websocket-background-startup.t - the background-mode startup guard and setup-failure visibility pin

=head1 PURPOSE

Pins item 103: the dashboard started in background mode serves its
websocket companion on a clean home; a serving setup failure cannot
leave a bound, accepting, unserved listener standing behind a
successful start report; and a corrupt global config makes the start
report the failure.

=head1 WHY IT EXISTS

On the affected install the listener stood bound and accepting with
HTTP healthy while no websocket accept was ever answered from the
start: the serving routine's setup phase died (or stalled) and
nothing made the failure visible - the start reported success on the
HTTP port alone, and the companion's own listener reference kept the
socket bound for the life of the process.

=head1 WHEN TO USE

Run it when the web startup, the websocket companion's start or
setup path, the supervisor, or the RuntimeManager background
machinery changes.

=head1 HOW TO USE

Run with prove in the usual way. It starts real background web
service children on free loopback ports inside one fixture home and
stops them again at the end. The visibility subtest plants the ruled
ws-setup-fail seam file in the fixture's sessions root and removes
it again inside the subtest.

=head1 WHAT USES IT

Nothing in the product uses this file; it is a test.

=head1 EXAMPLES

    prove -Ilib -Iblib/lib -Iblib/arch t/1084-websocket-background-startup.t

=head1 EXPECTED STATE

At the item 103 fix: all tests pass. At the master the item opened
on, the corrupt-config guard is already green (every start path
re-reads the global config before anything binds); the first-setup
visibility subtest fails on its does-not-serve assertion (no seam
exists, the planted file is ignored, and the companion serves with
it standing); and the restart subtest fails on its does-not-resume
assertion (the seam is ignored, so the forced restart serves
again, where the ruled shape retries three times and stops). The
same-object subtest pins that a failed start leaves the WebSocket
object itself reusable: start again on the same object serves. The
timeout-path subtest pins the bounded setup wait: a setup blocked
past setup_seconds fails the start with the timeout named, and its
cancelled generation never serves when the setup returns.

=cut
