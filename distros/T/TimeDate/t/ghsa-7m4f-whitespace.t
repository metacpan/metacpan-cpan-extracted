use strict;
use warnings;
use Test::More;
use Time::HiRes qw(time);
use Date::Parse qw(str2time strptime);
use Date::Language;

my $de = Date::Language->new('German');

# Day-before-month and month-before-day dates, with and without suffixes.
# Each row: input, day, month (0-based), year (minus 1900).
my @cases = (
    [ '1st march 2000',     1, 2, 100 ],
    [ '1 st march 2000',    1, 2, 100 ],
    [ '1  st  march 2000',  1, 2, 100 ],
    [ '1stmarch 2000',      1, 2, 100 ],
    [ '1 march 2000',       1, 2, 100 ],
    [ '1march2000',         1, 2, 100 ],
    [ '2nd jan 2001',       2, 0, 101 ],
    [ '2 nd jan 2001',      2, 0, 101 ],
    [ '3rd   feb 1999',     3, 1, 99  ],
    [ '21st december 2020', 21, 11, 120 ],
    [ 'Sat, 3rd Mar 2001',  3, 2, 101 ],
    [ 'march 1st 2000',     1, 2, 100 ],
    [ 'march 1 st 2000',    1, 2, 100 ],
    [ 'march 1 2000',       1, 2, 100 ],
    [ 'mar 2nd, 2001',      2, 2, 101 ],
    [ 'mar2nd 2001',        2, 2, 101 ],
);

for my $c (@cases) {
    my ($in, $d, $m, $y) = @$c;
    my @r = strptime($in);
    is_deeply([ @r[3, 4, 5] ], [ $d, $m, $y ], "strptime '$in'");
    my $t = str2time($in, 'GMT');
    my @g = defined $t ? gmtime($t) : ();
    is_deeply([ @g[3, 4, 5] ], [ $d, $m, $y ], "str2time '$in'");
}

is_deeply([ (strptime('22nd dec 2020 10:00 gmt'))[1 .. 6] ],
    [ '00', 10, 22, 11, 120, 0 ], 'suffix date with time and zone');

ok(!defined str2time('1 st x march'), 'junk between suffix and month is rejected');
ok(!defined str2time('1 x'),          'digit and junk is rejected');

# Date::Language goes through the same template.
for my $c (
    [ '3 Januar 2001',   3, 0, 101 ],
    [ '3rd Januar 2001', 3, 0, 101 ],
    [ '3. Jan 2001',     3, 0, 101 ],
    [ 'Juni 4 2002',     4, 5, 102 ],
    [ 'Juni 4th 2002',   4, 5, 102 ],
) {
    my ($in, $d, $m, $y) = @$c;
    my @r = $de->strptime($in);
    is_deeply([ @r[3, 4, 5] ], [ $d, $m, $y ], "German strptime '$in'");
    my $t = $de->str2time($in, 'GMT');
    my @g = defined $t ? gmtime($t) : ();
    is_deeply([ @g[3, 4, 5] ], [ $d, $m, $y ], "German str2time '$in'");
}

# Long whitespace or month/day-name runs with no date fail in linear time.
# The 10s bound sits far above the linear cost (about 0.3s) and far below
# the quadratic one (over 100s), so a slow smoker does not fail it.
my $sp = ' ' x 65536;
my @slow = (
    "1${sp}x",
    "1${sp}st${sp}x",
    "jan${sp}1${sp}st${sp}x",
    "1.${sp}x",
    ('jan' x 21845) . 'x',
    ('mon' x 21845) . 'x',
);
my $start = time;
for my $in (@slow) {
    ok(!defined str2time($in), 'long whitespace input returns undef (' . length($in) . ' bytes)');
    ok(!defined $de->str2time($in), 'German: long whitespace input returns undef');
}
my $elapsed = time - $start;
cmp_ok($elapsed, '<', 10, sprintf('long whitespace inputs parse in %.3fs', $elapsed));

done_testing;
