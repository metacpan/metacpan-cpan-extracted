use strict;
use warnings;
use Test::More;
use Socket;
use IO::Handle;
use EV;
use EV::Websockets;
delete @ENV{qw(http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY)};

$SIG{PIPE} = 'IGNORE';

my $upgrade = "GET / HTTP/1.1\r\nHost: x\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
    . "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n";

my $ctx = EV::Websockets::Context->new;

sub run_until {
    my ($cond, $max) = @_;
    my $end  = EV::time + ($max || 10);
    my $tick = EV::timer(0.01, 0.01, sub { EV::break if $cond->() || EV::time > $end });
    EV::run;
}

sub settle { run_until(sub { 0 }, 0.1) }

# A small unmasked text frame needs no key schedule: mask with zeroes.
sub frame { my ($s) = @_; "\x81" . chr(0x80 | length $s) . "\0\0\0\0" . $s }

sub up {
    my (%cb) = @_;
    socketpair(my $sock, my $peer, AF_UNIX, SOCK_STREAM, PF_UNSPEC) or die "socketpair: $!";
    $_->blocking(0) for $sock, $peer;
    my @saw;
    my %on = (
        on_connect => sub { push @saw, 'connect' },
        on_message => sub { push @saw, "message: $_[1]" },
        on_error   => sub { push @saw, "error: $_[1]" },
        on_close   => sub { push @saw, "close: $_[1]" },
    );
    for my $name (keys %cb) {
        my $cb = $cb{$name};
        $on{$name} = sub { $cb->(\@saw, @_) };
    }
    my $conn = $ctx->adopt(fh => $sock, %on);
    syswrite $peer, $upgrade;
    run_until(sub { $conn->is_connected || $conn->state eq 'closed' });
    return ($conn, $peer, \@saw);
}

for my $close_first (0, 1) {
    my $name = $close_first ? 'after close()' : 'on its own';
    my ($conn, $peer, $saw) = up();
    $conn->send_binary('x' x 65536) for 1 .. 64;
    settle();
    cmp_ok($conn->send_queue_size, '>', 0, "$name: the peer does not read");
    if ($close_first) {
        $conn->close(1008);
        settle();
        is($conn->state, 'closing', "$name: close() waits for it");
    }
    my $t0 = EV::time;
    $conn->abort;
    is($conn->state, 'closing', "$name: closing at once");
    ok(!eval { $conn->send('x'); 1 }, "$name: send croaks");
    $conn->abort;
    $conn->close;
    run_until(sub { $conn->state eq 'closed' });
    cmp_ok(EV::time - $t0, '<', 4, "$name: gone without waiting");
    settle();
    is_deeply($saw, ['connect', 'close: 1006'], "$name: one on_close, 1006");
    ok(eval { $conn->abort; 1 }, "$name: harmless on a closed connection");
}

{
    my ($conn, $peer, $saw) = up(
        on_message => sub { my ($s, $c, $m) = @_; push @$s, "message: $m"; $c->abort },
    );
    syswrite $peer, frame('one') . frame('two') . frame('three');
    run_until(sub { $conn->state eq 'closed' });
    is_deeply($saw, ['connect', 'message: one', 'close: 1006'], 'no on_message after abort()');
}

{
    my ($conn, $peer, $saw) = up(
        on_connect => sub { my ($s, $c) = @_; push @$s, 'connect'; $c->abort },
    );
    run_until(sub { $conn->state eq 'closed' });
    is_deeply($saw, ['connect', 'close: 1006'], 'abort() in on_connect');
}

{
    my ($conn, $peer, $saw) = up(
        on_close => sub { my ($s, $c, $code) = @_; push @$s, "close: $code"; $c->abort },
    );
    close $peer;
    run_until(sub { $conn->state eq 'closed' });
    settle();
    is_deeply($saw, ['connect', 'close: 1006'], 'abort() in on_close');
}

{
    my @saw;
    my $c2 = EV::Websockets::Context->new;
    socketpair(my $sock, my $peer, AF_UNIX, SOCK_STREAM, PF_UNSPEC) or die "socketpair: $!";
    my $conn = $c2->adopt(fh => $sock, on_error => sub { push @saw, 'error' });
    $conn->abort;
    undef $c2;
    settle();
    is($conn->state, 'closed', 'destroying the context after abort()');
    is_deeply(\@saw, [], '... calls nothing');
}

{
    my @saw;
    my $c2 = EV::Websockets::Context->new;
    socketpair(my $sock, my $peer, AF_UNIX, SOCK_STREAM, PF_UNSPEC) or die "socketpair: $!";
    $c2->adopt(fh => $sock,
        on_message => sub { push @saw, 'message'; $_[0]->abort },
        on_close   => sub { push @saw, 'close'; undef $c2 });
    syswrite $peer, $upgrade;
    settle();
    syswrite $peer, frame('x');
    run_until(sub { !$c2 });
    is_deeply(\@saw, [qw(message close)], 'abort() in on_message, context destroyed in on_close');
}

# Before the handshake: cancels it, and says so once through on_error.
for my $late_upgrade (0, 1) {
    socketpair(my $sock, my $peer, AF_UNIX, SOCK_STREAM, PF_UNSPEC) or die "socketpair: $!";
    my @saw;
    my $conn = $ctx->adopt(fh => $sock,
        on_connect => sub { push @saw, 'connect' },
        on_close   => sub { push @saw, 'close' },
        on_error   => sub { push @saw, "error: $_[1]" });
    syswrite $peer, $upgrade if $late_upgrade;
    $conn->abort;
    run_until(sub { $conn->state eq 'closed' });
    settle();
    is_deeply(\@saw, ['error: aborted'],
        'adopted, before the handshake' . ($late_upgrade ? ', request already sent' : ''));
}

{
    socket(my $l, PF_INET, SOCK_STREAM, 0) or die "socket: $!";
    bind($l, sockaddr_in(0, INADDR_LOOPBACK)) && listen($l, 1) or die "listen: $!";
    my $port = (sockaddr_in(getsockname $l))[0];
    my @saw;
    my $conn = $ctx->connect(url => "ws://127.0.0.1:$port/", connect_timeout => 0.5,
        on_connect => sub { push @saw, 'connect' },
        on_close   => sub { push @saw, 'close' },
        on_error   => sub { push @saw, "error: $_[1]" });
    settle();
    is($conn->state, 'connecting', 'client: the server says nothing');
    $conn->abort;
    run_until(sub { $conn->state eq 'closed' });
    run_until(sub { 0 }, 0.7);
    is_deeply(\@saw, ["error: aborted (ws://127.0.0.1:$port/)"], 'client: one on_error');
}

done_testing;
