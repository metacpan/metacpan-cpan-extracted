use strict;
use warnings;
use Test::More;

use Date::DayOfWeek qw( dayofweek dayname is_leap days_in_month valid_date );
use Date::Doomsday qw( doomsday );

# The edge years in the documentation, one by one: the leap flag, doomsday,
# and the weekday of 1 January and 31 December. 1582 and later also agree
# with Python's datetime (see t/05reference.t); the years below 1582 are
# checked against the proleptic Gregorian calendar there.
my @years = (
    # year  leap doomsday jan1 dec31
    [ -1,   0, 0, 5, 5 ],
    [ 0,    1, 2, 6, 0 ],
    [ 1582, 0, 0, 5, 5 ],
    [ 1752, 1, 2, 6, 0 ],
    [ 1900, 0, 3, 1, 1 ],
    [ 2000, 1, 2, 6, 0 ],
    [ 2100, 0, 0, 5, 5 ],
    [ 9999, 0, 0, 5, 5 ],
);
for my $row (@years) {
    my ( $y, $leap, $dd, $jan1, $dec31 ) = @$row;
    is( is_leap($y),            $leap,  "year $y: is_leap" );
    is( doomsday($y),           $dd,    "year $y: doomsday" );
    is( dayofweek( 1, 1, $y ),   $jan1,  "year $y: 1 January" );
    is( dayofweek( 31, 12, $y ), $dec31, "year $y: 31 December" );
    is( days_in_month( 2, $y ), $leap ? 29 : 28, "year $y: days in February" );
    ok( valid_date( 29, 2, $y ) ? $leap : !$leap, "year $y: 29 February is valid only in a leap year" );
    ok( valid_date( 31, 12, $y ), "year $y: 31 December is valid" );
}

# Doomsday in the extra years in the Date::Doomsday documentation
my %doomsday = ( -400 => 2, -100 => 3, 0 => 2, 2000 => 2 );
is( doomsday($_), $doomsday{$_}, "doomsday($_)" ) for sort { $a <=> $b } keys %doomsday;
is( doomsday(-400), doomsday(2000), 'the doomsday pattern repeats every 400 years' );
is( doomsday(0),    doomsday(400),  'year 0 and year 400 have the same doomsday' );
is( doomsday(-100), doomsday(300),  'year -100 and year 300 have the same doomsday' );

# The 1752 notes in the documentation
is( dayname( 2, 9, 1752 ),  'Saturday', '2 September 1752 is a Saturday (proleptic)' );
is( dayname( 3, 9, 1752 ),  'Sunday',   '3 September 1752 is a Sunday (proleptic)' );
is( dayname( 14, 9, 1752 ), 'Thursday', '14 September 1752 is a Thursday' );

# The 1582 notes in the documentation
is( dayname( 4, 10, 1582 ),  'Monday', '4 October 1582 is a Monday (proleptic)' );
is( dayname( 14, 10, 1582 ), 'Thursday', '14 October 1582 is a Thursday (proleptic)' );
is( dayname( 15, 10, 1582 ), 'Friday', '15 October 1582 is a Friday' );

# Year 0 is a leap year and its calendar is complete
is( dayname( 29, 2, 0 ),  'Tuesday', '29 February of year 0' );
is( dayname( 1, 3, 0 ),   'Wednesday', '1 March of year 0' );
is( dayname( 1, 1, -1 ),  'Friday', '1 January of year -1' );
ok( !valid_date( 29, 2, -1 ), '29 February of year -1 does not exist' );

# Each weekday follows the day before it, across the century boundaries
for my $y ( 1599, 1699, 1799, 1899, 1999, 2099, 9998 ) {
    is( dayofweek( 1, 1, $y + 1 ), ( dayofweek( 31, 12, $y ) + 1 ) % 7,
        "1 January $y+1 follows 31 December $y" );
}

done_testing();
