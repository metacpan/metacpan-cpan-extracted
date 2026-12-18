use strict;
use warnings;
use Test::More;

use Date::Discordian;

sub julian {
    my ( $y, $m, $d, $cal ) = @_;
    return Date::Discordian->new(
        year     => $y,
        month    => $m,
        day      => $d,
        calendar => $cal || 'julian'
    );
}

sub ymd { my $o = shift; return join '-', $o->year, $o->month, $o->day }

# --- Known dates ---
is( julian( 1066, 10, 14 )->ical, '10661020Z', 'Battle of Hastings: Julian Oct 14 is Gregorian Oct 20' );
is( julian( 1066, 10, 14 )->discordian, 'Pungenday, Aftermath 1 YOLD 2232',
    'and its Discordian date' );
is( julian( 1917, 10, 25 )->ical, '19171107Z', 'October Revolution: Julian Oct 25 is Gregorian Nov 7' );
is( julian( 1, 1, 1 )->ical, '00001230Z', 'Julian Jan 1, 1 AD is Gregorian Dec 30, 1 BC' );
is( julian( 2000, 1, 1 )->ical, '20000114Z', 'Julian Jan 1, 2000 is Gregorian Jan 14' );
is( julian( 1582, 10, 4 )->ical, '15821014Z', 'Julian Oct 4, 1582 is Gregorian Oct 14' );

# --- The gap between the two calendars, century by century ---
# After February of year Y, a Julian date is Y/100 - Y/400 - 2 days behind
# the Gregorian date with the same label. This rule is independent of the
# day-count arithmetic in the module.
my @bad_gap;
for my $y ( 200 .. 3000 ) {
    for my $md ( [ 1, 15 ], [ 3, 1 ], [ 7, 4 ], [ 12, 31 ] ) {
        my ( $m, $d ) = @$md;
        my $Y    = $m > 2 ? $y : $y - 1;
        my $want = int( $Y / 100 ) - int( $Y / 400 ) - 2;
        my $jul  = julian( $y, $m, $d )->epoch / 86400;
        my $greg = Date::Discordian->new( year => $y, month => $m, day => $d )->epoch / 86400;
        push @bad_gap, "$y-$m-$d: gap " . ( $jul - $greg ) . ", wanted $want"
          if $jul - $greg != $want;
    }
}
is_deeply( \@bad_gap, [], 'the Julian gap is right for every year from 200 to 3000' );

# --- Round trip: every 3rd day from 1 AD to 3000 AD ---
my $start = julian( 1, 1, 1 )->epoch;
my $end   = julian( 3000, 1, 1 )->epoch;
my ( $n, @bad_trip ) = (0);
for ( my $t = $start ; $t < $end ; $t += 3 * 86400 ) {
    $n++;
    my $o    = Date::Discordian->new( epoch => $t, calendar => 'julian' );
    my $back = julian( $o->year, $o->month, $o->day );
    push @bad_trip, ymd($o) if $back->epoch != $t;
    last if @bad_trip > 5;
}
cmp_ok( $n, '>', 300000, "checked $n days" );
is_deeply( \@bad_trip, [], 'Julian dates survive the trip to epoch and back' );

# --- Julian leap years ---
ok( eval { julian( 1500, 2, 29 ) }, '1500 is a Julian leap year' );
ok( !eval { Date::Discordian->new( year => 1500, month => 2, day => 29 ) },
    'but not a Gregorian one' );
ok( eval { julian( 1900, 2, 29 ) }, '1900 is a Julian leap year' );
is( julian( 1900, 2, 29 )->ical, '19000313Z', 'Julian Feb 29, 1900 is Gregorian Mar 13' );
ok( !eval { julian( 1901, 2, 29 ) }, '1901 is not a Julian leap year' );
ok( !eval { julian( 1500, 4, 31 ) }, 'April 31 does not exist in either calendar' );

# St. Tib's Day follows the Gregorian calendar, whatever calendar the
# date was given in. Julian Feb 29, 1900 is not St. Tib's Day, because
# Gregorian 1900 has no leap day.
like( julian( 1900, 2, 29 )->discordian, qr/Chaos 72/, "Julian Feb 29, 1900 is Chaos 72" );
is( julian( 2000, 2, 16 )->discordian, "St. Tib's Day YOLD 3166",
    "Julian Feb 16, 2000 is Gregorian Feb 29, St. Tib's Day" );

# --- The historical calendar switches on October 15, 1582 ---
my $oct4 = julian( 1582, 10, 4, 'historical' );
my $next = Date::Discordian->new( epoch => $oct4->epoch + 86400, calendar => 'historical' );
is( ymd($next), '1582-10-15', 'the day after Oct 4, 1582 is Oct 15' );
is( julian( 1582, 10, 15, 'historical' )->epoch, $oct4->epoch + 86400,
    'and Oct 15 is one day after Oct 4' );
for my $d ( 5 .. 14 ) {
    eval { julian( 1582, 10, $d, 'historical' ) };
    like( $@, qr/do not exist/, "Oct $d, 1582 does not exist" );
}
is( julian( 1066, 10, 14, 'historical' )->ical, '10661020Z', 'historical before 1582 is Julian' );
is( julian( 2000, 1, 1, 'historical' )->ical, '20000101Z', 'historical after 1582 is Gregorian' );
is( ymd( Date::Discordian->new( ical => '10661020Z', calendar => 'historical' ) ),
    '1066-10-14', 'accessors show Julian dates before the switch' );
is( ymd( Date::Discordian->new( ical => '20000101Z', calendar => 'historical' ) ),
    '2000-1-1', 'and Gregorian dates after it' );

# --- Accessors and the calendar method ---
my $h = Date::Discordian->new( ical => '10661020T143000Z', calendar => 'julian' );
is( ymd($h), '1066-10-14', 'year, month and day are Julian' );
is( $h->hour,   14, 'hour is unchanged' );
is( $h->minute, 30, 'minute is unchanged' );
is( $h->ical, '10661020T143000Z', 'ical is always Gregorian' );
is( $h->calendar, 'julian', 'calendar' );
is( Date::Discordian->new( epoch => 0 )->calendar, 'gregorian', 'calendar defaults to gregorian' );
is( julian( 1066, 10, 14, 'JULIAN' )->calendar, 'julian', 'calendar name is not case sensitive' );

# The default stays as it was, the Gregorian calendar for all years
is( Date::Discordian->new( year => 1066, month => 10, day => 14 )->ical, '10661014Z',
    'without calendar, dates are Gregorian' );

# --- Errors ---
eval { Date::Discordian->new( year => 2000, calendar => 'mayan' ) };
like( $@, qr/Unknown calendar 'mayan'/, 'unknown calendar is refused' );

done_testing();
