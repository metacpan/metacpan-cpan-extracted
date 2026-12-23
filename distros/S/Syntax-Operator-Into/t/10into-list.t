#!/usr/bin/perl

use v5.20;
use warnings;

use Test2::V0;

use Syntax::Operator::Into;
BEGIN { plan skip_all => "No PL_infix_plugin" unless XS::Parse::Infix::HAVE_PL_INFIX_PLUGIN; }

{
   my $ok = (1, 2, 3) into ( $one, $two, $three );
   ok( $ok, 'into accepted 3-element list' );
   is( $one,   1, 'into assigned [0] into [0]' );
   is( $two,   2, 'into assigned [1] into [1]' );
   is( $three, 3, 'into assigned [2] into [2]' );
}

{
   my $ok = (1, 2, 3) into ( $one, undef, $three );
   ok( $ok, 'into accepted 3-element list' );
   is( $one,   1, 'into assigned [0] into [0]' );
   is( $three, 3, 'into assigned [2] into [2]' );
}

# slurpy
{
   my $ok = (1, 2, 3) into ( $first, @rest );
   ok( $ok, 'into accepted 3-element list' );
   is( $first, 1,      'into assigned first into $first' );
   is( \@rest, [2, 3], 'into assigned rest into @rest' );
}
{
   my $ok = (1) into ( $first, @rest );
   ok( $ok, 'into accepted 1-element list' );
   is( $first, 1,  'into assigned first into $first' );
   is( \@rest, [], 'into assigned nothing into @rest' );
}

# arity checking
{
   my $ok = (1, 2) into ($x, $y, $z);
   ok( !$ok, 'into did not accept 2 values into 3-binding list' );
}
{
   my $ok = (1, 2, 3, 4) into ($x, $y, $z);
   ok( !$ok, 'into did not accept 4 values into 3-binding list' );
}

done_testing;
