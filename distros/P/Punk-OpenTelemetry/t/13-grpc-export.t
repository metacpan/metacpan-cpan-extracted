#!perl
use 5.010;
use strict;
use warnings;
use FindBin ();
use lib "$FindBin::Bin/lib";
use Test::More;
use OTelWire qw(pb_parse);
use Punk::OpenTelemetry;
use Punk::OpenTelemetry::Exporter;
use Punk::OpenTelemetry::GRPC;

# The exporter under protocol => 'grpc': what it refuses at construction,
# where it sends, what the request holds, and what each reply means. Nothing
# here touches the network. t/14-grpc-e2e.t covers the same ground over a
# real HTTP/2 connection to a server that sends real trailers.
#
# One fact shapes all of it: a gRPC call answers HTTP 200 whether it worked
# or not, and the outcome is the grpc-status trailer.

my $PAYLOAD = { resource_spans => [ { scope_spans => [ { spans => [
    { trace_id => 'a' x 32, span_id => 'b' x 16, name => 'x' } ] } ] } ] };
my $SVC = 'opentelemetry.proto.collector';

sub grpc { Punk::OpenTelemetry::Exporter->new(protocol => 'grpc', @_) }

# ---- construction: what gRPC cannot use is refused NOW ----------------------
{
    ok(eval { grpc(endpoint => 'https://collector:4317'); 1 },
       'grpc with an https:// endpoint') or diag $@;
    ok(eval { grpc(endpoint => 'HTTPS://collector:4317/'); 1 },
       '  the scheme in any case, a trailing slash allowed');
    ok(eval { grpc(); 1 }, '  and with no endpoint at all (nothing to send, nothing to refuse)');

    my $err = eval { grpc(endpoint => 'http://collector:4317'); 1 } ? '' : $@;
    like($err, qr/OTLP\/gRPC needs an https:\/\/ endpoint, and the endpoint is 'http:\/\/collector:4317'/,
         'plain http:// is refused at construction, naming the endpoint');
    like($err, qr/HTTP\/1\.1/, '  and saying why: over plain http the connection is HTTP/1.1');
    like($err, qr/protocol => 'http\/protobuf'/, '  and what to do instead');

    $err = eval { grpc(endpoint => 'https://c:4317',
                       endpoints => { metrics => 'http://m:4317' }); 1 } ? '' : $@;
    like($err, qr/the metrics endpoint is 'http:\/\/m:4317'/,
         'a per-signal http:// endpoint is refused too, by name');

    $err = eval { grpc(endpoint => 'collector:4317'); 1 } ? '' : $@;
    like($err, qr/needs an https:\/\/ endpoint/, 'as is one with no scheme');

    $err = eval { grpc(endpoint => 'https://collector:4317/v1/traces'); 1 } ? '' : $@;
    like($err, qr/a gRPC endpoint is https:\/\/host:port, and the endpoint is 'https:\/\/collector:4317\/v1\/traces'/,
         'a path is refused: it is fixed by the protocol');
    like($err, qr/TraceService\/Export/, '  which the message shows');

    $err = eval { grpc(endpoint => 'https://c:4317',
                       endpoints => { logs => 'https://l:4317/ingest' }); 1 } ? '' : $@;
    like($err, qr/the logs endpoint is 'https:\/\/l:4317\/ingest'/, '  per-signal as well');

    ok(eval { Punk::OpenTelemetry::Exporter->new(endpoint => 'http://collector:4318'); 1 },
       'OTLP/HTTP over plain http:// is untouched by any of this');
}

# ---- where it sends: the path is protocol, not configuration ----------------
{
    my $e = grpc(endpoint => 'https://collector:4317/');
    is($e->_endpoint_for('traces'),  "https://collector:4317/$SVC.trace.v1.TraceService/Export",
       'traces go to TraceService/Export');
    is($e->_endpoint_for('metrics'), "https://collector:4317/$SVC.metrics.v1.MetricsService/Export",
       'metrics to MetricsService/Export');
    is($e->_endpoint_for('logs'),    "https://collector:4317/$SVC.logs.v1.LogsService/Export",
       'logs to LogsService/Export');
    is($e->_endpoint_for('spans'), undef, 'and an unknown signal nowhere');

    my $per = grpc(endpoint => 'https://collector:4317',
                   endpoints => { traces => 'https://traces.example:443' });
    is($per->_endpoint_for('traces'), "https://traces.example:443/$SVC.trace.v1.TraceService/Export",
       'a per-signal endpoint is a host:port too, and gets the service path - '
     . 'unlike OTLP/HTTP, where it is used exactly as given');
    is($per->_endpoint_for('logs'), "https://collector:4317/$SVC.logs.v1.LogsService/Export",
       '  the others still use the general endpoint');
    is(grpc()->_endpoint_for('traces'), undef, 'nothing configured, nowhere to send');
}

# ---- what it sends ------------------------------------------------------------
{
    package MockUA;
    sub new     { bless { calls => [] }, shift }
    sub request { my ($s, @a) = @_; push @{ $s->{calls} }, \@a; return 'FUTURE' }
    sub loop    { undef }
    package main;
}

sub sent {
    my ($e) = @_;
    my ($method, $url, %opt) = @{ $e->{ua}{calls}[-1] };
    my @h = @{ $opt{headers} };
    my %h;
    while (my ($k, $v) = splice @h, 0, 2) { push @{ $h{$k} }, $v }
    return ($method, $url, \%h, $opt{body}, $opt{timeout});
}

{
    my $e = grpc(endpoint => 'https://c:4317', ua => MockUA->new, timeout => 3,
                 headers => { 'X-Api-Key' => 'k', 'Content-Type' => 'text/nope', TE => 'gzip' });
    my $bytes = $e->encode(traces => $PAYLOAD);
    is($bytes, Punk::OpenTelemetry::Exporter->new->encode(traces => $PAYLOAD),
       'the message is the one OTLP/HTTP sends: gRPC changes the framing, not the payload');

    is($e->_attempt('traces', $bytes), 'FUTURE', '_attempt returns the agent\'s future');
    my ($method, $url, $h, $body, $timeout) = sent($e);
    is($method, 'POST', 'a POST');
    is($url, "https://c:4317/$SVC.trace.v1.TraceService/Export", 'to the service path');
    is($timeout, 3, 'under the configured timeout');
    is_deeply($h->{'content-type'}, [ 'application/grpc+proto' ], 'content-type: application/grpc+proto, once');
    is_deeply($h->{te}, [ 'trailers' ],
              'te: trailers, once - how the client says it will read the status');
    is_deeply($h->{'grpc-timeout'}, [ '3000m' ], 'grpc-timeout carries the deadline');
    is_deeply($h->{'x-api-key'}, [ 'k' ], 'configured headers go as metadata, names lowercased');
    ok(!exists $h->{'X-Api-Key'} && !exists $h->{'Content-Type'} && !exists $h->{TE},
       '  and none that would contradict the ones the protocol writes');
    ok(!exists $h->{'grpc-encoding'} && !exists $h->{'content-encoding'},
       'uncompressed: no encoding header of either kind');

    is(length $body, length($bytes) + 5, 'the body is the message plus a five-byte prefix');
    is(substr($body, 0, 1), "\0", '  whose flag says uncompressed');
    is(unpack('N', substr($body, 1, 4)), length $bytes, '  and whose length is big-endian');
    my ($msg, $flag) = Punk::OpenTelemetry::GRPC::unframe($body);
    is($msg, $bytes, '  around exactly the encoded message');
    ok(exists pb_parse($msg)->{1}, '  which is an export request with resource_spans');

    $e->_attempt('metrics', 'M');
    like((sent($e))[1], qr{MetricsService/Export$}, 'metrics to their own service');

    is(grpc(ua => MockUA->new)->_attempt('traces', 'x'), undef,
       'no endpoint: undef, not a request to nowhere');
}

# the deadline, at its edges: eight digits at most, milliseconds while they fit
{
    my $e = grpc(endpoint => 'https://c', ua => MockUA->new, timeout => 0.0001);
    $e->_attempt('traces', 'x');
    is_deeply((sent($e))[2]{'grpc-timeout'}, [ '1m' ], 'a tiny timeout is at least 1m');
    $e = grpc(endpoint => 'https://c', ua => MockUA->new, timeout => 200000);
    $e->_attempt('traces', 'x');
    is_deeply((sent($e))[2]{'grpc-timeout'}, [ '200000S' ],
              'one past eight digits of milliseconds goes in seconds');
    $e = grpc(endpoint => 'https://c', ua => MockUA->new, timeout => 0);
    $e->_attempt('traces', 'x');
    ok(!exists((sent($e))[2]{'grpc-timeout'}), 'no timeout, no deadline');
}

# gzip: the FRAME flag and grpc-encoding - never HTTP's content-encoding
SKIP: {
    skip 'IO::Compress::Gzip and IO::Uncompress::Gunzip required', 6
        unless eval { require IO::Compress::Gzip; require IO::Uncompress::Gunzip; 1 };
    my $e = grpc(endpoint => 'https://c', ua => MockUA->new, compression => 'gzip');
    my $bytes = 'hello world ' x 40;
    $e->_attempt('traces', $bytes);
    my (undef, undef, $h, $body) = sent($e);
    is_deeply($h->{'grpc-encoding'}, [ 'gzip' ], 'compressed: grpc-encoding: gzip');
    ok(!exists $h->{'content-encoding'} && !exists $h->{'Content-Encoding'},
       '  and NOT content-encoding, which a collector rejects');
    my ($msg, $flag) = Punk::OpenTelemetry::GRPC::unframe($body);
    is($flag, 1, '  the frame flag says compressed');
    is(substr($msg, 0, 2), "\x1f\x8b", '  and the message really is gzip');
    IO::Uncompress::Gunzip::gunzip(\$msg => \my $out);
    is($out, $bytes, '  of exactly the payload');
    cmp_ok(length $body, '<', length $bytes, '  and smaller');
}

# ---- what an answer means ------------------------------------------------------
#
# Fetch::Response is a hash: status, headers, trailers (only when some were
# sent), content. _classify_response reads it whole - over gRPC the outcome is
# never in the HTTP status alone.

sub res { my (%o) = @_; bless { status => 200, headers => [], content => '', %o }, 'Fetch::Response' }
sub fr  { my ($m) = @_; Punk::OpenTelemetry::GRPC::frame($m // '') }
sub pbv { my $n = shift; my $o = ''; while ($n >= 0x80) { $o .= chr(($n & 0x7f) | 0x80); $n >>= 7 } $o . chr($n) }
sub pbf { my ($f, $b) = @_; chr(($f << 3) | 2) . pbv(length $b) . $b }
# google.rpc.Status { code, message, details: [ Any(RetryInfo{ retry_delay{ seconds } }) ] }
sub retry_info {
    my ($secs) = @_;
    my $ri  = pbf(1, "\x08" . pbv($secs));
    my $any = pbf(1, 'type.googleapis.com/google.rpc.RetryInfo') . pbf(2, $ri);
    require MIME::Base64;
    my $b = MIME::Base64::encode_base64("\x08\x08" . pbf(2, 'quota') . pbf(3, $any), '');
    $b =~ s/=+\z//;                            # gRPC sends it unpadded
    return $b;
}
my $PARTIAL = pbf(1, "\x08\x03" . pbf(2, 'three were bad'));   # partial_success { 3, msg }

{
    my $e = grpc(endpoint => 'https://c:4317');
    my @cases = (
        [ res(trailers => [ 'grpc-status' => '0' ], content => fr('')),
          'ok', undef, 'grpc-status 0 in the trailers: ok' ],
        [ res(trailers => [ 'grpc-status' => '0' ]),
          'ok', undef, '  with no response message at all too' ],
        [ res(trailers => [ 'grpc-status' => '14', 'grpc-message' => 'down' ]),
          'retry', undef, 'UNAVAILABLE: retry (the HTTP status was 200)' ],
        [ res(trailers => [ 'grpc-status' => '4' ]), 'retry', undef, 'DEADLINE_EXCEEDED: retry' ],
        [ res(trailers => [ 'grpc-status' => '3' ]), 'permanent', undef, 'INVALID_ARGUMENT: permanent' ],
        [ res(trailers => [ 'grpc-status' => '16' ]), 'permanent', undef, 'UNAUTHENTICATED: permanent' ],
        [ res(trailers => [ 'grpc-status' => '8' ]), 'permanent', undef,
          'RESOURCE_EXHAUSTED with no RetryInfo: permanent - retrying a quota refusal on a timer is an outage' ],
        [ res(trailers => [ 'grpc-status' => '8', 'grpc-status-details-bin' => retry_info(7) ]),
          'retry', 7, 'RESOURCE_EXHAUSTED WITH RetryInfo: retry, after the delay the server named' ],
        [ res(trailers => [ 'grpc-status' => '14', 'grpc-status-details-bin' => retry_info(2) ]),
          'retry', 2, 'a RetryInfo delay on any retryable code is honoured' ],
        [ res(headers => [ 'content-type' => 'application/grpc', 'grpc-status' => '12' ]),
          'permanent', undef, 'Trailers-Only: the status in the one HEADERS frame is found' ],
        [ res(trailers => [ 'Grpc-Status' => '14' ]),
          'retry', undef, 'a status in wire case (an HTTP/1.1 trailer section) is found' ],
        [ res(), 'retry', undef, 'HTTP 200 and no grpc-status anywhere: retry - never success' ],
        [ res(status => 0), 'retry', undef, 'status 0 (no response at all): retry' ],
        [ res(status => 503, headers => [ 'retry-after' => '9' ]),
          'retry', 9, 'an HTTP 503 from a proxy, no grpc-status: UNAVAILABLE, with its Retry-After' ],
        [ res(status => 429), 'retry', undef, 'HTTP 429: UNAVAILABLE, retry' ],
        [ res(status => 401), 'permanent', undef,
          'HTTP 401 from an auth gateway: UNAUTHENTICATED, permanent - not retried for ever' ],
        [ res(status => 404), 'permanent', undef, 'HTTP 404: UNIMPLEMENTED, permanent' ],
        [ res(status => 500), 'permanent', undef, 'HTTP 500: UNKNOWN, permanent' ],
        [ res(status => 503, trailers => [ 'grpc-status' => '0' ]),
          'ok', undef, 'a grpc-status always wins over the HTTP status' ],
        [ undef, 'retry', undef, 'no response at all (the request failed): retry' ],
    );
    for my $c (@cases) {
        my ($r, $want, $after, $what) = @$c;
        my ($v, $d) = $e->_classify_response($r);
        is($v, $want, $what);
        is($d, $after, '  detail ' . ($after // 'undef')) if defined $after;
    }

    my ($v, $d) = $e->_classify_response(res(trailers => [ 'grpc-status' => '0' ],
                                             content => fr($PARTIAL)));
    is($v, 'partial', 'a partial success inside the gRPC frame: partial, not ok');
    is_deeply($d, { rejected => 3, message => 'three were bad' }, '  with the count and the message');

    ($v) = $e->_classify_response(res(trailers => [ 'grpc-status' => '0' ],
                                      content => fr("\x0a\x00")));
    is($v, 'ok', 'an empty partial_success is ok');
    ($v) = $e->_classify_response(res(trailers => [ 'grpc-status' => '0' ],
                                      content => "\x00\x00\x00\x00\xff"));
    is($v, 'ok', 'a frame promising more than it holds is not read, and not fatal');

  SKIP: {
        skip 'IO::Compress::Gzip required', 1 unless eval { require IO::Compress::Gzip; 1 };
        IO::Compress::Gzip::gzip(\$PARTIAL => \my $gz);
        ($v) = $e->_classify_response(res(trailers => [ 'grpc-status' => '0' ],
                                          content => Punk::OpenTelemetry::GRPC::frame($gz, 1)));
        is($v, 'partial', 'a partial success in a compressed frame is still seen');
    }
}

# ---- GRPC::classify shares the same reading -----------------------------------
{
    my ($v, $code, $msg) = Punk::OpenTelemetry::GRPC::classify(res(status => 401));
    is_deeply([ $v, $code, $msg ], [ 2, 16, 'HTTP 401' ],
              'GRPC::classify maps an HTTP status with no grpc-status, and says so');
    ($v, $code) = Punk::OpenTelemetry::GRPC::classify(res(status => 0));
    is_deeply([ $v, $code ], [ 1, -1 ], '  but status 0 is no status: retry, code -1');
}

done_testing;
