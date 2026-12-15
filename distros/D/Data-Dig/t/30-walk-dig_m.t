use strict;
use warnings;

# Runs the cases dig_m shares with dig, in 30-walk.pl, for dig_m

use FindBin ();

my $shared_tests = "$FindBin::Bin/30-walk.pl";

# The same @INC, so the shared script tests the build prove or make chose
exec $^X, ( map {"-I$_"} grep { !ref } @INC ), $shared_tests, 'dig_m'
    or die "Can't run $shared_tests: $!";
