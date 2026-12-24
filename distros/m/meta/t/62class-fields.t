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

use feature 'class';
no warnings qw( experimental::class );

class TestClass {
   field $x :param;
   field @y;
}

{
   my $metaclass = meta::package->get( "TestClass" );
   # these are in a flat list, not a kvlist
   my @metafields = $metaclass->list_fields;

   is( scalar @metafields, 2, 'list_fields yields two metafields' );

   is( $metafields[0]->name,       '$x', 'name of metafield[0]' );
   is( $metafields[0]->param_name, 'x',  'param_name of metafield[0]' );

   is( $metafields[1]->name,       '@y',  'name of metafield[1]' );
   is( $metafields[1]->param_name, undef, 'param_name of metafield[1]' );
}

class AllTheFields {
   field $scalar = "a scalar value";
   field @array  = (1, 2, 3);
   field %hash   = (alpha => "a", beta => "b");
}

{
   my $obj = AllTheFields->new;

   my @metafields = meta::package->get( ref $obj )->list_fields;

   my @fieldvalues;
   foreach my $metafield ( @metafields ) {
      if( $metafield->name =~ m/^\$/ ) {
         push @fieldvalues, $metafield->instance_value( $obj );
      }
      elsif( $metafield->name =~ m/^@/ ) {
         push @fieldvalues, [ $metafield->instance_value( $obj ) ];
      }
      elsif( $metafield->name =~ m/^%/ ) {
         push @fieldvalues, { $metafield->instance_value( $obj ) };
      }
   }

   is( \@fieldvalues, [ "a scalar value", [1, 2, 3], {alpha => "a", beta => "b"} ],
      '->instance_value can fetch field values out of instances' );

   is( scalar $metafields[1]->instance_value( $obj ), 3,
      'array metafield instance_value yields count in scalar context' );
   is( scalar $metafields[2]->instance_value( $obj ), 2,
      'hash metafield instance_value yields count in scalar context' );
}

done_testing;
