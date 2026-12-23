#!/usr/bin/perl

use v5.20;
use warnings;

use Test2::V0;

use Syntax::Operator::Into;
BEGIN { plan skip_all => "No PL_infix_plugin" unless XS::Parse::Infix::HAVE_PL_INFIX_PLUGIN; }

if( ("x", "y") into ($x, $y) ) {
   pass( 'into accepted a two-value list' );
   is( $x, "x", 'into assigned into $x scalar' );
   is( $y, "y", 'into assigned into $y scalar' );
}
else {
   fail( 'into accepted a two-value list' );
}

done_testing;
