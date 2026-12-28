use strict;
use warnings;

use File::Temp qw(tempdir);
use Test::More;

use Acme::Onion;

my @directories = map { tempdir(CLEANUP => 1) } 1 .. 2;
mkdir "$directories[0]/OnionRing.🧅" or die $!;
open my $out, '>', "$directories[1]/OnionRing.🧅" or die $!;
print {$out} "'a ring';";
close $out or die $!;

unshift @INC, @directories;
my $value = require OnionRing;
is $value, 'a ring', 'a directory of that name is not the module';

done_testing;
