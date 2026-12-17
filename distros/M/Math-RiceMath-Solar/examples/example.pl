package main;

use 5.020;
use strict;
use warnings;
use Carp                  qw(croak);
use Math::RiceMath::Solar qw(haurwitz_ghi erbs faiman_temperature relative_air_mass);

printf "Julian day: %.6f\n",          Math::RiceMath::Solar::julian_day( 2024, 6, 21.5 );
printf "Clear-sky GHI: %.6f W/m^2\n", haurwitz_ghi(30);
my $components = erbs( 800, 30, 1367 );
printf "Erbs GHI/DNI/DHI: %.6f %.6f %.6f W/m^2\n", @{$components}{qw(ghi dni dhi)};
printf "Faiman temperature: %.6f C\n",             faiman_temperature( 800, 20, 2, 25, 6.84 );
printf "ASHRAE IAM: %.6f\n",                       Math::RiceMath::Solar::ashrae_iam( 45, 0.05 );

my $valid = eval { relative_air_mass(-1); 1; };
if ( !$valid ) {
    my $error = $@;
    croak $error if !ref $error || !$error->isa('Math::RiceMath::Solar::Error::InvalidInput');
    printf "Caught error: %s (%s)\n", $error->field, $error->kind_name;
}

1;
