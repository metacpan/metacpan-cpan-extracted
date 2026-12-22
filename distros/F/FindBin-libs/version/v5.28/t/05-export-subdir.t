package Testophile;

use v5.8;

use Test::More tests => 1;

$\ = "\n";
$, = "\n\t";

# each test has its own directories: with HARNESS_OPTIONS=j<n> the
# tests run in parallel, and one removing a shared directory in its
# END broke another still using it.

BEGIN { -d './lib/foo_05' || mkdir './lib/foo_05', 0555  or die "mkdir './lib/foo_05': $!" }
END   { -d './lib/foo_05' && rmdir './lib/foo_05'        or die "rmdir './lib/foo_05': $!" }

use FindBin::libs qw( export subdir=foo_05 );

my $found   = grep m{\bfoo_05\b}, @lib;

ok $found, 'Found foo subdir';

__END__
