use strict;
use warnings;
use Test::More;

use Date::GoldenNumber;

is( golden(1996), 2, "golden(1996) is 2" );
is( golden(2000), 6, "golden(2000) is 6" );
is( golden(1900), 1, "golden(1900) is 1" );

# The golden number is 1 .. 19 and repeats every 19 years (the Metonic cycle).
my $bad = 0;
for my $y ( -50 .. 3000 ) {
    my $g = golden($y);
    $bad++ if $g < 1 || $g > 19 || $g != golden( $y + 19 );
}
is( $bad, 0, 'golden number is 1..19 and has period 19' );

is( golden(0),  1,  'year 0' );
is( golden(-1), 19, 'year -1 wraps to 19' );
is( golden('1996'), 2, 'a string year works' );

eval { golden() };
like( $@, qr/year is required/, 'no argument croaks' );
eval { golden(undef) };
like( $@, qr/year is required/, 'undef croaks' );
eval { golden('abc') };
like( $@, qr/not an integer/, 'text croaks' );
eval { golden(1996.5) };
like( $@, qr/not an integer/, 'fraction croaks' );

done_testing();
