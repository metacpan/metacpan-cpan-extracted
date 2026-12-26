use strict;
use warnings;
use Test::More;
use POSIX ();
use EV;
use EV::Websockets;
delete @ENV{qw(http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY)}; # ignore ambient proxy env (tests use localhost)

# Test lifecycle: context DESTROY with live connections,
# is_connected/is_connecting states, connection state after close

my $ctx = EV::Websockets::Context->new();
my (%keep, $state_connecting, $state_connected, $state_after_close);

my $port = $ctx->listen(
    port => 0,
    on_connect => sub { $keep{srv} = $_[0] },
    on_message => sub { $_[0]->send("ack") },
    on_close => sub { delete $keep{srv} },
);

my $start = EV::timer(0.1, 0, sub {
    my $c = $ctx->connect(
        url => "ws://127.0.0.1:$port",
        on_connect => sub {
            my ($c) = @_;
            $state_connected = $c->state;
            ok($c->is_connected, "is_connected true after connect");
            ok(!$c->is_connecting, "is_connecting false after connect");
            $c->send("test");
        },
        on_message => sub {
            my ($c) = @_;
            $c->close(1000);
        },
        on_close => sub {
            my ($c) = @_;
            $state_after_close = $c->state;
            $keep{cli} = undef;
            my $t; $t = EV::timer(0.3, 0, sub { undef $t; EV::break });
        },
        on_error => sub { EV::break },
    );
    $keep{cli} = $c;
    # Check state right after connect() returns (before handshake completes)
    $state_connecting = $c->state;
});

my $to = EV::timer(10, 0, sub { diag "Timeout"; EV::break });
EV::run;
undef $to;

is($state_connecting, "connecting", "state is 'connecting' right after connect()");
is($state_connected, "connected", "state is 'connected' in on_connect");
like($state_after_close, qr/clos/, "state is closing/closed in on_close");

# Test context DESTROY with orphaned connection reference
{
    my $ctx2 = EV::Websockets::Context->new();
    my $port2 = $ctx2->listen(
        port => 0,
        on_connect => sub {},
        on_message => sub {},
    );
    # Create a connection and keep the reference
    my $orphan = $ctx2->connect(
        url => "ws://127.0.0.1:$port2",
        on_error => sub {},
    );
    # Destroy context while connection is connecting
    undef $ctx2;
    # orphan should now be in a safe state
    is($orphan->state, "closed", "orphaned connection state is 'closed' after context destroy");
    ok(!$orphan->is_connected, "orphaned connection is not connected");
    # calling close on orphan should not crash
    $orphan->close(1000);
    pass("close on orphaned connection did not crash");
}

# is_connected is false once closing starts (send() already croaks there)
{
    my ($pre, $st, $connd);
    my $p = $ctx->listen(port => 0,
        on_connect => sub { $keep{s} = $_[0] },
        on_message => sub { }, on_close => sub { });
    $keep{c} = $ctx->connect(url => "ws://127.0.0.1:$p",
        on_connect => sub {
            my ($c) = @_;
            $pre = $c->is_connected;
            $c->close(1000);
            $st = $c->state;
            $connd = $c->is_connected;
        },
        on_message => sub { }, on_close => sub { EV::break },
        on_error => sub { EV::break });
    my $w = EV::timer(10, 0, sub { EV::break });
    EV::run;
    ok($pre, "is_connected true before close()");
    is($st, "closing", "state is 'closing' right after close()");
    ok(!$connd, "is_connected false while closing");
}

# A context retains its EV loop: dropping the loop first must not segfault,
# and a connecting conn must not touch a freed loop at teardown. Forked so a
# regression crashes the child, not the suite.
sub child_status {
    my ($code) = @_;
    my $pid = fork;
    return undef unless defined $pid;
    unless ($pid) { $code->(); POSIX::_exit(0); }
    waitpid($pid, 0);
    return $?;
}

{
    my $st = child_status(sub {
        my $loop = EV::Loop->new;
        my $ctx = EV::Websockets::Context->new(loop => $loop);
        $ctx->listen(port => 0, on_connect => sub {});
        undef $loop;
        undef $ctx;
    });
    SKIP: {
        skip "fork unavailable: $!", 1 unless defined $st;
        is($st & 127, 0, "no crash destroying loop before its context")
            or diag "child terminated by signal " . ($st & 127);
    }
}
{
    my $st = child_status(sub {
        my $loop = EV::Loop->new;
        my $ctx = EV::Websockets::Context->new(loop => $loop);
        my $conn = $ctx->connect(url => "ws://192.0.2.1:9999",
            connect_timeout => 30, on_error => sub {});
        undef $ctx;
        undef $loop;
        undef $conn;
    });
    SKIP: {
        skip "fork unavailable: $!", 1 unless defined $st;
        is($st & 127, 0, "no crash when a connecting conn outlives ctx+loop")
            or diag "child terminated by signal " . ($st & 127);
    }
}
{
    # In-process: the context holds one loop ref while alive and releases
    # it at destroy, so the loop cannot die first.
    require Devel::Peek;
    my $loop = EV::Loop->new;
    my $base = Devel::Peek::SvREFCNT($loop);
    my $ctx = EV::Websockets::Context->new(loop => $loop);
    is(Devel::Peek::SvREFCNT($loop), $base + 1, 'context retains its loop');
    undef $ctx;
    is(Devel::Peek::SvREFCNT($loop), $base, 'destroy releases the loop ref');
}

# pause_recv before the handshake completes applies once established
# (instead of being silently dropped).
{
    my $ctx = EV::Websockets::Context->new();
    my $port = $ctx->listen(port => 0,
        on_connect => sub { $_[0]->send("early") },
        on_error => sub {});
    my ($got, $conn);
    $conn = $ctx->connect(url => "ws://127.0.0.1:$port/",
        on_message => sub { $got = $_[1]; EV::break },
        on_error => sub {});
    $conn->pause_recv;
    EV::now_update;
    my $to = EV::timer(0.5, 0, sub { EV::break });
    EV::run;
    ok(!defined $got, 'message held while pre-connect pause pending');
    $conn->resume_recv;
    my $to2 = EV::timer(10, 0, sub { EV::break });
    EV::run;
    is($got, 'early', 'pending pause releases on resume');
}

# ... while pause then resume before connect nets no pause at all.
{
    my $ctx = EV::Websockets::Context->new();
    my $port = $ctx->listen(port => 0,
        on_connect => sub { $_[0]->send("early") },
        on_error => sub {});
    my ($got, $conn);
    $conn = $ctx->connect(url => "ws://127.0.0.1:$port/",
        on_message => sub { $got = $_[1]; EV::break },
        on_error => sub {});
    $conn->pause_recv;
    $conn->resume_recv;
    my $to = EV::timer(10, 0, sub { EV::break });
    EV::run;
    is($got, 'early', 'pause+resume before connect delivers normally');
}

# Destroying context and conn inside on_message with pipelined input
# survives (used to crash using freed state). In-process: fork+EV::run
# would inherit live loop state, and prove isolates each file anyway.
{
    my $srv = EV::Websockets::Context->new();
    my $port = $srv->listen(port => 0,
        on_connect => sub { $_[0]->send("m$_") for 1..8 },
        on_error => sub {});
    my $cli = EV::Websockets::Context->new();
    my $got = 0;
    my $conn;
    EV::now_update;
    my $t = EV::timer(5, 0, sub { EV::break });
    $conn = $cli->connect(url => "ws://127.0.0.1:$port/chat",
        on_message => sub {
            $got++;
            if ($got == 1) { undef $cli; undef $conn; }
        },
        on_error => sub {});
    EV::run;
    is($got, 1, 'destroy-ctx+conn-in-on_message survives; first msg delivered');
}

# ... and destroying only the context (holding the conn) leaves a clean
# closed zombie instead of crashing on the detached context.
{
    my $srv = EV::Websockets::Context->new();
    my $port = $srv->listen(port => 0,
        on_connect => sub { $_[0]->send("m$_") for 1..3 },
        on_error => sub {});
    my $cli = EV::Websockets::Context->new();
    my $got = 0;
    my $conn;
    EV::now_update;
    my $t = EV::timer(5, 0, sub { EV::break });
    $conn = $cli->connect(url => "ws://127.0.0.1:$port/chat",
        on_message => sub {
            $got++;
            undef $cli if $got == 1;
        },
        on_error => sub {});
    EV::run;
    is($got, 1, 'destroy-ctx-in-on_message survives; first msg delivered');
    is($conn->state, 'closed', 'held conn ends closed after ctx teardown');
}

done_testing;
