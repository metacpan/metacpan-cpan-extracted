#!perl
# body_timeout bounds a request body however steadily it trickles in, and
# response_idle_timeout closes a streaming response whose writer goes quiet.
# Both default to 0, which must change nothing.
use strict;
use warnings;
use Test::More;
use lib 't'; use Utils;
use Feersum;
use EV;
use POSIX ();
use IO::Socket::INET;
use Socket ();
use Time::HiRes qw(time);
use File::Temp qw(tempdir);

use constant TMULT => $ENV{PERL_TEST_TIME_OUT_FACTOR} || ($ENV{AUTOMATED_TESTING} ? 2 : 1);
use constant LIMIT => 1 * TMULT;
use constant GAP   => 0.3 * TMULT;
# a case still running at WATCH outlived any deadline by a wide margin
use constant WATCH => 2 * LIMIT + 1;
# past the loopback socket buffers, so a stalled reader leaves output queued
use constant PUMP  => 16 << 20;

my $probe = Feersum->new_instance;
my $has_tls = $probe->has_tls && tls_client_ok() && eval { require IO::Socket::SSL; 1 }
    && -f 'eg/ssl-proxy/server.crt' && -f 'eg/ssl-proxy/server.key';

our (%held, $server);
our $mark = tempdir(CLEANUP => 1) . '/released';
sub ReleaseMark::DESTROY { open my $fh, '>>', $mark; print $fh "released\n" }
sub app {
    my $env = shift;
    my $path = $env->{PATH_INFO};
    if ($path eq '/stall' || $path eq '/steady') {
        return sub {
            my $w = shift->([200, ['Content-Type' => 'text/plain']]);
            $w->write('a');
            $w->response_guard(bless [], 'ReleaseMark') if $path eq '/stall';
            return $held{$w} = $w if $path eq '/stall';
            my $n = 0;
            my $t; $t = EV::timer(GAP, GAP, sub {
                eval { $w->write('b') };
                if (++$n == 6 || $@) { undef $t; eval { $w->close } }
            });
        };
    }
    if ($path eq '/pump') {
        return sub {
            my $w = shift->([200, ['Content-Type' => 'text/plain']]);
            my $left = PUMP;
            $held{$w} = $w;
            $w->poll_cb(sub {
                my $w = shift;
                if ($left <= 0) { delete $held{$w}; return $w->close }
                my $n = $left < 65536 ? $left : 65536;
                $w->write('x' x $n);
                $left -= $n;
            });
        };
    }
    if ($path eq '/decline') {
        return sub {
            my $w = shift->([200, ['Content-Type' => 'text/plain']]);
            $w->write('a');
            $held{$w} = $w;
            $w->poll_cb(sub { });
        };
    }
    # the expiry and a higher-priority write fall due in the same loop turn
    if ($path eq '/race') {
        return sub {
            my $w = shift->([200, ['Content-Type' => 'text/plain']]);
            $w->write('a');
            my ($block, $touch, $end);
            $block = EV::timer(0.5 * LIMIT, 0, sub {
                undef $block;
                select undef, undef, undef, LIMIT;
            });
            $touch = EV::timer_ns(0.6 * LIMIT, 0, sub {
                undef $touch;
                $w->write('');
                $end = EV::timer(0.3 * LIMIT, 0, sub { undef $end; $w->write('b'); $w->close });
            });
            $touch->priority(EV::MAXPRI);
            $touch->start;
        };
    }
    if ($path eq '/disable') {
        return sub {
            my $w = shift->([200, ['Content-Type' => 'text/plain']]);
            $w->write('a');
            my ($off, $end);
            $off = EV::timer(0.3 * LIMIT, 0, sub {
                undef $off;
                $server->response_idle_timeout(0);
                $w->write('x');
                $end = EV::timer(1.2 * LIMIT, 0, sub {
                    undef $end;
                    $w->write('b');
                    $w->close;
                    $server->response_idle_timeout(LIMIT);
                });
            });
        };
    }
    if ($path eq '/late') {
        return sub {
            my $r = shift;
            my $t; $t = EV::timer(2 * LIMIT, 0, sub {
                undef $t;
                $r->([200, ['Content-Type' => 'text/plain'], ['late']]);
            });
        };
    }
    return [200, ['Content-Type' => 'text/plain'], ['got']];
}

# The decoded body of a chunked response, or undef if it never completed.
sub body_of {
    my ($b) = $_[0] =~ /\015\012\015\012(.*)/s or return;
    my $out = '';
    while ($b =~ s/^([0-9a-fA-F]+)\015\012//) {
        my $n = hex $1;
        return $out unless $n;
        $out .= substr $b, 0, $n, '';
        $b =~ s/^\015\012//;
    }
    return;
}

# Waits for the stalled response's guard; consumes the mark.
sub released {
    my $until = time + 2 * TMULT;
    until (-s $mark) {
        return 0 if time > $until;
        select undef, undef, undef, 0.05;
    }
    unlink $mark;
    return 1;
}

sub start_server {
    my ($tls, $limit) = @_;
    my ($listen, $port) = get_listen_socket();
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        $SIG{QUIT} = 'DEFAULT';
        open STDERR, '>', '/dev/null';
        my $f = $server = Feersum->new_instance;
        $f->use_socket($listen);
        $f->read_timeout(30 * TMULT);
        $f->body_timeout($limit);
        $f->response_idle_timeout($limit);
        $f->set_tls(cert_file => 'eg/ssl-proxy/server.crt',
                    key_file  => 'eg/ssl-proxy/server.key') if $tls;
        $f->psgi_request_handler(\&app);
        my $life = EV::timer(60 * TMULT, 0, sub { POSIX::_exit(0) });
        EV::run;
        POSIX::_exit(0);
    }
    close $listen;
    return ($pid, $port);
}

sub connect_to {
    my ($port, $tls) = @_;
    if ($tls) {
        my $tcp = small_rcvbuf_socket($port) or return;
        return IO::Socket::SSL->start_SSL($tcp,
            SSL_verify_mode => IO::Socket::SSL::SSL_VERIFY_NONE(),
            Timeout => 10 * TMULT);
    }
    return small_rcvbuf_socket($port);
}

# fixed before connect: an autotuned buffer would swallow the whole response
sub small_rcvbuf_socket {
    my ($port) = @_;
    my $s = IO::Socket::INET->new(Proto => 'tcp') or return;
    setsockopt($s, Socket::SOL_SOCKET(), Socket::SO_RCVBUF(), pack 'i', 4096) or return;
    connect($s, Socket::pack_sockaddr_in($port, Socket::inet_aton('127.0.0.1'))) or return;
    return $s;
}

# Reads whatever is ready; returns undef at EOF.
sub poll_read {
    my ($s, $wait) = @_;
    my $rin = '';
    vec($rin, fileno $s, 1) = 1;
    return '' unless ($s->can('pending') && $s->pending)
        || select(my $r = $rin, undef, undef, $wait);
    my $n = sysread($s, my $buf, 65536);
    return '' if !defined $n && $!{EAGAIN};
    return $n ? $buf : undef;
}

# Trickles a request body one byte per GAP.  Returns (what the server sent,
# seconds until it answered or closed, or undef if still trickling at WATCH).
sub trickle_body {
    my ($port, $tls, $chunked) = @_;
    my $s = connect_to($port, $tls) or return ('connect failed');
    my $te = $chunked ? 'Transfer-Encoding: chunked' : 'Content-Length: 1000';
    syswrite $s, "POST /body HTTP/1.1\015\012Host: x\015\012$te\015\012\015\012";
    my $t0 = time;
    my $got = '';
    while (time - $t0 < WATCH) {
        syswrite($s, $chunked ? "1\015\012x\015\012" : 'x') or return ($got, time - $t0);
        my $r = poll_read($s, GAP);
        return ($got, time - $t0) unless defined $r;
        $got .= $r;
        return ($got, time - $t0) if $got =~ /\015\012\015\012/;
    }
    return ($got, undef);
}

# Returns (response bytes, seconds until EOF or undef if open at WATCH).
sub fetch {
    my ($port, $tls, $req) = @_;
    my $s = connect_to($port, $tls) or return ('connect failed');
    syswrite $s, $req;
    my $t0 = time;
    my $got = '';
    while (time - $t0 < WATCH) {
        my $r = poll_read($s, 0.1);
        return ($got, time - $t0) unless defined $r;
        $got .= $r;
    }
    return ($got, undef);
}

my $get = "GET %s HTTP/1.1\015\012Host: x\015\012Connection: close\015\012\015\012";
my $post_late = "POST /late HTTP/1.1\015\012Host: x\015\012Connection: close\015\012"
              . "Content-Length: 3\015\012\015\012abc";
my $promptly = LIMIT + 1.5 * TMULT;

my @runs = ([0, 'plain']);
if ($has_tls) {
    # the server's fixed header_timeout also bounds each handshake
    my $p = tls_probe();
    if (!$p || $p->{handshake_s} < LIMIT / 4) { push @runs, [1, 'TLS'] }
    else { diag sprintf 'TLS skipped: one handshake costs %.2fs', $p->{handshake_s} }
}
plan tests => 22 * @runs;

for my $run (@runs) {
    my ($tls, $name) = @$run;

    my ($pid, $port) = start_server($tls, LIMIT);
    for my $chunked (0, 1) {
        my $kind = $chunked ? 'chunked' : 'Content-Length';
        my ($got, $at) = trickle_body($port, $tls, $chunked);
        like $got, qr{^HTTP/1\.1 408 }, "$name $kind: trickled body answered 408";
        cmp_ok $at // 99, '<', $promptly, "$name $kind: within body_timeout";
    }
    my ($got, $at) = fetch($port, $tls, $post_late);
    like $got, qr{^HTTP/1\.1 200 .*late$}s, "$name: deadline ends with the body, not the app";

    ($got, $at) = fetch($port, $tls, sprintf $get, '/stall');
    like $got, qr{^HTTP/1\.1 200 .*\015\012\015\012.*a}s, "$name: stalled response started";
    ok defined $at, "$name: stalled response closed";
    cmp_ok $at // 99, '<', $promptly, "$name: within response_idle_timeout";
    unlike $got, qr/\015\0120\015\012\015\012$/, "$name: closed without the last chunk";
    ok released(), "$name: response_guard released";

    ($got, $at) = fetch($port, $tls, sprintf $get, '/steady');
    like $got, qr{\015\0121\015\012a\015\012(?:1\015\012b\015\012){6}0\015\012\015\012$},
        "$name: steady writer outlives response_idle_timeout";

    my $s = connect_to($port, $tls);
    syswrite $s, sprintf $get, '/pump';
    select undef, undef, undef, 2 * LIMIT;
    ($got, $at) = ('', undef);
    while (defined(my $r = poll_read($s, 5 * TMULT))) { last if $r eq ''; $got .= $r }
    my ($body) = $got =~ /\015\012\015\012(.*)/s;
    is(($body // '') =~ tr/x//, PUMP, "$name: a stalled reader is not an idle app");

    for my $case (['/race', 'ab', 'a write racing the expiry'],
                  ['/disable', 'axb', 'disabling mid-response']) {
        my ($path, $want, $what) = @$case;
        ($got, $at) = fetch($port, $tls, sprintf $get, $path);
        is body_of($got), $want, "$name: $what keeps the response";
    }
    ($got, $at) = fetch($port, $tls, sprintf $get, '/decline');
    ok defined $at && $at < $promptly, "$name: a poll_cb that keeps declining is idle";
    reap_server($pid);

    ($pid, $port) = start_server($tls, 0);
    for my $chunked (0, 1) {
        my $kind = $chunked ? 'chunked' : 'Content-Length';
        my ($got, $at) = trickle_body($port, $tls, $chunked);
        is $got, '', "$name $kind, default: trickled body not answered";
        ok !defined $at, "$name $kind, default: still open";
    }
    ($got, $at) = fetch($port, $tls, sprintf $get, '/stall');
    like $got, qr{^HTTP/1\.1 200 }, "$name, default: stalled response started";
    ok !defined $at, "$name, default: stalled response left open";
    ok !-e $mark, "$name, default: response_guard still held";
    reap_server($pid);
}
