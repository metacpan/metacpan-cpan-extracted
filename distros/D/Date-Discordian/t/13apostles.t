use strict;
use warnings;
use Test::More;
use Time::Local qw(timegm);

use Date::Discordian;

sub on {
    my ( $y, $m, $d ) = @_;
    return Date::Discordian->new( year => $y, month => $m, day => $d );
}

# Season, apostle, the apostle holyday (day 5) and the season holyday (day 50)
my @seasons = (
    [ 'Chaos',       'Hung Mung',            [ 1, 5 ],   [ 2, 19 ] ],
    [ 'Discord',     'Dr. Van Van Mojo',     [ 3, 19 ],  [ 5, 3 ] ],
    [ 'Confusion',   'Sri Syadasti',         [ 5, 31 ],  [ 7, 15 ] ],
    [ 'Bureaucracy', 'Zarathud',             [ 8, 12 ],  [ 9, 26 ] ],
    [ 'Aftermath',   'The Elder Malaclypse', [ 10, 24 ], [ 12, 8 ] ],
);

for my $year ( 2001, 2000 ) {
    for my $s (@seasons) {
        my ( $season, $apostle, $five, $fifty ) = @$s;

        my $a = on( $year, @$five );
        is( $a->apostle,      $apostle,  "$year $season 5: apostle" );
        is( $a->holyday_type, 'apostle', "$year $season 5: apostle holyday" );

        my $f = on( $year, @$fifty );
        is( $f->apostle,      $apostle, "$year $season 50: same apostle all season" );
        is( $f->holyday_type, 'season', "$year $season 50: season holyday" );
    }
}

# Every day of a season has its apostle, and only holydays have a type.
my ( @wrong_apostle, @wrong_type );
my $start = timegm( 0, 0, 0, 1, 0, 2001 );
for my $i ( 0 .. 364 ) {
    my $d = Date::Discordian->new( epoch => $start + $i * 86400 );
    my ($s) = grep { $_->[0] eq $d->season } @seasons;
    push @wrong_apostle, $d->discordian if $d->apostle ne $s->[1];
    my $want = !defined $d->holyday ? undef : $d->format('%d') == 5 ? 'apostle' : 'season';
    push @wrong_type, $d->discordian
      if ( $d->holyday_type // '' ) ne ( $want // '' );
}
is_deeply( \@wrong_apostle, [], 'every day of 2001 has its season\'s apostle' );
is_deeply( \@wrong_type,    [], 'holyday_type is set on the ten holydays only' );

# An ordinary day has an apostle but no holyday type
my $plain = on( 2001, 1, 6 );
is( $plain->apostle, 'Hung Mung', 'ordinary day: apostle' );
is( $plain->holyday_type, undef, 'ordinary day: no holyday type' );

# St. Tib's Day has no season, so no apostle
my $tibbs = on( 2000, 2, 29 );
is( $tibbs->apostle,      undef, "St. Tib's Day: no apostle" );
is( $tibbs->holyday_type, undef, "St. Tib's Day: no holyday type" );

# Plain functions with an epoch time, like the other accessors
my $zaraday = timegm( 0, 0, 0, 12, 7, 2000 );
is( Date::Discordian::apostle($zaraday),      'Zarathud', 'apostle($epoch)' );
is( Date::Discordian::holyday_type($zaraday), 'apostle',  'holyday_type($epoch)' );
eval { Date::Discordian::apostle('abc') };
like( $@, qr/Not an epoch time/, 'apostle() refuses a non-numeric epoch' );

# Local time moves the apostle holyday too. 2001-01-06 03:00 UTC is
# still Jan 5 in Kentucky.
{
    require POSIX;
    local $ENV{TZ} = 'America/Kentucky/Louisville';
    POSIX::tzset();
    my $d = Date::Discordian->new( epoch => timegm( 0, 0, 3, 6, 0, 2001 ), local => 1 );
    is( $d->holyday_type, 'apostle', 'apostle holyday in Kentucky' );
}

done_testing();
