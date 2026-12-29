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

# bareword not followed by '=>'
{
   ok( !eval q{
         () into (not a bareword);
      }, 'Bareword not as a named key' );
   like( $@, qr/^Unexpected bareword 'not' in `into` binding list at /,
      'Failure message from non-key bareword' );
}

# quoted string not followed by '=>'
{
   ok( !eval q{
         () into ("quote", with more);
      }, 'Quoted string not as a named key' );
   like( $@, qr/^Unexpected quoted string in `into` binding list at /,
      'Failure message from stray quote' );
}

# qq strings are not permitted any interpolation
{
   ok( !eval q{
         my $string;
         () into ("quoted $string" => $x);
      }, 'Quoted string with interpolation as a named key' );
   like( $@, qr/^Non-constant quoted strings are not permitted in `into` binding list at /,
      'Failure message from quote with interpolation' );
}

done_testing;
