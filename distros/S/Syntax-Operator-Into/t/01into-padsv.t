#!/usr/bin/perl

use v5.20;
use warnings;

use Test2::V0;

use Syntax::Operator::Into;
BEGIN { plan skip_all => "No PL_infix_plugin" unless XS::Parse::Infix::HAVE_PL_INFIX_PLUGIN; }

{
   my $ok = "x" into $x;
   ok( $ok, 'into accepted a single scalar' );
   is( $x, "x", 'into assigned into scalar' );
}

{
   my @values = ("x", "y", "z");
   my $ok = @values into $x;
   ok( $ok, 'into accepted an array expression into a single scalar' );
   is( $x, 3, 'into coerced LHS into scalar context for single scalar' );
}

# block scoping applies as normal
{
   my $x = 10; my $outerref = \$x;
   {
      20 into $x;
      is( $x, 20, 'into assigns lexical inside block' );
      ok( \$x != $outerref, 'inner $x refaddr is not outer $x' );
   }
   is( $x, 10, 'outer lexical is unaffected' );
}

done_testing;
