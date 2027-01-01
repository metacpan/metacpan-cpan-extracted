use strict;
use warnings;
use Test::More;
use JSON::PP ();
use DBD::ClickHouse::Types;

# 1. _coerce_full across ClickHouse types and nested modes
{
    my $p = \&DBD::ClickHouse::Types::parse_type;
    my $cf = \&DBD::ClickHouse::Types::_coerce_full;

    is($cf->(undef, $p->('Nullable(String)'), {}), undef, '_coerce_full undef');
    is($cf->(1, $p->('Bool'), {}), 1, '_coerce_full Bool 1');
    is($cf->(0, $p->('Bool'), {}), 0, '_coerce_full Bool 0');
    is($cf->('true', $p->('Bool'), {}), 1, '_coerce_full Bool true');
    is($cf->('false', $p->('Bool'), {}), 0, '_coerce_full Bool false');
    is($cf->(JSON::PP::true, $p->('Bool'), {}), 1, '_coerce_full Bool JSON::PP::true');
    is($cf->(JSON::PP::false, $p->('Bool'), {}), 0, '_coerce_full Bool JSON::PP::false');

    is($cf->('42', $p->('Int32'), {}), 42, '_coerce_full Int32');
    is($cf->('-99999999999999999999999999', $p->('Int128'), {}), '-99999999999999999999999999', '_coerce_full Int128 kept as string');
    is($cf->('18446744073709551615', $p->('UInt64'), {}), '18446744073709551615', '_coerce_full UInt64 max');
    is($cf->('3.14', $p->('Float64'), {}), 3.14, '_coerce_full Float64');
    is($cf->('nan', $p->('Float64'), {}), 'NaN', '_coerce_full Float64 nan');
    is($cf->('inf', $p->('Float64'), {}), 'Inf', '_coerce_full Float64 inf');
    is($cf->('-inf', $p->('Float64'), {}), '-Inf', '_coerce_full Float64 -inf');
    is($cf->('12.3400', $p->('Decimal(10, 4)'), {}), '12.3400', '_coerce_full Decimal');

    is($cf->("abc\0\0", $p->('FixedString(5)'), {}), 'abc', '_coerce_full FixedString strips NULs');
    is($cf->("abc\0\0", $p->('FixedString(5)'), { keep_fixed_padding => 1 }), "abc\0\0", '_coerce_full FixedString keeps NULs');
    is($cf->("abc  ", $p->('FixedString(5)'), { chop_blanks => 1 }), 'abc', '_coerce_full FixedString chop_blanks');

    is($cf->('2026-12-31', $p->('Date'), {}), '2026-12-31', '_coerce_full Date');
    is($cf->('2026-12-31 12:00:00', $p->('DateTime'), {}), '2026-12-31 12:00:00', '_coerce_full DateTime');
    is($cf->('2026-12-31 12:00:00.123', $p->('DateTime64(3)'), {}), '2026-12-31 12:00:00.123', '_coerce_full DateTime64');
    is($cf->(undef, $p->('Nothing'), {}), undef, '_coerce_full Nothing');

    # Nested modes: perl, json, text
    my $arr_t = $p->('Array(UInt32)');
    is_deeply($cf->([1, '2', 3], $arr_t, { nested => 'perl' }), [1, 2, 3], 'Array perl mode');
    is($cf->([1, 2], $arr_t, { nested => 'json' }), '[1,2]', 'Array json mode');
    is($cf->('[1,2]', $arr_t, { nested => 'text' }), '[1,2]', 'Array text mode');

    my $map_t = $p->('Map(String, Int32)');
    is_deeply($cf->({ a => '1', b => '2' }, $map_t, { nested => 'perl' }), { a => 1, b => 2 }, 'Map perl mode');
    like($cf->({ a => 1 }, $map_t, { nested => 'json' }), qr/"a":1/, 'Map json mode');

    my $tup_t = $p->('Tuple(Int32, String)');
    is_deeply($cf->(['7', 'ok'], $tup_t, { nested => 'perl' }), [7, 'ok'], 'Tuple perl mode');
    is_deeply($cf->(['7', 'ok', 'extra'], $tup_t, { nested => 'perl' }), [7, 'ok', 'extra'], 'Tuple extra element preserved');
    is($cf->([7, 'ok'], $tup_t, { nested => 'json' }), '[7,"ok"]', 'Tuple json mode');
}

# 2. json_row and _json_typed
{
    my $p = \&DBD::ClickHouse::Types::parse_type;
    my @infos = map { $p->($_) } (
        'Nullable(Int32)', 'Bool', 'Float64', 'Array(Nullable(Int32))',
        'Map(String, Int32)', 'Tuple(Int32, String)', 'String', 'UInt64',
    );
    my $row = [
        undef, JSON::PP::true, '2.5', [1, undef, '3'],
        { k => '10' }, ['5', "caf\x{e9}", 'x'], "hi\x{2603}", '12345',
    ];
    my $json_str = DBD::ClickHouse::Types::json_row(
        [map { "c$_" } 0 .. $#infos],
        $row,
        \@infos,
    );
    my $dec = JSON::PP->new->utf8(0)->decode($json_str);
    is($dec->{c0}, undef, 'json_row null');
    ok($dec->{c1}, 'json_row bool true');
    is($dec->{c2}, 2.5, 'json_row float');
    is_deeply($dec->{c3}, [1, undef, 3], 'json_row array with null');
    is_deeply($dec->{c4}, { k => 10 }, 'json_row map');
    is_deeply($dec->{c5}, [5, "caf\x{e9}", 'x'], 'json_row tuple with unicode and extra');
    is($dec->{c6}, "hi\x{2603}", 'json_row unicode string');
    is($dec->{c7}, 12345, 'json_row uint64');

    my $bad_num = DBD::ClickHouse::Types::json_row(['n'], ['not_a_num'], [$p->('Int32')]);
    like($bad_num, qr/not_a_num/, 'json_row invalid numeric string does not crash');
}

# 3. infer_ch_type
{
    my $inf = \&DBD::ClickHouse::Types::infer_ch_type;
    is($inf->(undef), 'Nullable(String)', 'infer undef');
    is($inf->(JSON::PP::true), 'Bool', 'infer JSON::PP::true');
    is($inf->(JSON::PP::false), 'Bool', 'infer JSON::PP::false');
    is($inf->(42), 'Int64', 'infer integer');
    is($inf->(-100), 'Int64', 'infer negative integer');
    is($inf->(3.5), 'Float64', 'infer float');
    is($inf->('hello'), 'String', 'infer string');
    is($inf->([]), 'Array(String)', 'infer empty array');
    is($inf->([1, 2, 3]), 'Array(Int64)', 'infer int array');
    is($inf->([1, 'two']), 'Array(String)', 'infer mixed array');
    is($inf->({ a => 1 }), 'Map(String, String)', 'infer int hash');
    is($inf->({}), 'Map(String, String)', 'infer empty hash');
}

# 4. sqlstate_for & parse_type edge cases
{
    ok(DBD::ClickHouse::Types::sqlstate_for(62), 'sqlstate for syntax error 62');
    ok(DBD::ClickHouse::Types::sqlstate_for(60), 'sqlstate for unknown table 60');
    ok(DBD::ClickHouse::Types::sqlstate_for(516), 'sqlstate for auth 516');
    ok(DBD::ClickHouse::Types::sqlstate_for(159), 'sqlstate for timeout 159');
    ok(DBD::ClickHouse::Types::sqlstate_for(999999), 'sqlstate default for unknown code');
    ok(DBD::ClickHouse::Types::sqlstate_for(undef), 'sqlstate default for undef');

    my $lc = DBD::ClickHouse::Types::parse_type('LowCardinality(Nullable(FixedString(8)))');
    is($lc->{base}, 'FixedString', 'unwraps LowCardinality(Nullable(FixedString(8)))');
    ok($lc->{nullable}, 'nullable flag set');
    ok($lc->{low_cardinality}, 'low_cardinality flag set');
}

done_testing;

