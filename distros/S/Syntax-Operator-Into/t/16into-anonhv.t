#!/usr/bin/perl

use v5.20;
use warnings;

use Test2::V0;

use Syntax::Operator::Into;
BEGIN { plan skip_all => "No PL_infix_plugin" unless XS::Parse::Infix::HAVE_PL_INFIX_PLUGIN; }

{
   my $ok = { one => 1, two => 2 } into { one => $one, two => $two };
   ok( $ok, 'into accepted 2-element anon HASH' );
   is( $one,   1, 'into assigned 1 into $one' );
   is( $two,   2, 'into assigned 2 into $two' );
}

{
   my $ok = { x => { x1 => "x1", x2 => "x2" }, y => { y1 => "y1", y2 => "y2" } }
      into { x => { :$x1, :$x2 }, y => { :$y1, :$y2 } };
   ok( $ok, 'into accepted 2x2 into recursive anon HASH' );
   is( [$x1, $x2, $y1, $y2], [qw( x1 x2 y1 y2 )],
      'into assigned all four variables' );
}

# with trailing slurpies
{
   my $ok = { red => 20, green => 40, blue => 60 } into { red => $red, ... };
   ok( $ok, 'into accepted 3-element anon HASH' );
   is( $red, 20, 'into assigned 20 into $red' );
}
{
   my $ok = { red => 20, green => 40, blue => 60 } into { red => $red, %rest };
   ok( $ok, 'into accepted 3-element anon HASH' );
   is( $red, 20, 'into assigned 20 into $red' );
   is( \%rest, { green => 40, blue => 60 },
         'into accumulated remaining elements into slurpy hash' );
}
{
   my $ok = { red => 20, green => 40, blue => 60 } into { red => $red, green => undef, @rest };
   ok( $ok, 'into accepted 3-element anon HASH' );
   is( $red, 20, 'into assigned 20 into $red' );
   is( \@rest, [ blue => 60 ],
         'into accumulated remaining elements into slurpy array' );
}

# type checking
{
   my $ok = [ "x", "y" ] into { x => $x };
   ok( !$ok, 'into did not accept anon ARRAY into anon HASH' );
}
{
   my $ok = "not a reference" into { x => $x };
   ok( !$ok, 'into did not accept non-reference into anon HASH' );
}

done_testing;
