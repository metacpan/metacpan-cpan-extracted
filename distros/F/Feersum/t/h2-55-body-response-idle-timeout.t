#!perl
# HTTP/2 body_timeout and response_idle_timeout reset only the stream at fault;
# the connection keeps serving.  Both default to 0, which must change nothing.
use strict;
use warnings;
use Test::More;
use lib 't'; use Utils; use H2Utils;
use Feersum;
use EV;
use POSIX ();
use Time::HiRes qw(time);
use File::Temp qw(tempdir);

use constant TMULT => H2Utils::TIMEOUT_MULT;
use constant LIMIT => 1 * TMULT;
use constant GAP   => 0.3 * TMULT;
use constant WATCH => 2 * LIMIT + 1;
use constant PUMP  => 1 << 20;
use constant NGHTTP2_CANCEL => 8;

my $probe = Feersum->new_instance;
plan skip_all => 'TLS/H2 unavailable' unless $probe->has_tls && $probe->has_h2 && tls_client_ok();
plan tests => 17;

our %held;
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
    my ($limit) = @_;
    my ($listen, $port) = get_listen_socket();
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        $SIG{QUIT} = 'DEFAULT';
        open STDERR, '>', '/dev/null';
        my $f = Feersum->new_instance;
        $f->use_socket($listen);
        $f->read_timeout(30 * TMULT);
        $f->body_timeout($limit);
        $f->response_idle_timeout($limit);
        $f->set_tls(cert_file => 't/certs/alpha.crt', key_file => 't/certs/alpha.key', h2 => 1);
        $f->psgi_request_handler(\&app);
        my $life = EV::timer(60 * TMULT, 0, sub { POSIX::_exit(0) });
        EV::run;
        POSIX::_exit(0);
    }
    close $listen;
    return ($pid, $port);
}

sub request {
    my ($s, $sid, $method, $path, $end) = @_;
    my $hdr = hpack_encode_headers([':method', $method], [':path', $path],
                                   [':scheme', 'https'], [':authority', 'x']);
    $s->syswrite(h2_frame(H2_HEADERS, FLAG_END_HEADERS | ($end ? FLAG_END_STREAM : 0),
                          $sid, $hdr));
}

# Follows stream $sid until it ends, is reset, or WATCH passes; with $trickle,
# sends it a 1-byte DATA frame every GAP meanwhile.
sub follow {
    my ($s, $sid, $trickle) = @_;
    my %r = (data => '');
    my $t0 = time;
    my $next = $t0;
    while (time - $t0 < WATCH) {
        if ($trickle && time >= $next) {
            $s->syswrite(h2_frame(H2_DATA, 0, $sid, 'x'));
            $next = time + GAP;
        }
        my $f = h2_read_frame($s, 0.05) or next;
        next unless $f->{stream_id} == $sid;
        if ($f->{type} == H2_RST_STREAM) {
            @r{qw(rst at)} = (unpack('N', $f->{payload}), time - $t0);
            last;
        }
        $r{status} //= hpack_decode_status($f->{payload}) if $f->{type} == H2_HEADERS;
        $r{data} .= $f->{payload} if $f->{type} == H2_DATA;
        if ($f->{flags} & FLAG_END_STREAM) { $r{end} = 1; last }
    }
    return \%r;
}

my $promptly = LIMIT + 1.5 * TMULT;

my ($pid, $port) = start_server(LIMIT);
my $s = h2_connect($port) or BAIL_OUT('h2 connect failed');

request($s, 1, 'POST', '/body', 0);
my $r = follow($s, 1, 1);
is $r->{rst}, NGHTTP2_CANCEL, 'trickled body: stream reset with CANCEL';
cmp_ok $r->{at} // 99, '<', $promptly, 'trickled body: within body_timeout';

request($s, 3, 'GET', '/', 1);
is follow($s, 3)->{data}, 'got', 'connection still serves after a body timeout';

request($s, 5, 'POST', '/late', 0);
$s->syswrite(h2_frame(H2_DATA, FLAG_END_STREAM, 5, 'abc'));
is follow($s, 5)->{data}, 'late', 'deadline ends with the body, not the app';

request($s, 7, 'GET', '/stall', 1);
$r = follow($s, 7);
is $r->{data}, 'a', 'stalled response started';
is $r->{rst}, NGHTTP2_CANCEL, 'stalled response reset with CANCEL';
cmp_ok $r->{at} // 99, '<', $promptly, 'stalled response: within response_idle_timeout';
ok released(), 'stalled response: response_guard released';

request($s, 9, 'GET', '/steady', 1);
$r = follow($s, 9);
is $r->{data}, 'abbbbbb', 'steady writer outlives response_idle_timeout';
ok $r->{end} && !$r->{rst}, 'steady response ended normally';

# the default 64KB window stalls the stream with its output queued
request($s, 11, 'GET', '/pump', 1);
select undef, undef, undef, 2 * LIMIT;
$s->syswrite(h2_frame(H2_WINDOW_UPDATE, 0, $_, pack 'N', 2 * PUMP)) for 0, 11;
is length(follow($s, 11)->{data}), PUMP, 'a flow-control stall is not an idle app';

request($s, 13, 'GET', '/decline', 1);
is follow($s, 13)->{rst}, NGHTTP2_CANCEL, 'a poll_cb that keeps declining is idle';
close $s;
reap_server($pid);

($pid, $port) = start_server(0);
$s = h2_connect($port) or BAIL_OUT('h2 connect failed');
request($s, 1, 'POST', '/body', 0);
$r = follow($s, 1, 1);
ok !$r->{rst} && !$r->{end}, 'default: trickled body left open';
request($s, 3, 'GET', '/stall', 1);
$r = follow($s, 3);
is $r->{data}, 'a', 'default: stalled response started';
ok !$r->{rst} && !$r->{end}, 'default: stalled response left open';
ok !-e $mark, 'default: response_guard still held';
request($s, 5, 'GET', '/', 1);
is follow($s, 5)->{data}, 'got', 'default: connection still serves';
close $s;
reap_server($pid);
