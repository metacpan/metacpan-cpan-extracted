#!perl
# h2spec conformance over TLS.  Runs only where an h2spec binary is on PATH.
use strict;
use warnings;
use Test::More;
use lib 't'; use Utils; use H2Utils;
use Feersum;
use File::Temp qw(tempdir);
use POSIX ();

use constant TIMEOUT_MULT => H2Utils::TIMEOUT_MULT;

my $probe = Feersum->new_instance;
plan skip_all => 'TLS/H2 unavailable' unless $probe->has_tls && $probe->has_h2;
my ($h2spec) = grep { -x } map { "$_/h2spec" } split /:/, $ENV{PATH} // '';
plan skip_all => 'h2spec not in PATH' unless $h2spec;

# nghttp2's own server (nghttpd 1.71) fails these too: RFC 7540 rules RFC 9113
# relaxed (frames on just-closed streams, PRIORITY), and races against a stream
# the server already finished.
my %nghttp2_policy = map { $_ => 1 } (
    'http2/5.1|half closed (remote): Sends a DATA frame',
    'http2/5.1|half closed (remote): Sends a HEADERS frame',
    'http2/5.1|closed: Sends a DATA frame after sending RST_STREAM frame',
    'http2/5.1|closed: Sends a HEADERS frame after sending RST_STREAM frame',
    'http2/5.1|closed: Sends a DATA frame',
    'http2/5.1|closed: Sends a HEADERS frame',
    'http2/5.1.1|Sends stream identifier that is numerically smaller than previous',
    'http2/5.3.1|Sends PRIORITY frame that depend on itself',
    'http2/6.1|Sends a DATA frame on the stream that is not in "open" or "half-closed (local)" state',
    'http2/6.3|Sends a PRIORITY frame with 0x0 stream identifier',
    'http2/6.9.1|Sends multiple WINDOW_UPDATE frames increasing the flow control window to above 2^31-1 on a stream',
);

my ($listen, $port) = get_listen_socket();
my $pid = fork // die "fork: $!";
if (!$pid) {
    $SIG{QUIT} = 'DEFAULT';
    open STDERR, '>', '/dev/null';
    my $f = Feersum->new_instance;
    $f->use_socket($listen);
    $f->set_tls(cert_file => 't/certs/alpha.crt', key_file => 't/certs/alpha.key', h2 => 1);
    $f->psgi_request_handler(sub {
        my $in = $_[0]{'psgi.input'};
        1 while $in && $in->read(my $buf, 65536);
        [200, ['Content-Type' => 'text/plain'], ['ok']];
    });
    my $life = EV::timer(600 * TIMEOUT_MULT, 0, sub { POSIX::_exit(0) });
    EV::run;
    POSIX::_exit(0);
}
close $listen;
my $cleanup = guard { reap_server($pid) };

my $dir = tempdir(CLEANUP => 1);
my $report = "$dir/h2spec.xml";
{
    open my $stdout, '>&', \*STDOUT or die $!;
    open STDOUT, '>', "$dir/h2spec.log" or die $!;
    # the 2.6.0 release binary is Go 1.12, where TLS 1.3 is opt-in
    local $ENV{GODEBUG} = 'tls13=1';
    system $h2spec, '-t', '-k', '-p', $port, '-o', 3 * TIMEOUT_MULT, '-j', $report;
    open STDOUT, '>&', $stdout or die $!;
}
sub h2spec_log { open my $fh, '<', "$dir/h2spec.log" or return ''; local $/; <$fh> }
my $xml = do { local $/; my $fh; open($fh, "<", $report) ? <$fh> : "" };

my (@unexpected, @policy, $cases);
while ($xml =~ m{<testcase package="([^"]*)" classname="([^"]*)"[^>]*>(.*?)</testcase>}gs) {
    $cases++;
    my ($key, $body) = ("$1|$2", $3);
    next unless $body =~ /<(?:error|failure)\b/;
    $key =~ s/&#34;|&quot;/"/g;
    push @{ $nghttp2_policy{$key} ? \@policy : \@unexpected }, $key;
}
cmp_ok $cases // 0, '>=', 140, 'h2spec ran its suite' or diag h2spec_log();
is_deeply \@unexpected, [], 'no failures beyond nghttp2 library policy'
    or diag h2spec_log();
note "nghttp2 policy, failed as expected: $_" for @policy;
done_testing;
