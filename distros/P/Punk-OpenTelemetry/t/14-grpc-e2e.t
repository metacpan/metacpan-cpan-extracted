#!perl
use 5.010;
use strict;
use warnings;
use FindBin ();
use lib "$FindBin::Bin/lib";
use File::Spec ();
use File::Temp ();
use IO::Socket::INET;
use Test::More;
use OTelWire qw(pb_parse);
use Punk::OpenTelemetry;
use Punk::OpenTelemetry::Exporter;
use Punk::OpenTelemetry::GRPC;
use Punk::OpenTelemetry::Tracer;
use Punk::OpenTelemetry::Meter;
use Punk::OpenTelemetry::Logs;

# OTLP over gRPC end to end: the exporter, through Fetch, over TLS and HTTP/2,
# to a collector that answers as a gRPC server does, HTTP 200 every time with
# the outcome in the trailers.
#
# The collector is a PSGI app on Hyperman and sends its trailers through a
# psgi.streaming writer's ->close(\@trailers). It logs what each request
# looked like and answers with the next outcome from a script the test
# writes, so every verdict the exporter can reach is reached on the wire.

for my $m ([ 'Fetch' => 'the OTLP client' ], [ 'Hyperman' => 'the test collector' ]) {
    eval "require $m->[0]; 1" or plan skip_all => "$m->[0] ($m->[1]) not installed";
}
plan skip_all => 'Fetch built without TLS and HTTP/2'
    unless Fetch::_tls_available() && Fetch::_h2_available();
plan skip_all => 'Hyperman built without TLS and HTTP/2'
    unless Hyperman->has_tls && Hyperman->has_http2;
plan skip_all => 'Hyperman too old to send trailers (need ABI 10)'
    unless eval { Hyperman::_abi_version() >= 10 };

my $dir = File::Temp->newdir;
my ($cert, $key) = ("$dir/cert.pem", "$dir/key.pem");
system("openssl req -x509 -newkey rsa:2048 -nodes -keyout $key -out $cert "
     . "-days 1 -subj /CN=localhost >/dev/null 2>&1") == 0
    or plan skip_all => 'openssl(1) not available to make a test certificate';

my $port = do {
    my $s = IO::Socket::INET->new(LocalHost => '127.0.0.1', LocalPort => 0,
                                  Listen => 1, ReuseAddr => 1)
        or plan skip_all => "cannot pick a port: $!";
    my $p = $s->sockport;
    close $s;
    $p;
};

my $SCRIPT = "$dir/script";     # the outcomes still to give, one per line
my $LOG    = "$dir/seen";       # one line per request the collector saw

# ---- the collector ------------------------------------------------------------
sub pbv { my $n = shift; my $o = ''; while ($n >= 0x80) { $o .= chr(($n & 0x7f) | 0x80); $n >>= 7 } $o . chr($n) }
sub pbf { my ($f, $b) = @_; chr(($f << 3) | 2) . pbv(length $b) . $b }
sub retry_info_b64 {
    my ($code, $secs) = @_;
    my $any = pbf(1, 'type.googleapis.com/google.rpc.RetryInfo')
            . pbf(2, pbf(1, "\x08" . pbv($secs)));
    require MIME::Base64;
    (my $b = MIME::Base64::encode_base64(
        "\x08" . pbv($code) . pbf(2, 'slow down') . pbf(3, $any), '')) =~ s/=+\z//;
    return $b;
}

sub collector {
    my $env = shift;
    my $in = '';
    while (1) {
        my $n = $env->{'psgi.input'}->read(my $chunk, 65536);
        last unless $n;
        $in .= $chunk;
    }
    my ($outcome, @rest) = do { open my $fh, '<', $SCRIPT; map { chomp; $_ } <$fh> };
    $outcome //= 'ok';
    { open my $fh, '>', $SCRIPT; print $fh "$_\n" for @rest }

    my ($msg, $flag) = Punk::OpenTelemetry::GRPC::unframe($in);
    my $decodes = 'no';
    if (defined $msg) {
        if ($flag) { require IO::Uncompress::Gunzip; IO::Uncompress::Gunzip::gunzip(\$msg => \my $out); $msg = $out }
        my $top = eval { pb_parse($msg) };
        $decodes = ($top && $top->{1}) ? scalar @{ $top->{1} } : 'no';
    }
    open my $log, '>>', $LOG;
    print $log join("\t",
        $env->{PATH_INFO}, $env->{SERVER_PROTOCOL},
        $env->{CONTENT_TYPE} // $env->{HTTP_CONTENT_TYPE} // '',
        map({ $env->{$_} // '' } qw(HTTP_TE HTTP_GRPC_ENCODING HTTP_CONTENT_ENCODING
                                   HTTP_GRPC_TIMEOUT HTTP_X_API_KEY)),
        $flag // '', $decodes), "\n";
    close $log;

    my $ct = [ 'content-type' => 'application/grpc' ];
    # Trailers-Only: the status in the one HEADERS frame, no body
    if ($outcome =~ /^only:(\d+)$/) {
        return [ 200, [ @$ct, 'grpc-status' => $1, 'grpc-message' => 'no such method' ], [] ];
    }
    # a collector that gives up mid-response: RST_STREAM, which the client
    # must see as a failed call and not as a short success
    if ($outcome eq 'reset') {
        return sub {
            my $w = Hyperman::stream($env, 200, $ct);
            $w->write(Punk::OpenTelemetry::GRPC::frame(''));
            $w->abort;
        };
    }
    return sub {
        my $w = $_[0]->([ 200, $ct ]);
        if    ($outcome eq 'ok')      { $w->write(Punk::OpenTelemetry::GRPC::frame(''));
                                        $w->close([ 'grpc-status' => 0 ]) }
        elsif ($outcome eq 'partial') { $w->write(Punk::OpenTelemetry::GRPC::frame(
                                            pbf(1, "\x08\x03" . pbf(2, 'three were bad'))));
                                        $w->close([ 'grpc-status' => 0 ]) }
        elsif ($outcome eq 'none')    { $w->close }     # the stream ends, no status
        elsif ($outcome =~ /^ri:(\d+):(\d+)$/) {
            $w->close([ 'grpc-status' => $1, 'grpc-message' => 'slow down',
                        'grpc-status-details-bin' => retry_info_b64($1, $2) ]);
        }
        else { $w->close([ 'grpc-status' => $outcome, 'grpc-message' => "status $outcome" ]) }
    };
}

my $pid = fork;
plan skip_all => "cannot fork: $!" unless defined $pid;
if (!$pid) {
    open STDOUT, '>', File::Spec->devnull();
    open STDERR, '>', File::Spec->devnull();
    Hyperman->run(app => \&collector, host => '127.0.0.1', port => $port,
                  workers => 1, http2 => 1, tls_cert => $cert, tls_key => $key);
    exit 0;
}
END { if ($pid) { kill 'TERM', $pid; waitpid $pid, 0 } }
my $up = 0;
for (1 .. 100) {
    if (IO::Socket::INET->new(PeerAddr => "127.0.0.1:$port")) { $up = 1; last }
    select undef, undef, undef, 0.05;
}
plan skip_all => 'the collector did not start' unless $up;

# ---- the client -------------------------------------------------------------------
sub script { open my $fh, '>', $SCRIPT or die; print $fh "$_\n" for @_; unlink $LOG }
sub seen {
    open my $fh, '<', $LOG or return [];
    [ map { chomp; my @f = split /\t/, $_, -1;
            my %r; @r{qw(path proto ct te genc cenc timeout key flag decodes)} = @f; \%r } <$fh> ];
}

my $ua  = Fetch->new(tls_verify => 0, timeout => 10);
sub exporter {
    Punk::OpenTelemetry::Exporter->new(protocol => 'grpc', ua => $ua,
        endpoint => "https://127.0.0.1:$port", headers => { 'X-Api-Key' => 'sekrit' }, @_);
}
# one export, by hand: what the plugin does, minus the retry loop
sub export {
    my ($exp, $signal, $payload) = @_;
    my $f = $exp->_attempt($signal, $exp->encode($signal => $payload));
    my $res = eval { $f->get };
    return $exp->_classify_response($res);
}

my $tr = Punk::OpenTelemetry::Tracer->new(sampler => 'always_on', scope_name => 'e2e');
my $traces = do { $tr->enqueue($tr->start('checkout')); $tr->drain };
my $metrics = do {
    my $m = Punk::OpenTelemetry::Meter->new(scope_name => 'e2e');
    $m->record('hits', 1, 4, { r => '/x' });
    $m->collect;
};
my $logs = do {
    my $l = Punk::OpenTelemetry::Logs->new(scope_name => 'e2e');
    $l->emit('error', 'card refused');
    $l->drain;
};

my $SVC = '/opentelemetry.proto.collector';
my $exp = exporter();

# ---- every signal arrives, as gRPC, over HTTP/2 --------------------------------
{
    script('ok', 'ok', 'ok');
    is((export($exp, traces  => $traces))[0],  'ok', 'traces are exported over gRPC');
    is((export($exp, metrics => $metrics))[0], 'ok', 'so are metrics');
    is((export($exp, logs    => $logs))[0],    'ok', 'and logs');
    my ($t, $m, $l) = @{ seen() };
    is($t->{path}, "$SVC.trace.v1.TraceService/Export",     'the collector saw TraceService/Export');
    is($m->{path}, "$SVC.metrics.v1.MetricsService/Export", '  MetricsService/Export');
    is($l->{path}, "$SVC.logs.v1.LogsService/Export",       '  and LogsService/Export');
    is($t->{proto}, 'HTTP/2', '  over HTTP/2, negotiated by ALPN');
    is($t->{ct}, 'application/grpc+proto', '  content-type: application/grpc+proto');
    is($t->{te}, 'trailers', '  te: trailers');
    like($t->{timeout}, qr/^\d+m$/, '  a grpc-timeout deadline');
    is($t->{key}, 'sekrit', '  the configured header, as metadata');
    is($t->{flag}, 0, '  an uncompressed frame');
    is($t->{decodes}, 1, '  holding a request the collector can decode, one resource_spans');
    is("$m->{decodes}|$l->{decodes}", '1|1', '  and likewise for metrics and logs');
}

# ---- gzip ---------------------------------------------------------------------
SKIP: {
    skip 'IO::Compress::Gzip and IO::Uncompress::Gunzip required', 5
        unless eval { require IO::Compress::Gzip; require IO::Uncompress::Gunzip; 1 };
    script('ok');
    is((export(exporter(compression => 'gzip'), traces => $traces))[0], 'ok',
       'a gzipped export is accepted');
    my ($t) = @{ seen() };
    is($t->{flag}, 1, '  the frame flag said compressed');
    is($t->{genc}, 'gzip', '  grpc-encoding: gzip');
    is($t->{cenc}, '', '  and no content-encoding');
    is($t->{decodes}, 1, '  and it inflates to the same request');
}

# ---- what each answer means, read from the trailers -------------------------------
{
    my @cases = (
        [ 'partial',  'partial',   'a partial success inside the response frame' ],
        [ '14',       'retry',     'UNAVAILABLE (HTTP 200, grpc-status 14)' ],
        [ '3',        'permanent', 'INVALID_ARGUMENT' ],
        [ '8',        'permanent', 'RESOURCE_EXHAUSTED with no RetryInfo' ],
        [ 'ri:8:7',   'retry',     'RESOURCE_EXHAUSTED WITH RetryInfo' ],
        [ 'only:12',  'permanent', 'a Trailers-Only UNIMPLEMENTED (status in the headers, no body)' ],
        [ 'none',     'retry',     'a stream that ends with no grpc-status at all' ],
        [ 'reset',    'retry',     'a stream the collector RESETS mid-response (a failed call)' ],
    );
    for my $c (@cases) {
        my ($outcome, $want, $what) = @$c;
        script($outcome);
        my ($v, $d) = export($exp, traces => $traces);
        is($v, $want, "$what: $want");
        if ($outcome eq 'partial') { is($d && $d->{rejected}, 3, '  with the count of what was rejected') }
        if ($outcome eq 'ri:8:7')  { is($d, 7, '  after the 7 seconds the server named') }
    }
}

# ---- the plugin's loop: retry, then succeed; refuse, and count it ------------------
SKIP: {
    skip 'Punk not installed (the plugin needs it)', 6
        unless eval { require Punk; require Punk::Plugin::OpenTelemetry; 1 };

    # The agent, with no loop to park a retry on: the plugin's backoff then
    # waits inline, which keeps this deterministic. Every request's future is
    # kept so the test can drive it.
    {
        package InlineUA;
        our @PENDING;
        sub new     { bless { ua => $_[1] }, $_[0] }
        sub request { my $s = shift; my $f = $s->{ua}->request(@_); push @PENDING, $f; $f }
        sub loop    { undef }
    }
    my $drive = sub { while (my $f = shift @InlineUA::PENDING) { eval { $f->get } } };

    my $st = { exporter => exporter(ua => InlineUA->new($ua)) };
    my $stats = $st->{exporter}{stats};
    script('ri:14:0', 'ok');                  # unavailable - come back now - then fine
    Punk::Plugin::OpenTelemetry::_send($st, traces => $traces);
    $drive->();
    is($stats->{retries}, 1, 'the plugin retried the UNAVAILABLE');
    is($stats->{exported}, 1, '  and the second attempt was exported');
    is(scalar @{ seen() }, 2, '  the collector saw exactly two calls');

    script('7');                              # PERMISSION_DENIED
    Punk::Plugin::OpenTelemetry::_send($st, traces => $traces);
    $drive->();
    is($stats->{rejected}, 1, 'a permanent refusal is counted as rejected');
    is($stats->{dropped}, 1, '  and dropped');
    is(scalar @{ seen() }, 1, '  after one call - a refusal is not retried');
}

done_testing;
