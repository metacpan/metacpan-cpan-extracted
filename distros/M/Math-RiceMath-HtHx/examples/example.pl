#!/usr/bin/env perl
package main;
use 5.020;
use strict;
use warnings;
use Carp                 qw(croak);
use English              qw(-no_match_vars);
use Scalar::Util         qw(blessed);
use Math::RiceMath::HtHx qw(
    counterflow_effectiveness counterflow_ntu shell_tube_effectiveness
    counterflow_lmtd rate
);

printf "counterflow effectiveness: %.6f\n", counterflow_effectiveness( 2, 0.5 );
printf "counterflow NTU: %.6f\n",           counterflow_ntu( 0.5, 0.5 );
printf "shell tube effectiveness: %.6f\n",  shell_tube_effectiveness( 2, 0.5, 2 );
printf "counterflow LMTD: %.6f\n",          counterflow_lmtd( 100, 60, 20, 40 );
my $rating = rate( 0, 100, 20, 2, 3, 4 );
printf "rating: %.6f %.6f %.6f\n", @{$rating}{qw(duty t_hot_out t_cold_out)};

my $success = eval { counterflow_effectiveness( -1, 0.5 ); 1; };
if ( !$success ) {
    my $error = $EVAL_ERROR;
    croak $error if !blessed($error) || !$error->isa('Math::RiceMath::HtHx::Error::InvalidInput');
    printf "error: %s field=%s position=%d\n", $error->kind_name, $error->field, $error->position;
}
