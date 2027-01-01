use strict;
use warnings;
use Test::More;
use lib 't/lib';
use CHTest;
use DBD::ClickHouse::HTTP;

if (!DBD::ClickHouse::HTTP::has_zstd()) {
    plan skip_all => 'IO::Compress::Zstd not installed';
}

my $dbh = CHTest::live_dbh(clickhouse_compression => 'zstd');
is($dbh->{clickhouse_compression}, 'zstd', 'live handle has zstd active');

my ($one) = $dbh->selectrow_array('SELECT 1');
is($one, 1, 'live SELECT 1 with zstd');

my $tbl = CHTest::scratch_table($dbh, 'id UInt32, label String');
my @rows = map { [$_, "zstd_row_$_"] } 1 .. 50;
my $n = $dbh->clickhouse_insert($tbl, ['id', 'label'], \@rows);
is($n, 50, 'live clickhouse_insert with zstd wrote 50 rows');

my $got = $dbh->selectall_arrayref("SELECT id, label FROM $tbl ORDER BY id");
is(scalar @$got, 50, 'live SELECT read back 50 rows with zstd');
is_deeply($got->[0], [1, 'zstd_row_1'], 'first row matches');
is_deeply($got->[-1], [50, 'zstd_row_50'], 'last row matches');

$dbh->disconnect;
done_testing;

