#!/usr/bin/env perl
# Copyright (c) 2026 Kevin J. Rice
use 5.020;
use strict;
use warnings;

use Carp qw(croak);

use Math::RiceMath::Verify qw(abs_error ulp_distance l2_norm parse_f64 rel_error_f32 max_abs_error);

printf "abs_error(1, 1.25) = %.15g\n", abs_error( 1.0, 1.25 );
my $distance = ulp_distance( 1.0, 1.0000000000000002 );
printf "ulp_distance(1, 1 + eps) = %s present %d\n", $distance // 'undef',
    defined $distance ? 1 : 0;
printf "l2_norm({3, 4}) = %.15g\n",      l2_norm( [ 3.0, 4.0 ] );
printf "parse_f64(\"2.5\") = %.15g\n",   parse_f64('2.5');
printf "rel_error_f32(1, 1.1) = %.6g\n", rel_error_f32( 1.0, 1.1 );

if ( !eval { parse_f64('2.5x'); 1 } ) {
    my $error = $@;
    croak $error if !( ref $error && $error->isa('Math::RiceMath::Verify::Error') );
    printf "parse_f64(\"2.5x\") code %d kind %d (%s)\n", $error->status, $error->kind,
        $error->kind_name;
    printf "position %d field \"%s\" reason \"%s\"\n", $error->position, $error->field,
        $error->reason;
}
if ( !eval { max_abs_error( [ 3.0, 4.0 ], [ 3.0, 4.0, 5.0 ] ); 1 } ) {
    my $error = $@;
    croak $error if !( ref $error && $error->isa('Math::RiceMath::Verify::Error::InvalidInput') );
    printf "max_abs_error with 2 and 3 values: code %d kind %s position %d field \"%s\"\n",
        $error->status, $error->kind_name, $error->position, $error->field;
}
