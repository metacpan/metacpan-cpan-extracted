use strict;
use warnings;
use Test::More;
use EV;
use EV::Websockets;
delete @ENV{qw(http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY)}; # ignore ambient proxy env (tests use localhost)

# Test close code/reason round-trip through on_close, both directions
# (sequential closes; if both sides close at once the initiator may
# report the peer's code instead).
# The receiver gets the peer's code/reason; the initiator reports 1000
# (lws never echoes the close payload back to the initiator).

sub run_case {
    my ($initiator, $code, $reason) = @_;
    my $ctx = EV::Websockets::Context->new();
    my %keep;
    my ($rx_code, $rx_reason, $tx_code, $tx_reason);
    my $port = $ctx->listen(port => 0,
        on_connect => sub { $keep{srv} = $_[0] },
        on_message => sub { $_[0]->close($code, $reason) if $initiator eq 'server' },
        on_close => sub {
            ($rx_code, $rx_reason) = ($_[1], $_[2]) if $initiator eq 'client';
            ($tx_code, $tx_reason) = ($_[1], $_[2]) if $initiator eq 'server';
            delete $keep{srv};
        },
    );
    my $start = EV::timer(0.1, 0, sub {
        $keep{cli} = $ctx->connect(url => "ws://127.0.0.1:$port",
            on_connect => sub {
                $initiator eq 'client' ? $_[0]->close($code, $reason)
                                       : $_[0]->send("trigger close");
            },
            on_close => sub {
                ($rx_code, $rx_reason) = ($_[1], $_[2]) if $initiator eq 'server';
                ($tx_code, $tx_reason) = ($_[1], $_[2]) if $initiator eq 'client';
                delete $keep{cli};
                my $t; $t = EV::timer(0.3, 0, sub { undef $t; EV::break });
            },
            on_error => sub { delete $keep{cli}; EV::break },
        );
    });
    my $to = EV::timer(10, 0, sub { diag "Timeout"; EV::break });
    EV::run;
    return ($rx_code, $rx_reason, $tx_code, $tx_reason);
}

my ($c, $r, $ic, $ir) = run_case('server', 4001, 'custom reason');
is($c, 4001, 'server-initiated: client receives code');
is($r, 'custom reason', 'server-initiated: client receives reason');
is($ic, 1000, 'server-initiated: initiator reports 1000');
ok(!defined $ir, 'server-initiated: initiator has no reason');

($c, $r, $ic, $ir) = run_case('client', 4002, 'bye');
is($c, 4002, 'client-initiated: server receives code');
is($r, 'bye', 'client-initiated: server receives reason');
is($ic, 1000, 'client-initiated: initiator reports 1000');
ok(!defined $ir, 'client-initiated: initiator has no reason');

# Abnormal teardown (peer vanished without a close frame, no close
# initiated here) reports 1006, not a clean 1000.
{
    require IO::Socket::INET;
    my $ctx = EV::Websockets::Context->new();
    my %keep; my ($code, $reason);
    my $port = $ctx->listen(port => 0,
        on_connect => sub { $keep{srv} = $_[0] },
        on_close => sub {
            ($code, $reason) = ($_[1], $_[2]);
            delete $keep{srv}; EV::break;
        });
    my $sock = IO::Socket::INET->new(PeerAddr => "127.0.0.1:$port") or die $!;
    print $sock "GET / HTTP/1.1\r\nHost: x\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
        . "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n";
    my $t0 = EV::timer(0.5, 0, sub { shutdown($sock, 2) });
    my $t1 = EV::timer(5, 0, sub { EV::break });
    EV::run;
    is($code, 1006, 'vanished peer reports 1006');
    ok(!defined $reason, 'vanished peer has no reason');
}

# A close frame without a status code reports 1005 (no status received),
# and a 1-byte payload 1002 (a code needs 0 or 2+ bytes); neither is
# conflated with abnormal teardown (1006).
{
    require IO::Socket::INET;
    my $ctx = EV::Websockets::Context->new();
    my %keep; my (@codes, @reasons);
    my $port = $ctx->listen(port => 0,
        on_connect => sub { $keep{srv} = $_[0] },
        on_close => sub {
            push @codes, $_[1]; push @reasons, $_[2];
            delete $keep{srv};
            EV::break if @codes == 2;
        });
    my @frames = ("\x88\x80\x01\x02\x03\x04", "\x88\x81\x01\x02\x03\x04\x05");
    my @dial_watch; # anchor watchers+sockets past $dial's return
    my $dial; $dial = sub {
        my ($frame) = @_;
        my $sock = IO::Socket::INET->new(PeerAddr => "127.0.0.1:$port")
            or die $!;
        $sock->blocking(0);
        syswrite($sock, "GET / HTTP/1.1\r\nHost: x\r\nUpgrade: websocket\r\n"
            . "Connection: Upgrade\r\n"
            . "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n"
            . "Sec-WebSocket-Version: 13\r\n\r\n") // die "write: $!";
        my ($buf, $sent);
        my $io; $io = EV::io($sock, EV::READ, sub {
            my $r = sysread($sock, my $chunk, 4096);
            $buf .= $chunk if defined $r && $r > 0;
            if (defined $r && !$r) { $_[0]->stop; close $sock; return }
            return if $sent;
            if ($buf =~ /101/) {
                $sent = 1;
                syswrite($sock, $frame);
            }
        });
        push @dial_watch, [$io, $sock];
    };
    my $t0 = EV::timer(0.1, 0, sub { $dial->($frames[0]) });
    my $t1 = EV::timer(1.0, 0, sub { $dial->($frames[1]) });
    my $t2 = EV::timer(5, 0, sub { EV::break });
    EV::run;
    is_deeply(\@codes, [1005, 1002], 'codeless reports 1005, 1-byte 1002');
    ok(!(grep { defined } @reasons), 'neither carries a reason');
}

# A long multibyte close reason is cut at a character boundary, so the
# wire never carries a split character (invalid UTF-8).
{
    require IO::Socket::INET;
    require Digest::SHA;
    require MIME::Base64;
    require Encode;
    my $lsn = IO::Socket::INET->new(LocalAddr => '127.0.0.1:0', Listen => 5,
        Proto => 'tcp', ReuseAddr => 1) or die "setup: $!";
    my $port = $lsn->sockport;
    my ($acc, $req, $r, $frame, $aw);
    my @captured;
    $aw = EV::io($lsn, EV::READ, sub {
        $acc = $lsn->accept or return;
        $acc->blocking(0);
        $req = ''; $frame = undef;
        $r = EV::io($acc, EV::READ, sub {
            my $b; my $n = sysread($acc, $b, 65536);
            return unless $n;
            if (!defined $frame && ($req .= $b) =~ /\r\n\r\n/) {
                my ($key) = $req =~ /^Sec-WebSocket-Key:\s*(\S+)/mi;
                my $accept = MIME::Base64::encode_base64(
                    Digest::SHA::sha1($key . "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"), "");
                syswrite($acc, "HTTP/1.1 101 Switching Protocols\r\n"
                    . "Upgrade: websocket\r\nConnection: Upgrade\r\n"
                    . "Sec-WebSocket-Accept: $accept\r\n\r\n");
                $frame = '';
            } elsif (defined $frame) {
                $frame .= $b;
                if (length($frame) >= 2) {
                    my $b1 = ord(substr($frame, 1, 1));
                    my $need = 2 + ($b1 & 0x7F) + (($b1 & 0x80) ? 4 : 0);
                    if (length($frame) >= $need) {
                        my $mask = substr($frame, 2, 4);
                        my $payload = substr($frame, 6);
                        $payload ^= substr($mask x 40, 0, length($payload));
                        push @captured, substr($payload, 2);
                        undef $r;
                        EV::break if @captured == 2;
                    }
                }
            }
        });
    });
    my $mb = "\x{e9}" x 100; utf8::upgrade($mb);
    my $ctx = EV::Websockets::Context->new();
    my @keep;
    my $t0 = EV::timer(0.1, 0, sub {
        push @keep, $ctx->connect(url => "ws://127.0.0.1:$port/",
            on_connect => sub { $_[0]->close(4000, $mb) },
            on_error => sub {});
    });
    my $t1 = EV::timer(1.0, 0, sub {
        push @keep, $ctx->connect(url => "ws://127.0.0.1:$port/",
            on_connect => sub { $_[0]->close(4000, "B" x 200) },
            on_error => sub {});
    });
    my $t2 = EV::timer(5, 0, sub { EV::break });
    EV::run;
    is($captured[0], "\xc3\xa9" x 61, 'multibyte reason cut at char boundary');
    ok(eval { Encode::decode('UTF-8', $captured[0], Encode::FB_CROAK()); 1 },
        'cut reason is valid UTF-8');
    is($captured[1], "B" x 123, 'ascii reason cut at 123 bytes');
}

# A ref reason would ship as "HASH(0x..)"; close() croaks instead.
{
    my $ctx = EV::Websockets::Context->new();
    my %keep;
    my ($err, @w);
    my $port = $ctx->listen(port => 0,
        on_connect => sub { $keep{srv} = $_[0] },
        on_close => sub { delete $keep{srv} },
    );
    my $start = EV::timer(0.1, 0, sub {
        $keep{cli} = $ctx->connect(url => "ws://127.0.0.1:$port",
            on_connect => sub {
                local $SIG{__WARN__} = sub { push @w, @_ };
                $err = do { local $@; eval { $_[0]->close(1000, {}) }; $@ };
                $_[0]->close(1001, undef);
            },
            on_close => sub {
                delete $keep{cli};
                my $t; $t = EV::timer(0.3, 0, sub { undef $t; EV::break });
            },
            on_error => sub { delete $keep{cli}; EV::break },
        );
    });
    my $to = EV::timer(10, 0, sub { diag "Timeout"; EV::break });
    EV::run;
    like($err, qr/not a reference/, 'close(1000, {}) croaks');
    ok(!grep(/uninitialized/, @w), 'close(code, undef) warns nothing');
}

done_testing;
