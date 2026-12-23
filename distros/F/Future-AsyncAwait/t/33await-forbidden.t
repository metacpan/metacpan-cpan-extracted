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

if( $^V ge v5.36 ) {
   # await inside defer
   my $ok = !eval q{
      use feature 'defer';
      no warnings 'experimental::defer';
      async sub with_defer
      {
         my $f;
         defer {
            await $f;
         }
      }
   };
   my $e = $@;

   ok( $ok, 'await in defer fails to compile' );
   $ok and like( $e, qr/^await is not allowed inside defer or finally /, '' );
}

if( $^V ge v5.36 ) {
   # await inside finally
   my $ok = !eval q{
      use feature 'try';
      no warnings 'experimental::try';
      async sub with_try
      {
         my $f;
         try { A() }
         catch ($e) { B() }
         finally {
            await $f;
         }
      }
   };
   my $e = $@;

   ok( $ok, 'await in finally fails to compile' );
   $ok and like( $e, qr/^await is not allowed inside defer or finally /, '' );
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
