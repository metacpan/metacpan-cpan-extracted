use strict;
use warnings;
use Proch::N50;
use Test::More;
use FindBin qw($RealBin);

my $file = "$RealBin/../data/small_test.fa";

# small_test.fa lengths: 65, 32, 21, 4, 4, 4 (total=130)
# N80 threshold = 104: cumsum reaches 118 (65+32+21) at length 21 -> Nx=21
# N50 via custom should equal the standard N50 = 65

SKIP: {
    skip "missing input file" unless (-e "$file");

    # Custom Nx is returned under the {Nx} key
    my $stats_n80 = getStats($file, undef, 80);
    ok(defined $stats_n80->{Nx}, '{Nx} key present when customN given');
    ok($stats_n80->{Nx} == 21,   "N80==21 as expected, got: $stats_n80->{Nx}");

    my $stats_n50 = getStats($file, undef, 50);
    ok($stats_n50->{Nx} == 65,   "N50 via custom==65, got: $stats_n50->{Nx}");

    # Without customN, {Nx} should not be set
    my $stats_plain = getStats($file);
    ok(!defined $stats_plain->{Nx}, '{Nx} absent when no customN given');
}

done_testing();
