#!/usr/bin/env perl

use 5.020;
use strict;
use warnings;
use Math::RiceMath::Conv qw(
    output_len convolve correlate circular_convolve convolve_f32
);

my @x = ( 1, 2, 3 );
my @k = ( 0, 1, 0.5 );

say 'output_len: ', output_len( scalar @x, scalar @k, 0 );

my @full  = ( 0, 0, 0, 0, 0 );
my $count = convolve( \@x, \@k, 0, \@full );
say "convolve: @full[0 .. $count - 1]";

my @valid = ( 0, 0 );
$count = correlate( \@x, [ 1, 1 ], 2, \@valid );
say "correlate valid: @valid[0 .. $count - 1]";

my @ring = ( 0, 0, 0, 0 );
$count = circular_convolve( [ 1, 2, 3, 4 ], [ 1, 1, 0, 0 ], \@ring );
say "circular_convolve: @ring[0 .. $count - 1]";

my @single = ( 0, 0, 0, 0, 0 );
$count = convolve_f32( \@x, \@k, 0, \@single );
say "convolve_f32: @single[0 .. $count - 1]";

my @none;
my $ok    = eval { convolve( [], \@k, 0, \@none ); 1 };
my $error = $@;
if ( !$ok && ref $error && $error->isa('Math::RiceMath::Conv::Error') ) {
    say 'caught Math::RiceMath::Conv::Error';
}
