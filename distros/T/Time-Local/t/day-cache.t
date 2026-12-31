use strict;
use warnings;

use Test::More 0.96;

use Scalar::Util qw( dualvar );
use Time::Local  qw( timegm_modern timegm_nocheck timelocal_modern );

# Time::Local caches the number of days before each month. These tests make
# sure that a call with a strange month or year cannot put a wrong value in
# the cache that a later call for a real month and year gets back. The calls
# with strange values must come first, before anything else is in the cache,
# so this needs to be in its own test file.
#
# The cache key used to be made with pack('ss', $month, $year) with no checks
# on the values. That keeps only 16 bits of each number and drops any
# fraction, so most of the values below used to share a key with a month in
# 2024.
#
# The dualvars and the numeric strings are different. They did not cause a
# problem with the old key. They are here to make sure that the key is always
# made from the numeric value, which is what the math uses, and never from the
# string value.

my @poison = (
    [ 'year 2024 + 2**16',         \&timegm_modern,  0,      67560 ],
    [ 'year 2024 - 2**16',         \&timegm_modern,  1,     -63512 ],
    [ 'year 2024.5',               \&timegm_modern,  2,      2024.5 ],
    [ 'year 2024 + a tiny amount', \&timegm_modern,  3,     2024.0000000001 ],
    [ 'month 4 + 2**16',           \&timegm_nocheck, 65540,  2024 ],
    [ 'month 5 + 2**17',           \&timegm_nocheck,   131077, 2024 ],
    [ 'month 6 - 2**16',           \&timegm_nocheck,   -65530, 2024 ],
    [ 'year 2024 + 2**32',         \&timegm_nocheck,    7,     4294969320 ],
    [ 'local year 2024 + 2**16',   \&timelocal_modern,  8,     67560 ],
    [ 'local year 2024.5',         \&timelocal_modern,  9,     2024.5 ],
    [
        'dualvar month that is 3 as a number and 10 as a string',
        \&timegm_modern, dualvar( 3, '10' ), 2024
    ],
    [
        'dualvar year that is 2500 as a number and 2024 as a string',
        \&timegm_modern, 11, dualvar( 2500, '2024' )
    ],
);

for my $p (@poison) {
    my ( undef, $sub, $month, $year ) = @{$p};

    # Some of these die, depending on the platform. For example, the year may
    # be too big for a 32-bit time_t. We do not care, because the day count
    # was put in the cache before the error.
    _try( $sub, $month, $year );
}

# 2024-01-01T00:00:00Z
my $epoch         = 1704067200;
my @days_in_month = ( 31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 );

for my $month ( 0 .. 11 ) {
    is(
        _try( \&timegm_modern, $month, 2024 ),
        $epoch,
        sprintf(
            'timegm_modern for 2024-%02d-01 is right after calls with: %s',
            $month + 1, $poison[$month][0]
        ),
    );

    my @lt = localtime($epoch);
    is(
        scalar eval { timelocal_modern( @lt[ 0 .. 4 ], $lt[5] + 1900 ) },
        $epoch,
        sprintf(
            'timelocal_modern round trips the epoch for 2024-%02d-01',
            $month + 1
        ),
    );

    $epoch += $days_in_month[$month] * 86400;
}

is(
    timegm_modern( 0, 0, 0, 1, '03', '2024.0' ),
    timegm_modern( 0, 0, 0, 1, 3,    2024 ),
    'numeric strings give the same result as numbers'
);

for my $bad ( 9**9**9, -9**9**9, -sin( 9**9**9 ) ) {
    is(
        _try( \&timegm_modern, 0, $bad ),
        undef,
        "timegm_modern dies for a year of $bad"
    );
}

done_testing();

# With the old cache key, a call for a real date could die with a "Day too
# big" error because of a wrong value in the cache. We want that to be a test
# failure and not the end of the test run.
sub _try {
    my ( $sub, $month, $year ) = @_;

    local $@ = undef;
    local $SIG{__WARN__} = sub { };
    return scalar eval { $sub->( 0, 0, 0, 1, $month, $year ) };
}

