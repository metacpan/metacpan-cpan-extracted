use strict;
use warnings;
use Test::More;

use Date::Leapyear;

# isleap() against an independent method: a year is leap when it has 366
# days. Days are counted with Howard Hinnant's days_from_civil, which
# never looks at the leap year rule directly.

sub floor_div {
    my ( $a, $b ) = @_;
    my $q = int( $a / $b );
    $q-- if $q * $b > $a;
    return $q;
}

sub days_from_civil {
    my ( $y, $m, $d ) = @_;
    $y -= 1 if $m <= 2;
    my $era = floor_div( $y, 400 );
    my $yoe = $y - $era * 400;
    my $doy = int( ( 153 * ( $m > 2 ? $m - 3 : $m + 9 ) + 2 ) / 5 ) + $d - 1;
    my $doe = $yoe * 365 + int( $yoe / 4 ) - int( $yoe / 100 ) + $doy;
    return $era * 146097 + $doe;
}

my @wrong;
for my $year ( -4000 .. 12000 ) {
    my $days = days_from_civil( $year + 1, 1, 1 ) - days_from_civil( $year, 1, 1 );
    my $want = $days == 366 ? 1 : 0;
    push @wrong, $year unless isleap($year) == $want;
}
is_deeply( \@wrong, [], 'every year from -4000 to 12000 agrees with a day count' );

# The famous ones
is( isleap(1600), 1, '1600 is leap' );
is( isleap(1700), 0, '1700 is not' );
is( isleap(1900), 0, '1900 is not' );
is( isleap(2000), 1, '2000 is leap' );
is( isleap(2100), 0, '2100 is not' );
is( isleap(0),    1, 'year 0 (1 BC) is leap' );
is( isleap(-1),   0, 'year -1 is not' );
is( isleap(-4),   1, 'year -4 is leap' );
is( isleap(-100), 0, 'year -100 is not' );
is( isleap(-400), 1, 'year -400 is leap' );

# Strings of digits, as from a form or a file
is( isleap('2024'),  1, "'2024' is leap" );
is( isleap('+2024'), 1, "'+2024' is leap" );
is( isleap('02024'), 1, "'02024' is leap" );

# Against modules that are often installed, when they are
SKIP: {
    skip 'Time::Piece is not installed', 1 unless eval { require Time::Piece; 1 };
    my @diff = grep { isleap($_) != ( Time::Piece->strptime( "$_-06-01", '%Y-%m-%d' )->is_leap_year ? 1 : 0 ) }
      1970 .. 2037;
    is_deeply( \@diff, [], 'agrees with Time::Piece for 1970 to 2037' );
}
SKIP: {
    skip 'DateTime is not installed', 1 unless eval { require DateTime; 1 };
    my @diff = grep { isleap($_) != ( DateTime->new( year => $_ )->is_leap_year ? 1 : 0 ) } 1 .. 9999;
    is_deeply( \@diff, [], 'agrees with DateTime for 1 to 9999' );
}

done_testing();
