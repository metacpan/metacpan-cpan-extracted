use strict;
use warnings;
use Test::More;
use Time::Local qw(timegm);
use POSIX qw(tzset);

use Date::Discordian;

# --- Time zones ---
# An epoch time names an instant, and the module reads it as UTC. The
# computer's time zone must not change the answer, even when the local
# date is a day ahead of or behind the UTC date.
my $last_second = timegm( 59, 59, 23, 31, 11, 2000 );    # 2000-12-31 23:59:59 UTC
my $first_second = $last_second + 1;                       # 2001-01-01 00:00:00 UTC

my %expect = (
    $last_second  => 'Setting Orange, Aftermath 73 YOLD 3166',
    $first_second => 'Sweetmorn, Chaos 1 YOLD 3167',
);

for my $tz ( 'UTC', 'America/New_York', 'America/Kentucky/Louisville',
    'Pacific/Auckland', 'Pacific/Kiritimati', 'Pacific/Pago_Pago' )
{
    local $ENV{TZ} = $tz;
    tzset();
    for my $epoch ( sort keys %expect ) {
        is( discordian($epoch), $expect{$epoch}, "TZ=$tz: epoch $epoch" );
        is( Date::Discordian->new( epoch => $epoch )->discordian,
            $expect{$epoch}, "TZ=$tz: object, epoch $epoch" );
    }
}
# The day changes at midnight UTC, to the second.
is( discordian( timegm( 0, 0, 0, 1, 0, 2001 ) - 1 ),
    $expect{$last_second}, 'one second before midnight is still the old day' );
is( discordian( timegm( 0, 0, 0, 1, 0, 2001 ) ),
    $expect{$first_second}, 'midnight starts the new day' );

# Times inside a day all give the same answer
my $noon = timegm( 0, 0, 12, 12, 7, 2000 );
is( discordian($noon), discordian( $noon - 12 * 3600 ), 'noon and midnight agree' );
is( discordian($noon), discordian( $noon + 12 * 3600 - 1 ), 'noon and 23:59:59 agree' );

# Epoch edges
is( discordian(0),  'Sweetmorn, Chaos 1 YOLD 3136', 'epoch 0' );
is( discordian(-1), 'Setting Orange, Aftermath 73 YOLD 3135', 'epoch -1' );

# --- Parsing is forgiving about case and punctuation ---
my $jan1 = timegm( 0, 0, 0, 1, 0, 2000 );
is( inverse_discordian('sweetmorn, chaos 1 yold 3166'), $jan1, 'lower case' );
is( inverse_discordian('SWEETMORN, CHAOS 1 YOLD 3166'), $jan1, 'upper case' );
is( inverse_discordian('Sweetmorn Chaos 1 3166'),       $jan1, 'no commas or YOLD' );
is( inverse_discordian('  Chaos   1   YOLD   3166  '),  $jan1, 'extra spaces' );

# --- Bad input ---
# Each of these is not a Discordian date, and the module refuses it.
my @bad = (
    [ ''                       => 'empty string' ],
    [ 'garbage'                => 'not a date' ],
    [ 'Chaos 74 YOLD 3166'     => 'day 74 does not exist' ],
    [ 'Chaos 0 YOLD 3166'      => 'day 0 does not exist' ],
    [ 'Chaos -3 YOLD 3166'     => 'negative day' ],
    [ 'Chaos 1.5 YOLD 3166'    => 'fractional day' ],
    [ 'Chaos five YOLD 3166'   => 'day is a word' ],
    [ 'Frobnitz 5 YOLD 3166'   => 'no such season' ],
    [ 'Chaos 5'                => 'no year' ],
    [ 'Chaos 5 YOLD 3166 now'  => 'extra words' ],
    [ undef                    => 'undef' ],
    [ "St. Tib's Day"         => "St. Tib's Day with no year" ],
    [ 'Chaos 5 YOLD abc'       => 'year is a word' ],
);

{
    for my $case (@bad) {
        my ( $input, $why ) = @$case;
        my @warnings;
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        my $result = eval { inverse_discordian($input) };
        ok( $@ && !defined $result, "refused: " . ( $input // 'undef' ) . " ($why)" );
        is_deeply( \@warnings, [], '  and with no warnings' );
    }
}

# --- Bad epoch values ---
{
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    my $result = eval { discordian('abc') };
    like( $@, qr/Not an epoch time/, 'a non-numeric epoch is refused' );
    eval { Date::Discordian->new( discordian => 'garbage' ) };
    ok( $@, 'new() refuses a bad discordian string' );
    eval { Date::Discordian::season('abc') };
    like( $@, qr/Not an epoch time/, 'season() refuses a non-numeric epoch' );
}

done_testing();
