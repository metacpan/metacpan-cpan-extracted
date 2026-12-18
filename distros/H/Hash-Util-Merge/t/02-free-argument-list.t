use strict;

use Test::More;

use Hash::Util::Merge qw/ mergemap /;

my @l = ( { a => 1 }, { b => 2 }, { c => 3 } );
my $r = mergemap { @l = (); $a // $b } @l;

is_deeply $r, { a => 1, b => 2, c => 3 }, 'callback freeing the argument list';

done_testing;
