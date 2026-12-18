use strict;
use warnings;
use Test::More;

use Date::Passover;

# Compare every year from 1 to 9999 with a table made by the Python
# convertdate library (see t/data/README), and check that Rosh Hashanah
# and Passover agree with each other: Passover is always 163 days
# before the Rosh Hashanah in the same Gregorian year.

my $file = 't/data/hebrew-reference.txt';
open my $fh, '<', $file or BAIL_OUT("Cannot read $file: $!");

my ( $rows, $rh_bad, $pass_bad, $gap_bad ) = ( 0, 0, 0, 0 );
my @examples;
while ( my $line = <$fh> ) {
    next if $line =~ /^#/;
    my ( $year, $rm, $rd, $pm, $pd ) = split ' ', $line;
    $rows++;

    my @rh = roshhashanah($year);
    my @pa = passover($year);
    if ( "@rh" ne "$rm $rd" ) {
        $rh_bad++;
        push @examples, "RH $year got @rh expected $rm $rd";
    }
    if ( "@pa" ne "$pm $pd" ) {
        $pass_bad++;
        push @examples, "Passover $year got @pa expected $pm $pd";
    }

    my $gap = roshhashanah($year)->rd - passover($year)->rd;
    $gap_bad++ if $gap != 163;
}
close $fh;

is( $rows,     9999, 'reference table has years 1 to 9999' );
is( $rh_bad,   0,    'Rosh Hashanah matches the reference' )
  or diag( join "\n", grep {/^RH/} @examples[ 0 .. ( $#examples < 9 ? $#examples : 9 ) ] );
is( $pass_bad, 0,    'Passover matches the reference' )
  or diag( join "\n", grep {/^Pass/} @examples[ 0 .. ( $#examples < 9 ? $#examples : 9 ) ] );
is( $gap_bad,  0,    'Passover is 163 days before Rosh Hashanah, every year' );

done_testing();
