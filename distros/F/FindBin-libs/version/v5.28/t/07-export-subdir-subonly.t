package Testophile;

use v5.8;

$\ = "\n";
$, = "\n\t";

# each test has its own directories: with HARNESS_OPTIONS=j<n> the
# tests run in parallel, and one removing a shared directory in its
# END broke another still using it.

BEGIN   { mkdir './lib/foo_07', 0555   }
END     { rmdir './lib/foo_07'         }

use FindBin::libs qw( export subdir=foo_07 subonly );

use Test::More tests => 1;

ok @lib == 1, 'Found only foo subdir';

__END__
