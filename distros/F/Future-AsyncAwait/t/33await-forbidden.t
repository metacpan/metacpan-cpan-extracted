#!/usr/bin/perl

use v5.14;
use warnings;

use Test2::V0;

use Future;

use Future::AsyncAwait;

# await inside foreach with non-lexical iterator variable
{
   our $VAR;
   my $f1;

   my $ok = !eval q{
      async sub foreach_pkgvar
      {
         foreach $VAR ( 1 .. 3 ) {
            await $f1;
         }
      }
   };
   my $e = $@;

   ok( $ok, 'await in non-lexical foreach loop fails to compile' );
   $ok and like( $e, qr/^await is not allowed inside foreach on non-lexical iterator variable /, '' );
}

# await inside map
{
   my $ok = !eval q{
      async sub with_map
      {
         map {
            await $_[0];
         } 1 .. 3
      }
   };
   my $e = $@;

   ok( $ok, 'await in map fails to compile' );
   $ok and like( $e, qr/^await is not allowed inside map /, '' );
}

# await inside grep
{
   my $ok = !eval q{
      async sub with_grep
      {
         grep {
            await $_[0];
         } 1 .. 3
      }
   };
   my $e = $@;

   ok( $ok, 'await in grep fails to compile' );
   $ok and like( $e, qr/^await is not allowed inside grep /, '' );
}

# await inside sort
{
   my $ok = !eval q{
      async sub with_sort
      {
         sort {
            (await $a) cmp (await $b);
         } 1 .. 3
      }
   };
   my $e = $@;

   ok( $ok, 'await in sort fails to compile' );
   $ok and like( $e, qr/^await is not allowed inside sort /, '' );
}

# await at string-eval level should be forbidden (RT126035)
{
   my $ok;
   my $e;

   (async sub {
      $ok = !eval q{await $_[0]};
      $e = $@;
   })->();

   ok( $ok, 'await in string eval fails to compile' );
   $ok and like( $e, qr/^await is not allowed inside string eval /, '' );
}

done_testing;
