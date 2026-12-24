#!/usr/bin/perl

use v5.14;
use warnings;

use Test2::V0;

BEGIN {
   $^V ge v5.38 or
      plan skip_all => "Not supported on Perl $^V";
}

use meta;
no warnings qw( meta::experimental );

use feature 'isa';

use feature 'class';
no warnings qw( experimental::class );

package NotAClass {
   sub not_a_method {}
}

class IsAClass {
   sub not_a_method {}
   method is_a_method {}
}

my $metaclass = meta::package->get( "IsAClass" );

# ->is_class
{
   ok( $metaclass->is_class,
      'metaclass for class is a class' );

   ok( $metaclass isa meta::package,
      'metaclass for class is still meta::package' );

   ok( !meta::package->get( "NotAClass" )->is_class,
      'metaclass for non-class is not a class' );
}

{
   my %metamethods = $metaclass->list_methods;

   ok( scalar keys %metamethods, 'list_methods yielded some methods' );
   is( scalar keys %metamethods, 1, 'list_methods only found one method' );
   ok( exists $metamethods{'&is_a_method'},
      'list_methods found the method we defined' );
}

# ->is_method
{
   my $metaclass = meta::package->get( "IsAClass" );

   ok( !$metaclass->get_symbol( '&not_a_method' )->is_method,
      'metasub for not_a_method is not a method' );

   ok( $metaclass->get_symbol( '&is_a_method' )->is_method,
      'metasub for is_a_method is a method' );
}

done_testing;
