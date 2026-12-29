#!/usr/bin/perl

use v5.20;
use warnings;

use Test2::V0;

use Syntax::Operator::Into;
BEGIN { plan skip_all => "No PL_infix_plugin" unless XS::Parse::Infix::HAVE_PL_INFIX_PLUGIN; }

{
   my $ok = (x => "X", y => "Y") into ( :$x, :$y );
   ok( $ok, 'into accepted 4-element list' );
   is( $x, "X", 'into assigned X into $x' );
   is( $y, "Y", 'into assigned Y into $y' );
}
{
   # reverse order
   my $ok = (y => "Y", x => "X") into ( :$x, :$y );
   ok( $ok, 'into accepted 4-element list backwards' );
   is( $x, "X", 'into assigned X into $x backwards' );
   is( $y, "Y", 'into assigned Y into $y backwards' );
}

{
   my $ok = (x => "X", y => "Y") into ( x => $x, y => $y );
   ok( $ok, 'into accepted 4-element list' );
   is( $x, "X", 'into assigned X into $x' );
   is( $y, "Y", 'into assigned Y into $y' );
}

# parser is OK with known keywords as fat-comma barewords
{
   my $ok = (undef => "yes") into ( undef => $yes );
   ok( $ok, 'into accepted a kvpair called undef' );
   is( $yes, "yes", 'into assigned yes into $yes' );
}

# quoted strings
{
   my $ok = ('quoted-string' => "value") into ( 'quoted-string' => $x );
   ok( $ok,         'into accepted 2-element list' );
   is( $x, "value", 'into assigned value into $x' );
}
{
   my $ok = ("quoted-string" => "value") into ( "quoted-string" => $x );
   ok( $ok,         'into accepted 2-element list' );
   is( $x, "value", 'into assigned value into $x' );
}

# strings quoted with q() or qq()
{
   my $ok = ( key => "value") into ( q(key) => $value );
   ok( $ok,             'into accepted 2-element list' );
   is( $value, "value", 'into assigned value into $x' );
}
{
   my $ok = ( key => "value") into ( qq[key] => $value );
   ok( $ok,             'into accepted 2-element list' );
   is( $value, "value", 'into assigned value into $x' );
}

# missing keys return false
{
   my $ok = (x => "X") into ( :$x, :$y );
   ok( !$ok, 'into did not accept with missing key' );
}
# extra keys return false
{
   my $ok = (x => "X", z => "Z") into ( :$x, :$y );
   ok( !$ok, 'into did not accept with extra key' );
}

# slurpy
{
   my $ok = (alpha => 123, beta => 456) into ( :$alpha, ... );
   ok( $ok, 'into accepted 4-element list' );
   is( $alpha, 123, 'into assigned alpha into $alpha' );
}
{
   my $ok = (alpha => 123, beta => 456) into ( :$alpha, @rest );
   ok( $ok, 'into accepted 4-element list' );
   is( $alpha, 123,             'into assigned alpha into $alpha' );
   is( \@rest, [ beta => 456 ], 'into assigned rest into @rest' );
}
{
   my $ok = (alpha => 123, beta => 456) into ( :$alpha, %rest );
   ok( $ok, 'into accepted 4-element list' );
   is( $alpha, 123,             'into assigned alpha into $alpha' );
   is( \%rest, { beta => 456 }, 'into assigned rest into %rest' );
}

# trailing elements
{
   my $ok = (qw( a b c d e )) into ( $first, $second, :$c, $last );
   ok( $ok, 'into accepted 5-element list' );
   is( $first,  'a', 'into assigned first into $first' );
   is( $second, 'b', 'into assigned second into $second' );
   is( $c,      'd', 'into assigned named c into $c' );
   is( $last,   'e', 'into assigned last into $last' );
}

done_testing;
