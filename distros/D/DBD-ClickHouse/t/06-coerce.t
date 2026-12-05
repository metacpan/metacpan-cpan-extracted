use strict; use warnings;
use Test::More;
use B ();
use DBD::ClickHouse::Types;
sub infos { [ map { DBD::ClickHouse::Types::type_meta($_)->{info} } @_ ] }
sub is_num { my $f = B::svref_2object(\$_[0])->FLAGS; return ($f & (B::SVf_IOK | B::SVf_NOK)) ? 1 : 0 }

# The 0.02 regression: a UInt64 column must not knock the row off the compiled path.
my $inf = infos('UInt32', 'UInt64', 'Int64', 'String', "DateTime('UTC')", 'Float64', 'LowCardinality(String)', 'Bool');
my $rows = DBD::ClickHouse::Types::coerce_rows([['1', '18446744073709551615', '-9000000000', 'x', '2026-11-28 06:00:00', '2.5', 'lc', 'true']], $inf, {});
ok($inf->[0]{_row_ran}, 'compiled row program ran with UInt64/Int64/Bool columns');
ok(ref $inf->[0]{_rowcode} eq 'CODE', 'row program cached');
is_deeply($rows->[0], [1, '18446744073709551615', -9000000000, 'x', '2026-11-28 06:00:00', 2.5, 'lc', 1], 'values');
# On a perl without 64-bit integers, -9000000000 does not fit a native IV,
# so the driver keeps it as an exact decimal string.
use Config ();
my $IV64 = ($Config::Config{ivsize} || 4) >= 8;
if ($IV64) {
    ok(is_num($rows->[0][2]), 'Int64 is a Perl number');
}
else {
    ok(!ref $rows->[0][2] && $rows->[0][2] eq '-9000000000', 'Int64 beyond the native IV is an exact string');
}
ok(is_num($rows->[0][0]), 'UInt32 is a Perl number');

# JSON-style inputs: booleans as refs, wide ints as JSON strings
my $true = bless(do { \(my $x = 1) }, 'JSON::PP::Boolean');
$rows = DBD::ClickHouse::Types::coerce_rows([['1', '123', '-1', 'y', 'd', 1, 'z', $true]], $inf, {});
is($rows->[0][7], 1, 'boolean ref');
is($rows->[0][1], 123, 'short UInt64 numified');

# Nullable variants
my $ninf = infos('Nullable(UInt64)', 'Nullable(String)', 'Nullable(Float32)', 'Nullable(Bool)', 'LowCardinality(Nullable(String))');
$rows = DBD::ClickHouse::Types::coerce_rows([[undef, undef, undef, undef, undef], ['5', 's', '1.5', 'false', 'q']], $ninf, {});
is_deeply($rows, [[undef, undef, undef, undef, undef], [5, 's', 1.5, 0, 'q']], 'nullable fast path');
ok($ninf->[0]{_row_ran}, 'nullable kinds compiled');

# Full decoder fallbacks
my $dinf = infos('Decimal(10, 3)', 'FixedString(4)', 'Int128', "Enum8('a' = 1)", 'UUID', 'Date', 'Float32');
$rows = DBD::ClickHouse::Types::coerce_rows([['1.5', "ab\0\0", '170141183460469231731687303715884105727', 'a', 'u', '2026-01-01', '0.1']], $dinf, {});
is($rows->[0][0], '1.500', 'decimal padded to scale');
is($rows->[0][1], 'ab', 'FixedString trailing NULs stripped');
is($rows->[0][2], '170141183460469231731687303715884105727', 'Int128 stays a string');
is($rows->[0][6], unpack('f', pack('f', 0.1)), 'Float32 snapped');
$rows = DBD::ClickHouse::Types::coerce_rows([["ab\0\0"]], infos('FixedString(4)'), { keep_fixed_padding => 1 });
is($rows->[0][0], "ab\0\0", 'keep_fixed_padding');
$rows = DBD::ClickHouse::Types::coerce_rows([['ab  ']], infos('String'), { chop_blanks => 1 });
is($rows->[0][0], 'ab', 'ChopBlanks');

# Max length tracking
my $minf = infos('String', 'UInt8');
my @max = (0, 0);
DBD::ClickHouse::Types::coerce_rows([['abcd', '1'], ['ab', '2']], $minf, {}, \@max);
is($max[0], 4, 'max length of strings');

# Type metadata
my $m = DBD::ClickHouse::Types::type_meta('Nullable(Decimal(12, 4))');
is($m->{precision}, 12, 'decimal precision');
is($m->{scale}, 4, 'decimal scale');
ok($m->{nullable}, 'nullable');
is(DBD::ClickHouse::Types::type_meta('UInt64')->{precision}, 20, 'UInt64 precision');
is(DBD::ClickHouse::Types::type_meta("DateTime64(6, 'UTC')")->{scale}, 6, 'DateTime64 scale');
ok(DBD::ClickHouse::Types::type_meta('Array(String)')->{complex}, 'Array is complex');
is(DBD::ClickHouse::Types::type_meta("Enum8('ab' = 1, 'abcd' = 2)")->{precision}, 4, 'enum width');
is_deeply(DBD::ClickHouse::Types::coerce('[1]', 'String'), '[1]', 'coerce scalar');
is(DBD::ClickHouse::Types::coerce(undef, 'String'), undef, 'coerce undef');
is_deeply(DBD::ClickHouse::Types::coerce([1, '2'], 'Array(UInt8)'), [1, 2], 'coerce array');
is_deeply(DBD::ClickHouse::Types::coerce({ a => '1' }, 'Map(String, UInt8)'), { a => 1 }, 'coerce map');
is_deeply(DBD::ClickHouse::Types::coerce([1, 'x'], 'Tuple(UInt8, String)'), [1, 'x'], 'coerce tuple');
like(DBD::ClickHouse::Types::coerce([1, 2], 'Array(UInt8)', { nested => 'json' }), qr/\A\[1,2\]\z/, 'nested json');
ok(DBD::ClickHouse::Types::coerce('nan', 'Float64') != DBD::ClickHouse::Types::coerce('nan', 'Float64'), 'nan');
is(DBD::ClickHouse::Types::integer_perl('18446744073709551616'), undef, 'integer_perl overflow');
done_testing;
