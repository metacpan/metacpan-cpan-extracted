#!/usr/bin/perl

use v5.14;
use warnings;

use Test2::V0;

use Future;
use Future::AsyncAwait;

# Check that large folded constants above the COW threshold stored on the pad
#   are preserved

my @values;

my $ftick;

async sub func_with_large_constant
{
   foreach my $i ( 1 .. 4 ) {
      my $str = "x" x 2000;
      await $ftick = Future->new;
      push @values, length($str) // "undef";
   }
}

my $fret = func_with_large_constant();
do { my $f = $ftick; undef $ftick; $f->done } while $ftick;

is( \@values, [ (2000) x 4 ],
   'Large constants preserved by every call to async sub' );

done_testing;
