use strict;
use warnings;
use Test::More;

use Date::Easter qw(easter_datetime moveable_feast);

# DateTime is optional, so skip cleanly when it is not installed.
BEGIN {
    plan skip_all => 'DateTime is not installed' unless eval { require DateTime; 1 };
}

my $dt = easter_datetime(2026);
isa_ok( $dt, 'DateTime' );
is( $dt->ymd, '2026-04-05', 'Easter 2026' );
is( $dt->day_of_week, 7, 'and it is a Sunday' );
is( $dt->hms, '00:00:00', 'at midnight' );
is( $dt->time_zone->name, 'floating', 'in the floating time zone' );

is( easter_datetime( 2026, feast => 'good_friday' )->ymd, '2026-04-03', 'Good Friday' );
is( easter_datetime( 2026, feast => 'ash_wednesday' )->ymd, '2026-02-18', 'Ash Wednesday' );
is( easter_datetime( 2026, calendar => 'orthodox' )->ymd, '2026-04-12', 'Orthodox Easter' );
is( easter_datetime( 2026, calendar => 'julian' )->ymd, '2026-04-12',
    'Julian Easter is the same Gregorian day as Orthodox Easter' );
is( easter_datetime( 2026, calendar => 'orthodox', feast => 'pentecost' )->ymd, '2026-05-31',
    'Orthodox Pentecost' );
is( easter_datetime( 2026, time_zone => 'UTC' )->time_zone->name, 'UTC', 'time_zone is passed on' );

# An object with a year method stands in for a year.
is( easter_datetime( DateTime->new( year => 2024, month => 8, day => 1 ) )->ymd,
    '2024-03-31', 'a DateTime gives its year' );
{
    package Has::Year;
    sub new  { bless {}, shift }
    sub year { 2025 }
}
is( easter_datetime( Has::Year->new )->ymd, '2025-04-20', 'any object with a year method works' );

# Dates match moveable_feast for every year in a wide range.
my @bad;
for my $year ( 1583 .. 3000 ) {
    for my $feast (qw(easter good_friday pentecost)) {
        for my $calendar (qw(gregorian orthodox)) {
            my $d = easter_datetime( $year, feast => $feast, calendar => $calendar );
            my @m = moveable_feast( $feast, $year, $calendar );
            push @bad, "$year $feast $calendar" if $d->month != $m[0] || $d->day != $m[1] || $d->year != $year;
        }
    }
}
is( scalar @bad, 0, 'easter_datetime agrees with moveable_feast, 1583 to 3000' ) or diag "@bad[0..9]";

# Julian Easter, as a DateTime, is the Gregorian day of the same moment.
# Julian March 30, 2026 is Gregorian April 12.
is( easter_datetime( 1900, calendar => 'julian' )->ymd, '1900-04-22', 'Julian Easter 1900 is April 22 (Gregorian)' );

# --- Errors
eval { easter_datetime(0) };
like( $@, qr/^Year must be a positive whole number, not '0' at /, 'bad year' );
eval { easter_datetime( 2026, feast => 'groundhog_day' ) };
like( $@, qr/^Unknown feast 'groundhog_day' at /, 'unknown feast' );
eval { easter_datetime( 2026, calendar => 'mayan' ) };
like( $@, qr/^Unknown calendar 'mayan' \(use gregorian/, 'unknown calendar' );

done_testing();
