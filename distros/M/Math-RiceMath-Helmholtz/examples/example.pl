package main;
use strict;
use warnings;
use Carp                      qw(croak);
use Math::RiceMath::Helmholtz qw(alpha0 density_pt virial_b ancillary_pressure);

# Synthetic ideal gas: these constants do not describe a real fluid.
my $ideal = { a1 => 0, a2 => 0, c => 2.5, power => [], planck => [] };
my $fluid = {
    t_red      => 300,
    rho_red    => 1000,
    r          => 8.314,
    molar_mass => 0.028,
    t_crit     => 300,
    p_crit     => 1e6,
    rho_crit   => 1000,
    rho_max    => 5000,
    ideal      => $ideal,
    residual   => { power => [], gauss => [], nonanalytic => [] },
};
my $energy = alpha0( $ideal, 1, 1 );
printf "Reduced ideal energy: %.3f\n", $energy->{a};
my $point = Math::RiceMath::Helmholtz::state( $fluid, 300, 1 );
printf "Pressure: %.3f Pa\n",                       $point->{p};
printf "Vapor density: %.3f mol/m^3\n",             density_pt( $fluid, $point->{p}, 300, 1 );
printf "Second virial coefficient: %.3f m^3/mol\n", virial_b( $fluid, 300 );
printf "Ancillary pressure: %.3f Pa\n",             ancillary_pressure( [], 300, 1e6, 300 );

my $success = eval { Math::RiceMath::Helmholtz::state( $fluid, -1, 1 ); 1; };
if ( !$success ) {
    my $error = $@;
    croak $error if !ref $error || !$error->isa('Math::RiceMath::Helmholtz::Error::InvalidInput');
    printf "Caught InvalidInput: %s\n", $error->field;
}
1;
