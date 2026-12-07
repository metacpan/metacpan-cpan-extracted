#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use IO::Socket::INET ();
use IO::Select ();
use Time::HiRes ();
use File::Spec ();

# $c->ua on a real Hyperman worker, waited on from inside the handler:
# $c->ua->get($url)->get, the first spelling the documentation shows. The
# wait pumps the loop that is serving the request, and three things have to
# hold of it. The worker is still serving afterwards. It answers other
# requests while one handler waits. And a handler that begins waiting while
# another already is waits for its own response, whichever arrives first.
#
# t/1240 holds the agent's lifecycle. Nothing there runs on a worker's loop.

BEGIN {
    plan skip_all => 'Fetch 0.31 required: before it a wait on $c->ua in a '
                   . 'handler made the worker exit'
        unless eval { require Fetch; Fetch->VERSION('0.31'); 1 };
    plan skip_all => 'Hyperman required for a worker'
        unless eval { require Hyperman; require Punk::WebSocket; 1 };
    plan skip_all => 'Hyperman 0.11+ (a live loop) required'
        unless Punk::WebSocket::_hm_available();
}

# ---- the upstream: /wait/N is answered N milliseconds after it is asked ------
# The requests are held side by side, so a later one can be answered first.
my $upstream = IO::Socket::INET->new(
    LocalHost => '127.0.0.1', LocalPort => 0, Listen => 32, ReuseAddr => 1,
) or plan skip_all => "cannot listen: $!";
my $up = 'http://127.0.0.1:' . $upstream->sockport;

my $up_pid = fork;
plan skip_all => "cannot fork: $!" unless defined $up_pid;
if (!$up_pid) {
    open STDOUT, '>', File::Spec->devnull();
    open STDERR, '>', File::Spec->devnull();
    alarm 120;
    $SIG{TERM} = sub { exit 0 };
    my $sel = IO::Select->new($upstream);
    my (%buf, @due);
    while (1) {
        my $wait = @due ? $due[0][0] - Time::HiRes::time() : 5;
        $wait = 0 if $wait < 0;
        for my $fh ($sel->can_read($wait)) {
            if ($fh == $upstream) {
                my $conn = $upstream->accept or next;
                $sel->add($conn);
                $buf{$conn} = '';
                next;
            }
            my $n = sysread $fh, $buf{$fh}, 4096, length $buf{$fh};
            if (!$n) { $sel->remove($fh); delete $buf{$fh}; close $fh; next }
            next unless $buf{$fh} =~ /\r\n\r\n/;
            my ($ms) = $buf{$fh} =~ m{^GET /wait/(\d+)};
            $ms ||= 0;
            $sel->remove($fh);
            delete $buf{$fh};
            @due = sort { $a->[0] <=> $b->[0] }
                   @due, [ Time::HiRes::time() + $ms / 1000, $fh, $ms ];
        }
        my $now = Time::HiRes::time();
        while (@due && $due[0][0] <= $now) {
            my (undef, $fh, $ms) = @{ shift @due };
            my $body = "waited $ms";
            syswrite $fh, "HTTP/1.1 200 OK\r\nContent-Length: "
                        . length($body) . "\r\nConnection: close\r\n\r\n$body";
            close $fh;
        }
    }
    exit 0;
}
close $upstream;

# ---- the application, on one worker ------------------------------------------
my $port = 25900 + ($$ % 300);
my $host = "127.0.0.1:$port";
my $pid  = fork // die "fork: $!";
if (!$pid) {
    close STDERR;
    package UaWorkerApp;
    use Punk;
    ua timeout => 5;
    get '/pid' => sub { $_[0]->text($$) };
    get '/get/:ms' => sub {
        my ($c) = @_;
        my $res = $c->ua->get("$up/wait/" . $c->param('ms'))->get;
        $c->text("$$ " . $res->content);
    };
    get '/chain/:ms' => sub {
        my ($c) = @_;
        my $body = $c->ua->get("$up/wait/" . $c->param('ms'))
                     ->then(sub { 'then ' . $_[0]->content })->get;
        $c->text("$$ $body");
    };
    package main;
    Hyperman->run(app => UaWorkerApp->to_app, host => '127.0.0.1',
                  port => $port, workers => 1);
    exit 0;
}
for (1 .. 60) {
    last if IO::Socket::INET->new(PeerAddr => $host);
    Time::HiRes::sleep(0.1);
}

sub ask {
    my ($path) = @_;
    my $sock = IO::Socket::INET->new(PeerAddr => $host) or return;
    $sock->autoflush(1);
    syswrite $sock, "GET $path HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n";
    return $sock;
}

# The body of the answer, or what came instead of one. Stamped with when it
# was read, for the tests that are about order.
sub answer {
    my ($sock) = @_;
    return ('no connection', Time::HiRes::time()) unless $sock;
    my $raw = '';
    eval {
        local $SIG{ALRM} = sub { die "timeout\n" };
        alarm 8;
        while (sysread $sock, my $chunk, 4096) { $raw .= $chunk }
        alarm 0;
    };
    my $at = Time::HiRes::time();
    my ($status, $body) = $raw =~ m{\AHTTP/1\.1 (\d+).*?\r\n\r\n(.*)\z}s;
    return ('no answer', $at) unless defined $status;
    return ($status == 200 ? $body : "$status $body", $at);
}

my ($worker) = answer(ask('/pid'));
like($worker, qr/\A\d+\z/, 'the worker answers');

# ---- the worker is still serving after a handler waited -----------------------
is((answer(ask('/get/20')))[0], "$worker waited 20",
    '$c->ua->get($url)->get in a handler returns the response');
is((answer(ask('/pid')))[0], $worker,
    'and the same worker answers the next request');
is((answer(ask('/chain/20')))[0], "$worker then waited 20",
    'a ->then chain waited on in a handler returns its value');
is((answer(ask('/pid')))[0], $worker,
    'and the same worker answers the next request');

# ---- other requests are answered while one handler waits ----------------------
{
    my $slow = ask('/get/400');
    Time::HiRes::sleep(0.05);
    my ($quick, $quick_at) = answer(ask('/pid'));
    my ($body, $slow_at)   = answer($slow);
    is($quick, $worker, 'a request made while a handler waits is answered');
    is($body, "$worker waited 400", 'and the waiting handler gets its response');
    cmp_ok($quick_at, '<', $slow_at - 0.2,
        'the request made second is answered first, well before the wait ends');
}

# ---- a wait begun under another lasts until its own response ------------------
{
    my $first  = ask('/get/150');
    Time::HiRes::sleep(0.05);
    my $second = ask('/get/450');
    is((answer($second))[0], "$worker waited 450",
        'a handler that began waiting under another gets its own response, '
      . 'though the other was answered first');
    is((answer($first))[0], "$worker waited 150",
        'and the handler it began under gets its own');
    is((answer(ask('/pid')))[0], $worker, 'the same worker is still serving');
}

kill 'TERM', $pid, $up_pid;
waitpid $_, 0 for $pid, $up_pid;

done_testing;
