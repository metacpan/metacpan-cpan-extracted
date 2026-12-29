#!perl
# After a connection error GOAWAY the server closes (RFC 9113 5.4.1) instead of
# waiting for read_timeout, which a peer that keeps sending frames never hits.
use strict;
use warnings;
use Test::More;
use lib 't'; use Utils; use H2Utils;
use Feersum;
use POSIX ();
use Time::HiRes qw(time);

use constant TIMEOUT_MULT => H2Utils::TIMEOUT_MULT;
use constant READ_TIMEOUT => 10;

my $probe = Feersum->new_instance;
plan skip_all => 'TLS/H2 unavailable' unless $probe->has_tls && $probe->has_h2 && tls_client_ok();
plan tests => 6;

my ($listen, $port) = get_listen_socket();
my $pid = fork // die "fork: $!";
if (!$pid) {
    $SIG{QUIT} = 'DEFAULT';
    open STDERR, '>', '/dev/null';
    my $f = Feersum->new_instance;
    $f->use_socket($listen);
    $f->read_timeout(READ_TIMEOUT);
    $f->set_tls(cert_file => 't/certs/alpha.crt', key_file => 't/certs/alpha.key', h2 => 1);
    $f->psgi_request_handler(sub { [200, [], ['ok']] });
    my $life = EV::timer(60 * TIMEOUT_MULT, 0, sub { POSIX::_exit(0) });
    EV::run;
    POSIX::_exit(0);
}
close $listen;
my $cleanup = guard { reap_server($pid) };

# Returns (goaway error code, seconds from the error to EOF or undef).
sub provoke {
    my ($dribble) = @_;
    my $s = h2_connect($port) or return;
    my $t0 = time;
    $s->syswrite(h2_frame(H2_WINDOW_UPDATE, 0, 0, pack('N', 0)));
    my ($code, $buf) = (undef, '');
    my $deadline = $t0 + READ_TIMEOUT / 2;
    my $next_ping = $t0;
    while (time < $deadline) {
        if ($dribble && time >= $next_ping) {
            $s->syswrite(h2_frame(H2_PING, 0, 0, 'x' x 8));
            $next_ping = time + 0.2;
        }
        my $rin = '';
        vec($rin, fileno $s, 1) = 1;
        select($rin, undef, undef, 0.05) unless $s->pending;
        my $n = $s->sysread(my $chunk, 16384);
        next if !defined $n;
        return ($code, time - $t0) if $n == 0;
        $buf .= $chunk;
        while (length $buf >= 9) {
            my ($hi, $lo, $type) = unpack 'CnC', $buf;
            my $len = ($hi << 16) | $lo;
            last if length $buf < 9 + $len;
            my $payload = substr $buf, 9, $len;
            substr($buf, 0, 9 + $len) = '';
            $code = unpack 'x4N', $payload if $type == H2_GOAWAY;
        }
    }
    return ($code, undef);
}

for my $case ([0, 'passive peer'], [1, 'peer that keeps sending PINGs']) {
    my ($code, $closed) = provoke($case->[0]);
    is $code, 1, "$case->[1]: GOAWAY with PROTOCOL_ERROR";
    ok defined $closed, "$case->[1]: connection closed before read_timeout";
    cmp_ok $closed // 99, '<', 2 * TIMEOUT_MULT, "$case->[1]: closed promptly";
}
