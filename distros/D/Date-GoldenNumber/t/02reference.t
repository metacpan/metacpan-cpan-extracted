use strict;
use warnings;
use Test::More;

use Date::GoldenNumber;

# Values given in the documentation and in printed tables.
my %known = ( 1992 => 17, 1996 => 2, 2000 => 6, 1900 => 1, 2026 => 13, 1 => 2, 0 => 1, -1 => 19 );
for my $year ( sort { $a <=> $b } keys %known ) {
    is( golden($year), $known{$year}, "golden($year) is $known{$year}" );
}

# The golden number counts the years of the 19-year Metonic cycle: it goes
# up by one each year, from 1 to 19, then starts again at 1.
my $steps = 1;
for my $year ( -1000 .. 5000 ) {
    my ( $g, $next ) = ( golden($year), golden( $year + 1 ) );
    $steps = 0, diag("$year: $g then $next"), last
        unless $next == ( $g == 19 ? 1 : $g + 1 );
}
ok( $steps, 'goes up by one each year and wraps from 19 to 1, -1000 to 5000' );

# Against DateTime::Event::Easter's golden_number, when it is installed.
SKIP: {
    skip 'DateTime::Event::Easter is not installed', 1
        unless eval { require DateTime::Event::Easter; 1 };
    # Year 0 is left out: DateTime::Event::Easter 1.09's golden_number(0)
    # croaks ("Year value '' should be numeric"), because it sets a missing
    # year with ||=, which also catches 0.
    my @diff = grep { golden($_) != DateTime::Event::Easter::golden_number($_) }
        grep { $_ != 0 } -500 .. 5000;
    is_deeply( \@diff, [], 'agrees with DateTime::Event::Easter for -500 to 5000, except year 0' );
}

# Errors come from the caller's line.
for my $case ( [ [], qr/^golden: a year is required at \Q${\ __FILE__}\E line/ ],
    [ ['x'],    qr/^golden: year 'x' is not an integer at \Q${\ __FILE__}\E line/ ],
    [ ['1e3'],  qr/^golden: year '1e3' is not an integer/ ],
    [ [1996.5], qr/^golden: year '1996\.5' is not an integer/ ] ) {
    my ( $args, $want ) = @$case;
    eval { golden(@$args) };
    like( $@, $want, 'golden(' . join( ',', @$args ) . ') croaks' );
}
{
    eval { golden( [] ) };
    like( $@, qr/^golden: year .* is not an integer/, 'golden([]) croaks' );
    eval { golden( 1, 2 ) };
    like( $@, qr/^golden: takes one year/, 'golden(1, 2) croaks' );
}

done_testing();
