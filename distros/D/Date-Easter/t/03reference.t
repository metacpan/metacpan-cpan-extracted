use strict;
use warnings;
use Test::More;

use Date::Easter;

# t/data/easter-reference.txt holds Easter for every year from 1 to 8999,
# made by t/data/make-reference.py from python-dateutil and the Julian Day
# formula in Meeus. None of the code under test was used to make it.
my $file = 't/data/easter-reference.txt';
open( my $fh, '<', $file ) or die "$file: $!";

my ( $years, %bad ) = (0);
while (<$fh>) {
    my ( $year, @expected ) = split;
    $years++;
    my %got = (
        gregorian => [ gregorian_easter($year) ],
        orthodox  => [ orthodox_easter($year) ],
        julian    => [ julian_easter($year) ],
    );
    my %want = (
        gregorian => [ @expected[ 0, 1 ] ],
        orthodox  => [ @expected[ 2, 3 ] ],
        julian    => [ @expected[ 4, 5 ] ],
    );
    for my $kind ( keys %got ) {
        push @{ $bad{$kind} }, "$year: got @{$got{$kind}}, want @{$want{$kind}}"
          if "@{$got{$kind}}" ne "@{$want{$kind}}";
    }
    my ($easter) = [ easter($year) ];
    push @{ $bad{easter} }, $year if "@$easter" ne "@{$got{gregorian}}";
}
close $fh;

is( $years, 8999, 'the reference file has 8999 years' );
for my $kind (qw(gregorian orthodox julian easter)) {
    my @bad = @{ $bad{$kind} || [] };
    is( scalar @bad, 0, "$kind: every year from 1 to 8999 matches the reference" )
      or diag join "\n", grep { defined } @bad[ 0 .. 9 ];
}

# The years that the 2015 fixes from Peter Kankowski changed. The old
# gregorian_easter was wrong in these years, and the old orthodox_easter
# was wrong in about 6600 of the years from 1583 to 8999. Expected values
# are from the reference file.
my %gregorian_fixed = (
    1590 => [ 4, 22 ],
    1818 => [ 3, 22 ],    # the earliest possible Easter
    1845 => [ 3, 23 ],
    2106 => [ 4, 18 ],
    1943 => [ 4, 25 ],    # the latest possible Easter
);
is_deeply( [ gregorian_easter($_) ], $gregorian_fixed{$_}, "gregorian_easter($_) after the 2015 fix" )
  for sort keys %gregorian_fixed;

my %orthodox_fixed = (
    1583 => [ 4, 10 ],
    1590 => [ 4, 29 ],
    1600 => [ 4, 2 ],
    1611 => [ 4, 3 ],
    2000 => [ 4, 30 ],
    2100 => [ 5, 2 ],
);
is_deeply( [ orthodox_easter($_) ], $orthodox_fixed{$_}, "orthodox_easter($_) after the 2015 fix" )
  for sort keys %orthodox_fixed;

done_testing();
