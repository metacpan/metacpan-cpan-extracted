use strict; use warnings;
use Test::More;
use lib 't/lib';
use CHTest qw(live_dbh scratch_table);
my $dbh = live_dbh();
my @tricky = ("plain", "tab\there", "nl\nline", "cr\rx", "back\\slash", "quote'q", "dq\"x", "\\N", "", "\x{e9}t\x{e9} \x{1F600}", "nul\0byte");
my $t = scratch_table($dbh, 'id UInt32, s String, n Nullable(String), a Array(String), m Map(String, UInt32), b Bool, u UInt64, d DateTime(\'UTC\'), f Float64');
my @rows = map { [$_, $tricky[$_ % @tricky], ($_ % 3 ? $tricky[$_ % @tricky] : undef), [$tricky[$_ % @tricky], 'x'], { k => $_ }, $_ % 2, '18446744073709551615', '2026-11-28 06:00:00', $_ / 4] } 0 .. 99;
my $n = $dbh->clickhouse_insert($t, [qw(id s n a m b u d f)], \@rows);
is($n, 100, 'insert count');
my $got = $dbh->selectall_arrayref("SELECT id, s, n, a, m, b, u, d, f FROM $t ORDER BY id", { clickhouse_format => 'json' });
is(scalar @$got, 100, 'rows read back');
my $bad = 0;
for my $i (0 .. 99) {
    my ($e, $g) = ($rows[$i], $got->[$i]);
    $bad++, diag("row $i s") if $g->[1] ne $e->[1];
    $bad++, diag("row $i n") if (defined $g->[2]) != (defined $e->[2]) || (defined $e->[2] && $g->[2] ne $e->[2]);
    $bad++, diag("row $i a") if "@{ $g->[3] }" ne "@{ $e->[3] }";
    $bad++, diag("row $i m") if $g->[4]{k} != $i;
    $bad++, diag("row $i b") if !!$g->[5] != !!$e->[5];
    $bad++, diag("row $i u") if $g->[6] ne $e->[6];
    $bad++, diag("row $i f") if $g->[8] != $e->[8];
}
is($bad, 0, 'tricky strings, NULL, Array, Map, Bool, UInt64 round trip');
for my $fmt (qw(tsv rowbinary)) {
    my $g2 = $dbh->selectall_arrayref("SELECT id, s, n FROM $t ORDER BY id", { clickhouse_format => $fmt });
    is_deeply($g2, [map { [@$_[0 .. 2]] } @$got], "read back via $fmt matches json");
}

# coderef, 250k rows, one streamed request
my $t2 = scratch_table($dbh, 'id UInt64, s String, v Float64');
my $i = 0;
$n = $dbh->clickhouse_insert($t2, [qw(id s v)], sub { return if $i >= 250_000; my $r = [$i, "s$i", $i * 0.5]; $i++; return $r });
is($n, 250_000, 'coderef insert count');
my $agg = $dbh->selectrow_arrayref("SELECT count(), sum(id), uniqExact(s), sum(v) FROM $t2");
is_deeply([@$agg[0, 1, 2]], [250000, 31249875000, 250000], 'coderef rows landed');
is($agg->[3], 15624937500, 'float sum');

# hashref rows
my $t3 = scratch_table($dbh, 'a UInt8, b String DEFAULT \'dflt\', c Nullable(UInt8)');
$n = $dbh->clickhouse_insert($t3, [], [{ a => 1, b => 'x', c => 3 }, { a => 2, b => 'y', c => undef }]);
is($n, 2, 'hashref rows');
is_deeply($dbh->selectall_arrayref("SELECT a, b, c FROM $t3 ORDER BY a"), [[1, 'x', 3], [2, 'y', undef]], 'hashref values');

# rows_per_request splits into several inserts
my $t4 = scratch_table($dbh, 'id UInt32');
$n = $dbh->clickhouse_insert($t4, ['id'], [map { [$_] } 1 .. 1000], { clickhouse_insert_rows_per_request => 300, clickhouse_insert_chunk => 50 });
is($n, 1000, 'rows_per_request count');
is($dbh->selectrow_arrayref("SELECT count(), sum(id) FROM $t4")->[1], 500500, 'rows_per_request sum');
# legacy JSONEachRow path
$n = $dbh->clickhouse_insert($t4, ['id'], [map { [$_] } 1 .. 10], { clickhouse_insert_format => 'legacy' });
is($n, 10, 'legacy insert');
is($dbh->selectrow_arrayref("SELECT count() FROM $t4")->[0], 1010, 'legacy rows landed');
$dbh->{clickhouse_insert_format} = 'legacy';
is($dbh->{clickhouse_insert_format}, 'legacy', 'dbh insert_format');
$dbh->{clickhouse_insert_format} = 'tsv';
ok(!eval { $dbh->{clickhouse_insert_format} = 'xml'; 1 }, 'bad insert_format refused');

# errors
ok(!eval { $dbh->clickhouse_insert($t4, ['nosuch'], [[1]]); 1 }, 'bad column raises');
ok(!eval { $dbh->clickhouse_insert($t4, ['id'], [['notanumber']]); 1 }, 'bad value raises');
is($dbh->selectrow_arrayref("SELECT count() FROM $t4")->[0], 1010, 'failed insert committed nothing (single block)');
my $k = 0;
ok(!eval { $dbh->clickhouse_insert($t4, ['id'], sub { die "producer failed\n" if ++$k > 5; [$k] }); 1 }, 'die in producer propagates');
like($@, qr/producer failed/, 'producer error text');
is($dbh->selectrow_arrayref("SELECT count() FROM $t4")->[0], 1010, 'aborted streamed insert committed nothing');
is($dbh->clickhouse_insert($t4, ['id'], []), '0E0', 'empty insert');
ok(!eval { $dbh->clickhouse_insert($t4, 'id', [[1]]); 1 }, 'columns must be an array');

# execute_array and plain do with placeholders
my $t5 = scratch_table($dbh, 'id UInt32, s String, n Nullable(Float64)');
my $sth = $dbh->prepare("INSERT INTO $t5 (id, s, n) VALUES (?, ?, ?)");
my @tuple_status;
my $cnt = $sth->execute_array({ ArrayTupleStatus => \@tuple_status }, [1 .. 500], [map { "s\t$_" } 1 .. 500], [map { $_ % 2 ? undef : $_ / 2 } 1 .. 500]);
is($cnt, 500, 'execute_array count');
is_deeply($dbh->selectrow_arrayref("SELECT count(), countIf(n IS NULL), max(s) FROM $t5"), [500, 250, "s\t99"], 'execute_array values');
my $big = 0;
is($sth->execute_for_fetch(sub { $big < 150_000 ? [ 10_000 + $big++, 'b', undef ] : undef }), 150_000, 'execute_for_fetch streams 150k tuples');
is($dbh->selectrow_arrayref("SELECT count() FROM $t5 WHERE s = 'b'")->[0], 150_000, '150k tuples landed');
{
    local $sth->{RaiseError} = 0;
    my $j = 0;
    ok(!$sth->execute_for_fetch(sub { $j++ < 3 ? [1, 'x'] : undef }), 'wrong tuple width fails');
    like($sth->errstr, qr/values for 3 placeholders/, 'tuple width message');
}
ok($dbh->do("INSERT INTO $t5 (id, s, n) VALUES (?, ?, ?)", undef, 9999, "it's", 1.5), 'do with binds');
is($dbh->selectrow_arrayref("SELECT s FROM $t5 WHERE id = 9999")->[0], "it's", 'do value');
$sth = $dbh->prepare("INSERT INTO $t5 (id, s, n) VALUES (?, concat(?, 'x'), ?)");
is($sth->execute_array({}, [1, 2], ['a', 'b'], [undef, 1]), 2, 'execute_array with expressions (VALUES path)');
done_testing;
