use strict;
use warnings;

use File::Copy qw(copy);
use File::Temp qw(tempdir);
use FindBin;
use Test::More;

# A copy, as the repository has the example as Hello.pm
my $lib;

BEGIN {
    $lib = tempdir(CLEANUP => 1);
    copy("$FindBin::Bin/../examples/lib/Hello.pm", "$lib/Hello.🧅") or die $!;
}

use lib $lib;

use Acme::Onion;
use Hello;

ok +Hello->onion;

done_testing;
