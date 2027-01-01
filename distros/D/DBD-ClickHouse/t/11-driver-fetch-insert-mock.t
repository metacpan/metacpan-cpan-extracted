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

        if ($sql =~ /SELECT\s+n,\s*s\s+FROM\s+five/i) {
            if ($fmt =~ /RowBinary/i) {
                my $body = rb_hdr(['n', 's'], ['UInt32', 'String']);
                for my $i (1 .. 5) {
                    $body .= pack('L<', $i) . vs("row$i");
                }
                return {
                    status  => 200,
                    chunked => 1,
                    headers => { 'X-ClickHouse-Format' => 'RowBinaryWithNamesAndTypes' },
                    body    => $body,
                };
            }
            if ($fmt =~ /TabSeparated/i) {
                my $body = "n\ts\nUInt32\tString\n" . join('', map { "$_\trow$_\n" } 1 .. 5);
                return {
                    status  => 200,
                    chunked => 1,
                    headers => { 'X-ClickHouse-Format' => 'TabSeparatedWithNamesAndTypes' },
                    body    => $body,
                };
            }
            my $body = qq(["n","s"]\n["UInt32","String"]\n) . join('', map { qq([$_, "row$_"]\n) } 1 .. 5);
            return {
                status  => 200,
                chunked => 1,
                headers => { 'X-ClickHouse-Format' => 'JSONCompactEachRowWithNamesAndTypes' },
                body    => $body,
            };
        }
        if ($sql =~ /SELECT\s+raw_five/i) {
            return {
                status  => 200,
                chunked => 1,
                headers => { 'X-ClickHouse-Format' => 'TabSeparated' },
                body    => "a\nb\nc\n",
            };
        }
        if ($sql =~ /\AINSERT\s+INTO\s+\x60?items\x60?/i) {
            my $rows = scalar grep { length } split /\n/, $req->{body};
            return {
                status  => 200,
                headers => { 'X-ClickHouse-Summary' => qq({"written_rows":"$rows"}) },
                body    => '',
            };
        }
        if ($sql =~ /FROM\s+system\.tables/i) {
            if ($sql =~ /primary_key/i) {
                return {
                    status  => 200,
                    headers => { 'X-ClickHouse-Format' => 'JSONCompactEachRowWithNamesAndTypes' },
                    body    => qq(["database","name","primary_key"]\n["String","String","String"]\n["default","items","id"]\n),
                };
            }
            return {
                status  => 200,
                headers => { 'X-ClickHouse-Format' => 'JSONCompactEachRowWithNamesAndTypes' },
                body    => qq(["database","name","engine","comment"]\n["String","String","String","String"]\n["default","items","MergeTree",""]\n),
            };
        }
        if ($sql =~ /FROM\s+system\.columns/i) {
            if ($sql =~ /is_in_primary_key/i) {
                return {
                    status  => 200,
                    headers => { 'X-ClickHouse-Format' => 'JSONCompactEachRowWithNamesAndTypes' },
                    body    => qq(["database","table","name","position"]\n["String","String","String","UInt64"]\n["default","items","id",1]\n),
                };
            }
            return {
                status  => 200,
                headers => { 'X-ClickHouse-Format' => 'JSONCompactEachRowWithNamesAndTypes' },
                body    => qq(["database","table","name","type","default_kind","default_expression","comment","position"]\n["String","String","String","String","String","String","String","UInt64"]\n["default","items","id","UInt32","","","","1"]\n),
            };
        }
        if ($sql =~ /FROM\s+system\.databases/i) {
            return {
                status  => 200,
                headers => { 'X-ClickHouse-Format' => 'JSONCompactEachRowWithNamesAndTypes' },
                body    => qq(["name"]\n["String"]\n["default"]\n["analytics"]\n),
            };
        }
        if ($sql =~ /\ASELECT\s+1\z/i) {
            return {
                status  => 200,
                headers => { 'X-ClickHouse-Format' => 'JSONCompactEachRowWithNamesAndTypes' },
                body    => qq(["1"]\n["UInt8"]\n[1]\n),
            };
        }
        return undef;
    },
);

my $dbh = DBI->connect($srv->dsn, undef, undef, { RaiseError => 1, PrintError => 0 });
ok($dbh, 'connected');

# 1. clickhouse_fetch_batch across buffered/streamed and formats
for my $streaming (0, 1) {
    $dbh->{clickhouse_streaming} = $streaming;
    for my $fmt (qw(rowbinary tsv json)) {
        $dbh->{clickhouse_format} = $fmt;
        my $sth = $dbh->prepare("SELECT n, s FROM five");
        $sth->execute;
        my $b1 = $sth->clickhouse_fetch_batch(2);
        is(scalar @$b1, 2, "streaming=$streaming fmt=$fmt batch(2) got 2");
        my $single = $sth->fetchrow_arrayref;
        is($single->[0], 3, "streaming=$streaming fmt=$fmt mixed single fetch got row 3");
        my $b2 = $sth->clickhouse_fetch_batch(10);
        is(scalar @$b2, 2, "streaming=$streaming fmt=$fmt remaining batch got 2");
        my $b3 = $sth->clickhouse_fetch_batch(2);
        ok(!defined $b3, "streaming=$streaming fmt=$fmt EOF batch returns undef");
    }
}

# Raw batch + early finish + reuse connection
{
    $dbh->{clickhouse_streaming} = 1;
    my $sth = $dbh->prepare("SELECT raw_five", { clickhouse_raw => 1 });
    $sth->execute;
    my $b = $sth->clickhouse_fetch_batch(1);
    ok($b && @$b == 1, 'raw batch(1) returns 1 chunk');
    $sth->finish;
    ok($dbh->ping, 'ping succeeds after early finish');
}

# Batch limit 0 returns all remaining rows
{
    $dbh->{clickhouse_format} = 'tsv';
    $dbh->{clickhouse_streaming} = 0;
    my $sth = $dbh->prepare("SELECT n, s FROM five");
    $sth->execute;
    my $all = $sth->clickhouse_fetch_batch(0);
    is(scalar @$all, 5, 'batch(0) returns all 5 rows');
    $sth->finish;
}

# 2. Inserts: clickhouse_insert (arrayref, coderef, empty, tsv, legacy, chunked), execute_array, execute_for_fetch
{
    my $n1 = $dbh->clickhouse_insert('items', ['id', 'name'], [[1, 'a'], [2, "b\x{e9}"]]);
    is($n1, 2, 'clickhouse_insert TSV arrayref');

    my $n0 = $dbh->clickhouse_insert('items', ['id', 'name'], []);
    is($n0, '0E0', 'clickhouse_insert empty returns 0E0');

    my $idx = 0;
    my $n_cb = $dbh->clickhouse_insert('items', ['id', 'name'], sub {
        return undef if $idx >= 5;
        $idx++;
        return [$idx, "v$idx"];
    }, { insert_rows_per_request => 2 });
    is($n_cb, 5, 'clickhouse_insert coderef with rows_per_request=2 wrote 5');

    $dbh->{clickhouse_compression} = 1;
    $dbh->{clickhouse_insert_format} = 'legacy';
    my @big = map { [$_, 'x' x 80] } 1 .. 25;
    my $n_leg = $dbh->clickhouse_insert('items', ['id', 'name'], \@big);
    is($n_leg, 25, 'legacy JSONEachRow insert wrote 25 rows with gzip');
    $dbh->{clickhouse_insert_format} = 'tsv';
    $dbh->{clickhouse_compression} = 0;

    my $ins = $dbh->prepare("INSERT INTO items (id, name) VALUES (?, ?)");
    my $tuples = $ins->execute_array({}, [10, 20, 30], ['x', 'y', 'z']);
    is($tuples, 3, 'execute_array inserted 3 tuples');

    my @feed = ([100, 'p'], [101, 'q']);
    my $ins2 = $dbh->prepare("INSERT INTO items (id, name) VALUES (?, ?)");
    my ($t_cnt) = $ins2->execute_for_fetch(sub { shift @feed });
    is($t_cnt, 2, 'execute_for_fetch inserted 2 tuples');

    $dbh->{RaiseError} = 0;
    my @bad_feed = ([1]);
    my $ins3 = $dbh->prepare("INSERT INTO items (id, name) VALUES (?, ?)");
    my $rv = $ins3->execute_for_fetch(sub { shift @bad_feed });
    ok(!$rv, 'execute_for_fetch rejects wrong tuple width');
    $dbh->{RaiseError} = 1;
}

# 3. Connection lifecycle & transactions
{
    ok($dbh->ping, 'ping true while connected');
    ok($dbh->clickhouse_reset_connection, 'clickhouse_reset_connection succeeds');
    ok($dbh->ping, 'ping true after reset_connection');

    eval { $dbh->{AutoCommit} = 0 };
    like($@, qr/transactions/i, 'AutoCommit=0 croaks');
    eval { $dbh->begin_work };
    like($@, qr/transactions/i, 'begin_work unsupported');
    {
        my @w;
        local $SIG{__WARN__} = sub { push @w, @_ };
        $dbh->commit;
        $dbh->rollback;
        ok(scalar(@w) >= 2, 'commit and rollback warn when AutoCommit is on');
    }
}

# 4. Metadata methods & quoting
{
    $dbh->{clickhouse_format} = 'json';
    $dbh->{clickhouse_streaming} = 0;
    my $ti = $dbh->table_info('default', undef, 'items', 'TABLE');
    my $trows = $ti->fetchall_arrayref;
    is($trows->[0][2], 'items', 'table_info returns items');

    my $ci = $dbh->column_info('default', undef, 'items', '%');
    my $crows = $ci->fetchall_arrayref;
    is($crows->[0][3], 'id', 'column_info returns id');

    my $pk = $dbh->primary_key_info('default', undef, 'items');
    my $pkrows = $pk->fetchall_arrayref;
    is($pkrows->[0][3], 'id', 'primary_key_info returns id');

    my @ds = $dbh->data_sources;
    ok(scalar(@ds) >= 2, 'data_sources returns databases');
    like($ds[0], qr/\Adbi:ClickHouse:/, 'data_sources returns dbi:ClickHouse DSNs');

    is($dbh->get_info(17), 'ClickHouse', 'get_info SQL_DBMS_NAME');
    is($dbh->get_info(18), '25.8.1.1', 'get_info SQL_DBMS_VER');
    ok(ref($dbh->type_info_all) eq 'ARRAY', 'type_info_all returns arrayref');
    is($dbh->quote("a'b"), "'a\\'b'", 'quote escapes single quote');
    is($dbh->quote_identifier('my_db', 'my_tbl'), "\x60my_db\x60.\x60my_tbl\x60", 'quote_identifier');
}

ok($dbh->disconnect, 'disconnect succeeds');
ok(!$dbh->ping, 'ping false after disconnect');
$srv->stop;
done_testing;

