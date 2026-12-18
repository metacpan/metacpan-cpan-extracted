use strict;
use warnings;
use Test::More;
use Time::Local qw(timegm);

use Date::Discordian;

# The module does its own calendar arithmetic. Check it against perl's
# gmtime and Time::Local, one day at a time, from 1902 to 2200, and at odd
# times of day.
my ( $bad_forward, $bad_back ) = ( 0, 0 );
my $start = timegm( 0, 0, 0, 1, 0, 1902 );
my $end   = timegm( 0, 0, 0, 1, 0, 2200 );
my $n     = 0;
for ( my $t = $start ; $t < $end ; $t += 86400 ) {
    $n++;
    my ( $s, $mi, $h, $d, $m, $y ) = gmtime( $t + 12345 );
    my $o = Date::Discordian->new( epoch => $t + 12345 );
    $bad_forward++
      unless $o->year == $y + 1900 && $o->month == $m + 1 && $o->day == $d
      && $o->hour == $h && $o->minute == $mi && $o->second == $s;
    my $made =
      Date::Discordian->new( year => $y + 1900, month => $m + 1, day => $d );
    $bad_back++ unless $made->epoch == timegm( 0, 0, 0, $d, $m, $y + 1900 );
}
cmp_ok( $n, '>', 100000, "checked $n days" );
is( $bad_forward, 0, 'epoch to date and time agrees with gmtime' );
is( $bad_back,    0, 'date to epoch agrees with Time::Local' );

# Fractional seconds are cut down, also before 1970
is( Date::Discordian->new( epoch => 1.9 )->second,  1,  '1.9 seconds' );
is( Date::Discordian->new( epoch => -0.5 )->second, 59, '-0.5 seconds' );

# Dates far outside the Unix epoch
is( Date::Discordian->new( ical => '10660105Z' )->discordian,
    'Setting Orange (Mungday), Chaos 5 YOLD 2232', 'Jan 5, 1066' );
is( Date::Discordian->new( ical => '99991231Z' )->ical, '99991231Z', 'year 9999' );

done_testing();
