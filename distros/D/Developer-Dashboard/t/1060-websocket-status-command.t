use strict;
use warnings;

use File::Spec;
use FindBin qw($Bin);
use IO::Socket::INET;
use JSON::PP ();
use Test::More;
use Config ();
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;

# Item 84 part 2 (Ryan's plan of record, 9 Dec 2026; rulings on
# Faye's reflection the same day), pinned through the probe
# harness in the item 80 pattern:
# - S1 to S7 for the built-in ws:cmd@d2.ws.status subscription:
#   the session gate, the snapshot's summary and per-identity rows
#   with every planned field, the 2 second cadence (a zero CPU
#   reading on an idle producer is acceptable), live membership,
#   one shared producer with the idle rule, the owner field from
#   the handshake Referer against the endpoint label, and the
#   status identity's own row.
# - The unsubscribe verb (ruling (b)): "unsubscribe <identity>"
#   removes the identity from the connection at once, an unknown
#   identity draws a named refusal and the connection stays open,
#   and the last listener leaving hands the identity to the
#   existing idle machinery; resubscribe then re-primes.
# - J5 as revised: a non-grammar frame on an open subscription
#   draws the protocol error frame (the t/1067 shape, one bare
#   frame beginning "Protocol error:") and the connection stays
#   open - the bridge invents no input channel, and neither
#   does this pin.
#
# Mechanism and rulings relayed by Ryan from Robin's preparation
# (9 Dec 2026): d2.ws.status is an internal producer behind the
# cmd grammar, not an external dotted command - these pins hold
# only subscriber-visible behaviour and do not touch the
# mechanism. last_output is the producer's own output only, never
# a server-generated frame; a shared identity's owner is the
# producer's creator, not its latest joiner; and an internal
# producer's pid, CPU and memory figures are the hosting web
# process's, pinned here for presence and shape only.

# Item 96 re-pin (10 Dec 2026): S1 originally presented its
# sessionless client from 127.0.0.1, which item 92 exempts -
# the gate admits a loopback command peer with no session, so
# the refusal S1 expects can only be drawn by a genuinely
# non-loopback peer. S1 now runs in its own block at the end of
# this file, on a wide bind, presenting through the machine's
# non-loopback interface address (the t/1077 mechanism) and
# skipping by name where the environment cannot present one.
# The refusal expectation itself is unchanged.

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $port = Local::WebSocketProbe::free_port();
Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );

my $store  = Developer::Dashboard::Collector->new( paths => $paths );
my $runner = Developer::Dashboard::CollectorRunner->new(
    collectors => $store,
    files      => $files,
    indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    paths      => $paths,
);

# Fixture teardown: every loop this file starts is reaped at
# interpreter end, pass or fail. A collector daemon left behind
# outlives its temporary home and loads the box the proofs are
# timed on (Peter's sweep of the AMD64 leg, 9 Dec 2026).
my @started_loops;
END { for my $name (@started_loops) { eval { $runner->stop_loop($name) } } }

my $job = {
    name     => 'indrun',
    command  => q{perl -e "print qq(indrun tick ), time(), qq(\n)"},
    cwd      => 'home',
    interval => 1,
};
$store->write_job($job);
my $loop_pid;
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::CollectorRunner::sleep = sub {
        my ($seconds) = @_;
        return Time::HiRes::sleep($seconds) if !defined $seconds;
        return Time::HiRes::sleep( $seconds < 1 ? $seconds : 1 );
    };
    $loop_pid = $runner->start_loop($job);
}
push @started_loops, 'indrun';
ok( $loop_pid, 'the fixture collector loop starts' );
Time::HiRes::sleep(2.4);

my $COOKIE;
{
    require Developer::Dashboard::Auth;
    require Developer::Dashboard::SessionStore;
    my $auth = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
    $auth->add_user( username => 'ws-helper', password => 'ws-helper-password' );
    my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
    my $session  = $sessions->create( username => 'ws-helper', remote_addr => '127.0.0.1' );
    $COOKIE = 'dashboard_session=' . $session->{session_id};
}

my $server = $LOADED ? Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 2 ) : undef;
my $started = $server && eval { $server->start; 1 };
SKIP: {
    skip 'this perl is built without interpreter threads', 1
      if !$Config::Config{useithreads};
    ok( $started, 'the WebSocket server starts with a 2 second idle window' );
}

my $JSON = JSON::PP->new->allow_nonref;
my $STATUS_ID = 'ws:cmd@d2.ws.status';
my @ROW_FIELDS = qw(identity owner service activity subscribed uptime_seconds
  receivers cpu_percent memory_percent last_output producer_state producer_pid);

sub connect_client {
    my (%opts) = @_;
    my ( $sock, undef ) = Local::WebSocketProbe::ws_handshake( $port, %opts );
    return $sock;
}
sub summary_concepts {
    my ($obj) = @_;
    return 0 if !$obj || ref($obj) ne 'HASH' || exists $obj->{identity};
    my $inner = $obj;
    for my $key ( keys %$obj ) {
        if ( ( $key =~ /server|summary/ ) && ref( $obj->{$key} ) eq 'HASH' ) { $inner = $obj->{$key}; last; }
    }
    my $found = 0;
    for my $concept (qw(uptime subscription receiver cpu memor)) {
        $found++ if grep { /$concept/i } keys %$inner;
    }
    return $found;
}
sub parse_snapshots {
    my (@frames) = @_;
    my @snapshots;
    my $current;
    # Item 87 re-pin: every producer frame is an envelope, and the
    # summary object and each row object travel as envelope payloads
    # (their nature kept), so the snapshot is assembled from payloads.
    for my $frame (@frames) {
        my $env = eval { $JSON->decode($frame) };
        next if !$env || ref($env) ne 'HASH' || !exists $env->{identity};
        my $obj = $env->{payload};
        next if !$obj || ref($obj) ne 'HASH';
        if ( summary_concepts($obj) >= 4 ) {
            $current = { summary => $obj, rows => {} };
            push @snapshots, $current;
        }
        elsif ( $current && defined $obj->{identity} ) {
            $current->{rows}{ $obj->{identity} } = $obj;
        }
    }
    return @snapshots;
}
sub read_frames_for {
    my ( $sock, $seconds ) = @_;
    my @frames;
    my $deadline = time() + $seconds;
    while ( time() < $deadline ) {
        my ( undef, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, 1 );
        push @frames, $payload if defined $payload;
    }
    return @frames;
}
sub await_snapshot {
    my ( $sock, $seconds, $accept ) = @_;
    my @frames;
    my $deadline = time() + $seconds;
    while ( time() < $deadline ) {
        my ( undef, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, 1 );
        push @frames, $payload if defined $payload;
        my @snapshots = parse_snapshots(@frames);
        for my $snapshot (@snapshots) {
            return $snapshot if $accept->($snapshot);
        }
    }
    return undef;
}
sub await_frame_matching {
    my ( $sock, $seconds, $regex ) = @_;
    my $deadline = time() + $seconds;
    while ( time() < $deadline ) {
        my ( undef, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, 1 );
        return $payload if defined $payload && $payload =~ $regex;
    }
    return undef;
}
sub last_output_text {
    my ($row) = @_;
    return '' if !$row;
    my $lo = $row->{last_output};
    return ref($lo) eq 'HASH' ? ( $lo->{text} // $lo->{line} // '' ) : ( $lo // '' );
}

# The non-loopback presentation (the t/1077 mechanism, item 96):
# the machine's own non-loopback interface address, proven
# reachable by a spawned probe before it is used, or undef where
# this environment cannot present a non-loopback peer at all.
sub lan_ip {
    my $s = IO::Socket::INET->new(
        PeerAddr => '192.0.2.1', PeerPort => 9, Proto => 'udp' );
    return undef if !$s;
    my $ip = $s->sockhost;
    return undef if !$ip || $ip eq '127.0.0.1' || $ip eq '0.0.0.0';
    my $listener = IO::Socket::INET->new(
        LocalAddr => '0.0.0.0', LocalPort => 0,
        Proto => 'tcp', Listen => 1, ReuseAddr => 1,
    );
    return undef if !$listener;
    my $port = $listener->sockport;
    require Developer::Dashboard::GoRoutine;
    my $probe = "use IO::Socket::INET (); my \$c = IO::Socket::INET->new( PeerAddr => '$ip', PeerPort => $port, Proto => 'tcp', Timeout => 3 ); exit( \$c ? 0 : 1 );";
    my $pid = Developer::Dashboard::GoRoutine::spawn( [ $^X, '-e', $probe ], {} );
    my $deadline = time() + 8;
    my $exited;
    while ( time() < $deadline ) {
        if ( Developer::Dashboard::GoRoutine::process_exited($pid) ) { $exited = 1; last }
        Time::HiRes::sleep(0.1);
    }
    if ( !$exited ) {
        Developer::Dashboard::GoRoutine::terminate_process( $pid, 'KILL' );
        close $listener;
        return undef;
    }
    my $status = Developer::Dashboard::GoRoutine::wait_process($pid);
    close $listener;
    return ( defined $status && $status == 0 ) ? $ip : undef;
}

# A send to a socket whose far end never really arrived must
# fail, never kill this file before its cleanup runs.
$SIG{PIPE} = 'IGNORE';

SKIP: {
    skip 'server did not start', 28 if !$started;

    # S1 lives in its own block after this one (the item 96
    # re-pin): since item 92 a loopback peer is exempt from the
    # session gate, so the refusal S1 pins can only be drawn by
    # a non-loopback presentation, on a wide bind.

    # The status client proper, and the collector client whose
    # handshake carries a Referer (S6's material).
    my $S = connect_client( cookie => $COOKIE );
    Local::WebSocketProbe::ws_send_text( $S, $STATUS_ID );
    my $C1 = connect_client( referer => 'http://127.0.0.1:7890/pages/home' );
    Local::WebSocketProbe::ws_send_text( $C1, 'ws:collector:indrun' );

    # S2 and S7: a first snapshot promptly, complete in its fields,
    # carrying the status identity's own row and the collector's.
    my $first = await_snapshot( $S, 8, sub { $_[0]{rows}{$STATUS_ID} && $_[0]{rows}{'ws:collector:indrun'} } );
    ok( $first, 'S2: a first snapshot arrives promptly with both live identities' );
    is( summary_concepts( $first->{summary} ), 5,
        'S2: the summary carries uptime, subscriptions, receivers, CPU and memory' )
      if $first;
    my $fields_missing = 0;
    if ($first) {
        for my $row ( values %{ $first->{rows} } ) {
            for my $field (@ROW_FIELDS) {
                $fields_missing++ if !exists $row->{$field};
            }
            my @lo = grep { /^last_output/ } keys %$row;
            $fields_missing++
              if !( @lo >= 2 || ref( $row->{last_output} ) eq 'HASH' );
        }
    }
    is( $fields_missing, 0, 'S2: every row carries every planned field, last_output with its time' );
    ok( $first && $first->{rows}{$STATUS_ID}, 'S7: the status identity lists its own row' );

    # S6: the owner field separates the two handshake shapes.
    my $indrun_row = $first ? $first->{rows}{'ws:collector:indrun'} : undef;
    like( $indrun_row->{owner} // '', qr{pages/home},
        'S6: a Referer handshake shows its page in the owner field' );
    # The last_output read awaits a snapshot whose indrun row
    # shows a tick: the first snapshot can land before the
    # collector's first tick reaches its output file, leaving
    # last_output empty at that instant - a race in the read,
    # repaired in the J5 shape on Ryan's ruling (9 Dec 2026).
    my $tick_snap = await_snapshot( $S, 10,
        sub { last_output_text( $_[0]{rows}{'ws:collector:indrun'} ) =~ /indrun tick/ } );
    like( $tick_snap ? last_output_text( $tick_snap->{rows}{'ws:collector:indrun'} ) : '',
        qr/indrun tick/,
        'S2: last_output carries the producer own output, the collector tick line' );
    my $own_row = $first ? $first->{rows}{$STATUS_ID} : undef;
    ok( defined $own_row->{owner} && length $own_row->{owner} && $own_row->{owner} !~ /pages\/home/,
        'S6: a handshake without a Referer shows the endpoint label instead' );

    # S3: the cadence - a second summary about 2 seconds on, with
    # the status row's uptime advanced (CPU may honestly read 0).
    my $t0 = time();
    my @two = read_frames_for( $S, 7 );
    my @snaps = parse_snapshots(@two);
    ok( scalar(@snaps) >= 1, 'S3: snapshots repeat without any client traffic' );
    my $uptime_moved = 0;
    if ( $first && @snaps ) {
        my $before = $first->{rows}{$STATUS_ID}{uptime_seconds} // 0;
        my $after  = $snaps[-1]{rows}{$STATUS_ID}{uptime_seconds} // 0;
        $uptime_moved = $after > $before;
    }
    ok( $uptime_moved, 'S3: the status row uptime advances between snapshots' );

    # S4: membership and receivers move live.
    my $C2 = connect_client();
    Local::WebSocketProbe::ws_send_text( $C2, 'ws:collector:indrun' );
    my $two_receivers = await_snapshot( $S, 8,
        sub { ( $_[0]{rows}{'ws:collector:indrun'}{receivers} // 0 ) == 2 } );
    ok( $two_receivers, 'S4: a second listener moves the row receivers to 2' );
    like( $two_receivers ? ( $two_receivers->{rows}{'ws:collector:indrun'}{owner} // '' ) : '',
        qr{pages/home},
        'S6: the owner stays the producer creator page after a second listener joins' );
    Local::WebSocketProbe::ws_send_text( $C2, 'unsubscribe ws:collector:indrun' );
    my $one_receiver = await_snapshot( $S, 8,
        sub { ( $_[0]{rows}{'ws:collector:indrun'}{receivers} // 0 ) == 1 } );
    ok( $one_receiver, 'S4: the unsubscribe verb drops the receivers back to 1 at once' );
    close $C2;
    close $C1;
    my $gone = await_snapshot( $S, 8, sub { !$_[0]{rows}{'ws:collector:indrun'} } );
    ok( $gone, 'S4: an identity whose listeners have all left disappears from the rows' );

    # The unsubscribe verb itself: accept, refusal, idle, re-prime.
    my $C3 = connect_client();
    Local::WebSocketProbe::ws_send_text( $C3, 'ws:collector:indrun' );
    my @prime = read_frames_for( $C3, 4 );
    ok( grep( /indrun tick/, @prime ) >= 1, 'verb setup: the collector subscription primes and flows' );
    Local::WebSocketProbe::ws_send_text( $C3, 'unsubscribe ws:collector:indrun' );
    # Frames already in flight when the verb lands are tolerated:
    # a tick written before the unsubscribe can still be on its
    # way to the socket. The drain window lets those land; the
    # silence window after it is what the assertion judges - a
    # producer still running would tick through it every second.
    # (The same read race as J5 and the S2 last_output read,
    # repaired on Ryan's ruling, 9 Dec 2026.)
    my @in_flight = read_frames_for( $C3, 2 );
    my @after_unsub = read_frames_for( $C3, 3 );
    ok( !grep( /refus/i, @in_flight )
          && !grep( /refus/i, @after_unsub )
          && !grep( /indrun tick/, @after_unsub ),
        'the unsubscribe verb is accepted in silence and the stream stops' );
    my $producer_gone = 0;
    for ( 1 .. 12 ) {
        if ( $server->producer_count('ws:collector:indrun') == 0 ) { $producer_gone = 1; last; }
        Time::HiRes::sleep(0.5);
    }
    ok( $producer_gone, 'the last listener leaving hands the producer to the idle machinery' );
    Local::WebSocketProbe::ws_send_text( $C3, 'unsubscribe ws:collector:indrun' );
    my ( undef, $verb_refusal ) = Local::WebSocketProbe::ws_recv_frame( $C3, 5 );
    like( $verb_refusal // '', qr/refus/i, 'an unsubscribe for an identity not held is refused by name' );
    like( $verb_refusal // '', qr{ws:collector:indrun}, 'the refusal names the identity' );
    Local::WebSocketProbe::ws_send_text( $C3, 'ws:collector:indrun' );
    my @reprime = read_frames_for( $C3, 5 );
    ok( grep( /indrun tick/, @reprime ) >= 1,
        'the connection stayed open through the refusal, and resubscribe re-primes' );
    close $C3;

    # J5 as revised (item 87): free text on an open subscription
    # draws the protocol error frame, the t/1067 shape; the
    # stream continues. The status connection has sat unread
    # through the verb phase while S3's 2 second snapshots queued
    # into its socket, so the read awaits the error through the
    # queued snapshots - a single read would return the oldest
    # queued snapshot, and no implementation can put the error
    # ahead of frames already written without breaking S3 and
    # S4 (Ryan's adjudication on Robin's evidence, 9 Dec 2026:
    # a pin defect, repaired here; the read shape is unchanged).
    Local::WebSocketProbe::ws_send_text( $S, 'hello world' );
    my $j5 = await_frame_matching( $S, 10, qr/^Protocol error:/ );
    like( $j5 // '', qr/^Protocol error:/, 'J5: a non-grammar frame draws the protocol error frame' );
    my $still = await_snapshot( $S, 8, sub { $_[0]{rows}{$STATUS_ID} } );
    ok( $still, 'J5: the connection and its subscription continue after the protocol error' );

    # Q finding on PR 207 (Ryan, verified in the code at b0f66579):
    # _new_collectors_producer builds its record with no identity
    # field while _status_row reads $producer->{identity} for
    # every row, so a live ws:collectors row carried identity as
    # null. The pins missed it because no scenario held a
    # collectors subscription beside the status one, and the
    # parser files rows by identity - a null-identity row is
    # dropped before any assertion can see it. Held together
    # here: the collectors row must be present, keyed by an
    # identity that is defined and equal to ws:collectors, and
    # complete in its fields like every other row.
    my $C4 = connect_client();
    Local::WebSocketProbe::ws_send_text( $C4, 'ws:collectors' );
    my $with_collectors = await_snapshot( $S, 10,
        sub { $_[0]{rows}{'ws:collectors'} } );
    ok( $with_collectors, 'Q: a snapshot taken beside a live ws:collectors subscription carries its row' );
    my $collectors_row = $with_collectors ? $with_collectors->{rows}{'ws:collectors'} : undef;
    ok( $collectors_row && defined $collectors_row->{identity} && $collectors_row->{identity} eq 'ws:collectors',
        'Q: the collectors row identity is defined and equal to ws:collectors, never null' );
    my @missing_q = $collectors_row ? grep { !exists $collectors_row->{$_} } @ROW_FIELDS : @ROW_FIELDS;
    is( scalar @missing_q, 0, 'Q: the collectors row carries every planned field' )
      or diag "collectors row missing fields: @missing_q";
    close $C4;

    # S5: two status listeners share one producer; when both leave,
    # the idle rule terminates it.
    my $S2 = connect_client( cookie => $COOKIE );
    Local::WebSocketProbe::ws_send_text( $S2, $STATUS_ID );
    Time::HiRes::sleep(1);
    is( $server->producer_count($STATUS_ID), 1, 'S5: two status listeners share one producer' );
    close $S;
    close $S2;
    my $status_gone = 0;
    for ( 1 .. 14 ) {
        if ( $server->producer_count($STATUS_ID) == 0 ) { $status_gone = 1; last; }
        Time::HiRes::sleep(0.5);
    }
    ok( $status_gone, 'S5: the shared producer terminates under the idle rule once listener-less' );
}

$server->stop if $server && $started;

# S1, re-pinned by item 96: the session gate applies to the
# built-in command as to every cmd subscription - but since
# item 92 only a non-loopback peer draws the refusal, a
# loopback presentation being exempt by design. The case runs
# on its own wide-bind server, presenting through the
# machine's non-loopback interface address (the t/1077
# mechanism), and skips by name where this environment cannot
# present a non-loopback peer. The handshake's Host header
# names the loopback alias, as a local page would send it -
# the peer the gate decides on is the kernel-presented
# address of the connection, never the header.
{
    my $wide_port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config,
        { host => '0.0.0.0', websocket_port => $wide_port } );
    my $wide = $LOADED
      ? Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 2 )
      : undef;
    my $wide_started = $wide && eval { $wide->start; 1 };
    SKIP: {
        skip 'this perl is built without interpreter threads', 1
          if !$Config::Config{useithreads};
        ok( $wide_started, 'S1: the wide-bind server starts for the non-loopback presentation' );
    }

    SKIP: {
        skip 'wide server did not start', 1 if !$wide_started;
        my $LAN = lan_ip();
        skip 'no non-loopback interface address on this machine', 1 if !$LAN;
        my ( $anon, undef ) = Local::WebSocketProbe::ws_handshake( $wide_port,
            host => $LAN, host_header => "127.0.0.1:$wide_port" );
        if ($anon) {
            eval { Local::WebSocketProbe::ws_send_text( $anon, $STATUS_ID ) };
        }
        my ( undef, $refusal ) = $anon
          ? eval { Local::WebSocketProbe::ws_recv_frame( $anon, 5 ) }
          : ( undef, undef );
        skip 'a non-loopback peer could not be presented in this environment', 1
          if !$anon || !defined $refusal;
        like( $refusal // '', qr/refus/i,
            'S1: the status command refuses a sessionless subscription' );
        close $anon;
    }
    eval { $wide->stop } if $wide;
}

done_testing();

__END__

=head1 NAME

t/1060-websocket-status-command.t - the built-in d2.ws.status subscription and the unsubscribe verb

=head1 PURPOSE

Pins item 84 part 2 (S1 to S7), the unsubscribe verb added by
Ryan's ruling (b) on the item 84 reflection, and J5 in its
revised shape, all against the real WebSocket server through the
probe harness: the status command's snapshot shape and cadence,
live membership, producer sharing and idle termination, the
owner field's two handshake shapes, the verb's accept, refusal
and idle follow-through, and the refusal frame a non-grammar
frame draws. S1's refusal case is presented from a non-loopback
peer on a wide bind (the item 96 re-pin): since item 92 a
loopback peer is exempt from the session gate, so only a
non-loopback presentation can draw the refusal.

=head1 WHY IT EXISTS

The status subscription is the observability surface for the
whole WebSocket feature, and its figures are read by operators
to judge the server itself - so its rows, its receivers counts
and its cadence are pinned as measured behaviour, and the
unsubscribe verb it depends on for honest receiver counts is
pinned in the same file.

=head1 WHEN TO USE

Run when changing the built-in command registry, the status
producer, the subscription grammar or the producer lifecycle.

=head1 HOW TO USE

Run with prove from the repository root. The file builds its own
fixture home, a helper session through the product's own Auth
and SessionStore, and a server with a 2 second idle window so
the idle rules are observable inside a test's patience.

=head1 WHAT USES IT

The item 84 TDD branch; Robin's status command, unsubscribe verb
and producer instrumentation are verified against it.

=head1 EXAMPLES

At the item 84 base there is no d2.ws.status command and no
unsubscribe verb: the status subscription is refused as an
unknown command, and the verb frame draws a malformed
subscription refusal, so the snapshot, membership and verb
assertions fail on the missing machinery.

=head1 EXPECTED STATE

Red at the item 84 base; green once the built-in command and the
verb are implemented to the plan and Ryan's rulings.

=cut
