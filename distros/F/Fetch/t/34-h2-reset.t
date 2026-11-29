#!perl
use 5.008003;
use strict;
use warnings;
use File::Spec ();
use File::Temp ();
use IO::Socket::INET;
use Test::More;
use Fetch;

# A reset HTTP/2 stream is a failed request, not a response.
#
# A stream closes when the server ends it with END_STREAM and also when it
# is reset with RST_STREAM. A client that resolves every close as a response
# turns a reset before the headers into a status 0 response, and a reset
# during the body into a short body under a real 200, which reports a
# failure as a success. A server aborts precisely so the client can tell:
# Hyperman's $writer->abort sends RST_STREAM INTERNAL_ERROR for that reason.
#
# A response the server did end still succeeds, however the stream closed
# afterwards, and that includes an empty response and one ended by trailers.

plan skip_all => 'Fetch built without OpenSSL' unless Fetch::_tls_available();
plan skip_all => 'Fetch built without nghttp2' unless Fetch::_h2_available();
plan skip_all => 'Hyperman not installed' unless eval { require Hyperman; 1 };
plan skip_all => 'Hyperman built without TLS and HTTP/2'
    unless Hyperman->can('has_tls') && Hyperman->has_tls
        && Hyperman->can('has_http2') && Hyperman->has_http2;

my $dir = File::Temp->newdir;
my ($cert, $key) = ("$dir/cert.pem", "$dir/key.pem");
system("openssl req -x509 -newkey rsa:2048 -keyout $key -out $cert "
     . "-days 1 -nodes -subj /CN=localhost >/dev/null 2>&1") == 0
    or plan skip_all => 'openssl(1) not available to make a test cert';

my $port = do {
    my $s = IO::Socket::INET->new(LocalHost => '127.0.0.1', LocalPort => 0,
                                  Listen => 1, ReuseAddr => 1)
        or plan skip_all => "cannot pick a port: $!";
    my $p = $s->sockport; close $s; $p;
};

my $pid = fork;
plan skip_all => "cannot fork: $!" unless defined $pid;
if (!$pid) {
    open STDOUT, '>', File::Spec->devnull();
    open STDERR, '>', File::Spec->devnull();
    my $ct = [ 'Content-Type' => 'text/plain' ];
    Hyperman->run(
        host => '127.0.0.1', port => $port, workers => 1, http2 => 1,
        tls_cert => $cert, tls_key => $key,
        app => sub {
            my $env = shift;
            my $p = $env->{PATH_INFO};
            return [ 200, $ct, [ 'complete' ] ] if $p eq '/whole';
            return [ 200, $ct, [] ]             if $p eq '/empty';
            return sub {
                my $w = Hyperman::stream($env, 200, $ct);
                if ($p eq '/abort-mid') {       # headers, some body, then RST
                    $w->write('partial');
                    $w->abort;
                }
                elsif ($p eq '/abort-early') {  # headers, then RST
                    $w->abort;
                }
                elsif ($p eq '/trailers') {     # ended by a trailing HEADERS
                    $w->write('body');
                    $w->close([ 'grpc-status' => 0 ]);
                }
                else { $w->write('streamed'); $w->close }
            };
        },
    );
    exit 0;
}
END { if ($pid) { kill 'TERM', $pid; waitpid $pid, 0 } }
my $up = 0;
for (1 .. 100) {
    if (IO::Socket::INET->new(PeerAddr => "127.0.0.1:$port")) { $up = 1; last }
    select undef, undef, undef, 0.05;
}
plan skip_all => 'Hyperman did not start' unless $up;

my $ua   = Fetch->new(tls_verify => 0, timeout => 10);
my $base = "https://127.0.0.1:$port";
sub fetch { my ($path, %o) = @_; my $r = eval { $ua->get("$base$path", %o)->get }; ($r, $@) }

# ---- resets fail ---------------------------------------------------------------
{
    my ($r, $err) = fetch('/abort-mid');
    ok(!$r, 'a stream reset half way through the body fails the request')
        or diag 'got a response: status ' . $r->status . ', body "' . $r->content . '"';
    like($err, qr/http\/2 stream reset by the server before the response was complete \(INTERNAL_ERROR\)/,
         '  saying so, with the code the server sent');

    ($r, $err) = fetch('/abort-early');
    ok(!$r, 'a reset just after the headers fails it too');
    like($err, qr/reset by the server/, '  likewise');

    # a header block past Hyperman's ceiling is reset before any response
    ($r, $err) = fetch('/whole', headers => { 'X-Big' => 'h' x 70000 });
    ok(!$r, 'a reset before any headers fails the request') or diag 'got status ' . $r->status;
    like($err, qr/reset by the server/, '  rather than resolving with status 0');

    my $got = '';
    ($r, $err) = fetch('/abort-mid', on_body => sub { $got .= $_[0] });
    ok(!$r, 'a streamed body that is reset fails its request');
    is($got, 'partial', '  after handing over what did arrive');
}

# ---- a response the server ENDED still succeeds -----------------------------------
{
    my ($r, $err) = fetch('/whole');
    is($r && $r->status, 200, 'an ordinary response') or diag $err;
    is($r && $r->content, 'complete', '  whole');

    ($r) = fetch('/empty');
    is($r && $r->status, 200, 'a response with no body');
    is($r && $r->content, '', '  and nothing in it');

    ($r) = fetch('/streamed');
    is($r && $r->content, 'streamed', 'a streamed body closed normally');

    SKIP: {
        skip 'Hyperman 0.70 needed to send trailers', 2
            unless eval { Hyperman->VERSION('0.70'); 1 };
        ($r, $err) = fetch('/trailers');
        is($r && $r->content, 'body', 'a body ended by trailers') or diag $err;
        is_deeply([ @{ ($r && $r->trailers) || [] } ], [ 'grpc-status' => '0' ],
                  '  with its trailers');
    }
}

# ---- and the agent is fine afterwards ----------------------------------------------
{
    my ($r) = fetch('/whole');
    is($r && $r->content, 'complete', 'the agent carries on after a reset');
}

done_testing;
