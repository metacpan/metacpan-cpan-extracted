#!/usr/bin/perl

use v5.14;
use warnings;

use Test2::V0;

use Syntax::Keyword::Dynamically;

my @fetched_values;
my @stored_values;

package TestScalar {
   sub TIESCALAR { bless [], shift }
   sub FETCH { return shift @fetched_values }
   sub STORE { push @stored_values, $_[1] }
}

subtest "tied scalar" => sub {
   @fetched_values = ( "saved", "inside", "restored" );
   tie my $scalar, "TestScalar";

   {
      dynamically $scalar = "new";
      is( $scalar, "inside", 'new value within scope' );
   }
   is( $scalar, "restored", 'value restored after block leave' );
   is( \@stored_values, [ "new", "saved" ], 'STORE magic invoked' );
};

undef @stored_values;

subtest "tied element of hash" => sub {
   @fetched_values = ( "saved", "inside", "restored" );
   my %hash; tie $hash{key}, "TestScalar";

   {
      dynamically $hash{key} = "new";
      is( $hash{key}, "inside", 'new value within scope' );
   }
   is( $hash{key}, "restored", 'value restored after block level' );
   is( \@stored_values, [ "new", "saved" ], 'STORE magic invoked' );
};

done_testing;
