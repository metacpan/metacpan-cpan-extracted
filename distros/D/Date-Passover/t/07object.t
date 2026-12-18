use strict;
use warnings;
use Test::More;

use Date::Passover;

my $p = passover(1996);
isa_ok( $p, 'Date::Passover::Day' );
is( $p->year,  1996, 'year' );
is( $p->month, 4,    'month' );
is( $p->day,   4,    'day' );
is( $p->ymd,   '1996-04-04', 'ymd' );
is( "$p",      '1996-04-04', 'stringifies as ymd' );
is( $p->ical,  '19960404T000000Z', 'ical, as Date::ICal gave it' );
is( $p->dow,   4, '4 April 1996 was a Thursday' );
is( $p->rd,    728753, 'rd' );
is_deeply( [ $p->utc_rd_values ], [ 728753, 0, 0 ], 'utc_rd_values' );
ok( $p, 'true in boolean context' );

my $rh = roshhashanah(1996);
is( $rh->ymd, '1996-09-14', 'Rosh Hashanah 1996 object' );
ok( $rh > $p,  'Rosh Hashanah comes after Passover' );
ok( $p < $rh,  '... and Passover before it' );
ok( $p == passover(1996), 'equal dates compare equal' );

# Rosh Hashanah and Passover in a year always have the same year.
is( $rh->year, 1996, 'Rosh Hashanah object year' );

# A year can be given as an object with a year method.
is_deeply( [ passover($p) ], [ 4, 4 ], 'passover( object ) uses its year' );

# Dates are right at the Gregorian century leap-year boundaries.
is( passover(1900)->ymd,      '1900-04-14', '1900 (not a leap year)' );
is( roshhashanah(2000)->ymd,  '2000-09-30', '2000 (a leap year)' );
is( roshhashanah(2100)->ymd,  '2100-10-04', '2100 (not a leap year)' );

done_testing();
