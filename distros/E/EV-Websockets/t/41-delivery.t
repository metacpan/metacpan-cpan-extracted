use strict;
use warnings;
use Test::More;
use IO::Socket::INET;
use EV;
use EV::Websockets;
delete @ENV{qw(http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY)}; # ignore ambient proxy env (tests use localhost)

sub run_for {
    my ($limit, $done) = @_;
    EV::now_update;
    my $guard = EV::timer($limit, 0, sub { EV::break });
    my $poll  = EV::timer(0.02, 0.02, sub { EV::break if $done->() });
    EV::run;
}

sub raw_peer {
    my ($port, $headers) = @_;
    my $peer = IO::Socket::INET->new(PeerAddr => "127.0.0.1:$port") or die "connect: $@";
    $peer->blocking(0);
    syswrite $peer, "GET / HTTP/1.1\r\nHost: x\r\nUpgrade: websocket\r\n"
        . "Connection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n"
        . "Sec-WebSocket-Version: 13\r\n" . ($headers // '') . "\r\n";
    return $peer;
}

# An event loop run inside on_message sees only newer messages.
{
    my $ctx = EV::Websockets::Context->new;
    my ($srv, @got);
    my $port = $ctx->listen(port => 0,
        on_connect => sub { $srv = $_[0]; $srv->send("one") });
    my $conn = $ctx->connect(url => "ws://127.0.0.1:$port/",
        on_message => sub {
            my $msg = $_[1];
            push @got, $msg;
            if ($msg eq 'one' && @got == 1) {
                $srv->send("two");
                run_for(10, sub { @got > 1 });
                push @got, 'one done';
                $srv->send("three");
            }
        });
    run_for(10, sub { @got > 3 });
    is_deeply(\@got, ['one', 'two', 'one done', 'three'],
        'a nested loop neither repeats nor loses a message');
}

# A dying warn handler must not unwind through libwebsockets.
{
    my $ctx = EV::Websockets::Context->new;
    my (@warned, @got);
    my $port = $ctx->listen(port => 0,
        on_message => sub { $_[0]->send("re: $_[1]") });
    local $SIG{__WARN__} = sub { push @warned, $_[0]; die $_[0] };
    my $conn = $ctx->connect(url => "ws://127.0.0.1:$port/",
        on_connect => sub { $_[0]->send("hi"); die "boom\n" },
        on_message => sub { push @got, $_[1] });
    my $ran = eval { run_for(10, sub { @got }); 1 };
    ok($ran, 'a warn handler that dies does not escape from the event loop');
    is_deeply(\@warned, ["EV::Websockets: exception in connect handler: boom\n"],
        '... but does get the warning');
    is_deeply(\@got, ['re: hi'], '... and the connection goes on');
}

# A peer that sends a message and a Close frame but keeps the socket open:
# send() works in the handler of that message, later calls croak.
{
    my $ctx = EV::Websockets::Context->new;
    my ($srv, $answered, $after);
    my $port = $ctx->listen(port => 0,
        on_connect => sub { $srv = $_[0] },
        on_message => sub {
            $answered = eval { $_[0]->send("bye"); 1 };
            my $w; $w = EV::timer(0.2, 0, sub {
                undef $w;
                $after = $srv->state;
                EV::break;
            });
        });
    my $peer = raw_peer($port);
    run_for(10, sub { $srv });
    syswrite $peer, pack('CCN', 0x81, 0x82, 0) . 'hi'
        . pack('CCNn', 0x88, 0x82, 0, 1000);
    run_for(10, sub { 0 });
    ok($answered, 'send() does not croak for a message that came with the Close');
    like($after, qr/^clos(?:ing|ed)$/, 'the connection is not connected any more');
    ok(!eval { $srv->send("late"); 1 }, '... and takes no more data');
}

# close() after a message too long for lws to write at once.
for my $closer (qw(server client)) {
    my $ctx = EV::Websockets::Context->new;
    my ($got, $close, $keep) = (0);
    my @sends = (on_connect => sub {
        $_[0]->send_binary("x" x 1_000_000);
        $_[0]->close(4001, "bye");
    });
    my @reads = (
        on_connect => sub { $keep = $_[0] },
        on_message => sub { $got += length $_[1] },
        on_close   => sub { $close = join '/', map { $_ // '' } @_[1, 2] },
    );
    my $port = $ctx->listen(port => 0, $closer eq 'server' ? @sends : @reads);
    my $conn = $ctx->connect(url => "ws://127.0.0.1:$port/",
        $closer eq 'server' ? @reads : @sends);
    run_for(10, sub { defined $close });
    is($got, 1_000_000, "a long message sent before close() by the $closer arrives");
    is($close, '4001/bye', '... followed by the Close frame');
}

# Messages longer than lws 5.1 agrees to buffer, whole and as a user's fragments,
# with messages before and after.
{
    my $ctx = EV::Websockets::Context->new;
    my $long = join '', map { pack 'N', $_ * 2654435761 % 4294967296 } 1 .. 750_000;
    my (@got, $keep);
    my $port = $ctx->listen(port => 0,
        on_connect => sub { $keep = $_[0] },
        on_message => sub { $_[0]->send_binary($_[1]) });
    my $conn = $ctx->connect(url => "ws://127.0.0.1:$port/",
        on_connect => sub {
            my ($c) = @_;
            $c->send_binary("first");
            $c->send_binary($long);
            $c->send_fragment($long, 1, 0);
            $c->send_fragment($long, 1, 1);
            $c->send_binary("last");
        },
        on_message => sub { push @got, $_[1] });
    run_for(30, sub { @got == 4 });
    is_deeply([map length, @got], [5, 3_000_000, 6_000_000, 4], 'long messages arrive');
    ok($got[0] eq 'first' && $got[1] eq $long && $got[2] eq $long . $long && $got[3] eq 'last',
        '... unchanged and in order');
}

# Neither on_drain nor send_queue_size may run ahead of a slow peer.
{
    my $ctx = EV::Websockets::Context->new;
    my $len = 20_000_000;
    my ($srv, $drained) = (undef, 0);
    my $port = $ctx->listen(port => 0,
        on_connect => sub { $srv = $_[0]; $srv->send_binary("x" x $len) },
        on_drain   => sub { $drained++ });
    my $peer = raw_peer($port);
    run_for(0.3, sub { 0 });
    is($drained, 0, 'no on_drain while the peer has not read the message');
    cmp_ok($srv->send_queue_size, '>', 0, '... which still counts as queued');
    my $read = 0;
    my $r = EV::io($peer, EV::READ, sub { $read += sysread($peer, my $buf, 1 << 20) || 0 });
    run_for(20, sub { $read >= $len && $drained });
    is($drained, 1, 'on_drain once it has been sent');
    is($srv->send_queue_size, 0, '... and the queue is empty');
}

{
    my $ctx = EV::Websockets::Context->new;
    my ($srv, $left);
    my $port = $ctx->listen(port => 0,
        on_connect => sub { $srv = $_[0]; $srv->send_binary("x" x 1_000_000) for 1 .. 20 },
        on_close   => sub { $left = $_[0]->send_queue_size });
    my $peer = raw_peer($port);
    run_for(0.2, sub { 0 });
    $srv->abort;
    run_for(10, sub { defined $left });
    is($left, 0, 'send_queue_size is 0 on a closed connection');

    $peer = raw_peer($port);
    run_for(0.2, sub { 0 });
    cmp_ok($srv->send_queue_size, '>', 0, 'data is queued');
    undef $ctx;
    is($srv->send_queue_size, 0, '... and gone with the context');
}

# connect_timeout counts from the call, not from the last loop iteration.
{
    my $ctx = EV::Websockets::Context->new;
    my $result;
    my $port = $ctx->listen(port => 0);
    EV::run(EV::RUN_NOWAIT);
    select undef, undef, undef, 1.1;
    my $conn = $ctx->connect(url => "ws://127.0.0.1:$port/", connect_timeout => 1,
        on_connect => sub { $result = 'connected' },
        on_error   => sub { $result = $_[1] });
    my $poll = EV::timer(0.02, 0.02, sub { EV::break if $result });
    my $stop = EV::timer(10, 0, sub { EV::break });
    EV::run;
    is($result, 'connected', 'connect_timeout after a program that was busy');
}

{
    my $ctx = EV::Websockets::Context->new;
    my ($path, $proto);
    my $port = $ctx->listen(port => 0, protocol => 'chat',
        on_connect => sub { $path = $_[1]{Path}; $proto = $_[0]->get_protocol });
    my $peer = raw_peer($port, "Sec-WebSocket-Protocol: other, chat\r\n");
    run_for(10, sub { defined $path });
    is($proto, 'chat', 'get_protocol on a server is the protocol chosen, not the offer');

    undef $path;
    my $conn = $ctx->connect(url => "ws://127.0.0.1:$port?x=1", protocol => 'chat');
    run_for(10, sub { defined $path });
    is($path, '/', 'a url with a query but no path');
}

done_testing;
