use strict;
use warnings;
use Test::More;

for my $opt ('-h', '--help') {
    my $out = qx{"$^X" -Ilib script/ansicolumn $opt};
    is $? >> 8, 0, "status 0: ansicolumn $opt";
}

done_testing;
