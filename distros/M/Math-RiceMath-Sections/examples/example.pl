package main;
use 5.020;
use strict;
use warnings;
use Carp                     ();
use Scalar::Util             qw(blessed);
use Math::RiceMath::Sections qw(hollow_circle i_shape_symmetric_f32 polygon
    torsion_rectangle principal rectangle);

my $pipe = hollow_circle( 100, 5 );
printf "pipe: area=%.17g ixx=%.17g\n", @{$pipe}{qw(area ixx)};
my $beam = i_shape_symmetric_f32( 10, 6, 1, 0.5 );
printf "i_shape f32: area=%.9g ixx=%.9g\n", @{$beam}{qw(area ixx)};
my $outline = polygon( [ [ 0, 0 ], [ 4, 0 ], [ 4, 6 ], [ 0, 6 ] ] );
printf "polygon: area=%.17g cx=%.17g cy=%.17g\n", @{$outline}{qw(area cx cy)};
printf "torsion rectangle: j=%.17g\n",            torsion_rectangle( 4, 6 );
my $axes = principal( { ixx => 4, iyy => 1, ixy => 0.5 } );
printf "principal: i1=%.17g i2=%.17g theta=%.17g\n", @{$axes}{qw(i1 i2 theta)};

my $ok = eval { rectangle( 0, 6 ); 1 };
if ( !$ok ) {
    my $error = $@;
    Carp::croak($error)
        if !blessed($error) || !$error->isa('Math::RiceMath::Sections::Error::InvalidInput');
    printf "bad rectangle: kind=%s field=%s reason=%s\n",
        $error->kind_name, $error->field, $error->reason;
}
1;
