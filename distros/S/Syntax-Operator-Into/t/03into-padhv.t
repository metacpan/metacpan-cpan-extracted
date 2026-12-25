#!/usr/bin/perl

use v5.20;
use warnings;

use Test2::V0;

use Syntax::Operator::Into;
BEGIN { plan skip_all => "No PL_infix_plugin" unless XS::Parse::Infix::HAVE_PL_INFIX_PLUGIN; }

{
   my $ok = ("x", "y") into %h;
   ok( $ok, 'into padhv accepted 2 scalars' );
   is( \%h, { x => "y" }, 'into assigned into hash' );
}

{
   my $ok = (one => 1, two => 2, three => 3) into %h;
   ok( $ok, 'into padhv accepted 6 scalars' );
   is( $h{one}, 1, 'into assigned one into hash' );
}

# Warnings
{
   my $warnings = join "\n", (warnings {
         (1, 2, 3) into %h;
      })->@*;
   like( $warnings, qr/^Odd number of elements in hash assignment /,
      'into hash from odd number of elements gives warning' );
}

done_testing;
