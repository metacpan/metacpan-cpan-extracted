use strict;
use warnings;
use Test::More;
use Time::Local qw(timegm);
use POSIX qw(tzset);

use Date::Discordian;

sub in_zone {
    my ( $tz, $code ) = @_;
    local $ENV{TZ} = $tz;
    tzset();
    my @r = $code->();
    return wantarray ? @r : $r[0];
}

# 2001-01-01 02:00 UTC. In Kentucky (UTC-5) it is still Dec 31, 2000.
my $epoch = timegm( 0, 0, 2, 1, 0, 2001 );
my $new_year = 'Sweetmorn, Chaos 1 YOLD 3167';
my $old_year = 'Setting Orange, Aftermath 73 YOLD 3166';

# --- Without local, the zone does not matter ---
for my $tz ( 'UTC', 'America/Kentucky/Louisville', 'Pacific/Auckland' ) {
    is( in_zone( $tz, sub { Date::Discordian->new( epoch => $epoch )->discordian } ),
        $new_year, "TZ=$tz, UTC object" );
}

# --- With local, the computer's zone sets the day ---
is( in_zone( 'UTC', sub { Date::Discordian->new( epoch => $epoch, local => 1 )->discordian } ),
    $new_year, 'local in UTC' );
is( in_zone( 'America/Kentucky/Louisville',
        sub { Date::Discordian->new( epoch => $epoch, local => 1 )->discordian } ),
    $old_year, 'local in Kentucky is still the old year' );
is( in_zone( 'Pacific/Auckland',
        sub { Date::Discordian->new( epoch => $epoch, local => 1 )->discordian } ),
    $new_year, 'local in Auckland' );

# A zone ahead of UTC moves the day forward. 2000-12-31 20:00 UTC is
# already Jan 1 in Auckland (UTC+13 in summer).
my $evening = timegm( 0, 0, 20, 31, 11, 2000 );
is( in_zone( 'Pacific/Auckland',
        sub { Date::Discordian->new( epoch => $evening, local => 1 )->discordian } ),
    $new_year, 'local in Auckland is already the new year' );
is( Date::Discordian->new( epoch => $evening )->discordian, $old_year,
    'the same moment in UTC is the old year' );

# --- Every accessor follows the local day ---
in_zone(
    'America/Kentucky/Louisville',
    sub {
        my $d = Date::Discordian->new( epoch => $epoch, local => 1 );
        is( $d->year,     2000,             'year is local' );
        is( $d->month,    12,               'month is local' );
        is( $d->day,      31,               'day is local' );
        is( $d->hour,     21,               'hour is local' );
        is( $d->minute,   0,                'minute is local' );
        is( $d->season,   'Aftermath',      'season is local' );
        is( $d->discoday, 'Setting Orange', 'discoday is local' );
        is( $d->yold,     3166,             'yold is local' );
        is( $d->format('%B %d, %Y'), 'Aftermath 73, 3166', 'format is local' );
        ok( $d->is_local, 'is_local is true' );

        # The instant itself does not change
        is( $d->epoch, $epoch, 'epoch is unchanged' );
        is( $d->ical, '20010101T020000Z', 'ical is always UTC' );
    }
);
ok( !Date::Discordian->new( epoch => $epoch )->is_local, 'is_local is false by default' );

# --- Holydays and St. Tib's Day move with the zone ---
# 2000-03-01 03:00 UTC is still Feb 29 in Kentucky.
my $after_tibbs = timegm( 0, 0, 3, 1, 2, 2000 );
is( in_zone( 'America/Kentucky/Louisville',
        sub { Date::Discordian->new( epoch => $after_tibbs, local => 1 )->discordian } ),
    "St. Tib's Day YOLD 3166", "St. Tib's Day in Kentucky" );
is( Date::Discordian->new( epoch => $after_tibbs )->discordian,
    'Setting Orange, Chaos 60 YOLD 3166', 'Chaos 60 in UTC' );

# 2001-01-06 03:00 UTC is still Mungday (Jan 5) in Kentucky.
my $after_mungo = timegm( 0, 0, 3, 6, 0, 2001 );
is( in_zone( 'America/Kentucky/Louisville',
        sub { Date::Discordian->new( epoch => $after_mungo, local => 1 )->holyday } ),
    'Mungday', 'Mungday in Kentucky' );
is( Date::Discordian->new( epoch => $after_mungo )->holyday, undef, 'not a holyday in UTC' );

# --- Daylight saving time: both sides of the change agree with localtime ---
for my $e ( timegm( 0, 30, 6, 11, 2, 2001 ), timegm( 0, 30, 7, 11, 2, 2001 ) ) {
    my ( $want, $got ) = in_zone(
        'America/New_York',
        sub {
            my @t = localtime($e);
            ( "$t[3]/" . ( $t[4] + 1 ) . " $t[2]",
                Date::Discordian->new( epoch => $e, local => 1 )->day . '/'
                  . Date::Discordian->new( epoch => $e, local => 1 )->month . ' '
                  . Date::Discordian->new( epoch => $e, local => 1 )->hour );
        }
    );
    is( $got, $want, "matches localtime at epoch $e" );
}

# --- Default is now ---
my $now = Date::Discordian->new( local => 1 );
ok( abs( $now->epoch - time ) < 5, 'local with no epoch is now' );

# --- local with a date is an error ---
for my $args ( [ ical => '20010101Z' ], [ year => 2001 ], [ discordian => 'Chaos 1 YOLD 3167' ] ) {
    eval { Date::Discordian->new( @$args, local => 1 ) };
    like( $@, qr/local only works with an epoch/, "refused: local with $args->[0]" );
}

done_testing();
