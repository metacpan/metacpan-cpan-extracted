use strict;
use warnings;
use Proch::N50;
use Test::More;
use FindBin qw($RealBin);
my $file = "$RealBin/../data/small_test.fa";

# small_test.fa has lengths: 65, 32, 21, 4, 4, 4 (total=130)
# Three sequences share length 4 — this exercises the auN duplicate-length fix.
# Correct auN = (65^2 + 32^2 + 21^2 + 3*4^2) / 130 = 5738/130 = 44.14
# Bugged auN  = (65^2 + 32^2 + 21^2 + 12^2)  / 130 = 5834/130 = 44.88
SKIP: {
	skip "missing input file" unless (-e "$file");
	my $stats = getStats($file, 'JSON');
	ok($stats->{N75} == 21, "N75==21 as expected, got: $stats->{N75}");
	ok($stats->{N90} == 21, "N90==21 as expected, got: $stats->{N90}");
	ok($stats->{auN} == 44.14, "auN==44.14 (correct formula), got: $stats->{auN}");
}

done_testing();

# {
#    "seqs" : 6,
#    "status" : 1,
#    "filename" : "small_test.fa",
#    "N50" : "65",
#    "dirname" : "data",
#    "size" : 130
# }
