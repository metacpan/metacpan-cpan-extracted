use strict;
use warnings;
use Test::More;

BEGIN {
    use_ok('Date::Discordian');
}

my $disco = Date::Discordian->new( disco => 'sweetmorn, chaos 1, YOLD 3166' );
is( $disco->ical,     '20000101Z', 'Valid Date::ICal object' );
is( $disco->discoday, 'Sweetmorn', "Get back what we set." );
is( $disco->season,   'Chaos',     "Get back what we set." );
is( $disco->yold,     '3166',      "Get back what we set." );
my $ical = Date::Discordian->new( ical => '20010103Z' );
is( $ical->discordian, 'Pungenday, Chaos 3 YOLD 3167', 'ical constructor' );
is( $ical->discoday, 'Pungenday', 'OO interface to date components' );
is( $ical->season,   'Chaos',     'OO interface to date components' );
is( $ical->yold,     '3167',      'OO interface to date components' );

# Date components and conversions, now that the module stands alone
my $d = Date::Discordian->new( ical => '20010103T123456Z' );
is( $d->year,   2001, 'year' );
is( $d->month,  1,    'month' );
is( $d->day,    3,    'day' );
is( $d->hour,   12,   'hour' );
is( $d->minute, 34,   'minute' );
is( $d->second, 56,   'second' );
is( $d->ical, '20010103T123456Z', 'ical with a time' );
is( Date::Discordian->new( epoch => $d->epoch )->ical, $d->ical, 'epoch round trip' );
is( Date::Discordian->new( year => 2001, month => 1, day => 3 )->ical,
    '20010103Z', 'year, month and day constructor' );
is( Date::Discordian->new( epoch => -1 )->ical, '19691231T235959Z', 'before 1970' );

for my $bad ( { ical => '2001' }, { ical => '20010230Z' }, { year => 2001, month => 13 },
    { year => 2001, month => 2, day => 29 }, { epoch => 'x' } )
{
    eval { Date::Discordian->new(%$bad) };
    ok( $@, 'refused: ' . join( ',', %$bad ) );
}
done_testing();
