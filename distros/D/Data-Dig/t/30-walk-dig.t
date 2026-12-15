use strict;
use warnings;

# Runs the cases dig shares with dig_m, in 30-walk.pl, for dig

use FindBin ();

my $shared_tests = "$FindBin::Bin/30-walk.pl";

# The same @INC, so the shared script tests the build prove or make chose
exec $^X, ( map {"-I$_"} grep { !ref } @INC ), $shared_tests, 'dig'
    or die "Can't run $shared_tests: $!";
