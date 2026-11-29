#!perl
use 5.008003;
use strict;
use warnings;
use File::Temp ();
use IO::Socket::INET;
use File::Spec ();
use Test::More;
use Fetch;

# What the request header list looks like over HTTP/2.
#
# RFC 9113 8.2 has rules for the field list that HTTP/1.1 lacks, and a server
# must treat a request that breaks one as malformed and reset its stream. A
# header that is fine over HTTP/1.1 can therefore kill the same request over
# h2, unless the client adjusts the list:
#
#   names go out in lower case, an uppercase letter being malformed
#   the connection-specific fields are left out: Connection, Keep-Alive,
#     Proxy-Connection, Transfer-Encoding, Upgrade
#   TE is sent as "te: trailers", its one allowed value and the one gRPC
#     wants, when the caller's TE listed trailers, and not at all otherwise
#   Host and Content-Length are left out, :authority and the framing having
#     taken their place
#
# Hyperman serves the view the application gets. It folds names into HTTP_*
# keys, so it cannot show case. nghttpd -v, where installed, shows the exact
# wire form, since it logs each field as it decodes it.

plan skip_all => 'Fetch built without OpenSSL' unless Fetch::_tls_available();
plan skip_all => 'Fetch built without nghttp2' unless Fetch::_h2_available();
plan skip_all => 'Hyperman not installed' unless eval { require Hyperman; 1 };
plan skip_all => 'Hyperman built without TLS and HTTP/2'
    unless Hyperman->can('has_tls') && Hyperman->has_tls
        && Hyperman->can('has_http2') && Hyperman->has_http2;

my $dir  = File::Temp->newdir;
my ($cert, $key) = ("$dir/cert.pem", "$dir/key.pem");
system("openssl req -x509 -newkey rsa:2048 -keyout $key -out $cert "
     . "-days 1 -nodes -subj /CN=localhost >/dev/null 2>&1") == 0
    or plan skip_all => 'openssl(1) not available to make a test cert';

sub free_port {
    my $s = IO::Socket::INET->new(LocalHost => '127.0.0.1', LocalPort => 0,
                                  Listen => 1, ReuseAddr => 1) or return;
    my $p = $s->sockport;
    close $s;
    return $p;
}
sub wait_up {
    my ($port) = @_;
    for (1 .. 100) {
        return 1 if IO::Socket::INET->new(PeerAddr => "127.0.0.1:$port");
        select undef, undef, undef, 0.05;
    }
    return 0;
}

my ($tls_port, $clear_port) = (free_port(), free_port());
plan skip_all => 'no free port' unless $tls_port && $clear_port;

my $pid = fork;
plan skip_all => "cannot fork: $!" unless defined $pid;
if (!$pid) {
    open STDOUT, '>', File::Spec->devnull();
    open STDERR, '>', File::Spec->devnull();
    Hyperman->run(
        host => '127.0.0.1', workers => 1, http2 => 1,
        listen => [ { port => $tls_port, tls_cert => $cert, tls_key => $key },
                    { port => $clear_port } ],
        app => sub {
            my $env = shift;
            return [ 200, [ 'Content-Type' => 'text/plain' ],
                [ join "\n", "PROTO=$env->{SERVER_PROTOCOL}",
                  map { "$_=$env->{$_}" } sort grep { /^HTTP_/ } keys %$env ] ];
        },
    );
    exit 0;
}
END { if ($pid) { kill 'TERM', $pid; waitpid $pid, 0 } }
wait_up($tls_port) or plan skip_all => 'Hyperman did not start';

my $ua = Fetch->new(tls_verify => 0, timeout => 10);

# what the application saw, as a hash: PROTO plus every HTTP_* key
sub seen {
    my ($url, $headers) = @_;
    my $res = eval { $ua->get($url, headers => $headers)->get };
    return { _error => $@ } unless $res;
    my %h = (_status => $res->status);
    for (split /\n/, $res->content) { my ($k, $v) = split /=/, $_, 2; $h{$k} = $v if defined $k }
    return \%h;
}
my $h2url = "https://127.0.0.1:$tls_port/";

# ---- every connection-specific field, one at a time ------------------------------
for my $case ([ 'Connection'        => 'keep-alive' ],
              [ 'Keep-Alive'        => 'timeout=5'  ],
              [ 'Proxy-Connection'  => 'keep-alive' ],
              [ 'Upgrade'           => 'h2c'        ],
              [ 'Transfer-Encoding' => 'chunked'    ],
              [ 'TE'                => 'gzip'       ]) {
    my ($name, $value) = @$case;
    (my $key = 'HTTP_' . uc $name) =~ tr/-/_/;
    my $s = seen($h2url, [ $name => $value, 'X-Probe' => 'p' ]);
    is($s->{_status}, 200, "$name: $value does not break the request over h2")
        or diag $s->{_error};
    is($s->{PROTO}, 'HTTP/2', '  which really was HTTP/2');
    ok(!exists $s->{$key}, "  and $name is not sent");
    is($s->{HTTP_X_PROBE}, 'p', '  while the ordinary header beside it is');
}

# ---- TE: only ever "trailers" ---------------------------------------------------
is(seen($h2url, [ TE => 'trailers' ])->{HTTP_TE}, 'trailers',
   'TE: trailers is sent');
is(seen($h2url, [ TE => 'Trailers, deflate;q=0.5' ])->{HTTP_TE}, 'trailers',
   'a TE that names trailers among others is sent as exactly "trailers"');
ok(!exists seen($h2url, [ TE => 'x-trailers' ])->{HTTP_TE},
   'a TE whose token merely contains "trailers" is not');

# ---- Host and the authority ------------------------------------------------------
{
    my $s = seen($h2url, [ Host => 'elsewhere.example' ]);
    is($s->{_status}, 200, 'a Host header does not break the request over h2');
    is($s->{HTTP_HOST}, "127.0.0.1:$tls_port", '  the authority comes from the URL');
}

# ---- what a gRPC client actually sends, with the junk a caller might add -------
{
    my $s = seen($h2url, [ 'Content-Type' => 'application/grpc+proto',
                           'TE'           => 'trailers',
                           'X-Api-Key'    => 'secret',
                           'Connection'   => 'keep-alive',
                           'Keep-Alive'   => 'timeout=5' ]);
    is($s->{_status}, 200, 'a gRPC-shaped header set with connection junk in it');
    is_deeply([ @$s{qw(HTTP_TE HTTP_X_API_KEY)} ], [ 'trailers', 'secret' ],
              '  arrives with te: trailers and the metadata');
}

# ---- HTTP/1.1 is left exactly as the caller wrote it ----------------------------
SKIP: {
    skip 'the cleartext listener did not start', 3 unless wait_up($clear_port);
    my $s = seen("http://127.0.0.1:$clear_port/", [ 'Keep-Alive' => 'timeout=5', TE => 'gzip' ]);
    is($s->{PROTO}, 'HTTP/1.1', 'over plain http:// the request is HTTP/1.1');
    is($s->{HTTP_KEEP_ALIVE}, 'timeout=5', '  and Keep-Alive is sent as written');
    is($s->{HTTP_TE}, 'gzip', '  and so is TE');
}

# ---- the exact bytes, from nghttpd ----------------------------------------------
SKIP: {
    my $nghttpd = -x '/opt/homebrew/bin/nghttpd' ? '/opt/homebrew/bin/nghttpd'
                : -x '/usr/local/bin/nghttpd'    ? '/usr/local/bin/nghttpd'
                : do { my $p = `which nghttpd 2>/dev/null`; chomp $p; $p && -x $p ? $p : undef };
    skip 'nghttpd not installed: wire-level names unchecked', 4 unless $nghttpd;
    my $port = free_port() or skip 'no free port', 4;
    mkdir "$dir/root";
    open my $fh, '>', "$dir/root/x.txt" or skip "cannot write: $!", 4;
    print $fh "x\n";
    close $fh;
    my $log = "$dir/nghttpd.log";
    my $npid = fork;
    skip "cannot fork: $!", 4 unless defined $npid;
    if (!$npid) {
        open STDOUT, '>', $log;
        open STDERR, '>&', \*STDOUT;
        exec $nghttpd, '-v', '-d', "$dir/root", $port, $key, $cert;
        exit 127;
    }
    wait_up($port) or do { kill 'TERM', $npid; waitpid $npid, 0; skip 'nghttpd did not start', 4 };
    my $res = eval {
        $ua->get("https://127.0.0.1:$port/x.txt",
                 headers => [ 'X-Mixed-CASE' => 'v', 'TE' => 'Trailers', 'Keep-Alive' => 'timeout=5',
                              'Content-Type' => 'text/plain' ])->get
    };
    select undef, undef, undef, 0.2;
    kill 'TERM', $npid;
    waitpid $npid, 0;
    my @fields = map { /recv \(stream_id=\d+\) ([^:\s][^:]*): / ? $1 : () }
                 do { open my $l, '<', $log or (); <$l> };
    is($res && $res->status, 200, 'nghttpd answers');
    ok(scalar(@fields), '  and logged the regular fields it received') or diag "log:\n" . do { local (@ARGV, $/) = ($log); <> };
    is_deeply([ grep { /[A-Z]/ } @fields ], [], '  every one of them lowercase on the wire')
        or diag "fields: @fields";
    is_deeply([ sort @fields ], [ sort qw(x-mixed-case te content-type user-agent) ],
              '  exactly these: the caller\'s, te, and Fetch\'s own user-agent - no keep-alive');
}

done_testing;
