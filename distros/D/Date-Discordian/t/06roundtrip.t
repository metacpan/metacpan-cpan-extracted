use strict;
use warnings;
use Test::More;
use Time::Local qw(timegm);

use Date::Discordian;

# Every day of several years is converted to a Discordian date and back.
# Year choices: normal (2001), leap (2000, 2024, 2400), century non-leap
# (1900, 2100), and a leap year before the Unix epoch (1968).
my @years = ( 1900, 1968, 2000, 2001, 2024, 2100, 2400 );

my @seasons = qw(Chaos Discord Confusion Bureaucracy Aftermath);
my @weekdays =
  ( 'Sweetmorn', 'Boomtime', 'Pungenday', 'Prickle Prickle', 'Setting Orange' );

for my $year (@years) {
    my $is_leap = ( $year % 4 == 0 && ( $year % 100 != 0 || $year % 400 == 0 ) );
    my $days    = $is_leap ? 366 : 365;
    my $start   = timegm( 0, 0, 0, 1, 0, $year );

    my ( %seen, @bad_roundtrip, @bad_order );
    my ( $expect_season, $expect_day, $expect_weekday ) = ( 0, 1, 0 );

    for my $i ( 0 .. $days - 1 ) {
        my $epoch = $start + $i * 86400;
        my $disco = discordian($epoch);
        $seen{$disco}++;

        my $back = inverse_discordian($disco);
        push @bad_roundtrip, "$epoch -> '$disco' -> $back" if $back != $epoch;

        # Expected string, built independently of the module's arithmetic.
        # Day 60 of a leap year is St. Tib's Day: no weekday, and the
        # season and weekday counters do not advance.
        my $expected;
        if ( $is_leap && $i == 59 ) {
            $expected = "St. Tib's Day YOLD " . ( $year + 1166 );
        } else {
            # Holyday names in parentheses are checked in other tests.
            ( my $got = $disco ) =~ s/ \([^)]*\)//;
            $expected =
                "$weekdays[$expect_weekday], $seasons[$expect_season] "
              . "$expect_day YOLD "
              . ( $year + 1166 );
            push @bad_order, "$disco (wanted $expected)" if $got ne $expected;

            $expect_weekday = ( $expect_weekday + 1 ) % 5;
            if ( ++$expect_day > 73 ) {
                $expect_day = 1;
                $expect_season++;
            }
            next;
        }
        push @bad_order, "$disco (wanted $expected)" if $disco ne $expected;
    }

    is( scalar keys %seen, $days, "$year: $days distinct dates" );
    is_deeply( \@bad_roundtrip, [], "$year: every day survives the round trip" );
    is_deeply( \@bad_order, [],
        "$year: seasons, day numbers and weekdays count up in order" );
}

done_testing();
