use strict; use warnings;
use Test::More;
use DBD::ClickHouse::Format;
use DBD::ClickHouse::Types;
my $F = 'DBD::ClickHouse::Format';
my @cases = ("plain", "tab\there", "nl\nhere", "cr\rhere", "back\\slash", "nul\0byte", "bs\bff\f", "quote'q", "", "\\N", "trail\\");
for my $v (@cases) {
    my $e = DBD::ClickHouse::Format::tsv_escape($v);
    unlike($e, qr/[\t\n\r\0]/, 'escaped has no raw control: ' . join('', map { sprintf '%02x', ord } split //, $v));
    is(DBD::ClickHouse::Format::tsv_unescape($e), $v, 'round trip: ' . join('', map { sprintf '%02x', ord } split //, $v));
}
is(DBD::ClickHouse::Format::tsv_escape(undef), '\\N', 'undef -> \N');
ok(!defined DBD::ClickHouse::Format::tsv_unescape('\\N'), '\N -> undef');
is(DBD::ClickHouse::Format::tsv_unescape("\\'"), "'", 'server-escaped quote');
is(DBD::ClickHouse::Format::tsv_unescape('a\\qb'), 'aqb', 'unknown escape keeps the character');
is_deeply(DBD::ClickHouse::Format::tsv_split("a\t\\N\t\tx\\ty"), ['a', undef, '', "x\ty"], 'tsv_split');
my $utf = "h\xc3\xa9llo";
my $r = DBD::ClickHouse::Format::tsv_split("$utf\t1");
is($r->[0], "h\x{e9}llo", 'UTF-8 decoded to characters');
ok(utf8::is_utf8($r->[0]), 'utf8 flag set');
$r = DBD::ClickHouse::Format::tsv_split("\xff\xfe\t1");
is($r->[0], "\xff\xfe", 'invalid UTF-8 kept as bytes');
is_deeply(DBD::ClickHouse::Format::tsv_split_lines(["1\ta", "2\t\\N", "", "3\t\\\\N"]),
    [[1, 'a'], [2, undef], [''], [3, '\\N']], 'tsv_split_lines incl. empty line and literal \\N');
is_deeply(DBD::ClickHouse::Format::tsv_split_lines([]), [], 'empty batch');

# Compiled decoder: split, lazy unescape, in-place numify
my $infos = [
    DBD::ClickHouse::Types::type_meta('UInt32')->{info},
    DBD::ClickHouse::Types::type_meta('String')->{info},
    DBD::ClickHouse::Types::type_meta('Nullable(Float64)')->{info},
    DBD::ClickHouse::Types::type_meta("DateTime('UTC')")->{info},
    DBD::ClickHouse::Types::type_meta('UInt64')->{info},
];
my $dec = DBD::ClickHouse::Format::tsv_decoder($infos, {});
ok($dec, 'tsv_decoder compiled');
my $max = [(0) x 5];
my $rows = $dec->([
    "1\thello\t2.5\t2026-11-28 06:00:00\t18446744073709551615",
    "2\ta\\tb\t\\N\t2026-11-28 06:00:00\t7",
    "3\t\t0\t2026-11-28 06:00:00\t0",
], $max);
is(scalar @$rows, 3, 'decoder row count');
is($rows->[0][0], 1, 'UInt32 numified');
is($rows->[0][1], 'hello', 'string');
is($rows->[0][2], 2.5, 'float');
is($rows->[0][4], '18446744073709551615', 'wide UInt64 stays a string');
is($rows->[1][1], "a\tb", 'unescaped tab');
ok(!defined $rows->[1][2], '\N is undef');
is($rows->[1][4], 7, 'short UInt64 numified');
is($rows->[2][1], '', 'empty string');
ok($max->[1] >= 5, 'max_length on strings');
is($rows->[0][3], '2026-11-28 06:00:00', 'DateTime stays a string');

done_testing;
