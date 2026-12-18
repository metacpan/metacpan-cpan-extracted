use strict;
use warnings;
use Test::More;
use Time::Local qw(timegm);

use Date::Discordian;

my $jan1 = timegm( 0, 0, 0, 1, 0, 2000 );    # Sweetmorn, Chaos 1 YOLD 3166

# --- Right weekdays and holydays parse ---
is( inverse_discordian('Sweetmorn, Chaos 1 YOLD 3166'), $jan1, 'right weekday' );
is( inverse_discordian('sweetmorn, chaos 1 yold 3166'), $jan1, 'right weekday, lower case' );
is( inverse_discordian('Chaos 1 YOLD 3166'),            $jan1, 'no weekday at all' );
is( inverse_discordian('Prickle-Prickle, Chaos 4 YOLD 3166'),
    $jan1 + 3 * 86400, "ddate's Prickle-Prickle spelling" );
is( inverse_discordian('Setting Orange (Mungday), Chaos 5 YOLD 3167'),
    timegm( 0, 0, 0, 5, 0, 2001 ), 'right holyday' );
is( inverse_discordian('Setting Orange (Mungoday), Chaos 5 YOLD 3167'),
    timegm( 0, 0, 0, 5, 0, 2001 ), 'old holyday spelling' );
is( inverse_discordian('Chaos 5 YOLD 3167'),
    timegm( 0, 0, 0, 5, 0, 2001 ), 'holyday left out' );

# Every day of a leap year and a normal year survives with its weekday,
# which the round-trip test also covers. Here, check that each wrong
# weekday is refused on every day of 2000.
my @days = ( 'Sweetmorn', 'Boomtime', 'Pungenday', 'Prickle Prickle', 'Setting Orange' );
my ( $accepted_wrong, $refused_right ) = ( 0, 0 );
for my $i ( 0 .. 365 ) {
    my $d     = Date::Discordian->new( epoch => $jan1 + $i * 86400 );
    my $right = $d->discoday // next;
    ( my $rest = $d->discordian ) =~ s/^\Q$right\E//;
    for my $wd (@days) {
        my $ok = eval { inverse_discordian( $wd . $rest ); 1 };
        $accepted_wrong++ if $ok  && $wd ne $right;
        $refused_right++  if !$ok && $wd eq $right;
    }
}
is( $accepted_wrong, 0, 'no wrong weekday is accepted in 2000' );
is( $refused_right,  0, 'no right weekday is refused in 2000' );

# --- Wrong weekdays and holydays are errors ---
my @bad = (
    [ 'Boomtime, Chaos 1 YOLD 3166', qr/is a Sweetmorn, not a Boomtime/ ],
    [ 'Setting Orange (Chaoflux), Chaos 5 YOLD 3167', qr/is Mungday, not Chaoflux/ ],
    [ 'Sweetmorn (Mungday), Chaos 6 YOLD 3167', qr/is not a holyday/ ],
    [ "Sweetmorn, St. Tib's Day YOLD 3166", qr/St\. Tib's Day has no weekday/ ],
    [ "St. Tib's Day (Mungday) YOLD 3166", qr/is not a holyday/ ],
);
for my $case (@bad) {
    my ( $input, $why ) = @$case;
    eval { inverse_discordian($input) };
    like( $@, $why, "refused: '$input'" );
}

# new() refuses them too
eval { Date::Discordian->new( discordian => 'Boomtime, Chaos 1 YOLD 3166' ) };
like( $@, qr/not a Boomtime/, 'new() refuses a wrong weekday' );

done_testing();
