use strict;
use warnings;
use Test::More;
use lib 't/lib';
use CHMock;
use DBI;
use DBD::ClickHouse;
use DBD::ClickHouse::Format;

my ($can, $why) = CHMock->can_mock;
plan skip_all => $why unless $can;

sub vs { my ($s) = @_; return DBD::ClickHouse::Format::write_varint(length $s) . $s; }
sub rb_hdr {
    my ($names, $types) = @_;
    return DBD::ClickHouse::Format::write_varint(scalar @$names)
        . join('', map { vs($_) } @$names, @$types);
}

my $srv = CHMock->start(
    handler => sub {
        my ($req) = @_;
        my $sql = $req->{sql} // '';
        my $fmt = $req->{params}{default_format} // '';

        if (($req->{headers}{'x-clickhouse-user'} // '') eq 'baduser') {
            return {
                status  => 403,
                headers => { 'X-ClickHouse-Exception-Code' => '516' },
                body    => 'Code: 516. DB::Exception: Authentication failed (AUTHENTICATION_FAILED)',
            };
        }
        if ($sql =~ /SELECT\s+1\s+AS\s+a,\s*'hi'\s+AS\s+b/i) {
            if ($fmt =~ /RowBinary/i) {
                my $body = rb_hdr(['a', 'b'], ['UInt8', 'String']) . pack('C', 1) . vs('hi');
                return {
                    status  => 200,
                    headers => { 'X-ClickHouse-Format' => 'RowBinaryWithNamesAndTypes' },
                    body    => $body,
                };
            }
            if ($fmt =~ /TabSeparated/i) {
                return {
                    status  => 200,
                    headers => { 'X-ClickHouse-Format' => 'TabSeparatedWithNamesAndTypes' },
                    body    => "a\tb\nUInt8\tString\n1\thi\n",
                };
            }
            return {
                status  => 200,
                headers => { 'X-ClickHouse-Format' => 'JSONCompactEachRowWithNamesAndTypes' },
                body    => qq(["a","b"]\n["UInt8","String"]\n[1,"hi"]\n),
            };
        }
        if ($sql =~ /SELECT\s+arr_col/i) {
            if ($fmt =~ /RowBinary/i) {
                my $body = rb_hdr(['arr_col'], ['Array(UInt8)']) . pack('C', 0);
                return {
                    status  => 200,
                    headers => { 'X-ClickHouse-Format' => 'RowBinaryWithNamesAndTypes' },
                    body    => $body,
                };
            }
            return {
                status  => 200,
                headers => { 'X-ClickHouse-Format' => 'JSONCompactEachRowWithNamesAndTypes' },
                body    => qq(["arr_col"]\n["Array(UInt8)"]\n[[1,2,3]]\n),
            };
        }
        if ($sql =~ /SELECT\s+bad_tz_col/i) {
            if ($fmt =~ /RowBinary/i) {
                my $body = rb_hdr(['bad_tz_col'], ["DateTime('No/Such_Zone')"]) . pack('L<', 1782885600);
                return {
                    status  => 200,
                    headers => { 'X-ClickHouse-Format' => 'RowBinaryWithNamesAndTypes' },
                    body    => $body,
                };
            }
            return {
                status  => 200,
                headers => { 'X-ClickHouse-Format' => 'TabSeparatedWithNamesAndTypes' },
                body    => "bad_tz_col\nDateTime('No/Such_Zone')\n2026-07-01 06:00:00\n",
            };
        }
        if ($sql =~ /SELECT\s+empty_set/i) {
            return {
                status  => 200,
                headers => { 'X-ClickHouse-Format' => 'TabSeparatedWithNamesAndTypes' },
                body    => "x\nUInt32\n",
            };
        }
        if ($sql =~ /SELECT\s+raw_out/i) {
            return {
                status  => 200,
                headers => { 'X-ClickHouse-Format' => 'CSV' },
                body    => "1,\"hello\"\n2,\"world\"\n",
            };
        }
        if ($sql =~ /SELECT\s+bind_echo/i) {
            my $p1 = $req->{params}{param_p1} // '';
            return {
                status  => 200,
                headers => { 'X-ClickHouse-Format' => 'TabSeparatedWithNamesAndTypes' },
                body    => "sql\tp1\nString\tString\n$sql\t$p1\n",
            };
        }
        if ($sql =~ /SELECT\s+err_500/i) {
            return {
                status  => 500,
                headers => { 'X-ClickHouse-Exception-Code' => '60' },
                body    => 'Code: 60. DB::Exception: Table does not exist (UNKNOWN_TABLE)',
            };
        }
        if ($sql =~ /SELECT\s+mid_stream_err/i) {
            return {
                status  => 200,
                chunked => 1,
                headers => {
                    'X-ClickHouse-Format'        => 'TabSeparatedWithNamesAndTypes',
                    'X-ClickHouse-Exception-Tag' => 'TAG123',
                },
                body => "n\nUInt32\n1\n__exception__\r\nTAG123\nCode: 241. DB::Exception: Memory limit exceeded (MEMORY_LIMIT_EXCEEDED)\n10 TAG123\r\n__exception__\r\n",
            };
        }
        if ($sql =~ /\ACREATE\s+TABLE/i) {
            return {
                status  => 200,
                headers => { 'X-ClickHouse-Summary' => '{"written_rows":"0"}' },
                body    => '',
            };
        }
        return undef;
    },
);

# 1. Connect errors: refused, bad credentials, invalid DSN, CR/LF in creds
{
    my $bad = DBI->connect('dbi:ClickHouse:host=127.0.0.1;port=1;connect_timeout=1', undef, undef, {
        RaiseError => 0, PrintError => 0,
    });
    ok(!$bad, 'connect to closed port fails');
    ok($DBI::errstr, 'closed port sets errstr');

    my $bad_dsn = DBI->connect('dbi:ClickHouse:port=notanumber', undef, undef, {
        RaiseError => 0, PrintError => 0,
    });
    ok(!$bad_dsn, 'invalid DSN fails connect');

    my $bad_auth = DBI->connect($srv->dsn, 'baduser', 'wrong', {
        RaiseError => 0, PrintError => 0,
    });
    ok(!$bad_auth, '403 auth failure fails connect');
    like($DBI::errstr, qr/516/, 'auth failure includes ClickHouse code 516');

    my $crlf = DBI->connect($srv->dsn, "user\r\nInject: 1", 'pw', {
        RaiseError => 0, PrintError => 0,
    });
    ok(!$crlf, 'CR/LF in username rejected');
}

# 2. Successful connect + auth headers + RO/RW attributes
$srv->clear_requests;
my $dbh = DBI->connect($srv->dsn('database=testdb'), 'alice', 's3cr3t', {
    RaiseError => 1,
    PrintError => 0,
});
ok($dbh, 'connected to mock server');
is($dbh->{clickhouse_server_version}, '25.8.1.1', 'server version from SELECT version()');
my $sinfo = $dbh->{clickhouse_server_info};
is($sinfo->{display_name}, 'mock-ch', 'server display name');
is($sinfo->{timezone}, 'UTC', 'server timezone');
is($dbh->{clickhouse_database}, 'testdb', 'database attribute');
is($dbh->{clickhouse_user}, 'alice', 'user attribute');
is($dbh->{clickhouse_password}, undef, 'password FETCH always returns undef');

my $conn_reqs = $srv->requests;
is($conn_reqs->[0]{headers}{'x-clickhouse-user'}, 'alice', 'X-ClickHouse-User sent');
is($conn_reqs->[0]{headers}{'x-clickhouse-key'}, 's3cr3t', 'X-ClickHouse-Key sent');

# RW attributes & invalid values
{
    $dbh->{clickhouse_database} = 'db2';
    is($dbh->{clickhouse_database}, 'db2', 'clickhouse_database updated');
    $dbh->{clickhouse_batch_size} = 50;
    is($dbh->{clickhouse_batch_size}, 50, 'clickhouse_batch_size updated');
    $dbh->{clickhouse_insert_chunk} = 5000;
    is($dbh->{clickhouse_insert_chunk}, 5000, 'clickhouse_insert_chunk updated');
    $dbh->{clickhouse_insert_rows_per_request} = 250;
    is($dbh->{clickhouse_insert_rows_per_request}, 250, 'clickhouse_insert_rows_per_request updated');
    $dbh->{clickhouse_connect_timeout} = 5;
    $dbh->{clickhouse_read_timeout} = 60;
    $dbh->{clickhouse_write_timeout} = 60;
    is($dbh->{clickhouse_connect_timeout}, 5, 'connect_timeout');
    is($dbh->{clickhouse_read_timeout}, 60, 'read_timeout');
    is($dbh->{clickhouse_write_timeout}, 60, 'write_timeout');
    $dbh->{clickhouse_session_id} = 'sess1';
    $dbh->{clickhouse_session_timeout} = 120;
    is($dbh->{clickhouse_session_id}, 'sess1', 'session_id');
    is($dbh->{clickhouse_session_timeout}, 120, 'session_timeout');
    $dbh->{clickhouse_session_id} = '';
    $dbh->{clickhouse_session_timeout} = '';
    is($dbh->{clickhouse_session_id}, undef, 'session_id cleared');
    is($dbh->{clickhouse_session_timeout}, undef, 'session_timeout cleared');
    $dbh->{clickhouse_bind_mode} = 'server';
    is($dbh->{clickhouse_bind_mode}, 'server', 'bind_mode server');
    $dbh->{clickhouse_bind_mode} = 'client';
    $dbh->{clickhouse_nested} = 'json';
    is($dbh->{clickhouse_nested}, 'json', 'nested json');
    $dbh->{clickhouse_nested} = 'perl';
    $dbh->{clickhouse_auto_reconnect} = 0;
    is($dbh->{clickhouse_auto_reconnect}, 0, 'auto_reconnect 0');
    $dbh->{clickhouse_auto_reconnect} = 1;
    $dbh->{clickhouse_keep_fixed_padding} = 1;
    is($dbh->{clickhouse_keep_fixed_padding}, 1, 'keep_fixed_padding 1');
    $dbh->{clickhouse_keep_fixed_padding} = 0;
    $dbh->{clickhouse_epoch_dates} = 1;
    is($dbh->{clickhouse_epoch_dates}, 1, 'epoch_dates 1');
    $dbh->{clickhouse_epoch_dates} = 0;
    $dbh->{clickhouse_insert_format} = 'legacy';
    is($dbh->{clickhouse_insert_format}, 'legacy', 'insert_format legacy');
    $dbh->{clickhouse_insert_format} = 'tsv';
    $dbh->{clickhouse_settings} = { max_threads => 2 };
    is($dbh->{clickhouse_settings}{max_threads}, 2, 'clickhouse_settings');
    $dbh->{clickhouse_settings} = {};
    $dbh->{clickhouse_password} = 'newpw';
    is($dbh->{clickhouse_password}, undef, 'password still undef after STORE');

    # Warnings on RO, unknown, utf8=0
    my @warns;
    local $SIG{__WARN__} = sub { push @warns, @_ };
    $dbh->{clickhouse_utf8} = 0;
    is($dbh->{clickhouse_utf8}, 1, 'utf8 stays 1');
    $dbh->{clickhouse_server_version} = '99';
    $dbh->{clickhouse_no_such_attr} = 1;
    ok(scalar(@warns) >= 3, 'warnings emitted for utf8=0, RO attr, unknown attr');

    # Invalid RW values with RaiseError=0
    $dbh->{RaiseError} = 0;
    $dbh->{clickhouse_port} = 99999;
    like($dbh->errstr, qr/port/, 'invalid port rejected');
    $dbh->{clickhouse_bind_mode} = 'bogus';
    like($dbh->errstr, qr/bind_mode/, 'invalid bind_mode rejected');
    $dbh->{clickhouse_nested} = 'bogus';
    like($dbh->errstr, qr/nested/, 'invalid nested rejected');
    $dbh->{clickhouse_format} = 'xml';
    like($dbh->errstr, qr/format/, 'invalid format rejected');
    $dbh->{clickhouse_password} = "bad\npw";
    like($dbh->errstr, qr/line feed/, 'CR/LF password rejected');
    $dbh->{RaiseError} = 1;
}

# 3. Buffered and streamed formats: auto, rowbinary, tsv, json, raw
for my $streaming (0, 1) {
    $dbh->{clickhouse_streaming} = $streaming;
    for my $fmt (qw(auto rowbinary tsv json)) {
        $dbh->{clickhouse_format} = $fmt;
        my $sth = $dbh->prepare("SELECT 1 AS a, 'hi' AS b");
        $sth->execute;
        my $rows = $sth->fetchall_arrayref;
        is_deeply($rows, [[1, 'hi']], "streaming=$streaming format=$fmt returns [[1, 'hi']]");
        is_deeply($sth->{NAME}, ['a', 'b'], "NAME for streaming=$streaming format=$fmt");
        is_deeply($sth->{clickhouse_types}, ['UInt8', 'String'], "clickhouse_types for $fmt");
        ok($sth->{clickhouse_effective_format}, "effective_format set for $fmt");
        ok($sth->{clickhouse_query_id}, "sth query_id set for $fmt");
    }
}

# Raw mode
{
    my $sth = $dbh->prepare("SELECT raw_out FORMAT CSV", { clickhouse_raw => 1 });
    $sth->execute;
    my $rows = $sth->fetchall_arrayref;
    like($rows->[0][0], qr/1,"hello"/, 'raw mode returns raw text');
}

# Empty result set
{
    $dbh->{clickhouse_format} = 'tsv';
    my $sth = $dbh->prepare("SELECT empty_set");
    $sth->execute;
    is_deeply($sth->fetchall_arrayref, [], 'empty result returns []');
    is_deeply($sth->{NAME}, ['x'], 'empty result still has NAME');
}

# DDL (no result set)
{
    my $rv = $dbh->do("CREATE TABLE t1 (id UInt32) ENGINE = Memory");
    ok(defined $rv, 'DDL do() succeeds');
}

# RowBinary fallback for Array(UInt8) -> JSON (TSV-unsafe nested type)
{
    $dbh->{clickhouse_format} = 'auto';
    $dbh->{clickhouse_streaming} = 0;
    my $sth = $dbh->prepare("SELECT arr_col");
    $sth->execute;
    my $rows = $sth->fetchall_arrayref;
    is_deeply($rows, [[[1, 2, 3]]], 'Array(UInt8) falls back from RowBinary to JSON');
    is($sth->{clickhouse_effective_format}, 'json', 'effective format after Array fallback is json');
}

# RowBinary fallback for DateTime('No/Such_Zone') -> TSV (SCRUM-288 end-to-end)
{
    $dbh->{clickhouse_format} = 'auto';
    $dbh->{clickhouse_streaming} = 0;
    my $sth = $dbh->prepare("SELECT bad_tz_col");
    $sth->execute;
    my $rows = $sth->fetchall_arrayref;
    is_deeply($rows, [['2026-07-01 06:00:00']], 'DateTime(No/Such_Zone) declines RowBinary and falls back to TSV');
    is($sth->{clickhouse_effective_format}, 'tsv', 'effective format after bad_tz fallback is tsv');
}

# 4. Client-side & server-side binds, re-execution, bind errors
{
    $dbh->{clickhouse_format} = 'tsv';
    $dbh->{clickhouse_bind_mode} = 'client';
    my $sth = $dbh->prepare("SELECT bind_echo WHERE x = ? AND y = ?");
    is($sth->{NUM_OF_PARAMS}, 2, 'NUM_OF_PARAMS is 2');
    $sth->bind_param(1, 42);
    $sth->bind_param(2, "O'Brien");
    $sth->execute;
    my ($r1) = $sth->fetchrow_array;
    like($r1, qr/x = 42 AND y = 'O'Brien'/, 'client-side bind quoted properly');
    $sth->execute(99, 'two');
    my ($r2) = $sth->fetchrow_array;
    like($r2, qr/x = 99 AND y = 'two'/, 'statement re-executed with new binds');

    $dbh->{RaiseError} = 0;
    $sth->{RaiseError} = 0;
    ok(!$sth->execute(1), 'wrong bind count fails');
    ok($sth->errstr, 'wrong bind count sets errstr');

    my $sth_unb = $dbh->prepare("SELECT bind_echo WHERE x = ?");
    ok(!$sth_unb->execute, 'unbound placeholder fails');
    $dbh->{RaiseError} = 1;

    $dbh->{clickhouse_bind_mode} = 'server';
    my $sth_s = $dbh->prepare("SELECT bind_echo WHERE x = ?");
    $sth_s->bind_param(1, 'srv_val');
    $sth_s->execute;
    my ($sql_s, $p1_s) = $sth_s->fetchrow_array;
    is($p1_s, 'srv_val', 'server-side param_p1 sent');
    $dbh->{clickhouse_bind_mode} = 'client';
}

# 5. Server errors and mid-stream exception (RaiseError on and off)
{
    $dbh->{RaiseError} = 1;
    eval { $dbh->selectrow_array("SELECT err_500") };
    like($@, qr/Code: 60/, 'HTTP 500 raises ClickHouse exception');
    is($dbh->{clickhouse_exception_name}, 'UNKNOWN_TABLE', 'exception name captured');

    $dbh->{RaiseError} = 0;
    my $sth_e = $dbh->prepare("SELECT err_500");
    ok(!$sth_e->execute, 'RaiseError=0 returns false on 500');
    is($sth_e->err, 60, 'sth->err is 60');

    $dbh->{clickhouse_streaming} = 1;
    $dbh->{clickhouse_format} = 'tsv';
    my $sth_m = $dbh->prepare("SELECT mid_stream_err");
    ok($sth_m->execute, 'mid-stream query starts with HTTP 200');
    my $first = $sth_m->fetchrow_arrayref;
    is_deeply($first, [1], 'first row before mid-stream exception fetched');
    my $second = $sth_m->fetchrow_arrayref;
    ok(!defined $second, 'mid-stream exception stops fetch');
    is($sth_m->err, 241, 'mid-stream exception code 241 captured');
    $dbh->{RaiseError} = 1;
}

$dbh->disconnect;
$srv->stop;
done_testing;

