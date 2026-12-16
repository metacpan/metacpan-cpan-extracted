#!/usr/bin/perl

use v5.18;
use warnings;

use Test2::V0;

use Syntax::Keyword::PhaserExpression;

{
   my $x;
   INIT $x = 10;

   my $compiletime_x;
   BEGIN { $compiletime_x = $x; }
   ok( !defined $compiletime_x, 'my $x was not assigned at compiletime' );

   my $saw_x;
   INIT { $saw_x = $x; }

   is( $saw_x, 10, '$x was assigned at INIT time' );
}

{
   INIT my $x = 20;

   my $saw_x;
   INIT { $saw_x = $x; }

   is( $saw_x, 20, 'my $x was assigned at INIT time' );
   is( $x, 20, 'my $x inside INIT block is visible at runtime' );
}

{
   my $x;
   INIT { $x = 20; }

   my $y = INIT $x + 10;

   is( $y, 30, 'INIT expression yields a value' );
}

{
   my $saw_arg;
   sub ten { $saw_arg = $_[0]; return 10; }

   is( $saw_arg, "the-arg", 'saw arg before runtime' );
   my $twenty = INIT ten( "the-arg" ) + 10;
   is( $twenty, 20, 'result of INIT expr' );
}

done_testing;
