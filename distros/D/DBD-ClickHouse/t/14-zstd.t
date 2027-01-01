use strict;
use warnings;
use Test::More;
use Socket;
use IO::Handle;
use IO::Compress::Gzip qw(gzip $GzipError);
use lib 't/lib';
use CHMock;
use DBI;
use DBD::ClickHouse;
use DBD::ClickHouse::HTTP;
use DBD::ClickHouse::Parser;

# 1. Parser::parse_compression unit tests (always run)
is(DBD::ClickHouse::Parser::parse_compression('zstd', 'compression'), 'zstd', 'parse_compression zstd');
is(DBD::ClickHouse::Parser::parse_compression('ZSTD', 'compression'), 'zstd', 'parse_compression ZSTD');
is(DBD::ClickHouse::Parser::parse_compression('gzip', 'compression'), 1, 'parse_compression gzip -> 1');
is(DBD::ClickHouse::Parser::parse_compression('GZIP', 'compression'), 1, 'parse_compression GZIP -> 1');
is(DBD::ClickHouse::Parser::parse_compression('1', 'compression'), 1, 'parse_compression 1');
is(DBD::ClickHouse::Parser::parse_compression('true', 'compression'), 1, 'parse_compression true');
is(DBD::ClickHouse::Parser::parse_compression('0', 'compression'), 0, 'parse_compression 0');
is(DBD::ClickHouse::Parser::parse_compression('off', 'compression'), 0, 'parse_compression off');
is(DBD::ClickHouse::Parser::parse_compression(undef, 'compression'), 1, 'parse_compression undef -> 1');
ok(!eval { DBD::ClickHouse::Parser::parse_compression('brotli', 'compression'); 1 }, 'parse_compression rejects brotli');
like($@, qr/invalid compression/i, 'invalid compression error message');

# 2. Missing-module behavior via localized loader (always runs, even when zstd is installed)
{
    local $DBD::ClickHouse::HTTP::ZSTD_LOADED = 0;
    ok(!DBD::ClickHouse::HTTP::has_zstd(), 'has_zstd false when simulated absent');
    ok(!eval { DBD::ClickHouse::HTTP::require_zstd(); 1 }, 'require_zstd dies when absent');
    like($@, qr/IO::Compress::Zstd/, 'missing-module error names IO::Compress::Zstd');
    like($@, qr/compression=gzip/, 'missing-module error suggests gzip or 0');

    my $dbh = DBI->connect('dbi:ClickHouse:host=127.0.0.1;port=1;compression=zstd', undef, undef, {
        RaiseError => 0,
        PrintError => 0,
    });
    ok(!$dbh, 'connect fails when compression=zstd and module absent');
    like($DBI::errstr, qr/IO::Compress::Zstd/, 'connect errstr names IO::Compress::Zstd');

    my $dbh2 = DBI->connect('dbi:ClickHouse:host=127.0.0.1;port=1', undef, undef, {
        RaiseError             => 0,
        PrintError             => 0,
        clickhouse_compression => 'zstd',
    });
    ok(!$dbh2, 'connect with clickhouse_compression => zstd fails when module absent');
    like($DBI::errstr, qr/IO::Compress::Zstd/, 'attr connect errstr names IO::Compress::Zstd');
}

# 3. Subprocess @INC-blocked test (verifies zero hard dependency and clean missing-module error)
{
    my $cmd_code = q{
        BEGIN {
            unshift @INC, sub {
                my ($self, $file) = @_;
                if ($file =~ m{\AIO/(?:Compress/Zstd|Uncompress/UnZstd)\.pm\z}) {
                    die "Can't locate $file in \@INC (blocked by test)\n";
                }
                return undef;
            };
        }
        use DBD::ClickHouse;
        use DBD::ClickHouse::HTTP;
        die "expected has_zstd false" if DBD::ClickHouse::HTTP::has_zstd();
        eval { DBD::ClickHouse::HTTP::require_zstd() };
        die "expected IO::Compress::Zstd error, got: $@" unless $@ =~ /IO::Compress::Zstd/;
        print "OK\n";
    };
    open my $ph, '-|', $^X, '-Ilib', '-e', $cmd_code or die "open pipe: $!";
    my $out = do { local $/; <$ph> };
    close $ph;
    is($?, 0, 'subprocess without IO::Compress::Zstd loads DBD::ClickHouse cleanly');
    like($out, qr/^OK/m, 'subprocess missing-module check passed');
}

# 4. Real zstd round-trip tests (skip cleanly if IO::Compress::Zstd is not installed)
my $HAS_ZSTD = DBD::ClickHouse::HTTP::has_zstd();
SKIP: {
    skip 'IO::Compress::Zstd not installed', 36 unless $HAS_ZSTD;

    require IO::Compress::Zstd;
    require IO::Uncompress::UnZstd;

    sub resp_via_pair {
        my ($raw) = @_;
        socketpair(my $a, my $b, AF_UNIX, SOCK_STREAM, PF_UNSPEC) or die "socketpair: $!";
        $b->autoflush(1);
        print {$b} $raw;
        shutdown($b, 1);
        my $c = DBD::ClickHouse::HTTP->new(config => { host => 'localhost', port => 1 }, socket => $a);
        return $c->read_response;
    }

    # build_request with zstd
    my $http = DBD::ClickHouse::HTTP->new(config => { host => 'localhost', port => 8123 });
    my $utf8_body = "h\x{e9}llo zstd " x 20;
    utf8::upgrade($utf8_body);
    my $req = $http->build_request(
        body            => $utf8_body,
        body_encoding   => 'zstd',
        accept_encoding => 'zstd',
    );
    like($req, qr{\r\nAccept-Encoding: zstd, gzip\r\n}, 'Accept-Encoding advertises zstd, gzip');
    like($req, qr{\r\nContent-Encoding: zstd\r\n}, 'Content-Encoding is zstd');
    my ($hdr, $raw_body) = split /\r\n\r\n/, $req, 2;
    like($hdr, qr{\r\nContent-Length: @{[ length($raw_body) ]}\r\n}, 'Content-Length computed after zstd compression');
    my $dec_req = '';
    ok(IO::Uncompress::UnZstd::unzstd(\$raw_body, \$dec_req), 'request body is valid zstd');
    is($dec_req, Encode::encode('UTF-8', $utf8_body), 'zstd request body UTF-8 round-trip matches');

    # Empty body does not set Content-Encoding
    my $empty_req = $http->build_request(body => '', body_encoding => 'zstd', accept_encoding => 'zstd');
    unlike($empty_req, qr{Content-Encoding:}, 'empty buffered body omits Content-Encoding');
    like($empty_req, qr{Content-Length: 0\r\n}, 'empty buffered body has Content-Length 0');

    # Content-Length zstd response
    my $plain = ("row_data_0123456789\tvalue\n" x 200);
    my $zbuf = '';
    IO::Compress::Zstd::zstd(\$plain, \$zbuf, Level => 3) or die $IO::Compress::Zstd::ZstdError;
    my $r = resp_via_pair("HTTP/1.1 200 OK\r\nContent-Encoding: zstd\r\nContent-Length: " . length($zbuf) . "\r\n\r\n$zbuf");
    is($r->{body}, $plain, 'zstd Content-Length response');

    # Chunked zstd response split across small reads
    my $chunked = "HTTP/1.1 200 OK\r\nContent-Encoding: zstd\r\nTransfer-Encoding: chunked\r\n\r\n";
    for (my $i = 0; $i < length($zbuf); $i += 19) {
        my $piece = substr($zbuf, $i, 19);
        $chunked .= sprintf('%x', length($piece)) . "\r\n" . $piece . "\r\n";
    }
    $chunked .= "0\r\n\r\n";
    $r = resp_via_pair($chunked);
    is($r->{body}, $plain, 'zstd chunked response split across 19-byte chunks');

    # EOF-delimited zstd response
    $r = resp_via_pair("HTTP/1.1 200 OK\r\nContent-Encoding: zstd\r\nConnection: close\r\n\r\n$zbuf");
    is($r->{body}, $plain, 'zstd EOF-delimited response');

    # Concatenated zstd frames
    my ($z1, $z2) = ('', '');
    IO::Compress::Zstd::zstd(\"frame_one\n", \$z1, Level => 3) or die $IO::Compress::Zstd::ZstdError;
    IO::Compress::Zstd::zstd(\"frame_two\n", \$z2, Level => 3) or die $IO::Compress::Zstd::ZstdError;
    my $cat = $z1 . $z2;
    $r = resp_via_pair("HTTP/1.1 200 OK\r\nContent-Encoding: zstd\r\nContent-Length: " . length($cat) . "\r\n\r\n$cat");
    is($r->{body}, "frame_one\nframe_two\n", 'concatenated zstd frames decoded');

    # Empty response body with Content-Encoding: zstd
    $r = resp_via_pair("HTTP/1.1 200 OK\r\nContent-Encoding: zstd\r\nContent-Length: 0\r\n\r\n");
    is($r->{body}, '', 'empty zstd response body treated as empty');

    # Corrupt zstd data raises protocol error
    ok(!eval { resp_via_pair("HTTP/1.1 200 OK\r\nContent-Encoding: zstd\r\nContent-Length: 16\r\n\r\nnot-zstd-payload"); 1 },
        'corrupt zstd response throws error');
    like($@, qr/zstd/i, 'corrupt zstd error mentions zstd');

    # Truncated zstd frame raises protocol error
    my $trunc = substr($zbuf, 0, int(length($zbuf) / 2));
    ok(!eval { resp_via_pair("HTTP/1.1 200 OK\r\nContent-Encoding: zstd\r\nContent-Length: " . length($trunc) . "\r\n\r\n$trunc"); 1 },
        'truncated zstd response throws error');
    like($@, qr/zstd/i, 'truncated zstd error mentions zstd');

    # Mock server end-to-end tests: driver + zstd + gzip + plain + switching + errors + streamed insert
    my ($can, $why) = CHMock->can_mock;
    SKIP: {
        skip $why, 21 unless $can;

        my $srv = CHMock->start(
            handler => sub {
                my ($req) = @_;
                my $sql = $req->{sql} // '';
                if ($sql =~ /SELECT 'zstd_resp'/i) {
                    return {
                        status        => 200,
                        auto_compress => 1,
                        chunked       => 1,
                        headers       => { 'X-ClickHouse-Format' => 'TabSeparatedWithNamesAndTypes' },
                        body          => "v\nString\nhello_zstd\n",
                    };
                }
                if ($sql =~ /SELECT 'gzip_resp'/i) {
                    return {
                        status   => 200,
                        compress => 'gzip',
                        headers  => { 'X-ClickHouse-Format' => 'TabSeparatedWithNamesAndTypes' },
                        body     => "v\nString\nhello_gzip\n",
                    };
                }
                if ($sql =~ /SELECT 'plain_resp'/i) {
                    return {
                        status  => 200,
                        headers => { 'X-ClickHouse-Format' => 'TabSeparatedWithNamesAndTypes' },
                        body    => "v\nString\nhello_plain\n",
                    };
                }
                if ($sql =~ /SELECT 'zstd_err'/i) {
                    return {
                        status   => 500,
                        compress => 'zstd',
                        headers  => { 'X-ClickHouse-Exception-Code' => '62' },
                        body     => "Code: 62. DB::Exception: Syntax error (SYNTAX_ERROR)",
                    };
                }
                if ($sql =~ /\AINSERT INTO t_zstd/i) {
                    my @lines = grep { length } split /\n/, $req->{body};
                    return {
                        status  => 200,
                        headers => { 'X-ClickHouse-Summary' => '{"written_rows":"' . scalar(@lines) . '"}' },
                        body    => '',
                    };
                }
                return undef;
            },
        );

        # Attribute override on connect when zstd is simulated absent
        {
            local $DBD::ClickHouse::HTTP::ZSTD_LOADED = 0;
            my $dbh_ov = DBI->connect($srv->dsn('compression=zstd'), undef, undef, {
                RaiseError             => 1,
                PrintError             => 0,
                clickhouse_compression => 0,
            });
            ok($dbh_ov, 'attribute clickhouse_compression => 0 overrides compression=zstd DSN');
            is($dbh_ov->{clickhouse_compression}, 0, 'overridden compression is 0');
            $dbh_ov->disconnect;
        }

        # Connect with compression=zstd
        $srv->clear_requests;
        my $dbh = DBI->connect($srv->dsn('compression=zstd;format=tsv'), undef, undef, {
            RaiseError => 1,
            PrintError => 0,
        });
        ok($dbh, 'connected with compression=zstd');
        is($dbh->{clickhouse_compression}, 'zstd', 'FETCH returns zstd');

        # zstd response
        my ($v1) = $dbh->selectrow_array("SELECT 'zstd_resp'");
        is($v1, 'hello_zstd', 'zstd chunked response round-trip via DBI');

        # gzip response to a zstd request
        my ($v2) = $dbh->selectrow_array("SELECT 'gzip_resp'");
        is($v2, 'hello_gzip', 'gzip response decoded on zstd handle');

        # plain response to a zstd request
        my ($v3) = $dbh->selectrow_array("SELECT 'plain_resp'");
        is($v3, 'hello_plain', 'plain response decoded on zstd handle');

        # compressed server error
        eval { $dbh->selectrow_array("SELECT 'zstd_err'") };
        like($@, qr/Code: 62/, 'zstd-compressed server error decoded');

        # enable_http_compression=0 override disables Accept-Encoding for one query
        $srv->clear_requests;
        my $sth_off = $dbh->prepare("SELECT 'plain_resp'", {
            clickhouse_settings => { enable_http_compression => 0 },
        });
        $sth_off->execute;
        $sth_off->fetchall_arrayref;
        my $reqs_off = $srv->requests;
        ok(!exists $reqs_off->[0]{headers}{'accept-encoding'}, 'enable_http_compression=0 omits Accept-Encoding');

        # Streamed insert with zstd
        $srv->clear_requests;
        my $n = $dbh->clickhouse_insert('t_zstd', ['a', 'b'], [
            [1, "caf\x{e9}"],
            [2, 'two'],
            [3, 'three'],
        ]);
        is($n, 3, 'clickhouse_insert with zstd wrote 3 rows');
        my $ins_reqs = $srv->requests;
        is($ins_reqs->[0]{content_encoding}, 'zstd', 'insert request sent Content-Encoding: zstd');
        like($ins_reqs->[0]{body}, qr/1\tcaf\x{e9}\n2\ttwo\n3\tthree\n/, 'mock server decompressed UTF-8 zstd insert body');

        # Callback failure during streamed zstd insert drops socket without finishing frame
        my $i = 0;
        eval {
            $dbh->clickhouse_insert('t_zstd', ['a'], sub {
                $i++;
                return [1] if $i == 1;
                die "cb boom\n";
            });
        };
        like($@, qr/cb boom/, 'callback die propagates on zstd streamed insert');

        # Switching compression on one handle: zstd -> gzip -> 0 -> zstd
        $dbh->{clickhouse_compression} = 'gzip';
        is($dbh->{clickhouse_compression}, 1, 'switched to gzip (FETCH -> 1)');
        $dbh->{clickhouse_compression} = 0;
        is($dbh->{clickhouse_compression}, 0, 'switched to 0');
        $dbh->{clickhouse_compression} = 'zstd';
        is($dbh->{clickhouse_compression}, 'zstd', 'switched back to zstd');

        # Invalid compression value keeps previous setting
        $dbh->{RaiseError} = 0;
        $dbh->{PrintError} = 0;
        $dbh->{clickhouse_compression} = 'snappy';
        like($dbh->errstr, qr/invalid compression/i, 'invalid compression sets errstr');
        is($dbh->{clickhouse_compression}, 'zstd', 'invalid compression keeps previous setting');

        # Failing runtime switch to zstd when module absent keeps previous setting
        $dbh->{clickhouse_compression} = 1;
        {
            local $DBD::ClickHouse::HTTP::ZSTD_LOADED = 0;
            $dbh->{clickhouse_compression} = 'zstd';
            like($dbh->errstr, qr/IO::Compress::Zstd/, 'runtime switch to zstd fails cleanly when absent');
            is($dbh->{clickhouse_compression}, 1, 'failed runtime switch keeps previous gzip setting');
        }

        # enable_http_compression=1 when handle compression is 0 uses gzip
        $dbh->{RaiseError} = 1;
        $dbh->{clickhouse_compression} = 0;
        $srv->clear_requests;
        my $sth_on = $dbh->prepare("SELECT 'gzip_resp'", {
            clickhouse_settings => { enable_http_compression => 1 },
        });
        $sth_on->execute;
        my ($vg) = $sth_on->fetchrow_array;
        is($vg, 'hello_gzip', 'enable_http_compression=1 works when handle compression is 0');
        my $reqs_on = $srv->requests;
        is($reqs_on->[0]{headers}{'accept-encoding'}, 'gzip', 'enable_http_compression=1 uses gzip when handle compression is 0');

        $dbh->disconnect;
        $srv->stop;
    }
}

done_testing;

