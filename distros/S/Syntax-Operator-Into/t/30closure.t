#!/usr/bin/perl

use v5.20;
use warnings;

use Test2::V0;

use Syntax::Operator::Into;
BEGIN { plan skip_all => "No PL_infix_plugin" unless XS::Parse::Infix::HAVE_PL_INFIX_PLUGIN; }

# demonstrate that `into` bindings behave normally
{
   my @closures;
   foreach my $val (qw( a b c )) {
      $val into $x;
      push @closures, sub { return $x; };
   }

   is( [ map { $_->() } @closures ], [qw( a b c )],
      'Variables created by info can be captured by closures' );
}

done_testing;
