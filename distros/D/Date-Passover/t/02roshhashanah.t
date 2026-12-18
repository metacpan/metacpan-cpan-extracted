use strict;
use warnings;
use Test::More;

use Date::Passover;

# Cases from the early bug reports (Peter Kankowski's fixes).
my %known = (
    1996 => [ 9,  14 ],
    2005 => [ 10, 4 ],
    2016 => [ 10, 3 ],
    1900 => [ 9,  24 ],
    1978 => [ 10, 2 ],
    2076 => [ 9, 28 ],
);

for my $year ( sort keys %known ) {
    my ( $month, $day ) = roshhashanah($year);
    is( $month, $known{$year}[0], "Rosh Hashanah $year month" );
    is( $day,   $known{$year}[1], "Rosh Hashanah $year day" );
}

# Rosh Hashanah falls between 5 September and 5 October in our era
# (the Hebrew and Gregorian calendars drift apart over millennia).
my $outside = 0;
for my $year ( 1900 .. 2100 ) {
    my ( $m, $d ) = roshhashanah($year);
    my $n = $m == 9 ? $d : 30 + $d;    # days since 31 August
    $outside++ if $n < 5 || $n > 35;
}
is( $outside, 0, 'Rosh Hashanah is always 5 Sep to 5 Oct, years 1900-2100' );

done_testing();
