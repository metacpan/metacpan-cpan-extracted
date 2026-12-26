use strict;
use warnings;
use Test::More;
use EV;
use EV::Websockets;
delete @ENV{qw(http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY)}; # ignore ambient proxy env (tests use localhost)
use AnyEvent;
use AnyEvent::Socket;
use AnyEvent::Handle;
use Socket qw(AF_UNIX SOCK_STREAM PF_UNSPEC); # socketpair() itself is a CORE builtin

# Test adoption of an existing connected socket
my $port;
my $cv = AnyEvent->condvar;

# A simple TCP echo server (not WebSocket, just raw for testing basic adoption)
my $tcp_server = tcp_server undef, 0, sub {
    my ($fh, $host, $port) = @_;
    my $handle; $handle = AnyEvent::Handle->new(
        fh => $fh,
        on_read => sub {
            my ($self) = @_;
            my $data = $self->{rbuf};
            $self->{rbuf} = '';
            $self->push_write($data);
        },
    );
}, sub { $port = $_[2]; 0 };

# Connect a raw socket (the peer never handshakes; this block covers adopt of a
# live TCP socket plus clean teardown, while t/21 covers the handshake path)
tcp_connect "127.0.0.1", $port, sub {
    my ($fh) = @_;
    die "Connect failed" unless $fh;

    my $ctx = EV::Websockets::Context->new();

    my $conn = $ctx->adopt(
        fh => $fh,
        on_connect => sub {
            diag "Adopted socket connected";
            $cv->send;
        },
        on_error => sub {
            my ($c, $err) = @_;
            diag "Adoption error: $err";
            $cv->send;
        },
    );
    ok($conn, 'adopt returns a connection');
    isa_ok($conn, 'EV::Websockets::Connection');
    is($conn->state, 'connecting', 'adopted socket starts connecting');
};

# Use a timeout
my $t = EV::timer(2, 0, sub { $cv->send; });

$cv->recv;

# Adopting the same handle twice croaks instead of starving a connection
# and hanging teardown inside lws.
{
    require IO::Socket::INET;
    my $srv = IO::Socket::INET->new(LocalAddr => '127.0.0.1:0',
        Listen => 5, ReuseAddr => 1) or die $!;
    my $cli = IO::Socket::INET->new(PeerAddr => '127.0.0.1:' . $srv->sockport)
        or die $!;
    my $fh = $srv->accept or die $!;
    my $ctx = EV::Websockets::Context->new();
    my $c1 = $ctx->adopt(fh => $fh, on_connect => sub {}, on_error => sub {});
    my $err = do { local $@; eval { $ctx->adopt(fh => $fh, on_connect => sub {}) }; $@ };
    like($err, qr/already adopted/, 'second adopt of the same fd croaks');
}

# A fixed delay would count from the loop's stale clock and end too early on a
# slow machine.
sub run_until {
    my ($cond) = @_;
    EV::now_update;
    my $poll  = EV::timer(0.02, 0.02, sub { EV::break if $cond->() });
    my $guard = EV::timer(10, 0, sub { EV::break });
    EV::run;
}

# A closed adopted connection releases its fd number while still retained,
# so a recycled fd number can be adopted again (no slot poisoning).
{
    require IO::Socket::INET;
    socketpair(my $a, my $b, AF_UNIX, SOCK_STREAM, PF_UNSPEC)
        or die "socketpair: $!";
    my $ctx = EV::Websockets::Context->new();
    my $c1 = $ctx->adopt(fh => $a, on_close => sub {}, on_error => sub {});
    my $n = fileno($a);
    close $b;  # peer EOF before handshake; $c1 retained below
    run_until(sub { $c1->state eq 'closed' });
    is($c1->state, 'closed', 'adopted conn is closed after peer EOF');
    socketpair(my $c, my $d, AF_UNIX, SOCK_STREAM, PF_UNSPEC)
        or die "socketpair: $!";
    is(fileno($c), $n, 'new socket recycled the closed fd number');
    my $c2 = eval { $ctx->adopt(fh => $c, on_close => sub {},
                                on_error => sub {}) };
    ok(!$@ && $c2, 'recycled fd number adopts while the old conn is retained');
}

my $valid_upgrade =
      "GET /chat HTTP/1.1\r\nHost: x\r\nUpgrade: websocket\r\n"
    . "Connection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n"
    . "Sec-WebSocket-Version: 13\r\n\r\n";
my $keyless_upgrade =
      "GET /chat HTTP/1.1\r\nHost: x\r\nUpgrade: websocket\r\n"
    . "Connection: Upgrade\r\n\r\n";
my $masked_close_1000 = "\x88\x82\x12\x34\x56\x78\x11\xdc";

# lws 5.1 keeps a socket it has shut down until the peer hangs up too.
sub hang_up_at_eof {
    my ($peer) = @_;
    return EV::io($peer, EV::READ, sub {
        my $n = sysread $peer, my $buf, 4096;
        return if !defined $n || $n;
        $_[0]->stop;
        close $peer;
    });
}

# A keyless Upgrade fed to adopt() (broken client/probe) cleanly croaks
# instead of crashing in synchronous teardown. Forked so a regression
# crashes the child, not the suite.
{
    require POSIX;
    my $pid = fork;
    SKIP: {
        skip "fork unavailable: $!", 2 unless defined $pid;
        unless ($pid) {
            socketpair(my $a, my $b, AF_UNIX, SOCK_STREAM, PF_UNSPEC)
                or POSIX::_exit(2);
            my $ctx = EV::Websockets::Context->new();
            my $err = do { local $@;
                eval { $ctx->adopt(fh => $a, initial_data => $keyless_upgrade,
                    on_close => sub {}, on_error => sub {}) };
                $@ };
            POSIX::_exit($err =~ /Failed to adopt socket/ ? 0 : 1);
        }
        waitpid($pid, 0);
        is($? & 127, 0, 'keyless adopt does not crash')
            or diag "child terminated by signal " . ($? & 127);
        is($? >> 8, 0, 'keyless adopt croaks "Failed to adopt socket"');
    }
}

# A post-handshake close releases the fd number while the $conn is retained.
{
    socketpair(my $a, my $b, AF_UNIX, SOCK_STREAM, PF_UNSPEC)
        or die "socketpair: $!";
    my $ctx = EV::Websockets::Context->new();
    my $closed = 0;
    my $c1 = $ctx->adopt(fh => $a, initial_data => $valid_upgrade,
        on_connect => sub {},
        on_close => sub { $closed = 1 },
        on_error => sub {});
    my $n = fileno($a);
    syswrite($b, $masked_close_1000) // die "write: $!";
    my $w = hang_up_at_eof($b);
    run_until(sub { $closed });
    is($closed, 1, 'adopted conn closed on peer close frame');
    is($c1->state, 'closed', '... and reports closed');
    undef $w;
    close $b;
    socketpair(my $c, my $d, AF_UNIX, SOCK_STREAM, PF_UNSPEC)
        or die "socketpair: $!";
    is(fileno($c), $n, 'new socket recycled the closed fd number');
    my $c2 = eval { $ctx->adopt(fh => $c, on_close => sub {},
                                on_error => sub {}) };
    ok(!$@ && $c2, 'recycled fd number adopts after post-handshake close');
}

# Adopting the dying fd from its own on_close croaks (the slot stays held
# until the wsi dies) instead of double-adopting into lws. Forked with a
# kill-on-timeout so a regression fails instead of hanging the suite.
{
    require POSIX;
    my $pid = fork;
    SKIP: {
        skip "fork unavailable: $!", 2 unless defined $pid;
        unless ($pid) {
            socketpair(my $a, my $b, AF_UNIX, SOCK_STREAM, PF_UNSPEC)
                or POSIX::_exit(2);
            my $ctx = EV::Websockets::Context->new();
            my $err = '';
            my $c1 = $ctx->adopt(fh => $a, initial_data => $valid_upgrade,
                on_close => sub {
                    $err = do { local $@;
                        eval { $ctx->adopt(fh => $a, on_error => sub {}) };
                        $@ };
                    EV::break;
                },
                on_error => sub {});
            syswrite($b, $masked_close_1000) // POSIX::_exit(2);
            my $w = hang_up_at_eof($b);
            my $t0 = EV::timer(5, 0, sub { EV::break });
            EV::run;
            POSIX::_exit($err =~ /already adopted/ ? 0 : 1);
        }
        my $r = 0;
        for (1..200) {
            $r = waitpid($pid, POSIX::WNOHANG());
            last if $r != 0;
            select(undef, undef, undef, 0.05);
        }
        if ($r == 0) {
            kill('KILL', $pid);
            waitpid($pid, 0);
            fail('adopt-from-on_close does not hang');
            fail('adopt-from-on_close croaks already-adopted');
        } else {
            is($? & 127, 0, 'adopt-from-on_close does not hang');
            is($? >> 8, 0, 'adopt-from-on_close croaks already-adopted');
        }
    }
}

# ... also once the peer is gone, which BSD reports for an AF_UNIX peer that
# closed and Linux for a TCP peer that reset.
{
    require IO::Socket::INET;
    my $srv = IO::Socket::INET->new(LocalAddr => '127.0.0.1:0', Listen => 1)
        or die "listen: $!";
    my $b = IO::Socket::INET->new(PeerAddr => '127.0.0.1:' . $srv->sockport)
        or die "connect: $!";
    my $a = $srv->accept or die "accept: $!";
    my $ctx = EV::Websockets::Context->new();
    my $err = 'on_close did not run';
    my $c = $ctx->adopt(fh => $a, initial_data => $valid_upgrade,
        on_connect => sub {
            setsockopt($b, Socket::SOL_SOCKET(), Socket::SO_LINGER(), pack('ii', 1, 0));
            close $b;
        },
        on_close => sub {
            $err = do { local $@; eval { $ctx->adopt(fh => $a, on_error => sub {}) }; $@ };
            EV::break;
        },
        on_error => sub {});
    my $t = EV::timer(5, 0, sub { EV::break });
    EV::run;
    like($err, qr/already adopted/, 'adopt-from-on_close after a reset croaks already-adopted');
}

done_testing;
