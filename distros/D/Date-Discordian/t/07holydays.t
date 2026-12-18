use strict;
use warnings;
use Test::More;
use Time::Local qw(timegm);

use Date::Discordian;

# The ten holydays and the Gregorian day each falls on. The dates are the
# same in leap and normal years, because St. Tib's Day comes before them
# all but the first two seasons' early days and the calendar skips it.
# Chaos 5 and Chaos 50 come after Jan 1 but before Feb 29, so they are
# the same too.
my @holydays = (
    [ 'Mungday',  'Chaos',       5,  1,  5 ],
    [ 'Chaoflux',  'Chaos',       50, 2,  19 ],
    [ 'Mojoday',   'Discord',     5,  3,  19 ],
    [ 'Discoflux', 'Discord',     50, 5,  3 ],
    [ 'Syaday',    'Confusion',   5,  5,  31 ],
    [ 'Confuflux', 'Confusion',   50, 7,  15 ],
    [ 'Zaraday',   'Bureaucracy', 5,  8,  12 ],
    [ 'Bureflux',  'Bureaucracy', 50, 9,  26 ],
    [ 'Maladay',   'Aftermath',   5,  10, 24 ],
    [ 'Afflux',    'Aftermath',   50, 12, 8 ],
);

# --- Holydays fall on the right days, in leap and normal years ---
for my $year ( 2001, 2000, 1900, 2100, 2400 ) {
    for my $h (@holydays) {
        my ( $name, $season, $day, $month, $mday ) = @$h;
        my $epoch = timegm( 0, 0, 0, $mday, $month - 1, $year );
        my $disco = Date::Discordian->new( epoch => $epoch );
        is( $disco->holyday, $name, "$year-$month-$mday is $name" );
        like( $disco->discordian, qr/\($name\), $season $day YOLD /,
            "$year-$month-$mday string names $name" );
    }
}

# --- Exactly ten holydays a year, and no others ---
for my $year ( 2001, 2000 ) {
    my $start = timegm( 0, 0, 0, 1, 0, $year );
    my $days  = $year == 2000 ? 366 : 365;
    my @found;
    for my $i ( 0 .. $days - 1 ) {
        my $h = Date::Discordian->new( epoch => $start + $i * 86400 )->holyday;
        push @found, $h if defined $h;
    }
    is( scalar @found, 10, "$year has ten holydays" );
    is_deeply( \@found, [ map { $_->[0] } @holydays ],
        "$year holydays come in calendar order" );
}

# --- Holydays survive the trip back ---
is( inverse_discordian('Setting Orange (Mungday), Chaos 5 YOLD 3167'),
    timegm( 0, 0, 0, 5, 0, 2001 ), 'Mungday parses back to Jan 5, 2001' );
is( inverse_discordian('Setting Orange (Mungoday), Chaos 5 YOLD 3167'),
    timegm( 0, 0, 0, 5, 0, 2001 ), 'the old spelling Mungoday still parses' );
is(
    inverse_discordian('Boomtime (Afflux), Aftermath 50 YOLD 3166'),
    timegm( 0, 0, 0, 8, 11, 2000 ),
    'Afflux in a leap year parses back to Dec 8, 2000'
);

# --- St. Tib's Day ---
my $tibbs = timegm( 0, 0, 0, 29, 1, 2000 );
my $before = Date::Discordian->new( epoch => $tibbs - 86400 );
my $day    = Date::Discordian->new( epoch => $tibbs );
my $after  = Date::Discordian->new( epoch => $tibbs + 86400 );

is( $day->discordian, "St. Tib's Day YOLD 3166", "Feb 29, 2000" );
like( $before->discordian, qr/^Prickle Prickle, Chaos 59 /, 'day before is Chaos 59' );
like( $after->discordian, qr/^Setting Orange, Chaos 60 /, 'day after is Chaos 60' );
is( $day->yold, 3166, "St. Tib's Day has a year" );
is( $day->holyday, undef, "St. Tib's Day is not one of the ten holydays" );
is( inverse_discordian("St. Tib's Day YOLD 3166"),
    $tibbs, "St. Tib's Day parses back to Feb 29" );
is( inverse_discordian("St Tibs Day YOLD 3166"),
    $tibbs, "St. Tib's Day without punctuation parses back" );
is( inverse_discordian("St. Tibb's Day YOLD 3166"),
    $tibbs, "the old spelling St. Tibb's Day still parses" );
is( inverse_discordian("St Tibbs Day YOLD 3166"),
    $tibbs, "the old spelling without punctuation still parses" );
eval { inverse_discordian("St. Tibbb's Day YOLD 3166") };
ok( $@, 'a third b is too many' );

# Leap years in other centuries
for my $year ( 1968, 2024, 2400 ) {
    my $d = Date::Discordian->new( epoch => timegm( 0, 0, 0, 29, 1, $year ) );
    is( $d->discordian, "St. Tib's Day YOLD " . ( $year + 1166 ),
        "Feb 29, $year is St. Tib's Day" );
}

# Normal years: Mar 1 is Chaos 60, and the string has no St. Tib's Day
for my $year ( 1900, 2001, 2100 ) {
    my $d = Date::Discordian->new( epoch => timegm( 0, 0, 0, 1, 2, $year ) );
    my $yold = $year + 1166;
    like( $d->discordian, qr/, Chaos 60 YOLD $yold$/,
        "Mar 1, $year is Chaos 60" );
}

# St. Tib's Day has no season or weekday.
is( $day->season,   undef, "St. Tib's Day has no season" );
is( $day->discoday, undef, "St. Tib's Day has no weekday" );

# The accessors also work as plain functions, given an epoch time.
my $zaraday = timegm( 0, 0, 0, 12, 7, 2000 );
is( Date::Discordian::holyday($zaraday), 'Zaraday', 'holyday($epoch)' );
is( Date::Discordian::season($zaraday), 'Bureaucracy', 'season($epoch)' );
is( Date::Discordian::discoday($zaraday), 'Prickle Prickle', 'discoday($epoch)' );
is( Date::Discordian::yold($zaraday), 3166, 'yold($epoch)' );
is( Date::Discordian::season($tibbs), undef, "season(St. Tib's Day epoch)" );

# St. Tib's Day in a year that is not a leap year is an error.
for my $yold ( 3167, 3066, 3266 ) {
    eval { inverse_discordian("St. Tib's Day YOLD $yold") };
    like( $@, qr/St\. Tib's Day does not exist in YOLD $yold/,
        "St. Tib's Day YOLD $yold is refused" );
}
eval { Date::Discordian->new( discordian => "St. Tib's Day YOLD 3167" ) };
like( $@, qr/does not exist/, 'new() refuses it too' );

done_testing();
