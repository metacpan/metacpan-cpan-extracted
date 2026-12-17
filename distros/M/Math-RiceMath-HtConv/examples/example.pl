package main;
use 5.020;
use strict;
use warnings;
use Carp                   qw(croak);
use Math::RiceMath::HtConv qw(
    gnielinski_nusselt churchill_bernstein_cylinder_nusselt hausen_nusselt
    churchill_chu_vertical_plate_nusselt_f32 colburn_nusselt
);

my @results = (
    [ 'tube',          gnielinski_nusselt( 1e4, 0.71, 0.03 ) ],
    [ 'cylinder',      churchill_bernstein_cylinder_nusselt( 1e4, 0.71 ) ],
    [ 'entry',         hausen_nusselt( 1000, 1, 0.008 ) ],
    [ 'natural_f32',   churchill_chu_vertical_plate_nusselt_f32( 1e6, 0.7 ) ],
    [ 'extrapolation', colburn_nusselt( 100, 0.7 ) ],
);
for my $row (@results) {
    my ( $name, $estimate ) = @{$row};
    printf "%s %.6f range=%d\n", $name, $estimate->{value}, $estimate->{out_of_range};
}

my $error = eval { colburn_nusselt( -1, 0.7 ); 1 } ? undef : $@;
croak 'Expected InvalidInput'
    if !ref $error
    || !$error->isa('Math::RiceMath::HtConv::Error::InvalidInput');
printf "error %s field=%s position=%d status=%d\n",
    $error->kind_name, $error->field, $error->position, $error->status;
1;
