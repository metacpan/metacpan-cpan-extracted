#!/usr/bin/env perl
use strict;
use warnings;
use Carp qw(croak);

# Load at runtime so perl -c works without the optional FFI dependency.
require Math::RiceMath::ArchGeom;
Math::RiceMath::ArchGeom->import(
    qw(
        rafter_length polygon_props stair_layout average_end_area_volume overhang_shade_f32
    )
);

printf "Rafter length: %.3f\n", rafter_length( 4, 0.75 );
my $polygon = polygon_props( [ [ 0, 0 ], [ 4, 0 ], [ 4, 3 ], [ 0, 3 ] ] );
printf "Polygon area: %.3f; perimeter: %.3f\n", $polygon->{area}, $polygon->{perimeter};
my $stairs = stair_layout( 10, 2, 3 );
printf "Stair risers: %d; riser: %.3f\n",        $stairs->{risers}, $stairs->{riser};
printf "Average end area volume: %.3f\n",        average_end_area_volume( 2, 4, 3 );
printf "Overhang shaded fraction (f32): %.3f\n", overhang_shade_f32( 1, 0, 2, 0.5 );

my $error;
{
    local $@ = undef;
    my $ignored = eval { rafter_length( 0, 0.5 ) };
    $error = $@;
}
croak 'Expected an InvalidInput exception'
    if !ref $error || !$error->isa('Math::RiceMath::ArchGeom::Error::InvalidInput');
printf "Caught %s for %s (position %d)\n", $error->kind_name, $error->field, $error->position;
