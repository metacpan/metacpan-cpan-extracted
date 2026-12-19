use strict;

use Test2::V0;

use Hash::Util::Merge qw/ mergemap /;

my @l = ( { a => 1 }, { b => 2 }, { c => 3 } );
my $r = mergemap { @l = (); $a // $b } @l;

is $r, { a => 1, b => 2, c => 3 }, 'callback freeing the argument list';

done_testing;
