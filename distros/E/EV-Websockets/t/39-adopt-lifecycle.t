use strict;
use warnings;
use Test::More;
use Socket;
use POSIX ();
use EV;
use EV::Websockets;
delete @ENV{qw(http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY)};

$SIG{PIPE} = 'IGNORE';

my $upgrade = "GET / HTTP/1.1\r\nHost: x\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
    . "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n";
my $masked_close = "\x88\x82\x12\x34\x56\x78\x11\xdc";

my $ctx = EV::Websockets::Context->new;

sub pair {
    socketpair(my $s, my $p, AF_UNIX, SOCK_STREAM, PF_UNSPEC) or die "socketpair: $!";
    return ($s, $p);
}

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

sub run_until {
    my ($cond, $max) = @_;
    my $end  = EV::time + ($max || 10);
    my $tick = EV::timer(0.01, 0.01, sub { EV::break if $cond->() || EV::time > $end });
    EV::run;
}

sub fd_is_open {
    my $fd = POSIX::dup($_[0]);
    return 0 unless defined $fd;
    POSIX::close($fd);
    return 1;
}

# Fill descriptors until one gets number $want.
sub take_fd {
    my ($want, $open) = @_;
    my @held;
    while (@held < 64) {
        push @held, [$open->()];
        return @held if $held[-1][1] == $want;
    }
    die "descriptor $want was not reused";
}

# Globals, so that no callback closes over the connection and keeps it alive.
our ($conn, $closed);

sub adopt_and_lose {
    my ($sock, $peer) = pair();
    my $fd = fileno $sock;
    ($conn, $closed) = (undef, 0);
    $ctx->adopt(
        fh         => $sock,
        on_connect => sub { $conn = $_[0] },
        on_close   => sub { $closed = 1 },
    );
    syswrite $peer, $upgrade;
    run_until(sub { $conn });
    close $peer;
    run_until(sub { $closed && !fd_is_open($fd) });
    return ($fd, $sock);
}

# lws closes the descriptor; the adopted handle must not outlive it, or it
# later closes whatever the number was given to next.
{
    my ($fd, $sock) = adopt_and_lose();
    is(fileno($sock), undef, 'the adopted handle is closed with the connection');
    my @held = take_fd($fd, sub { (undef, POSIX::open('/dev/null')) });
    undef $sock;
    ok(fd_is_open($fd), 'dropping the handle leaves a reused number alone');
    undef $conn;
    ok(fd_is_open($fd), '... and so does dropping $conn');
    POSIX::close($_->[1]) for @held;
}

{
    my ($fd) = adopt_and_lose();
    my @held = take_fd($fd, sub { open my $h, '<', '/dev/null' or die $!; ($h, fileno $h) });
    ok(close($held[-1][0]), 'a new handle on the number closes');
    ok(!fd_is_open($fd), '... for real, with $conn still held');
}

# A dead connection must not release the slot of a live one on the same number.
{
    my ($fd) = adopt_and_lose();
    my @pairs = take_fd($fd, sub { my @p = pair(); (\@p, fileno $p[0]) });
    my $live = $pairs[-1][0][0];
    my $c2 = $ctx->adopt(fh => $live, on_error => sub { });
    undef $conn;
    eval { $ctx->adopt(fh => $live) };
    like($@, qr/already adopted/, 'freeing a dead connection keeps the new one registered');
    $c2->abort if $c2->can('abort');
    run_until(sub { $c2->state eq 'closed' });
}

for (
    ['the peer leaves'        => sub { close $_[0] }],
    ['the peer sends garbage' => sub { syswrite $_[0], "hello\r\n\r\n"; hang_up_at_eof($_[0]) }],
    ['a plain HTTP request'   => sub {
        syswrite $_[0], "GET / HTTP/1.1\r\nHost: x\r\n\r\n";
        hang_up_at_eof($_[0]);
    }],
) {
    my ($name, $act) = @$_;
    my ($sock, $peer) = pair();
    my $fd = fileno $sock;
    my (@saw, $state, $open);
    my $conn = $ctx->adopt(fh => $sock,
        on_connect => sub { push @saw, 'connect' },
        on_close   => sub { push @saw, 'close' },
        on_error   => sub { push @saw, "error: $_[1]"; $state = $_[0]->state; $open = fd_is_open($fd) },
    );
    my $watcher = $act->($peer);
    run_until(sub { @saw });
    run_until(sub { 0 }, 0.05);
    is_deeply(\@saw, ['error: handshake failed'], "$name before the handshake: one on_error");
    is($state, 'closed', '... on a closed connection');
    ok(!$open, '... whose descriptor is closed');
}

{
    my ($sock, $peer) = pair();
    my @saw;
    my $extra = $ctx->adopt(fh => $sock, on_error => sub {
        push @saw, 'error';
        my ($s2, $p2) = pair();
        my $c = $ctx->adopt(fh => $s2, initial_data => $upgrade,
            on_connect => sub { push @saw, 'connect' },
            on_close   => sub { push @saw, 'close' });
        close $p2;
    });
    close $peer;
    run_until(sub { @saw == 3 });
    is_deeply(\@saw, [qw(error connect close)], 'on_error may adopt another socket');
}

{
    my @saw;
    my $c2 = EV::Websockets::Context->new;
    my ($sock, $peer) = pair();
    $c2->adopt(fh => $sock, on_error => sub { push @saw, 'error'; undef $c2 });
    close $peer;
    run_until(sub { !$c2 });
    is_deeply(\@saw, ['error'], 'on_error may destroy the context');
}

# Inside adopt() a failure is the croak, and only that.
(my $keyless = $upgrade) =~ s/Sec-WebSocket-Key.*?\r\n//;
{
    my ($sock, $peer) = pair();
    my $fd = fileno $sock;
    my @saw;
    my $watcher = hang_up_at_eof($peer);
    eval {
        $ctx->adopt(fh => $sock, initial_data => $keyless,
            map { my $n = $_; ("on_$n" => sub { push @saw, $n }) } qw(connect close error));
    };
    like($@, qr/Failed to adopt socket/, 'a handshake rejected inside adopt() croaks');
    run_until(sub { !fd_is_open($fd) });
    is_deeply(\@saw, [], '... and calls nothing');
    is(fileno($sock), undef, '... and leaves no handle on the closed descriptor');
    ok(!fd_is_open($fd), '... which is closed');
}

# A refused socket that lws still holds must not take the next one with it.
{
    {
        my ($sock, $peer) = pair();
        eval { $ctx->adopt(fh => $sock, initial_data => $keyless) };
    }
    my ($sock, $peer) = pair();
    my @saw;
    my $conn = eval {
        $ctx->adopt(fh => $sock, initial_data => $upgrade,
            on_connect => sub { push @saw, 'connect' });
    };
    is($@, '', 'adopt() works right after one that croaked');
    run_until(sub { 0 }, 0.05);
    is_deeply(\@saw, ['connect'], '... the handshake is done');
    is($conn && $conn->state, 'connected', '... and the connection stays');
    $conn->abort if $conn;
}

{
    my ($sock, $peer) = pair();
    my @saw;
    my $watcher = hang_up_at_eof($peer);
    my $conn = eval {
        $ctx->adopt(fh => $sock, initial_data => $upgrade . $masked_close,
            map { my $n = $_; ("on_$n" => sub { push @saw, $n }) } qw(connect close error));
    };
    is($@, '', 'a connection that came up and closed inside adopt() does not croak');
    run_until(sub { @saw >= 2 });
    is_deeply(\@saw, [qw(connect close)], '... on_connect, then on_close');
    is($conn && $conn->state, 'closed', '... and it is closed');
}

{
    my ($sock, $peer) = pair();
    my @saw;
    my $conn = eval {
        $ctx->adopt(fh => $sock, initial_data => $upgrade,
            on_connect => sub { push @saw, 'connect'; $_[0]->abort },
            on_close   => sub { push @saw, 'close' });
    };
    run_until(sub { @saw >= 2 });
    is_deeply(\@saw, [qw(connect close)], 'abort() from an on_connect inside adopt()');
}

{
    my ($sock, $peer) = pair();
    my @saw;
    my $c2 = EV::Websockets::Context->new;
    my $watcher = hang_up_at_eof($peer);
    my $conn = eval {
        $c2->adopt(fh => $sock, initial_data => $upgrade . $masked_close,
            on_connect => sub { push @saw, 'connect' },
            on_close   => sub { push @saw, 'close'; undef $c2 });
    };
    run_until(sub { !$c2 });
    is_deeply(\@saw, [qw(connect close)], 'the context destroyed by an on_close inside adopt()');
    is($conn && $conn->state, 'closed', '... leaves a closed connection');
}

done_testing;
