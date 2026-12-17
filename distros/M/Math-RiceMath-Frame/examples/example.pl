package main;

use 5.020;
use strict;
use warnings;
use Math::RiceMath::Frame qw(
    frame_local_stiffness fef_uniform truss_global_stiffness section_forces
    ldlt_solve work_len
);

sub row {
    my ( $label, @values ) = @_;
    return sprintf "%-8s %s\n", $label, join q{ },
        map { sprintf q{%.4f}, abs $_ < 5e-5 ? 0 : $_ } @values;
}

# Stiffness of a beam element: the first row of the 6 by 6 matrix.
my $k = frame_local_stiffness( 200.0, 0.01, 0.0001, 4.0 );
print row( 'stiff', @{$k}[ 0 .. 5 ] );

# Fixed-end forces of a uniform load.
my $fef = fef_uniform( 10.0, 4.0 );
print row( q{fef}, @{$fef} );

# Global stiffness of a truss bar: the diagonal of the 4 by 4 matrix.
my $bar = truss_global_stiffness( 200.0, 0.01, [ 0.0, 0.0 ], [ 3.0, 4.0 ] );
print row( 'bar', map { $bar->[ 5 * $_ ] } 0 .. 3 );

# Section forces at mid span of a uniformly loaded beam.
print row( 'section', @{ section_forces( $fef, 10.0, 0.0, 4.0, 2.0 ) } );

# Solution of a small symmetric system.
my $solved = ldlt_solve( [ 4.0, 1.0, 1.0, 3.0 ], [ 1.0, 2.0 ] );
print row( 'solve', @{ $solved->{b} } );
printf "work     %d\n", work_len(3);

# An invalid input throws an object that is checked with isa.
my $ok = eval { frame_local_stiffness( 200.0, 0.01, 0.0001, 0.0 ); 1 };
if ( !$ok && ref $@ && $@->isa('Math::RiceMath::Frame::Error') ) {
    printf "error    %s\n", $@->kind_name;
}

1;
