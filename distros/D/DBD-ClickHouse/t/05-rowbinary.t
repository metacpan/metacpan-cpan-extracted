use strict; use warnings;
use Test::More;
use DBD::ClickHouse::Format;
my $F = 'DBD::ClickHouse::Format';
sub vs { my ($s) = @_; return DBD::ClickHouse::Format::write_varint(length $s) . $s }
sub header { my ($names, $types) = @_; return DBD::ClickHouse::Format::write_varint(scalar @$names) . join('', map { vs($_) } @$names, @$types) }

# Header
my $h = header(['a', 'b'], ['UInt8', 'String']);
my ($hdr, $pos) = DBD::ClickHouse::Format::rowbinary_header(\$h, 0, length $h);
is_deeply($hdr, { names => ['a', 'b'], types => ['UInt8', 'String'] }, 'header parsed');
is($pos, length $h, 'header end');
ok(!DBD::ClickHouse::Format::rowbinary_header(\$h, 0, length($h) - 1), 'partial header returns empty');
my @rv = DBD::ClickHouse::Format::read_varint(\"\xac\x02", 0, 2);
is_deeply(\@rv, [300, 2], 'read_varint 300');

our $QUAD = $DBD::ClickHouse::Format::HAS_QUAD;
# POSIX TZ rule for US Central time: gives Chicago's offsets (CST -6, CDT -5)
# without needing a zoneinfo file, so these checks also run on hosts that
# have no tzdata. America/Chicago itself is tested separately below.
my $CHTZ = 'CST6CDT,M3.2.0,M11.1.0';
sub pack_q { my ($t, $v) = @_; return $QUAD ? pack($t, $v) : "\0" x 8 }

# Does this host really apply the rule? (No on Windows, which has no tzset,
# and on Haiku, whose libc ignores POSIX TZ rules and returns UTC.)
my $RULE_OK = DBD::ClickHouse::Format::tz_usable($CHTZ) ? 1 : 0;
my $WHY = !$QUAD ? 'perl has no 64-bit pack/unpack (q/Q)'
    : !$RULE_OK ? 'this host cannot apply POSIX TZ rules (no tzset, or libc ignores them)' : '';
SKIP: {
    skip "$WHY; RowBinary falls back to TSV for these types", 8 if $WHY;
# All scalar types, non-null fast path
my @types = ('Int8', 'UInt8', 'Int16', 'UInt16', 'Int32', 'UInt32', 'Int64', 'UInt64', 'Float32', 'Float64',
    'Bool', 'String', 'FixedString(4)', 'Date', 'Date32', "DateTime('UTC')", "DateTime64(3, 'UTC')",
    'UUID', 'IPv4', "Enum8('a' = 1, 'b' = 2)", 'Decimal(9, 2)', 'Decimal64(4)', 'LowCardinality(String)',
    qq{DateTime('$CHTZ')});
my $row = pack('c', -5) . pack('C', 250) . pack('s<', -300) . pack('S<', 60000) . pack('l<', -70000)
    . pack('L<', 4000000000) . pack_q('q<', -9000000000) . pack_q('Q<', '18446744073709551615')
    . pack('f<', 1.5) . pack('d<', 2.25) . pack('C', 1) . vs("h\xc3\xa9") . "ab\0\0"
    . pack('S<', 20785) . pack('l<', -1) . pack('L<', 1795867200) . pack_q('q<', 1795867200123)
    . reverse(pack('H*', '61f0c4045cb311e7')) . reverse(pack('H*', '907ba6006ad3dba0'))
    . pack('L<', 0x0A010203) . pack('c', 2) . pack('l<', -1250) . pack_q('q<', 123456789) . vs('lc')
    . pack('L<', 1782885600);
my $body = header([map { "c$_" } 0 .. $#types], \@types) . $row x 3;
my ($hd, $p0) = DBD::ClickHouse::Format::rowbinary_header(\$body, 0, length $body);
my $dec = DBD::ClickHouse::Format::rowbinary_decoder($hd->{types}, { server_tz => 'UTC' });
ok($dec, 'decoder compiled');
my ($rows, $np) = $dec->(\$body, $p0, length $body, 1e9, 1);
is(scalar @$rows, 3, 'three rows');
is($np, length $body, 'consumed body');
is_deeply($rows->[0], [-5, 250, -300, 60000, -70000, 4000000000, -9000000000, '18446744073709551615', 1.5, 2.25,
    1, "h\x{e9}", 'ab', '2026-11-28', '1969-12-31', '2026-11-28 12:00:00', '2026-11-28 12:00:00.123',
    '61f0c404-5cb3-11e7-907b-a6006ad3dba0', '10.1.2.3', 'b', '-12.50', '12345.6789', 'lc', '2026-07-01 01:00:00'], 'values match the text formats');

# epoch_dates and padding
my $dec2 = DBD::ClickHouse::Format::rowbinary_decoder($hd->{types}, { epoch_dates => 1, keep_fixed_padding => 1 });
my ($r2) = $dec2->(\$body, $p0, length $body, 1, 1);
is($r2->[0][15], 1795867200, 'epoch_dates DateTime');
is($r2->[0][16], '1795867200.123', 'epoch_dates DateTime64');
is($r2->[0][12], "ab\0\0", 'keep_fixed_padding');
is($r2->[0][13], '2026-11-28', 'Date stays a string with epoch_dates');
is(scalar @{ ($dec2->(\$body, $p0, length $body, 2, 1))[0] }, 2, 'row limit honoured');
}

# Every split point: rows only come back when complete
my $small = header(['s', 'n'], ['String', 'UInt32']) . join '', map { vs("row$_") . pack('L<', $_) } 1 .. 5;
my ($sh, $sp) = DBD::ClickHouse::Format::rowbinary_header(\$small, 0, length $small);
my $sd = DBD::ClickHouse::Format::rowbinary_decoder($sh->{types}, {});
my $ok = 1;
for my $cut ($sp .. length $small) {
    my ($got, $at) = $sd->(\$small, $sp, $cut, 1e9, 0);
    my ($rest) = $sd->(\$small, $at, length $small, 1e9, 1);
    my @all = (@$got, @$rest);
    $ok = 0 unless @all == 5 && $all[4][0] eq 'row5' && $all[4][1] == 5 && $all[0][1] == 1;
}
ok($ok, 'decoding split at every byte offset gives the same 5 rows');

# Nullable and long strings take the general path
my $long = 'x' x 300;
my $nb = header(['a', 'b', 'c'], ['Nullable(String)', 'Nullable(UInt16)', 'LowCardinality(Nullable(String))'])
    . "\1" . "\0" . pack('S<', 7) . "\0" . vs('lc')
    . "\0" . vs($long) . "\1" . "\1";
my ($nh, $npos) = DBD::ClickHouse::Format::rowbinary_header(\$nb, 0, length $nb);
my $nd = DBD::ClickHouse::Format::rowbinary_decoder($nh->{types}, {});
my ($nr, $nend) = $nd->(\$nb, $npos, length $nb, 1e9, 1);
is_deeply($nr, [[undef, 7, 'lc'], [$long, undef, undef]], 'Nullable and 300-byte string');
my $lb = header(['s'], ['String']) . vs($long) . vs('short');
my ($lh, $lp) = DBD::ClickHouse::Format::rowbinary_header(\$lb, 0, length $lb);
my ($lr) = DBD::ClickHouse::Format::rowbinary_decoder($lh->{types}, {})->(\$lb, $lp, length $lb, 1e9, 1);
is_deeply($lr, [[$long], ['short']], 'long string on the fast path falls back for that row');
my @max = (0);
my ($mr) = DBD::ClickHouse::Format::rowbinary_decoder($lh->{types}, {})->(\$lb, $lp, length $lb, 1e9, 1, \@max);
is($max[0], 300, 'max_length tracked');

# Unsupported types
for my $t ('Array(UInt8)', 'Map(String, UInt8)', 'Tuple(UInt8)', 'Int128', 'UInt256', 'Decimal(38, 2)', 'IPv6', 'Nothing') {
    ok(!DBD::ClickHouse::Format::rowbinary_decoder([$t], {}), "unsupported: $t");
}

# Formatting helpers
is(DBD::ClickHouse::Format::format_decimal_int(5, 3), '0.005', 'decimal pad');
is(DBD::ClickHouse::Format::format_decimal_int(-5, 3), '-0.005', 'negative decimal');
is(DBD::ClickHouse::Format::format_decimal_int(12, 0), '12', 'scale 0');
SKIP: {
    skip 'this host cannot apply POSIX TZ rules (no tzset, or libc ignores them)', 2 unless $RULE_OK;
    is(DBD::ClickHouse::Format::format_datetime(1795867200, $CHTZ), '2026-11-28 06:00:00', 'Central winter (POSIX TZ rule)');
    is(DBD::ClickHouse::Format::format_datetime(1782885600, $CHTZ), '2026-07-01 01:00:00', 'Central summer, CDT (POSIX TZ rule)');
}
SKIP: {
    skip 'America/Chicago zoneinfo is not available on this host', 2
        unless DBD::ClickHouse::Format::tz_usable('America/Chicago');
    is(DBD::ClickHouse::Format::format_datetime(1795867200, 'America/Chicago'), '2026-11-28 06:00:00', 'Chicago winter');
    is(DBD::ClickHouse::Format::format_datetime(1782885600, 'America/Chicago'), '2026-07-01 01:00:00', 'Chicago summer (CDT)');
}

# Zones and 64-bit types this host cannot decode make the RowBinary decoder
# decline, so the statement is re-run as TSV.
{
    # Unknown zone name: the C library treats it as UTC, so the clock does
    # not move and the zone is not usable. UTC always is.
    no warnings 'once';
    local %DBD::ClickHouse::Format::TZ_OK;
    ok(!DBD::ClickHouse::Format::tz_usable('No/Such_Zone'), 'unknown named zone is not usable');
    ok(DBD::ClickHouse::Format::tz_usable('UTC'), 'UTC is usable');
    ok(!DBD::ClickHouse::Format::rowbinary_decoder(["DateTime('No/Such_Zone')"], {}),
        'unknown named zone declines RowBinary');
  SKIP: {
        skip 'this host cannot apply POSIX TZ rules', 2 unless $RULE_OK;
        ok(DBD::ClickHouse::Format::tz_usable($CHTZ), 'POSIX TZ rule is usable where libc applies it');
        ok(DBD::ClickHouse::Format::rowbinary_decoder(["DateTime('$CHTZ')"], {}),
            'POSIX TZ rule keeps RowBinary where libc applies it');
    }
}
{
    # Simulated libc that ignores TZ (Haiku, Windows): every zone acts as UTC,
    # so no zone is usable, including POSIX TZ rules and named zones.
    no warnings 'once';
    local $DBD::ClickHouse::Format::IGNORE_ZONES = 1;
    local %DBD::ClickHouse::Format::TZ_OK;
    local %DBD::ClickHouse::Format::OFFSET;
    ok(!DBD::ClickHouse::Format::tz_usable($CHTZ), 'libc ignores TZ: POSIX TZ rule is not usable');
    ok(!DBD::ClickHouse::Format::tz_usable('America/Chicago'), 'libc ignores TZ: America/Chicago is not usable');
    ok(!DBD::ClickHouse::Format::rowbinary_decoder(["DateTime('$CHTZ')"], {}),
        'libc ignores TZ: POSIX TZ rule declines RowBinary');
    ok(!DBD::ClickHouse::Format::rowbinary_decoder(["DateTime64(3, '$CHTZ')"], {}),
        'libc ignores TZ: DateTime64 in a POSIX TZ rule declines RowBinary');
    ok(DBD::ClickHouse::Format::rowbinary_decoder(["DateTime('$CHTZ')"], { epoch_dates => 1 }),
        'libc ignores TZ: epoch_dates still uses RowBinary');
    ok(DBD::ClickHouse::Format::rowbinary_decoder(["DateTime('UTC')"], {}),
        'libc ignores TZ: UTC still uses RowBinary');
}
ok(!DBD::ClickHouse::Format::rowbinary_decoder(["DateTime('No/Such_Zone')"], {}),
    'unknown zone: RowBinary decoder declines');
ok(DBD::ClickHouse::Format::rowbinary_decoder(["DateTime('No/Such_Zone')"], { epoch_dates => 1 }),
    'unknown zone with epoch_dates: RowBinary decoder is fine');
ok(DBD::ClickHouse::Format::rowbinary_decoder(["DateTime('UTC')"], {}), 'UTC zone: decoder built');
is(!!DBD::ClickHouse::Format::rowbinary_decoder(["DateTime('$CHTZ')"], {}), !!$RULE_OK,
    'POSIX TZ rule: decoder built only when the host can apply the rule');
{
    local $DBD::ClickHouse::Format::HAS_TZSET = 0;
    no warnings 'once';
    local %DBD::ClickHouse::Format::TZ_OK;
    ok(!DBD::ClickHouse::Format::tz_usable($CHTZ), 'no tzset (Windows): POSIX TZ rule is not usable');
    ok(!DBD::ClickHouse::Format::rowbinary_decoder(["DateTime('America/Chicago')"], {}),
        'no tzset (Windows): non-UTC DateTime declines RowBinary');
    ok(DBD::ClickHouse::Format::rowbinary_decoder(["DateTime('UTC')"], {}),
        'no tzset (Windows): UTC DateTime still uses RowBinary');
}
{
    local $DBD::ClickHouse::Format::HAS_QUAD = 0;
    ok(!DBD::ClickHouse::Format::rowbinary_decoder(['Int64'], {}), 'no 64-bit pack: Int64 declines RowBinary');
    ok(!DBD::ClickHouse::Format::rowbinary_decoder(['UInt64'], {}), 'no 64-bit pack: UInt64 declines RowBinary');
    ok(DBD::ClickHouse::Format::rowbinary_decoder(['Int32'], {}), 'no 64-bit pack: Int32 still uses RowBinary');
}
is(DBD::ClickHouse::Format::format_datetime(0, undef), '1970-01-01 00:00:00', 'no zone is UTC');
is(DBD::ClickHouse::Format::format_datetime64(-1, 3, 'UTC', 0), '1969-12-31 23:59:59.999', 'negative DateTime64');
is(DBD::ClickHouse::Format::format_date(0), '1970-01-01', 'format_date');
ok(!exists $ENV{TZ} || defined $ENV{TZ}, 'TZ restored');
{
    # Simulated Android/Bionic libc: unrecognized TZ values (including POSIX
    # TZ rules) fall back to the device's non-UTC system timezone (Pacific:
    # -28800 winter, -25200 summer) instead of UTC.
    no warnings 'once';
    local $DBD::ClickHouse::Format::TZ_TEST_FALLBACK = {
        fallback => [-28800, -25200],
        zones    => {
            'America/Chicago'     => [-21600, -18000],
            'Asia/Tokyo'          => [32400, 32400],
            'America/Los_Angeles' => [-28800, -25200],
            'America/Phoenix'     => [-28800, -28800],
            'Africa/Abidjan'      => [0, 0],
        },
    };
    local %DBD::ClickHouse::Format::TZ_OK;
    local %DBD::ClickHouse::Format::OFFSET;

    ok(!DBD::ClickHouse::Format::tz_usable('No/Such_Zone'),
        'non-UTC fallback: No/Such_Zone is not usable');
    ok(!DBD::ClickHouse::Format::rowbinary_decoder(["DateTime('No/Such_Zone')"], {}),
        'non-UTC fallback: DateTime(No/Such_Zone) declines RowBinary');

    ok(!DBD::ClickHouse::Format::tz_usable($CHTZ),
        'non-UTC fallback: unsupported POSIX TZ rule is not usable');
    ok(!DBD::ClickHouse::Format::rowbinary_decoder(["DateTime('$CHTZ')"], {}),
        'non-UTC fallback: DateTime with unsupported POSIX TZ rule declines RowBinary');
    ok(!DBD::ClickHouse::Format::rowbinary_decoder(["DateTime64(3, '$CHTZ')"], {}),
        'non-UTC fallback: DateTime64 with unsupported POSIX TZ rule declines RowBinary');
    ok(!DBD::ClickHouse::Format::rowbinary_decoder(['DateTime'], { server_tz => $CHTZ }),
        'non-UTC fallback: server_tz with unsupported POSIX TZ rule declines RowBinary');

    ok(DBD::ClickHouse::Format::tz_usable('America/Chicago'),
        'non-UTC fallback: recognized America/Chicago is usable');
    ok(DBD::ClickHouse::Format::tz_usable('Asia/Tokyo'),
        'non-UTC fallback: recognized Asia/Tokyo is usable');
    my $chi_dec = DBD::ClickHouse::Format::rowbinary_decoder(["DateTime('America/Chicago')"], {});
    ok($chi_dec, 'non-UTC fallback: America/Chicago builds RowBinary decoder');
    my $chi_row = pack('L<', 1782885600);
    my ($chi_rows) = $chi_dec->(\$chi_row, 0, length($chi_row), 10, 1);
    is($chi_rows->[0][0], '2026-07-01 01:00:00', 'non-UTC fallback: America/Chicago decodes summer time');

    ok(!DBD::ClickHouse::Format::tz_usable('America/Los_Angeles'),
        'non-UTC fallback: zone matching fallback pair declines safely');
    ok(DBD::ClickHouse::Format::tz_usable('America/Phoenix'),
        'non-UTC fallback: zone matching only one seasonal offset remains usable');
    ok(!DBD::ClickHouse::Format::tz_usable('Africa/Abidjan'),
        'non-UTC fallback: (0,0) zone still declines');

    ok(DBD::ClickHouse::Format::rowbinary_decoder(["DateTime('UTC')"], {}),
        'non-UTC fallback: UTC still uses RowBinary');
    ok(DBD::ClickHouse::Format::rowbinary_decoder(['DateTime'], {}),
        'non-UTC fallback: undef zone still uses RowBinary');
    ok(DBD::ClickHouse::Format::rowbinary_decoder(["DateTime('$CHTZ')"], { epoch_dates => 1 }),
        'non-UTC fallback: epoch_dates still uses RowBinary');
}
{
    # Cache reset check: after leaving non-UTC fallback block, host behavior is restored.
    no warnings 'once';
    local %DBD::ClickHouse::Format::TZ_OK;
    ok(!DBD::ClickHouse::Format::tz_usable('No/Such_Zone'), 'post-fallback: No/Such_Zone still not usable');
    ok(DBD::ClickHouse::Format::tz_usable('UTC'), 'post-fallback: UTC still usable');
}
done_testing;
