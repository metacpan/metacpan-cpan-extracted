use strict;
use warnings;
use Test::More;
use Socket;
use Errno ();
use IO::Handle;
use IO::Socket::INET;
use lib 't/lib';
use CHMock;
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

# 1. Header edge cases: 100 Continue, folded headers, duplicate headers, bad chunk, corrupt gzip
{
    my $r = resp_via_pair("HTTP/1.1 100 Continue\r\n\r\nHTTP/1.1 200 OK\r\nX-Fold: one\r\n\ttwo\r\nX-Dup: a\r\nX-Dup: b\r\nContent-Length: 2\r\n\r\nok");
    is($r->{status}, 200, '100 Continue skipped to 200');
    like($r->{headers}{'x-fold'}, qr/one.*two/, 'folded header unfolded');
    is($r->{headers}{'x-dup'}, 'a, b', 'duplicate headers merged');
    is($r->{body}, 'ok', 'body after 100 Continue');

    ok(!eval { resp_via_pair("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\nZZZZ\r\nabc\r\n"); 1 },
        'malformed chunk size throws');
    ok(!eval { resp_via_pair("HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\nContent-Length: 10\r\n\r\nnotgzip123"); 1 },
        'corrupt gzip throws');
    ok(!eval { resp_via_pair(""); 1 }, 'EOF before headers throws');
}

# 2. _connect errors: connection refused, missing IO::Socket::SSL, stubbed TLS success/failure
{
    my $tmp_srv = IO::Socket::INET->new(Listen => 1, LocalAddr => '127.0.0.1', LocalPort => 0, Proto => 'tcp');
    my $dead_port = $tmp_srv ? $tmp_srv->sockport : 1;
    close $tmp_srv if $tmp_srv;
    my $c_bad = DBD::ClickHouse::HTTP->new(config => { host => 'no-such-host.invalid', port => 8123, connect_timeout => 1 });
    ok(!eval { $c_bad->_connect; 1 }, 'unresolvable host throws in _connect');
    is($@->kind, 'connect', 'unresolvable host error kind is connect');
    my $c = DBD::ClickHouse::HTTP->new(config => { host => '127.0.0.1', port => $dead_port, connect_timeout => 1, auto_reconnect => 0 });
    ok(!eval { $c->request(body => 'x'); 1 }, 'request to closed port throws');
    like($@->kind, qr/\A(?:connect|connection)\z/, 'closed port error kind is connect/connection');

    my $ssl_missing = q{
        BEGIN {
            unshift @INC, sub {
                my ($self, $f) = @_;
                die "no ssl\n" if $f eq 'IO/Socket/SSL.pm';
                return undef;
            };
        }
        use DBD::ClickHouse::HTTP;
        my $c = DBD::ClickHouse::HTTP->new(config => { host => '127.0.0.1', port => 8443, ssl => 1 });
        eval { $c->_connect };
        die "wrong error: $@" unless $@ && $@ =~ /IO::Socket::SSL/;
        print "SSL_MISSING_OK\n";
    };
    open my $ph, '-|', $^X, '-Ilib', '-e', $ssl_missing or die $!;
    my $out = do { local $/; <$ph> };
    close $ph;
    is($?, 0, 'missing IO::Socket::SSL handled cleanly');
    like($out, qr/SSL_MISSING_OK/, 'missing IO::Socket::SSL error verified');

    my $ssl_stub = q{
        BEGIN {
            $INC{'IO/Socket/SSL.pm'} = 1;
            package IO::Socket::SSL;
            sub SSL_VERIFY_PEER { 1 }
            sub SSL_VERIFY_NONE { 0 }
            our $ERR = 'handshake timed out';
            our $NEXT_SOCK;
            our %LAST_ARGS;
            sub errstr { return $ERR }
            sub new {
                my ($class, %args) = @_;
                %LAST_ARGS = %args;
                return $NEXT_SOCK;
            }
        }
        use DBD::ClickHouse::HTTP;
        use Socket;
        my $c = DBD::ClickHouse::HTTP->new(config => {
            host => 'ch.example.com', port => 8443, ssl => 1, ssl_verify => 1,
            ssl_ca_file => '/tmp/ca', ssl_ca_path => '/tmp/cap',
            ssl_cert => '/tmp/c', ssl_key => '/tmp/k', ssl_hostname => 'alt.example.com',
        });
        eval { $c->_connect };
        die "expected timeout kind, got: " . ($@ ? $@->kind : 'none') unless ref($@) && $@->kind eq 'timeout';
        die "missing SSL_hostname" unless $IO::Socket::SSL::LAST_ARGS{SSL_hostname} eq 'alt.example.com';

        socketpair(my $a, my $b, AF_UNIX, SOCK_STREAM, PF_UNSPEC) or die $!;
        $IO::Socket::SSL::NEXT_SOCK = $a;
        my $s = $c->_connect;
        die "expected socket" unless $s;
        print "SSL_STUB_OK\n";
    };
    open my $ph2, '-|', $^X, '-Ilib', '-e', $ssl_stub or die $!;
    my $out2 = do { local $/; <$ph2> };
    close $ph2;
    is($?, 0, 'stubbed TLS connect test passed');
    like($out2, qr/SSL_STUB_OK/, 'stubbed TLS options, timeout, and success verified');
}

# 3. open(): busy connection
{
    my ($can, $why) = CHMock->can_mock;
    SKIP: {
        skip $why, 5 unless $can;

        my $srv = CHMock->start(
            handler => sub {
                my ($req) = @_;
                return { status => 200, body => 'ok' };
            },
        );

        my $c = DBD::ClickHouse::HTTP->new(config => {
            host => $srv->host, port => $srv->port, connect_timeout => 5, read_timeout => 5, write_timeout => 5,
        });
        my $st = $c->open(body => 'first');
        ok($c->busy, 'client is busy while stream is open');
        ok(!eval { $c->open(body => 'nested'); 1 }, 'open while busy throws');
        like($@, qr/busy/i, 'busy error message');
        is($st->read_all, 'ok', 'first stream readable');
        $st->finish;
        ok(!$c->busy, 'not busy after finish');

        $srv->stop;
    }
}

# 4. _sysread_some: closed socket
{
    my $c = DBD::ClickHouse::HTTP->new(config => { host => 'localhost', port => 1 });
    ok(!eval { $c->_sysread_some(16); 1 }, '_sysread_some on closed socket throws');
    is($@->kind, 'connection', 'closed socket error kind is connection');
}

done_testing;

