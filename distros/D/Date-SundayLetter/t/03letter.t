use strict;
use warnings;
use Test::More;

BEGIN { use_ok('Date::SundayLetter'); }

is( letter(2000), 'BA', 'Letter in 2000' );
is( letter(2001), 'G',  'Letter in 2001' );
is( letter(2002), 'F',  'Letter in 2002' );
is( letter(2003), 'E',  'Letter in 2003' );
is( letter(2004), 'DC', 'Letter in 2004' );
is( letter(1612), 'AG', 'Letter in 1612' );
is( letter(1805), 'F',  'Letter in 1805' );
is( letter(2112), 'CB', 'Letter in 2112' );
is( letter(1727), 'E',  'Letter in 1727' );
is( letter(2419), 'F',  'Letter in 2419' );

# Century years: only every fourth one is a leap year.
is( letter(1900), 'G',  'Letter in 1900 (not a leap year)' );
is( letter(2100), 'C',  'Letter in 2100 (not a leap year)' );
is( letter(1600), 'BA', 'Letter in 1600 (a leap year)' );

# The three names give the same answer.
for my $year ( 1996, 2000, 2026 ) {
    is( sundayletter($year), letter($year), "sundayletter($year) equals letter($year)" );
    is( Date::SundayLetter::sundayletters($year), letter($year), "sundayletters($year), the old name" );
}

# Every year is one letter, or two in a leap year, from A to G, and the
# letters repeat every 400 years.
my $shape = 1;
for my $year ( 1 .. 2400 ) {
    my $l = letter($year);
    my $leap = ( $year % 4 == 0 && $year % 100 != 0 ) || $year % 400 == 0;
    $shape = 0, last unless $l =~ ( $leap ? qr/\A[A-G]{2}\z/ : qr/\A[A-G]\z/ );
    $shape = 0, last unless $l eq letter( $year + 400 );
}
ok( $shape, 'one letter (two in leap years), repeating every 400 years' );

done_testing();
