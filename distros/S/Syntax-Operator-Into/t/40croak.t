#!/usr/bin/perl

use v5.20;
use warnings;

use Test2::V0;

use Syntax::Operator::Into;
BEGIN { plan skip_all => "No PL_infix_plugin" unless XS::Parse::Infix::HAVE_PL_INFIX_PLUGIN; }

{
   ok( !eval q{
         (3) into ($one + 2);
      }, 'Forbidden operator not allowed on into RHS' );
   like( $@, qr/^Cannot use addition \(\+\) in the binding list for `into` operator at /,
      'Failure message from disallowed operator' );
}

done_testing;
