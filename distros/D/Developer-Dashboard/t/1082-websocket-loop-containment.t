use strict;
use warnings;

# NAME: websocket-loop-containment - item 100 acceptance pins:
# the serving loop cannot be killed by ordinary client activity
# (GitHub issue 241).
#
# PURPOSE: Pin the containment contract for the WebSocket
# serving loop. The whole server is one GoRoutine thread; an
# error thrown by any unguarded step of any slice (accept,
# handshake, frame routing, a session lookup, a verb, a producer
# tick, a broadcast) ends serving for the life of the process
# while the hosting process keeps the listener socket, so TCP
# connections complete and their upgrades are never read. These
# pins hold the fix's shape: each slice's work is contained and
# the loop continues; if the routine ever exits it restarts
# without a web service restart; a connection that never
# completes its handshake has a bounded lifetime and is reaped.
#
# WHY IT EXISTS: Issue 241 against 6.51: the WebSocket listener
# stops completing handshakes while the process and its socket
# live on. Owen's diagnosis (read-only at master) found no
# blocking wait and clean disconnect handling; the defect is the
# loop's death itself, from any ordinary client activity that
# makes an unguarded step throw.
#
# WHEN TO USE: Run when the serving loop's structure, its error
# handling, its supervision or the handshake path changes.
#
# HOW TO USE: prove -Ilib t/1082-websocket-loop-containment.t
#
# WHAT USES IT: The item 100 TDD branch and the AMD64 proof
# over it.
#
# EXAMPLES: A session record holding invalid JSON makes the
# session lookup throw inside the loop during a command
# subscription; the next client still completes its handshake
# and is served. A client that connects and sends nothing is
# closed by the server inside the handshake bound. Placing the
# force-exit seam file holds the routine down until the file
# is removed, then handshakes resume with no restart call
# from the test.
#
# EXPECTED STATE: Red at master 7fa80bf3 in three places: the
# containment subtest (the forced session-lookup error kills
# the routine, so the next handshake is never answered), the
# supervision subtest (no seam and no restart: the routine
# never goes down, and if it died it would stay dead), and the
# handshake reap subtest (an idle connection is held for the
# life of the routine). The activity subtests (AC1-AC5) pass
# at master and must keep passing: ordinary disconnects,
# completed commands and reconnects were never the defect.
# The containment subtest needs a genuine non-loopback peer
# (the item 92 exemption follows the peer, so a loopback
# client's lookup never runs); where the environment cannot
# present one it skips by name, as the lan_ip family does -
# the AMD64 leg presents one.

use File::Path qw(make_path);
use File::Spec;
use FindBin qw($Bin);
use IO::Select;
use IO::Socket::INET;
use JSON::PP ();
use MIME::Base64 qw(encode_base64);
use Test::More;
use Config ();
plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::WebSocket;

my $JSON = JSON::PP->new->allow_nonref;

# A send to a socket whose far end never really arrived must
# fail, never kill this file before its cleanup runs.
$SIG{PIPE} = 'IGNORE';

# ----------------------------------------------------------------
# Fixture: one loopback server, a helper session, and two fixture
# commands (echo finishes at once, slow runs for ten seconds).
# ----------------------------------------------------------------

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $port = Local::WebSocketProbe::free_port();
Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );

{
    my $cli_dir = File::Spec->catdir( $paths->skill_root('wsfixture'), 'cli' );
    make_path($cli_dir);
    my %script = (
        echo => [
            "print 'out: ', join( ' ', \@ARGV ), \"\\n\";",
            "print 'done: ', join( ' ', \@ARGV ), \"\\n\";",
        ],
        slow => [
            "print 'start: ', join( ' ', \@ARGV ), \"\\n\";",
            "for my \$i ( 1 .. 40 ) { print 'tick ', join( ' ', \@ARGV ), \" \$i\\n\"; select( undef, undef, undef, 0.25 ); }",
            "print 'done: ', join( ' ', \@ARGV ), \"\\n\";",
        ],
    );
    for my $name ( sort keys %script ) {
        my $file = File::Spec->catfile( $cli_dir, $name );
        open my $fh, '>', $file or die "cannot write fixture command: $!";
        print {$fh} "#!$^X\nuse strict; use warnings;\n";
        print {$fh} "$_\n" for @{ $script{$name} };
        close $fh;
        chmod 0755, $file;
    }
}

my $COOKIE;
{
    require Developer::Dashboard::Auth;
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::SessionStore;
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $auth  = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
    $auth->add_user( username => 'ws-helper', password => 'ws-helper-password' );
    my $store   = Developer::Dashboard::SessionStore->new( paths => $paths );
    my $session = $store->create( username => 'ws-helper', remote_addr => '127.0.0.1' );
    $COOKIE = 'dashboard_session=' . $session->{session_id};
}

my $server = Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 30 );
my $started = eval { $server->start; 1 };
ok( $started, 'the WebSocket server starts' ) or BAIL_OUT('server did not start');

# ----------------------------------------------------------------
# Helpers.
# ----------------------------------------------------------------

# A completed handshake through the probe helper, or undef.
sub _handshake {
    my (%opts) = @_;
    my ( $sock, $status ) = Local::WebSocketProbe::ws_handshake( $port, %opts );
    return undef if !$sock || !defined $status || $status !~ /101/;
    return $sock;
}

# Subscribe on a fresh connection; returns the socket or undef.
sub _subscribe {
    my ( $subscription, %opts ) = @_;
    my $sock = _handshake(%opts);
    return undef if !$sock;
    Local::WebSocketProbe::ws_send_text( $sock, $subscription );
    return $sock;
}

# Read frames until one envelope for $identity carries a payload
# matching $want (a regex on the payload's text form), or the
# deadline passes. Returns the matching payload, or undef.
sub _read_until {
    my ( $sock, $identity, $want, $seconds ) = @_;
    my $end = time() + $seconds;
    while ( time() < $end ) {
        my ( $opcode, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, $end - time() );
        return undef if !defined $opcode || $opcode == 8;
        next if $opcode != 1;
        my $env = eval { $JSON->decode($payload) };
        next if !$env || ref $env ne 'HASH' || ( $env->{identity} // '' ) ne $identity;
        my $p = $env->{payload};
        my $text = defined $p && !ref $p ? $p : $JSON->encode($p);
        return $p if $text =~ $want;
    }
    return undef;
}

# A raw TCP connection with the upgrade request already sent but
# unread, for genuinely concurrent handshakes and stall cases.
sub _raw_handshake_sent {
    my ( $target_port, %opts ) = @_;
    my $sock = IO::Socket::INET->new(
        PeerAddr => '127.0.0.1',
        PeerPort => $target_port,
        Proto    => 'tcp',
        Timeout  => 5,
    ) or return undef;
    my $key = encode_base64( join( '', map { chr int rand 256 } 1 .. 16 ), '' );
    my $host = $opts{host_header} // "127.0.0.1:$target_port";
    print {$sock} "GET / HTTP/1.1\r\nHost: $host\r\nUpgrade: websocket\r\n"
      . "Connection: Upgrade\r\nSec-WebSocket-Key: $key\r\nSec-WebSocket-Version: 13\r\n\r\n";
    return $sock;
}

# The first response line from a raw socket, or undef by deadline.
sub _read_status_line {
    my ( $sock, $seconds ) = @_;
    my $sel = IO::Select->new($sock);
    my $end = time() + $seconds;
    my $buf = '';
    while ( time() < $end && $buf !~ /\r\n/ ) {
        return undef if !$sel->can_read( $end - time() );
        my $n = sysread( $sock, my $chunk, 1024 );
        return undef if !defined $n || $n == 0;
        $buf .= $chunk;
    }
    my ($line) = split /\r\n/, $buf;
    return $line;
}

# True when the server has closed the raw socket by the deadline.
sub _closed_by_server {
    my ( $sock, $seconds ) = @_;
    my $sel = IO::Select->new($sock);
    my $end = time() + $seconds;
    while ( time() < $end ) {
        next if !$sel->can_read( $end - time() );
        my $n = sysread( $sock, my $chunk, 1024 );
        return 1 if !defined $n || $n == 0;
    }
    return 0;
}

# ----------------------------------------------------------------
# AC1: many clients, sequentially and concurrently, all get 101.
# ----------------------------------------------------------------

subtest 'AC1: many clients opened and closed, sequentially and concurrently' => sub {
    my $seq_ok = 0;
    for my $i ( 1 .. 20 ) {
        my $sock = _handshake();
        $seq_ok++ if $sock;
        close $sock if $sock;
    }
    is( $seq_ok, 20, 'twenty sequential clients each receive HTTP 101' );

    my @raw = map { _raw_handshake_sent($port) } 1 .. 8;
    is( scalar( grep { $_ } @raw ), 8, 'eight concurrent connections open' );
    my $conc_ok = 0;
    for my $sock (@raw) {
        next if !$sock;
        my $line = _read_status_line( $sock, 10 );
        $conc_ok++ if defined $line && $line =~ /101/;
        close $sock;
    }
    is( $conc_ok, 8, 'all eight in-flight handshakes complete with HTTP 101' );
};

# ----------------------------------------------------------------
# AC3: concurrent one-shot commands, each its own completion.
# ----------------------------------------------------------------

subtest 'AC3: concurrent one-shot commands each complete with their own output' => sub {
    my @tokens = qw(red green blue amber);
    my %sock_for;
    for my $token (@tokens) {
        $sock_for{$token} = _subscribe( "ws:cmd:demo:wsfixture.echo?$token", cookie => $COOKIE );
        ok( $sock_for{$token}, "the $token client subscribes" );
    }
    for my $token (@tokens) {
        my $identity = "ws:cmd:demo:wsfixture.echo?$token";
        my $out  = _read_until( $sock_for{$token}, $identity, qr/\Aout: $token\z/, 15 );
        my $done = _read_until( $sock_for{$token}, $identity, qr/\Adone: $token\z/, 15 );
        ok( defined $out,  "the $token client receives its own output" );
        ok( defined $done, "the $token client receives its own named completion" );
        close $sock_for{$token};
    }
    ok( _handshake(), 'the shared listener stays open after the concurrent commands (AC5)' );
};

# ----------------------------------------------------------------
# AC2: a disconnect during a command does not disturb serving.
# ----------------------------------------------------------------

subtest 'AC2: after a disconnect during a command, a fresh client runs a command to completion' => sub {
    my $identity = 'ws:cmd:demo:wsfixture.slow?alpha';
    my $a = _subscribe( $identity, cookie => $COOKIE );
    ok( $a, 'the first client subscribes to the slow command' );
    my $started_line = _read_until( $a, $identity, qr/\Astart: alpha\z/, 15 );
    ok( defined $started_line, 'the slow command is running' );
    close $a;    # disconnect mid-command, no close frame

    my $b_identity = 'ws:cmd:demo:wsfixture.echo?beta';
    my $b = _subscribe( $b_identity, cookie => $COOKIE );
    ok( $b, 'a fresh client upgrades after the disconnect' );
    my $done = _read_until( $b, $b_identity, qr/\Adone: beta\z/, 15 );
    ok( defined $done, 'the fresh client runs a read-only command to its named completion' );
    close $b if $b;
    ok( _handshake(), 'the listener needs no restart to recover from the disconnect (AC5)' );
};

# ----------------------------------------------------------------
# AC4: a live subscription keeps receiving after another client
# disconnects.
# ----------------------------------------------------------------

subtest 'AC4: a live subscription keeps receiving updates after another client disconnects' => sub {
    my $identity = 'ws:cmd@d2.ws.status';
    my $a = _subscribe( $identity, cookie => $COOKIE );
    ok( $a, 'the status subscriber connects' );
    my $first = _read_until( $a, $identity, qr/server_uptime_seconds/, 15 );
    ok( defined $first, 'the subscriber receives a first status snapshot' );

    my $b = _handshake();
    ok( $b, 'a second client connects' );
    close $b if $b;    # abrupt disconnect

    my $second = _read_until( $a, $identity, qr/server_uptime_seconds/, 15 );
    ok( defined $second, 'the subscriber keeps receiving snapshots after the disconnect' );
    close $a if $a;
};

# ----------------------------------------------------------------
# Supervision: the routine exits under the test seam and serving
# resumes with no restart call from the test.
#
# The seam contract (part of this item's specification, proposed
# here for the implementation to build to): a file named
# ws-force-exit in the sessions root of the server's own paths.
# The filesystem is the actuator because the serving routine
# runs in a cloned interpreter - a variable set in the test
# after start is not visible to it, while files are shared.
# While the file exists, the serving routine exits at a slice
# boundary and any supervised restart exits again at once, so
# serving is observably down; removing the file lets the next
# restart serve. The test never calls start or stop between
# placing and removing the file.
# ----------------------------------------------------------------

subtest 'supervision: a forced routine exit is restarted without a server restart' => sub {
    my $seam = File::Spec->catfile( $paths->sessions_root, 'ws-force-exit' );
    open my $fh, '>', $seam or die "place the exit seam: $!";
    print {$fh} "force exit\n";
    close $fh;
    my $down = 0;
    my $deadline = time() + 20;
    while ( time() < $deadline && !$down ) {
        my $sock = _raw_handshake_sent($port);
        if ($sock) {
            my $line = _read_status_line( $sock, 2 );
            $down = 1 if !defined $line || $line !~ /101/;
            close $sock;
        }
        else {
            $down = 1;
        }
        Time::HiRes::sleep(0.2) if !$down;
    }
    unlink $seam;

    ok( $down, 'with the exit seam placed, handshakes stop completing (the routine is down)' );
    my $up = 0;
    $deadline = time() + 25;
    while ( time() < $deadline && !$up ) {
        my $sock = _handshake();
        if ($sock) { $up = 1; close $sock; }
        Time::HiRes::sleep(0.25) if !$up;
    }
    ok( $up, 'with the seam removed, handshakes resume with no restart call from the test' );
};

# ----------------------------------------------------------------
# Publish retry, as a source pin (the serving loop runs on the
# engine thread and a registry publish failure cannot be provoked
# from the wire - there is no seam for it): when the guarded
# publish fails, the dirty flag must stay set so the next slice
# retries the publish, so the flag's clear is gated on the
# guard's return and never stands as an unconditional statement
# after the publish.
# ----------------------------------------------------------------

{
    my $source = do {
        my $path = File::Spec->catfile( Local::WebSocketProbe::repo_root(),
            'lib', 'Developer', 'Dashboard', 'WebSocket.pm' );
        open my $fh, '<', $path or die "cannot read WebSocket.pm: $!";
        local $/;
        <$fh>;
    };
    my ($loop_body) = $source =~ /sub _serve_loop \{(.*?)\n\}/s;
    ok( $loop_body && $loop_body =~ /\$state->\{dirty\} = 0 if /,
        'publish retry: the dirty flag clears only on a successful publish' );
    ok( $loop_body && $loop_body !~ /^\s*\$state->\{dirty\} = 0;$/m,
        'publish retry: no unconditional dirty clear stands after the publish' );
}

# ----------------------------------------------------------------
# AC6: the containment pin. A session record holding invalid JSON
# makes the session lookup throw inside the loop when a command
# subscription is gated. The listener must keep completing
# handshakes and serving afterwards.
#
# The throwing client must present a NON-loopback peer: since
# item 92 the loopback exemption follows the peer on either
# bind, so a loopback client's command subscription never runs
# the lookup at all. The presentation is the lan_ip mechanism
# from t/1077: connect to the wide bind at the machine's own
# non-loopback address with a loopback-alias Host header (the
# header is handshake trust only; the gate decides on the
# kernel-presented peer). Where the environment cannot present
# a non-loopback peer the subtest skips by name.
# ----------------------------------------------------------------

# The machine's non-loopback interface address, or undef, in the
# t/1077 shape: an address counts only when a listener here can
# actually be reached at it, probed by a spawned helper so its
# timeout cannot hang this file.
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
    my $lport = $listener->sockport;
    require Developer::Dashboard::GoRoutine;
    my $probe = "use IO::Socket::INET (); my \$c = IO::Socket::INET->new( PeerAddr => '$ip', PeerPort => $lport, Proto => 'tcp', Timeout => 3 ); exit( \$c ? 0 : 1 );";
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

subtest 'AC6: a throwing session lookup is contained and serving continues' => sub {
    my $ip = lan_ip();
    plan skip_all => 'this environment cannot present a non-loopback peer, so the gated lookup cannot be forced here'
      if !$ip;

    my $home2 = Local::WebSocketProbe::make_home();
    local $ENV{HOME} = $home2;
    my ( $paths2, $config2 ) = Local::WebSocketProbe::paths_and_config($home2);
    my $port2 = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config2,
        { host => '0.0.0.0', websocket_port => $port2 } );

    # A valid session for the afterwards-client.
    require Developer::Dashboard::SessionStore;
    my $store2 = Developer::Dashboard::SessionStore->new( paths => $paths2 );
    my $good = $store2->create( username => 'ws-helper', remote_addr => '127.0.0.1' );

    # The corrupt session record: its lookup decodes this file
    # and the house decoder throws on it (verified directly
    # against SessionStore::get while this pin was written).
    my $bad_file = File::Spec->catfile( $paths2->sessions_root, 'corrupt1.json' );
    open my $fh, '>', $bad_file or die "write corrupt session: $!";
    print {$fh} 'this is not json{';
    close $fh;

    my $server2 = Developer::Dashboard::WebSocket->new( paths => $paths2, idle_seconds => 30 );
    my $started2 = eval { $server2->start; 1 };
    ok( $started2, 'the wide-bind server starts' ) or do {
        $server2->stop;    # guarded: safe when start died partway
        return;
    };

  SKIP: {
        # A bare TCP connect to the non-loopback address is not
        # enough: in some sandboxes the connect completes while
        # the WebSocket exchange never arrives, and a handshake
        # that never completes cannot force the lookup. The
        # presentation only counts when a real handshake at that
        # address returns 101.
        my ( $pre, $pre_status ) = Local::WebSocketProbe::ws_handshake( $port2,
            host        => $ip,
            host_header => "127.0.0.1:$port2" );
        my $presented = $pre && defined $pre_status && $pre_status =~ /101/;
        close $pre if $pre;
        skip 'the non-loopback presentation does not complete a handshake in this environment', 3
          if !$presented;

        my ( $bad, $bad_status ) = Local::WebSocketProbe::ws_handshake( $port2,
            host        => $ip,
            host_header => "127.0.0.1:$port2",
            cookie      => 'dashboard_session=corrupt1' );
        ok( $bad && defined $bad_status && $bad_status =~ /101/,
            'the corrupt-session client completes its handshake from a non-loopback peer' );
        Local::WebSocketProbe::ws_send_text( $bad, 'ws:cmd@d2.ws.status' )
          if $bad;
        close $bad if $bad;
        Time::HiRes::sleep(1);    # the gated lookup throws inside the loop

        my ( $fresh, $status ) = Local::WebSocketProbe::ws_handshake( $port2,
            cookie => 'dashboard_session=' . $good->{session_id} );
        ok( $fresh && defined $status && $status =~ /101/,
            'a fresh client still completes its handshake after the forced error' );
        my $served;
        if ($fresh) {
            Local::WebSocketProbe::ws_send_text( $fresh, 'ws:cmd@d2.ws.status' );
            $served = _read_until( $fresh, 'ws:cmd@d2.ws.status', qr/server_uptime_seconds/, 15 );
        }
        ok( defined $served, 'the listener keeps serving after the forced error' );
    }
    $server2->stop;
};

# ----------------------------------------------------------------
# The handshake reap: a connection that never completes its
# handshake is closed by the server inside the bound carried by
# the handshake_seconds constructor knob (production default 30,
# the project's existing 30-second idiom; the fixture sets 2).
# ----------------------------------------------------------------

subtest 'a connection that never completes its handshake is reaped inside the bound' => sub {
    my $server3 = Developer::Dashboard::WebSocket->new(
        paths             => $paths,
        idle_seconds      => 30,
        handshake_seconds => 2,
    );
    my $port3 = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port3 } );
    my $started3 = eval { $server3->start; 1 };
    ok( $started3, 'the bounded-handshake server starts' ) or return;

    my $silent = IO::Socket::INET->new(
        PeerAddr => '127.0.0.1', PeerPort => $port3, Proto => 'tcp', Timeout => 5 );
    ok( $silent, 'a client connects and sends nothing' );
    ok( $silent && _closed_by_server( $silent, 15 ),
        'the silent connection is closed by the server inside the bound' );
    close $silent if $silent;

    my $partial = IO::Socket::INET->new(
        PeerAddr => '127.0.0.1', PeerPort => $port3, Proto => 'tcp', Timeout => 5 );
    print {$partial} "GET / HTTP/1.1\r\n" if $partial;
    ok( $partial && _closed_by_server( $partial, 15 ),
        'a stalled partial handshake is closed by the server inside the bound' );
    close $partial if $partial;

    my ( $sock, $status ) = Local::WebSocketProbe::ws_handshake($port3);
    ok( $sock && defined $status && $status =~ /101/,
        'the server still completes a real handshake after the reaps' );
    close $sock if $sock;
    $server3->stop;
};

$server->stop;
done_testing();

__END__

=head1 NAME

websocket-loop-containment - item 100 acceptance pins: the serving loop cannot be killed by ordinary client activity

=head1 PURPOSE

Pin the containment contract for the WebSocket serving loop: slice-level error containment, supervised restart of the serving routine, and a bounded lifetime for connections that never complete the handshake.

=head1 WHY IT EXISTS

GitHub issue 241 against 6.51: the listener stops completing handshakes while the process and socket live on, because one GoRoutine thread runs the whole loop unguarded and nothing restarts it.

=head1 WHEN TO USE

Run when the serving loop's structure, error handling, supervision or handshake path changes.

=head1 HOW TO USE

prove -Ilib t/1082-websocket-loop-containment.t

=head1 WHAT USES IT

The item 100 TDD branch and the AMD64 proof over it.

=head1 EXAMPLES

A corrupt session record throws inside the loop during a gated subscription and the next client is still served; a silent connection is reaped inside the handshake bound; the ws-force-exit seam file holds the routine down until removed, then handshakes resume unaided.

=head1 EXPECTED STATE

Red at master 7fa80bf3 in the containment, supervision and reap subtests; green in the activity subtests. On the implemented head every assertion passes.

=cut
