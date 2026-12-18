use strict;
use warnings;
use Test::More;

use Date::Passover;

my ( $month, $day ) = passover(1996);
is( $month, 4, "Passover 1996 - Month" );
is( $day,   4, "Passover 1996 - Day" );

my %known = (
    1900 => [ 4, 14 ],
    2000 => [ 4, 20 ],
    2015 => [ 4, 4 ],
    2024 => [ 4, 23 ],
    2025 => [ 4, 13 ],
    2100 => [ 4, 24 ],
);
for my $year ( sort keys %known ) {
    my @got = passover($year);
    is_deeply( \@got, $known{$year}, "Passover $year" );
}

# Passover falls between 26 March and 25 April in our era.
my $outside = 0;
for my $year ( 1900 .. 2100 ) {
    my ( $m, $d ) = passover($year);
    my $n = $m == 3 ? $d - 31 : $d;    # days since 31 March
    $outside++ if $n < -5 || $n > 25;
}
is( $outside, 0, 'Passover is always 26 Mar to 25 Apr, years 1900-2100' );

done_testing();
