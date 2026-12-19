use strict;
use warnings;
use Test::More;
use Time::Local qw(timegm);

use Date::GoldenNumber;

# The EXAMPLE in the POD: the Rosh Hashanah formula that Date::Passover
# 1.x used for 1900 to 2099. This is the same code as the POD, so the
# example is known to work.

sub rosh_hashanah {
    my $year = shift;
    my $g    = golden($year);
    my $y    = $year - 1900;

    # Day of September, with a fraction
    my $day = 6.057778996 + 1.554241797 * ( ( 12 * $g ) % 19 )
        + 0.25 * ( $y % 4 ) - 0.003177794 * $y;

    # Postponements. The weekday of September int($day), 0 = Sunday.
    my $dow = ( gmtime( timegm( 0, 0, 12, 1, 8, $year ) + ( int($day) - 1 ) * 86400 ) )[6];
    my $frac = $day - int($day);
    if ( $dow == 0 || $dow == 3 || $dow == 5 ) {
        $day++;
    }
    elsif ( $dow == 1 && $frac >= 23269 / 25920 && ( 12 * $g ) % 19 > 11 ) {
        $day++;
    }
    elsif ( $dow == 2 && $frac >= 1367 / 2160 && ( 12 * $g ) % 19 > 6 ) {
        $day += 2;
    }

    $day = int($day);
    return $day > 30 ? ( 10, $day - 30 ) : ( 9, $day );
}

# Rosh Hashanah dates from the exact Hebrew calendar in Date::Passover 2.x,
# which matches Python convertdate for every year from 1 to 9999. The
# October dates are the ones the 1.x code got wrong.
my %known = (
    1900 => [ 9, 24 ], 1902 => [ 10, 2 ], 1950 => [ 9, 12 ], 1978 => [ 10, 2 ],
    1996 => [ 9, 14 ], 2000 => [ 9, 30 ], 2001 => [ 9, 18 ], 2026 => [ 9, 12 ],
    2076 => [ 9, 28 ], 2099 => [ 9, 15 ],
);
for my $year ( sort keys %known ) {
    is_deeply( [ rosh_hashanah($year) ], $known{$year},
        "example gives Rosh Hashanah $year as @{ $known{$year} }" );
}

# Against Date::Passover, every year the formula covers, when it is installed.
SKIP: {
    skip 'Date::Passover is not installed', 1 unless eval { require Date::Passover; 1 };
    my @diff;
    for my $year ( 1900 .. 2099 ) {
        my @want = Date::Passover::roshhashanah($year);
        my @got  = rosh_hashanah($year);
        push @diff, "$year: example @got, Date::Passover @want" if "@got" ne "@want";
    }
    is_deeply( \@diff, [], 'example agrees with Date::Passover for 1900-2099' );
}

# The POD has this example.
{
    open my $fh, '<', 'lib/Date/GoldenNumber.pm' or die $!;
    my $pod = do { local $/; <$fh> };
    like( $pod, qr/^=head1 EXAMPLE: ROSH HASHANAH$/m, 'POD has the EXAMPLE section' );
    like( $pod, qr/\Q6.057778996 + 1.554241797 * ( ( 12 * \E\$g\Q ) % 19 )\E/, 'POD has the formula' );
}

done_testing();
