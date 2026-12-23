#!/usr/bin/perl

use v5.20;
use warnings;

use Test2::V0;

use Syntax::Operator::Into;
BEGIN { plan skip_all => "No PL_infix_plugin" unless XS::Parse::Infix::HAVE_PL_INFIX_PLUGIN; }

{
   my $ok = "x" into @x;
   ok( $ok, 'into padav accepted a single scalar' );
   is( \@x, [ "x" ], 'into assigned into array' );
}

{
   my $ok = ("x", "y", "z") into @x;
   ok( $ok, 'into padav accepted 3 scalars' );
   is( \@x, [ "x", "y", "z" ], 'into assigned into array' );
}

done_testing;
