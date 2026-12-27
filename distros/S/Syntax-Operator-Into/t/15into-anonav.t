#!/usr/bin/perl

use v5.20;
use warnings;

use Test2::V0;

use Syntax::Operator::Into;
BEGIN { plan skip_all => "No PL_infix_plugin" unless XS::Parse::Infix::HAVE_PL_INFIX_PLUGIN; }

{
   my $ok = [1, 2, 3] into [ $one, $two, $three ];
   ok( $ok, 'into accepted 3-element anon ARRAY' );
   is( $one,   1, 'into assigned [0] into [0]' );
   is( $two,   2, 'into assigned [1] into [1]' );
   is( $three, 3, 'into assigned [2] into [2]' );
}

{
   my $ok = [[1, 2], [3, 4]] into [[$x1, $x2], [$y1, $y2]];
   ok( $ok, 'into accepted 2x2 into recursive anon ARRAY' );
   is( [$x1, $x2, $y1, $y2], [1, 2, 3, 4], 'into assigned all four variables' );
}

# type checking
{
   my $ok = { one => 1 } into [$x, $y];
   ok( !$ok, 'into did not accept anon HASH into anon ARRAY' );
}
{
   my $ok = "not a reference" into [$x, $y];
   ok( !$ok, 'into did not accept non-reference into anon ARRAY' );
}

done_testing;
