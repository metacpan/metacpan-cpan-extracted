use strict; use warnings;
use Test::More;
use_ok($_) for qw(DBD::ClickHouse DBD::ClickHouse::Types DBD::ClickHouse::Parser DBD::ClickHouse::HTTP DBD::ClickHouse::Format);
is($DBD::ClickHouse::VERSION, '0.11', 'driver version');
for my $p (qw(DBD::ClickHouse::dr DBD::ClickHouse::db DBD::ClickHouse::st DBD::ClickHouse::Types DBD::ClickHouse::Parser DBD::ClickHouse::HTTP DBD::ClickHouse::Format)) {
    no strict 'refs';
    is(${"${p}::VERSION"}, $DBD::ClickHouse::VERSION, "$p version matches");
}
like(DBD::ClickHouse::json_backend(), qr/\A(?:Cpanel::JSON::XS|JSON::XS|JSON::PP)\z/, 'json backend: ' . DBD::ClickHouse::json_backend());
require DBI;
my $drh = DBI->install_driver('ClickHouse');
ok($drh, 'driver installs');
is($drh->{Version}, '0.11', 'drh Version');
ok(DBD::ClickHouse::st->can('clickhouse_fetch_batch'), 'clickhouse_fetch_batch exists');
is(DBD::ClickHouse::format_name('tsv'), 'TabSeparatedWithNamesAndTypes', 'format_name tsv');
is(DBD::ClickHouse::format_name('rowbinary'), 'RowBinaryWithNamesAndTypes', 'format_name rowbinary');
is(DBD::ClickHouse::format_name(), 'JSONCompactEachRowWithNamesAndTypes', 'format_name default');
done_testing;
