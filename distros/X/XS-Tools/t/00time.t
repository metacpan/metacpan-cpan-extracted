use strict;

use Test::More;
use XS::Tools qw(
    cur_time
    add_time
    fmt_time
    diff_time
	time_to_unix
	unix_to_time
);

# ============================================================
# 1. cur_time() 当前时间
# ============================================================

my $now = cur_time();

like($now, qr/^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$/,
    'cur_time: standard format');

my $now_check = fmt_time('YYYY-MM-DD hh:mm:ss', $now);


is($now_check, $now, 'cur_time: valid date');


# ============================================================
# 2. add_time() 时间加减
# ============================================================

my $t = '2026-12-20 12:30:00';

is(add_time($t, '+1Y'),
   '2027-12-20 12:30:00',
   'add_time: +1Y');

is(add_time($t, '-1Y'),
   '2025-12-20 12:30:00',
   'add_time: -1Y');

is(add_time($t, '+1M'),
   '2027-01-20 12:30:00',
   'add_time: +1M');

is(add_time($t, '-13M'),
   '2025-11-20 12:30:00',
   'add_time: -13M');

is(add_time($t, '-24D'),
   '2026-11-26 12:30:00',
   'add_time: -24D');

is(add_time($t, '+24h'),
   '2026-12-21 12:30:00',
   'add_time: +24h');

is(add_time($t, '+30m'),
   '2026-12-20 13:00:00',
   'add_time: +30m');

is(add_time($t, '+40s'),
   '2026-12-20 12:30:40',
   'add_time: +40s');

is(add_time($t, '-90m'),
   '2026-12-20 11:00:00',
   'add_time: -90m');

is(add_time('2026-01-31 12:30:00', '+1M'),
   '2026-02-28 12:30:00',
   'add_time: month end');

is(add_time('2024-01-31 12:30:00', '+1M'),
   '2024-02-29 12:30:00',
   'add_time: leap year month end');

is(add_time('2024-02-29 12:30:00', '+1Y'),
   '2025-02-28 12:30:00',
   'add_time: leap day +1Y');

is(add_time('2026-12-31 23:59:59', '+1s'),
   '2027-01-01 00:00:00',
   'add_time: year boundary');


# ============================================================
# 3. fmt_time() 时间格式化
# ============================================================

my $fmt_time = '2026-11-23 14:30:05';

is(fmt_time('YYYY', $fmt_time),
   '2026', 'fmt_time: YYYY');

is(fmt_time('YY', $fmt_time),
   '26', 'fmt_time: YY');

is(fmt_time('MON', $fmt_time),
   'Nov', 'fmt_time: MON');

is(fmt_time('MM', $fmt_time),
   '11', 'fmt_time: MM');

is(fmt_time('M', $fmt_time),
   '11', 'fmt_time: M');

is(fmt_time('DD', $fmt_time),
   '23', 'fmt_time: DD');

is(fmt_time('D', $fmt_time),
   '23', 'fmt_time: D');

is(fmt_time('hh', $fmt_time),
   '14', 'fmt_time: hh');

is(fmt_time('h', $fmt_time),
   '14', 'fmt_time: h');

is(fmt_time('mm', $fmt_time),
   '30', 'fmt_time: mm');

is(fmt_time('m', $fmt_time),
   '30', 'fmt_time: m');

is(fmt_time('ss', $fmt_time),
   '05', 'fmt_time: ss');

is(fmt_time('s', $fmt_time),
   '5', 'fmt_time: s');

is(fmt_time('WEK', $fmt_time),
   'Mon', 'fmt_time: WEK');

is(fmt_time('W', $fmt_time),
   '1', 'fmt_time: W');

is(fmt_time('N', $fmt_time),
   '327', 'fmt_time: N');

is(fmt_time('APM', $fmt_time),
   'PM', 'fmt_time: APM');

is(fmt_time('A', $fmt_time),
   'P', 'fmt_time: A');

is(fmt_time('f', $fmt_time),
   '000', 'fmt_time: f');


# 组合格式

is(fmt_time('YYYY-MM-DD hh:mm:ss', $fmt_time),
   '2026-11-23 14:30:05',
   'fmt_time: standard format');

is(fmt_time('YY/M/D h:m:s', $fmt_time),
   '26/11/23 14:30:5',
   'fmt_time: mixed format');

is(fmt_time('YYYY-N-W', $fmt_time),
   '2026-327-1',
   'fmt_time: year day and week');

is(fmt_time('hh:mm:ss APM', $fmt_time),
   '14:30:05 PM',
   'fmt_time: AM PM');

# 空时间使用当前时间
like(fmt_time('YYYY-MM-DD hh:mm:ss', ''),
     qr/^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$/,
     'fmt_time: empty time uses current time');

like(fmt_time('YYYY-MM-DD hh:mm:ss', undef),
     qr/^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$/,
     'fmt_time: undef uses current time');


# ============================================================
# 4. diff_time() 时间差
# ============================================================

my $t1 = '2026-01-02 12:00:00';
my $t2 = '2026-01-01 00:00:00';

is(diff_time($t1, $t2), 129600,
   'diff_time: default seconds');

is(diff_time($t1, $t2, 's'), 129600,
   'diff_time: seconds');

is(diff_time($t1, $t2, 'm'), 2160,
   'diff_time: minutes');

is(diff_time($t1, $t2, 'h'), 36,
   'diff_time: hours');

is(diff_time($t1, $t2, 'D'), 1,
   'diff_time: days');

is(diff_time($t1, $t2, 'M'), 0,
   'diff_time: months');


# 负数时间差

is(diff_time($t2, $t1), -129600,
   'diff_time: negative seconds');

is(diff_time($t2, $t1, 'h'), -36,
   'diff_time: negative hours');

is(diff_time($t2, $t1, 'D'), -1,
   'diff_time: negative days');


# 小数截断

is(diff_time('2026-01-01 01:59:59',
             '2026-01-01 00:00:00',
             'h'),
   1, 'diff_time: truncate hours');

is(diff_time('2026-01-01 00:01:59','2026-01-01 00:00:00', 'm'),
   1, 'diff_time: truncate minutes');


# 月份差

is(diff_time('2026-03-15 00:00:00','2026-01-15 00:00:00','M'),2, 'diff_time: 2 months');

is(diff_time('2026-02-28 00:00:00','2026-01-31 00:00:00','M'),1, 'diff_time: month end');

is(diff_time('2026-02-27 00:00:00','2026-01-31 00:00:00','M'),0, 'diff_time: incomplete month');

is(time_to_unix('2026-02-26 16:00:00'),'1772121600', 'time_to_unix: erroneous data');
is(unix_to_time('1772121600'),'2026-02-26 16:00:00', 'unix_to_time: erroneous data');

# ============================================================
# 5. 非法参数
# ============================================================

{
    local $@;

    eval { add_time($t, '+10X') };

    like($@, qr/gm_time|add_time/,
         'add_time: invalid unit');
}

{
    local $@;

    eval { add_time('2026-02-30 12:00:00', '+1D') };

    like($@, qr/gm_time|add_time/,
         'add_time: invalid date');
}

{
    local $@;

    eval { fmt_time('YYYY-MM-DD', '2026-02-30 12:00:00') };

    like($@, qr/fmt_time/,
         'fmt_time: invalid date');
}

{
    local $@;

    eval { diff_time($t, '2026-02-30 12:00:00', 'D') };

    like($@, qr/diff_time/,
         'diff_time: invalid date');
}

{
    local $@;

    eval { diff_time($t, $t, 'X') };

    like($@, qr/diff_time/,
         'diff_time: invalid type');
}


done_testing();
