use strict; use warnings;
use Test::More;
use Socket;
use IO::Handle;
use IO::Socket::INET;
use IO::Compress::Gzip qw(gzip $GzipError);
use IO::Uncompress::Gunzip qw(gunzip);
use DBD::ClickHouse::HTTP;

sub resp_via_pair {
    my ($raw) = @_;
    socketpair(my $a, my $b, AF_UNIX, SOCK_STREAM, PF_UNSPEC) or die "socketpair: $!";
    $b->autoflush(1);
    print {$b} $raw;
    shutdown($b, 1);
    my $c = DBD::ClickHouse::HTTP->new(config => { host => 'localhost', port => 1 }, socket => $a);
    return $c->read_response;
}

my $r = resp_via_pair("HTTP/1.1 200 OK\r\nContent-Length: 5\r\nX-ClickHouse-Format: TSV\r\n\r\nhello");
is($r->{status}, 200, 'status');
is($r->{body}, 'hello', 'content-length body');
is($r->{headers}{'x-clickhouse-format'}, 'TSV', 'lower-cased headers');

$r = resp_via_pair("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n3\r\nabc\r\n4;ext=1\r\ndefg\r\n0\r\nTrailer: x\r\n\r\n");
is($r->{body}, 'abcdefg', 'chunked body with extension and trailer');

my $plain = "compressed payload\n" x 100;
my $gz; gzip(\$plain => \$gz) or die $GzipError;
$r = resp_via_pair("HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\nContent-Length: " . length($gz) . "\r\n\r\n$gz");
is($r->{body}, "compressed payload\n" x 100, 'gzip content-length body');
my $half = int(length($gz) / 2);
$r = resp_via_pair("HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\nTransfer-Encoding: chunked\r\n\r\n"
    . sprintf('%x', $half) . "\r\n" . substr($gz, 0, $half) . "\r\n"
    . sprintf('%x', length($gz) - $half) . "\r\n" . substr($gz, $half) . "\r\n0\r\n\r\n");
is($r->{body}, "compressed payload\n" x 100, 'gzip chunked body');

$r = resp_via_pair("HTTP/1.1 404 Not Found\r\nContent-Length: 3\r\n\r\nnop");
is($r->{status}, 404, 'error status');
is($r->{reason}, 'Not Found', 'reason');

ok(!eval { resp_via_pair("HTTP/1.1 200 OK\r\nContent-Length: 10\r\n\r\nshort"); 1 }, 'truncated body dies');
ok(!eval { resp_via_pair("garbage\r\n\r\n"); 1 }, 'bad status line dies');

# Request building
my $c = DBD::ClickHouse::HTTP->new(config => { host => '::1', port => 8123 });
my $req = $c->build_request(params => [[query => 'SELECT 1'], [database => 'a b']], body => do { my $b = "x\x{e9}"; utf8::upgrade($b); $b }, headers => { 'X-Test' => 1 });
like($req, qr{\APOST /\?query=SELECT%201&database=a%20b HTTP/1\.1\r\n}, 'request line');
like($req, qr{\r\nHost: \[::1\]:8123\r\n}, 'IPv6 Host header');
like($req, qr{\r\nContent-Length: 3\r\n}, 'UTF-8 encoded body length');
like($req, qr{\r\nX-Test: 1\r\n}, 'extra header');
$req = $c->build_request(body_cb => sub { undef });
like($req, qr{\r\nTransfer-Encoding: chunked\r\n}, 'streamed request is chunked');
unlike($req, qr{Content-Length}, 'no length when streaming');
ok(!eval { $c->build_request(headers => { "Bad\r\nX" => 1 }); 1 }, 'header injection refused');

# Forked server: chunked upload with body_cb, gzip, and keep-alive reuse
my $srv = IO::Socket::INET->new(Listen => 5, LocalAddr => '127.0.0.1', LocalPort => 0, Proto => 'tcp', ReuseAddr => 1)
    or plan skip_all => "cannot listen: $!";
my $port = $srv->sockport;
my $pid = fork;
die "fork: $!" unless defined $pid;
if (!$pid) {
    my $s = $srv->accept or exit 1;
    for (1 .. 2) {
        my %h; my $line = <$s>; last unless defined $line;
        while (my $l = <$s>) { last if $l eq "\r\n"; $h{ lc $1 } = $2 if $l =~ /^([^:]+):\s*(.*?)\r\n/; }
        my $body = '';
        if (($h{'transfer-encoding'} // '') eq 'chunked') {
            while (1) { my $sz = <$s>; $sz =~ s/[;\r\n].*//s; $sz = hex $sz; last if !$sz; read($s, my $buf, $sz); $body .= $buf; <$s>; }
            <$s>;
        } elsif ($h{'content-length'}) { read($s, $body, $h{'content-length'}); }
        if (($h{'content-encoding'} // '') eq 'gzip') { my $out; gunzip(\$body => \$out); $body = $out; }
        my $reply = length($body) . ':' . substr($body, 0, 5) . ':' . substr($body, -5);
        print {$s} "HTTP/1.1 200 OK\r\nContent-Length: " . length($reply) . "\r\n\r\n$reply";
    }
    exit 0;
}
close $srv;
$c = DBD::ClickHouse::HTTP->new(config => { host => '127.0.0.1', port => $port, timeout => 10 });
my @pieces = ('a' x 2_000_000, "mid", 'z' x 10);
my $res = $c->request(body_cb => sub { shift @pieces });
is($res->{body}, '2000013:aaaaa:zzzzz', 'body_cb chunked upload');
@pieces = (do { my $b = "\x{e9}" x 100; utf8::upgrade($b); $b }, 'end');
$res = $c->request(body_cb => sub { shift @pieces }, gzip_body => 1);
is($res->{body}, '203:' . ("\xc3\xa9" x 2) . "\xc3:\xc3\xa9end", 'gzip streamed upload over the same keep-alive socket, characters UTF-8 encoded');
waitpid($pid, 0);
is($? >> 8, 0, 'mock server exited cleanly');
done_testing;
