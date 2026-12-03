use strict; use warnings;
use Test::More;
use lib 't/lib';
use CHTest qw(live_dbh);
my $dbh = live_dbh();
my $N = 200_000;
my $q = "SELECT number AS n, toString(number) AS s, if(number % 7 = 0, NULL, number * 2) AS m FROM system.numbers LIMIT $N";
for my $fmt (qw(json tsv rowbinary)) {
    for my $stream (0, 1) {
        my $tag = "$fmt/" . ($stream ? 'stream' : 'buffered');
        my $sth = $dbh->prepare($q, { clickhouse_format => $fmt, clickhouse_streaming => $stream });
        $sth->execute;
        my ($n, $sum, $bad, $nulls) = (0, 0, 0, 0);
        while (my $r = $sth->fetchrow_arrayref) {
            $bad++ if $r->[0] != $n || $r->[1] ne "$n";
            if (defined $r->[2]) { $bad++ if $r->[2] != 2 * $n } else { $nulls++ }
            $n++;
        }
        is($n, $N, "$tag row count");
        is($bad, 0, "$tag values");
        is($nulls, int(($N - 1) / 7) + 1, "$tag NULLs");
        is($sth->rows, $N, "$tag rows()");
        ok(!$sth->{Active}, "$tag inactive at end");
    }
}
# finish mid-stream and reuse the connection
for my $fmt (qw(tsv rowbinary json)) {
    my $sth = $dbh->prepare("SELECT number FROM system.numbers LIMIT 5000000", { clickhouse_format => $fmt, clickhouse_streaming => 1 });
    $sth->execute;
    $sth->fetchrow_arrayref for 1 .. 10;
    $sth->finish;
    is($dbh->selectrow_arrayref('SELECT 42')->[0], 42, "$fmt: connection usable after finish mid-stream");
}
# mid-stream exception
for my $fmt (qw(tsv rowbinary json)) {
    my $sth = $dbh->prepare("SELECT number, throwIf(number = 150000) FROM system.numbers LIMIT 300000",
        { clickhouse_format => $fmt, clickhouse_streaming => 1, max_block_size => 1000 });
    my $n = 0;
    my $ok = eval { $sth->execute; $n++ while $sth->fetchrow_arrayref; 1 };
    ok(!$ok, "$fmt: mid-stream exception raised");
    like($@ . ($dbh->errstr // ''), qr/FUNCTION_THROW_IF_VALUE_IS_NON_ZERO|throwIf/, "$fmt: exception text");
    ok($n < 300000, "$fmt: stopped before the end ($n rows)");
    is($dbh->selectrow_arrayref('SELECT 7')->[0], 7, "$fmt: connection usable after exception");
}
# Exceptions that land right after the header must never look like an empty result
for my $fmt (qw(json tsv rowbinary)) {
    my ($silent, $raised) = (0, 0);
    for (1 .. 10) {
        my $sth = $dbh->prepare("SELECT number, throwIf(number = 150000) FROM system.numbers LIMIT 300000",
            { clickhouse_format => $fmt, clickhouse_streaming => 1, max_block_size => 1000 });
        my $ok = eval { $sth->execute; 1 while $sth->fetchrow_arrayref; 1 };
        $ok ? $silent++ : $raised++;
    }
    is($silent, 0, "$fmt: 10/10 early exceptions raised");
}
my $raw = $dbh->prepare("SELECT number, throwIf(number = 150000) FROM system.numbers LIMIT 300000 FORMAT TSV",
    { clickhouse_raw => 1, clickhouse_streaming => 1, max_block_size => 1000 });
ok(!eval { $raw->execute; 1 while $raw->fetchrow_arrayref; 1 }, 'raw stream exception raised');
# clickhouse_fetch_batch
for my $fmt (qw(tsv rowbinary json)) {
    for my $stream (0, 1) {
        my $sth = $dbh->prepare("SELECT number FROM system.numbers LIMIT 25001", { clickhouse_format => $fmt, clickhouse_streaming => $stream });
        $sth->execute;
        my ($rows, $batches, $last) = (0, 0, -1);
        my $order = 1;
        while (my $b = $sth->clickhouse_fetch_batch(10000)) {
            $batches++;
            $rows += @$b;
            for (@$b) { $order = 0 if $_->[0] != $last + 1; $last = $_->[0] }
            last if $batches > 10;
        }
        is($rows, 25001, "fetch_batch $fmt/$stream rows");
        ok($batches >= 3, "fetch_batch $fmt/$stream at least 3 batches");
        ok($order, "fetch_batch $fmt/$stream in order");
        ok(!defined $sth->clickhouse_fetch_batch(10), 'undef after the end');
    }
}
my $sth = $dbh->prepare("SELECT number FROM system.numbers LIMIT 30", { clickhouse_streaming => 1 });
$sth->execute;
my $b = $sth->clickhouse_fetch_batch(0);
is(scalar @$b, 30, 'fetch_batch(0) returns the next batch, at most all rows');
# fetchall variants
$sth = $dbh->prepare("SELECT number AS a, number + 1 AS b FROM system.numbers LIMIT 1000", { clickhouse_streaming => 1, clickhouse_format => 'rowbinary' });
$sth->execute;
$sth->fetchrow_arrayref for 1 .. 3;
my $rest = $sth->fetchall_arrayref;
is(scalar @$rest, 997, 'fetchall after partial fetch');
is($rest->[0][0], 3, 'fetchall continues');
$sth->execute;
my $sl = $sth->fetchall_arrayref({});
is_deeply($sl->[5], { a => 5, b => 6 }, 'hash slice');
$sth->execute;
$sl = $sth->fetchall_arrayref([1]);
is_deeply($sl->[2], [3], 'array slice');
$sth->execute;
$sl = $sth->fetchall_arrayref(undef, 10);
is(scalar @$sl, 10, 'max_rows');
$sth->finish;
my $h = $dbh->selectall_hashref("SELECT number AS id, toString(number) AS v FROM system.numbers LIMIT 5", 'id', { clickhouse_format => 'tsv' });
is($h->{3}{v}, '3', 'selectall_hashref');
# two-pass statement re-execution with bind values
$sth = $dbh->prepare('SELECT ? + 1, ?', { clickhouse_format => 'rowbinary' });
for my $i (1 .. 3) {
    $sth->execute($i, "v$i");
    is_deeply($sth->fetchrow_arrayref, [$i + 1, "v$i"], "re-execute $i");
}
$sth->finish;
done_testing;
