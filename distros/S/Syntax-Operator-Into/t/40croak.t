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
   like( $@, qr/^Expected ',' or '\)' in `into` binding list at /,
      'Failure message from disallowed operator' );
}

# two slurpies
{
   ok( !eval q{
         () into ($x, @y, @z);
      }, 'Two slurpies not allowed on into RHS' );
   like( $@, qr/^At most one slurpy item is supported in an `into` list at /,
      'Failure message from two slurpies' );
}

done_testing;
