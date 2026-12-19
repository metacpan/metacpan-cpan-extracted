use strict;
use warnings;
use Test::More;

BEGIN { use_ok('Date::SundayLetter'); }

is( Date::SundayLetter::parameter(1993), 6, "Displacement in the 1900s" );
is( Date::SundayLetter::parameter(1946), 6, "Displacement in the 1900s" );
is( Date::SundayLetter::parameter(1963), 6, "Displacement in the 1900s" );
is( Date::SundayLetter::parameter(1854), 0, "Displacement in the 1800s" );
is( Date::SundayLetter::parameter(1712), 1, "Displacement in the 1700s" );

# The parameter only changes at the start of a century, and repeats every
# 400 years.
for my $y ( 1600 .. 2399 ) {
    next if $y % 100 == 0;
    is( Date::SundayLetter::parameter($y), Date::SundayLetter::parameter( $y - $y % 100 ),
        "parameter($y) is the same as for its century" ) or last;
}
# The definition, with POSIX floor (so years before 1 AD round down too):
# S = floor(year / 100), parameter = (floor(S / 4) - S) mod 7.
use POSIX ();
my $matches = 1;
for my $y ( -800 .. 2400 ) {
    my $S    = POSIX::floor( $y / 100 );
    my $want = ( POSIX::floor( $S / 4 ) - $S ) % 7;
    $matches = 0, diag("parameter($y)"), last unless Date::SundayLetter::parameter($y) == $want;
}
ok( $matches, 'parameter() matches its definition for every year from -800 to 2400' );

use Date::SundayLetter qw(parameter);
is( parameter(2000), Date::SundayLetter::parameter(2000), 'parameter can be imported' );

eval { Date::SundayLetter::parameter('x') };
like( $@, qr/^Year must be an integer, not 'x'/, 'parameter() checks the year' );
eval { Date::SundayLetter::parameter( 1, 2 ) };
like( $@, qr/^parameter\(\) takes one year/, 'parameter() takes one year' );

done_testing();
