#!/usr/bin/perl

use v5.18;
use warnings;

use Test2::V0;

use Syntax::Keyword::PhaserExpression;

# CHECK blocks run in LIFO order, so these blocks should be read bottom-to-top

{
   my $x;
   my $saw_x;
   CHECK { $saw_x = $x; }

   CHECK $x = 10;

   my $compiletime_x;
   BEGIN { $compiletime_x = $x; }
   ok( !defined $compiletime_x, 'my $x was not assigned at compiletime' );

   is( $saw_x, 10, '$x was assigned at CHECK time' );
}

{
   CHECK my $x = 20;
   # can't put a CHECK { $saw_x = $x; } here because it would run before
   # the above

   is( $x, 20, 'my $x inside CHECK block is visible at runtime' );
}

{
   my $x;

   my $y = CHECK $x + 10;
   CHECK { $x = 20; }

   is( $y, 30, 'CHECK expression yields a value' );
}

{
   my $saw_arg;
   sub ten { $saw_arg = $_[0]; return 10; }

   is( $saw_arg, "the-arg", 'saw arg before runtime' );
   my $twenty = CHECK ten( "the-arg" ) + 10;
   is( $twenty, 20, 'result of CHECK expr' );
}

done_testing;
