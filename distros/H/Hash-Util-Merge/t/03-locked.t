use strict;
use Test::More;

use Hash::Util qw( lock_hash );
use Hash::Util::Merge qw( mergemap );

my %x = (a => 1, c => undef);
my %y = (b=>2);

mergemap { $a + $b } \%x, \%y;

is_deeply \%x, {a => 1, c => undef}, "unchanged";
is_deeply \%y, {b=>2}, "unchanged";

my %z = (a => 1, c => undef);
lock_hash(%z);

mergemap { $a + $b } \%z, \%y;

done_testing;
