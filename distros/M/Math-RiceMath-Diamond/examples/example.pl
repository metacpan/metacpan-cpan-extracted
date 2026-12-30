package main;
use strict;
use warnings;
use Math::RiceMath::Diamond
    qw(trace_norm hermitian_eigenvalues depolarizing_diamond unitary_diamond_from_phases qubit_ptm_diamond);

my $norm = trace_norm( 2, [ [ 1, 0 ], [ 0, 0 ], [ 0, 0 ], [ -1, 0 ] ] );
printf "trace_norm %.6f\n", $norm;

my $values = hermitian_eigenvalues( 2, [ [ 2, 0 ], [ 1, 0 ], [ 1, 0 ], [ 2, 0 ] ], [ 0, 0 ] );
printf "eigenvalues %.6f %.6f\n", @{$values};

printf "depolarizing %.6f\n", depolarizing_diamond( 2, 0.1, 0.2 );
printf "phases %.6f\n",       unitary_diamond_from_phases( [ 0, 1.0 ] );
printf "ptm %.6f\n",          qubit_ptm_diamond( [ 1, 1, 1 ], [ 1, 0.9, 0.9 ] );

my $bad = eval { hermitian_eigenvalues( 2, [ [ 1, 0 ], [ 2, 0 ], [ 0, 0 ], [ 1, 0 ] ], [ 0, 0 ] ) };
if ( my $error = $@ ) {
    printf "error %s %s\n", $error->kind_name, $error->field;
    print $error->isa('Math::RiceMath::Diamond::Error') ? "isa yes\n" : "isa no\n";
}

1;
