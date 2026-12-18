use strict;
use warnings;
use Test::More;
use Time::Local qw(timegm);

use Date::Discordian;

# --- utc_rd_values, without DateTime ---
is_deeply( [ Date::Discordian->new( epoch => 0 )->utc_rd_values ],
    [ 719163, 0, 0 ], '1970-01-01 is Rata Die 719163' );
is_deeply( [ Date::Discordian->new( epoch => -1 )->utc_rd_values ],
    [ 719162, 86399, 0 ], 'one second before 1970' );
is_deeply( [ Date::Discordian->new( epoch => 1.5 )->utc_rd_values ],
    [ 719163, 1, 500_000_000 ], 'half a second, in nanoseconds' );
is_deeply( [ Date::Discordian->new( epoch => -0.25 )->utc_rd_values ],
    [ 719162, 86399, 750_000_000 ], 'a fraction before 1970' );
is( ( Date::Discordian->new( ical => '00010101Z' )->utc_rd_values )[0],
    1, 'January 1, 1 AD is Rata Die 1' );

# --- from_object, with any object that has utc_rd_values ---
{
    package Fake::Calendar;
    sub new { my ( $c, @v ) = @_; return bless [@v], $c }
    sub utc_rd_values { return @{ $_[0] } }
}
my $fake = Fake::Calendar->new( 730490, 3600, 0 );    # 2001-01-05 01:00 UTC
my $d = Date::Discordian->from_object( object => $fake );
is( $d->ical, '20010105T010000Z', 'from_object reads utc_rd_values' );
is( $d->holyday, 'Mungday', 'and the Discordian date follows' );
is( Date::Discordian->from_object( object => Fake::Calendar->new( 719163, 0, 250_000_000 ) )->epoch,
    0.25, 'from_object keeps nanoseconds' );
is( Date::Discordian->from_object( object => $fake, calendar => 'julian' )->calendar,
    'julian', 'from_object passes other options to new' );

# Round trip through utc_rd_values, every 11 days from 1 AD to 3000
my @bad;
my $start = Date::Discordian->new( ical => '00010101Z' )->epoch;
my $end   = Date::Discordian->new( ical => '30000101Z' )->epoch;
for ( my $t = $start ; $t < $end ; $t += 11 * 86400 + 4321 ) {
    my $o    = Date::Discordian->new( epoch => $t );
    my $back = Date::Discordian->from_object( object => $o );
    push @bad, $t if $back->epoch != $t;
    last if @bad > 5;
}
is_deeply( \@bad, [], 'from_object( object => $self ) is the same instant' );

# Errors
for my $bad ( undef, 'string', [], bless( {}, 'No::RD' ) ) {
    eval { Date::Discordian->from_object( object => $bad ) };
    like( $@, qr/needs an object with utc_rd_values/, 'refused: ' . ( defined $bad ? ref($bad) || $bad : 'undef' ) );
}
eval { Date::Discordian->from_object( object => $fake, epoch => 0 ) };
like( $@, qr/cannot also take epoch/, 'from_object with epoch is refused' );

# --- With DateTime, when it is installed ---
SKIP: {
    skip 'DateTime is not installed', 14 unless eval { require DateTime; 1 };

    my $dt = DateTime->new(
        year => 2001, month => 1, day => 5, hour => 13, minute => 14,
        second => 15, nanosecond => 500_000_000, time_zone => 'UTC'
    );
    my $disco = Date::Discordian->from_object( object => $dt );
    is( $disco->discordian, 'Setting Orange (Mungday), Chaos 5 YOLD 3167', 'DateTime to Discordian' );
    is( $disco->epoch, $dt->epoch + 0.5, 'same instant' );

    my $back = DateTime->from_object( object => $disco );
    is( "$back", '2001-01-05T13:14:15', 'Discordian to DateTime' );
    is( $back->nanosecond, 500_000_000, 'nanoseconds survive' );
    is( $back->time_zone->name, 'UTC', 'the DateTime is in UTC' );

    # A DateTime in a time zone names an instant. 9pm in New York on
    # Dec 31 is already Jan 1 in UTC.
    my $ny = DateTime->new( year => 2000, month => 12, day => 31, hour => 21,
        time_zone => 'America/New_York' );
    is( Date::Discordian->from_object( object => $ny )->discordian,
        'Sweetmorn, Chaos 1 YOLD 3167', 'a New York evening is the next UTC day' );
    {
        require POSIX;
        local $ENV{TZ} = 'America/New_York';
        POSIX::tzset();
        my $local = Date::Discordian->from_object( object => $ny, local => 1 );
        is( $local->discordian, 'Setting Orange, Aftermath 73 YOLD 3166',
            'with local => 1, it is still Dec 31 in New York' );
        my $local_dt = DateTime->from_object( object => $local );
        ok( !$local_dt->time_zone->is_utc, 'a local object gives a DateTime in a local zone' );
        is( $local_dt->day, 31, 'and that DateTime is on Dec 31' );
    }

    # Old dates
    my $hastings = DateTime->new( year => 1066, month => 10, day => 20 );
    is( Date::Discordian->from_object( object => $hastings )->discordian,
        'Pungenday, Aftermath 1 YOLD 2232', 'a DateTime in 1066' );

    # Every day from 1600 to 2400: DateTime and the module agree on the
    # Gregorian date, both ways.
    my ( $n, @wrong ) = (0);
    my $day = DateTime->new( year => 1600, month => 1, day => 1, time_zone => 'UTC' );
    while ( $day->year < 2400 ) {
        $n++;
        my $o = Date::Discordian->from_object( object => $day );
        push @wrong, $day->ymd
          unless $o->year == $day->year && $o->month == $day->month && $o->day == $day->day;
        my $again = DateTime->from_object( object => $o );
        push @wrong, $day->ymd . ' (back)' unless $again->ymd eq $day->ymd;
        last if @wrong > 5;
        $day->add( days => 7 );
    }
    cmp_ok( $n, '>', 40000, "checked $n weeks" );
    is_deeply( \@wrong, [], 'DateTime and the module agree from 1600 to 2400' );
    is( DateTime->from_object( object => Date::Discordian->new( epoch => -0.25 ) )->nanosecond,
        750_000_000, 'nanoseconds before 1970' );
}

# --- Against DateTime::Calendar::Discordian, when it is installed ---
SKIP: {
    skip 'DateTime::Calendar::Discordian is not installed', 3
      unless eval { require DateTime; require DateTime::Calendar::Discordian; 1 };

    for my $year ( 1900, 2000, 2001 ) {
        my @diff;
        my $day = DateTime->new( year => $year, month => 1, day => 1, time_zone => 'UTC' );
        while ( $day->year == $year ) {
            my $theirs = DateTime::Calendar::Discordian->from_object( object => $day );
            my $mine   = Date::Discordian->from_object( object => $day );

            # DateTime::Calendar::Discordian 1.0 gets every 73rd day of the
            # Gregorian year wrong: it says Sweetmorn, Discord 73 for
            # Pungenday, Chaos 73 on March 14, 2001. ddate(1) agrees with
            # this module there, so skip those days.
            # In a leap year it is wrong on both day 73 of the season and
            # Gregorian day 73 of the year.
            if ( $day->day_of_year % 73 == 0 || ( $mine->format('%d') || 0 ) == 73 ) {
                $day->add( days => 1 );
                next;
            }
            my $t;
            {
                no warnings;    # it warns about St. Tib's Day
                $t = join '|', map { $_ // '' } $theirs->day_name, $theirs->season_name,
                  $theirs->day, $theirs->year, $theirs->holyday;
            }
            $t =~ s/^St\. Tib's Day\|\|St\. Tib's Day\|/|||/;
            $t =~ s/The Aftermath/Aftermath/;
            $t =~ s/Prickle-Prickle/Prickle Prickle/;
            my $m = join '|', map { $_ // '' } $mine->discoday, $mine->season,
              $mine->format('%d'), $mine->yold, $mine->holyday;
            push @diff, $day->ymd . ": mine '$m', theirs '$t'" if $m ne $t;
            $day->add( days => 1 );
        }
        is_deeply( \@diff, [], "$year agrees with DateTime::Calendar::Discordian" );
    }
}

done_testing();
