package main;
use strict;
use warnings;
use Carp                     qw(croak);
use Math::RiceMath::AstroObs qw(
    airmass_spherical observed_magnitude langley_fit ab_magnitude exposure_time
);

my $airmass = airmass_spherical( 1.2, 758 );
printf "airmass_spherical: %.8f\n",  $airmass;
printf "observed_magnitude: %.8f\n", observed_magnitude( 12, 0.2, $airmass );
my $fit = langley_fit( [ 1, 2, 3 ], [ 10.15, 10.30, 10.45 ] );
printf "langley_fit: slope %.8f intercept %.8f\n", $fit->{slope}, $fit->{intercept};
printf "ab_magnitude: %.8f\n",  ab_magnitude(3631);
printf "exposure_time: %.8f\n", exposure_time( 20, 100, 5, 0.1, 3, 9 );

my $success = eval { airmass_spherical( 0.5, 0 ); 1 };
if ( !$success ) {
    my $error = $@;
    croak $error if !ref $error || !$error->isa('Math::RiceMath::AstroObs::Error::InvalidInput');
    printf "error: %s status %d position %d field %s\n", $error->kind_name,
        $error->status, $error->position, $error->field;
}

1;
