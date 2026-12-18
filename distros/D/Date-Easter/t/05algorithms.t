use strict;
use warnings;
use Test::More;

use Date::Easter;

# Two textbook algorithms that share no code with the module, used to check
# years the reference file does not reach (up to the 1,000,000,000 limit).

# Anonymous Gregorian algorithm (Meeus/Jones/Butcher).
sub butcher {
    my $y = shift;
    my $a = $y % 19;
    my $b = int( $y / 100 );
    my $c = $y % 100;
    my $d = int( $b / 4 );
    my $e = $b % 4;
    my $f = int( ( $b + 8 ) / 25 );
    my $g = int( ( $b - $f + 1 ) / 3 );
    my $h = ( 19 * $a + $b - $d - $g + 15 ) % 30;
    my $i = int( $c / 4 );
    my $k = $c % 4;
    my $l = ( 32 + 2 * $e + 2 * $i - $h - $k ) % 7;
    my $m = int( ( $a + 11 * $h + 22 * $l ) / 451 );
    my $n = $h + $l - 7 * $m + 114;
    return ( int( $n / 31 ), ( $n % 31 ) + 1 );
}

# Meeus's Julian algorithm.
sub meeus_julian {
    my $y = shift;
    my $a = $y % 4;
    my $b = $y % 7;
    my $c = $y % 19;
    my $d = ( 19 * $c + 15 ) % 30;
    my $e = ( 2 * $a + 4 * $b - $d + 34 ) % 7;
    my $n = $d + $e + 114;
    return ( int( $n / 31 ), ( $n % 31 ) + 1 );
}

# The Orthodox date is the Julian date plus the gap between the two
# calendars. Easter is always after February, so the gap is
# century - century/4 - 2 days (13 days in 1900-2099). The month table
# stops at December, so this check is used up to year 20,000.
sub orthodox_by_gap {
    my $y = shift;
    my ( $m, $d ) = meeus_julian($y);
    my $c = int( $y / 100 );
    $d += $c - int( $c / 4 ) - 2;
    my @days = ( 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 );    # March to December
    my $i = $m - 3;
    while ( $d > $days[$i] ) { $d -= $days[$i]; $i++; $m++ }
    while ( $d < 1 )         { $i--; $m--; $d += $days[$i] }
    return ( $m, $d );
}

my @years = ( 1 .. 3000, 9999, 10_000, 10_001, 12_345, 99_999, 100_000,
    123_456, 999_999, 1_000_000, 5_700_000, 5_700_001, 123_456_789,
    999_999_999, 1_000_000_000 );
push @years, map { 100 * $_ } 1 .. 300;
push @years, map { 3_001 + 7 * $_ } 0 .. 20_000;

my ( @bad_g, @bad_j, @bad_o );
for my $y (@years) {
    push @bad_g, $y if "@{[gregorian_easter($y)]}" ne "@{[butcher($y)]}";
    push @bad_j, $y if "@{[julian_easter($y)]}" ne "@{[meeus_julian($y)]}";
    push @bad_o, $y if $y <= 20_000 && "@{[orthodox_easter($y)]}" ne "@{[orthodox_by_gap($y)]}";
}
is( scalar @bad_g, 0, 'gregorian_easter matches the Butcher algorithm' ) or diag "@bad_g[0..9]";
is( scalar @bad_j, 0, 'julian_easter matches the Meeus Julian algorithm' ) or diag "@bad_j[0..9]";
is( scalar @bad_o, 0, 'orthodox_easter matches Julian plus the calendar gap' ) or diag "@bad_o[0..9]";

# Zeller's congruence gives the day of the week (0 = Saturday ... 1 = Sunday
# ... 6 = Friday) for either calendar. Every Easter must be a Sunday, in
# the calendar it is written in. This holds for years of any size.
sub zeller {
    my ( $y, $m, $d, $gregorian ) = @_;
    if ( $m < 3 ) { $m += 12; $y-- }
    my ( $k, $j ) = ( $y % 100, int( $y / 100 ) );
    my $h = $gregorian
      ? ( $d + int( 13 * ( $m + 1 ) / 5 ) + $k + int( $k / 4 ) + int( $j / 4 ) + 5 * $j ) % 7
      : ( $d + int( 13 * ( $m + 1 ) / 5 ) + $k + int( $k / 4 ) + 5 + 6 * $j ) % 7;
    return $h;
}

my ( @not_sunday, @bad_date );
my @month_days = ( 0, 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 );
sub leap { my $y = shift; return ( $y % 4 == 0 && $y % 100 != 0 ) || $y % 400 == 0 }
for my $y (@years) {
    for my $pair ( [ gregorian => 1 ], [ orthodox => 1 ], [ julian => 0 ] ) {
        my ( $kind, $greg ) = @$pair;
        my $func = Date::Easter->can( $kind . '_easter' );
        my ( $m, $d ) = eval { $func->($y) };
        if ( !defined $m ) {
            like( $@, qr/falls in Gregorian year/, "orthodox_easter($y) croaks when Easter leaves the year" );
            next;
        }
        my $last = $month_days[$m] + ( $m == 2 && $greg && leap($y) ? 1 : 0 );
        push @bad_date, "$kind $y: $m/$d" if $m < 1 || $m > 12 || $d < 1 || $d > $last;
        push @not_sunday, "$kind $y: $m/$d" if zeller( $y, $m, $d, $greg ) != 1;
    }
}
is( scalar @bad_date,   0, 'every date is a real month and day' ) or diag "@bad_date[0..9]";
is( scalar @not_sunday, 0, 'every Easter, in every calendar, is a Sunday' ) or diag "@not_sunday[0..9]";

# Sanity facts about the whole Gregorian cycle (5,700,000 years): Easter
# never falls before March 22 or after April 25.
my ( $early, $late ) = ( [ 4, 25 ], [ 3, 22 ] );
for my $y ( 1 .. 5_700 ) {
    my @e = gregorian_easter($y);
    $early = [@e] if $e[0] < $early->[0] || ( $e[0] == $early->[0] && $e[1] < $early->[1] );
    $late  = [@e] if $e[0] > $late->[0]  || ( $e[0] == $late->[0]  && $e[1] > $late->[1] );
}
is_deeply( $early, [ 3, 22 ], 'the earliest Gregorian Easter is March 22' );
is_deeply( $late,  [ 4, 25 ], 'the latest Gregorian Easter is April 25' );

# Orthodox Easter shifts at the century. The gap is 13 days from 1900
# and 14 days from 2100 (the Julian calendar has Feb 29, 2100).
is_deeply( [ orthodox_easter(2099) ], [ 4, 12 ], 'orthodox 2099, 13-day gap' );
is_deeply( [ julian_easter(2099) ],   [ 3, 30 ], 'julian 2099' );
is_deeply( [ orthodox_easter(2100) ], [ 5, 2 ],  'orthodox 2100, 14-day gap' );
is_deeply( [ julian_easter(2100) ],   [ 4, 18 ], 'julian 2100' );

# Centuries that are leap years in one calendar and not the other.
for my $y ( 1600, 1700, 1800, 1900, 2000, 2100, 2200, 2300, 2400 ) {
    my @g = gregorian_easter($y);
    ok( $g[0] == 3 || $g[0] == 4, "gregorian_easter($y) is in March or April" );
    ok( ( $g[0] == 3 && $g[1] >= 22 ) || ( $g[0] == 4 && $g[1] <= 25 ), "gregorian_easter($y) is between March 22 and April 25" );
}

# Scalar context returns the day, as before (the last item of the list).
my $day = gregorian_easter(2026);
is( $day, 5, 'scalar context gives the day' );

done_testing();
