use strict; use warnings;
use Test::More;
use lib 't/lib';
use CHTest qw(live_dbh);
my $dbh = live_dbh();
my $sql = q{SELECT toUInt64('18446744073709551615') AS u64, toInt64(-9000000000) AS i64,
  'tab\there back\\slash é' AS s, CAST(NULL AS Nullable(String)) AS n,
  toDateTime('2026-11-28 06:00:00', 'UTC') AS dt_utc, toDateTime('2026-07-01 01:00:00', 'America/Chicago') AS dt_chi,
  toDate('2026-11-28') AS d, toFloat32(1.5) AS f32, true AS b, toDecimal64(12.5, 2) AS dec,
  toUUID('61f0c404-5cb3-11e7-907b-a6006ad3dba0') AS uuid, toIPv4('10.1.2.3') AS ip,
  CAST('b' AS Enum8('a' = 1, 'b' = 2)) AS e, toFixedString('ab', 4) AS fs,
  toDateTime64('2026-11-28 06:00:00.123', 3, 'UTC') AS dt64, toLowCardinality('lc') AS lc};
my %got;
for my $fmt (qw(json tsv rowbinary)) {
    for my $stream (0, 1) {
        my $sth = $dbh->prepare($sql, { clickhouse_format => $fmt, clickhouse_streaming => $stream });
        $sth->execute;
        is($sth->{clickhouse_effective_format}, $fmt, "effective format $fmt/$stream");
        $sth->finish;
        my $row = $dbh->selectrow_arrayref($sql, { clickhouse_format => $fmt, clickhouse_streaming => $stream });
        $got{"$fmt/$stream"} = $row;
        is_deeply([@{ $dbh->selectcol_arrayref("SELECT 1", { clickhouse_format => $fmt }) }], [1], "selectcol $fmt");
    }
}
my $ref = $got{'json/0'};
is($ref->[0], '18446744073709551615', 'u64');
is($ref->[2], "tab\there back\\slash \x{e9}", 'string with tab, backslash, UTF-8');
ok(!defined $ref->[3], 'NULL');
is($ref->[4], '2026-11-28 06:00:00', 'DateTime UTC');
is($ref->[5], '2026-07-01 01:00:00', 'DateTime Chicago');
for my $k (sort keys %got) { is_deeply($got{$k}, $ref, "$k matches json/0") }

my $sth = $dbh->prepare($sql, { clickhouse_format => 'rowbinary', clickhouse_epoch_dates => 1 });
$sth->execute;
my $row = $sth->fetchrow_arrayref;
like($row->[4], qr/\A\d+\z/, 'epoch_dates gives seconds');
is($row->[4], 1795845600, 'epoch value');
like($row->[14], qr/\A\d+\.123\z/, 'epoch_dates DateTime64');
is($row->[6], '2026-11-28', 'Date unchanged by epoch_dates');
$sth->finish;

$sth = $dbh->prepare('SELECT 1 AS x FORMAT JSONCompactEachRowWithNamesAndTypes', { clickhouse_format => 'rowbinary' });
$sth->execute;
is($sth->{clickhouse_effective_format}, 'json', 'explicit FORMAT clause wins');
is_deeply($sth->fetchall_arrayref, [[1]], 'FORMAT clause rows');

for my $fmt (qw(tsv rowbinary)) {
    $sth = $dbh->prepare(q{SELECT [1, 2] AS a, map('k', 1) AS m, 'x' AS s}, { clickhouse_format => $fmt });
    $sth->execute;
    is($sth->{clickhouse_effective_format}, 'json', "complex types fall back to json from $fmt");
    is_deeply($sth->fetchall_arrayref, [[[1, 2], { k => 1 }, 'x']], 'complex values');
}
$sth = $dbh->prepare('SELECT toInt128(1) AS i, toString(2) AS s', { clickhouse_format => 'rowbinary' });
$sth->execute;
is($sth->{clickhouse_effective_format}, 'tsv', 'Int128 falls back from rowbinary to tsv');
is_deeply($sth->fetchall_arrayref, [['1', '2']], 'Int128 value');

is($dbh->{clickhouse_format}, 'auto', 'dbh format default');
$dbh->{clickhouse_format} = 'rowbinary';
is($dbh->{clickhouse_format}, 'rowbinary', 'dbh format set');
ok(!eval { $dbh->{clickhouse_format} = 'xml'; 1 }, 'invalid format refused');
$dbh->{clickhouse_format} = 'auto';
$sth = $dbh->prepare('SELECT 1');
$sth->execute;
is($sth->{clickhouse_effective_format}, 'rowbinary', 'auto means rowbinary');
$sth->finish;
my $d2 = live_dbh();
my $dsn = $ENV{DBD_CLICKHOUSE_TEST_DSN};
my ($u, $p) = CHTest::creds();
my $d3 = DBI->connect("$dsn;format=rowbinary;epoch_dates=1", $u, $p, { RaiseError => 1, PrintError => 0 });
is($d3->{clickhouse_format}, 'rowbinary', 'DSN format');
ok($d3->{clickhouse_epoch_dates}, 'DSN epoch_dates');
like($d3->selectrow_arrayref(q{SELECT toDateTime('2026-01-01 00:00:00', 'UTC')})->[0], qr/\A\d+\z/, 'DSN epoch applies');
is_deeply($dbh->selectall_arrayref('SELECT number FROM system.numbers LIMIT 0'), [], 'empty result');
ok(!eval { $dbh->selectall_arrayref('SELECT nosuchcol FROM system.one'); 1 }, 'server error raises');
like($dbh->errstr, qr/UNKNOWN_IDENTIFIER|Missing columns/, 'errstr has server text');
is($dbh->state, '42S22', 'SQLSTATE for unknown column');
done_testing;
