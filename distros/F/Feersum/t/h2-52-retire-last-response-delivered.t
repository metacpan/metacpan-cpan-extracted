#!perl
# A retiring H2 connection lingers before its close, whether retirement began
# before its last response or after: a client WINDOW_UPDATE that reaches a
# closed socket draws a RST, which destroys response bytes still queued.
use strict;
use warnings;
use Test::More;
use lib 't'; use Utils; use H2Utils;
use Feersum;
use POSIX ();

use constant TIMEOUT_MULT => H2Utils::TIMEOUT_MULT;
use constant BODY_LEN => 96 * 1024;   # most of it still queued when the server closes

my $probe = Feersum->new_instance;
plan skip_all => 'TLS/H2 unavailable' unless $probe->has_tls && $probe->has_h2 && tls_client_ok();
plan tests => 6;

sub fetch_last_response {
    my ($maxreq, $delay) = @_;
    my ($listen, $port) = get_listen_socket();
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        $SIG{QUIT} = 'DEFAULT';
        my $f = Feersum->new_instance;
        $f->use_socket($listen);
        $f->set_tls(cert_file => 't/certs/alpha.crt', key_file => 't/certs/alpha.key', h2 => 1);
        $f->max_requests_per_worker($maxreq, sub {}) if $maxreq;
        my @res = (200, ['Content-Type' => 'text/plain'], ['x' x BODY_LEN]);
        my $t;
        $f->psgi_request_handler($delay
            ? sub { sub { my $r = shift; $t = EV::timer($delay, 0, sub { $r->([@res]) }) } }
            : sub { [@res] });
        my $life = EV::timer(30 * TIMEOUT_MULT, 0, sub { POSIX::_exit(0) });
        EV::run;
        POSIX::_exit(0);
    }
    close $listen;
    my $cleanup = guard { reap_server($pid) };

    # A small receive buffer and a large H2 window queue the body server-side.
    my $s = h2_connect($port, rcvbuf => 4096) or return (0, 0, 'connect failed');
    $s->syswrite(h2_frame(H2_SETTINGS, 0, 0, pack('nN', 4, 1 << 20))
        . h2_frame(H2_WINDOW_UPDATE, 0, 0, pack('N', 1 << 20))
        . h2_frame(H2_HEADERS, FLAG_END_HEADERS | FLAG_END_STREAM, 1,
            hpack_encode_headers([':method', 'GET'], [':scheme', 'https'],
                                 [':authority', 'x'], [':path', '/'])));
    my ($got, $ended) = (0, 0);
    my $ok = eval {
        while (my $fr = h2_read_frame($s, 5 * TIMEOUT_MULT)) {
            next unless $fr->{stream_id} == 1 && $fr->{type} == H2_DATA;
            $got += $fr->{length};
            last if $ended = $fr->{flags} & FLAG_END_STREAM;
            # Acknowledge each DATA frame, as real clients do.
            my $inc = pack 'N', $fr->{length};
            $s->syswrite(h2_frame(H2_WINDOW_UPDATE, 0, 0, $inc)
                       . h2_frame(H2_WINDOW_UPDATE, 0, 1, $inc));
        }
        1;
    };
    return ($got, $ended, $ok ? '' : $@);
}

for my $case ([0, 0,    'control: no retirement'],
              [1, 0,    'retirement begins after the response'],
              [1, 0.05, 'retirement begins before the response']) {
    my ($maxreq, $delay, $name) = @$case;
    my ($got, $ended, $err) = fetch_last_response($maxreq, $delay);
    is $got, BODY_LEN, "$name: whole body delivered" or diag $err;
    ok $ended, "$name: stream ended";
}
