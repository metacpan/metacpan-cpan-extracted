package main;
use strict;
use warnings;
use Carp                        qw(croak);
use Math::RiceMath::EnergyBasic qw(
    hdd_met_office balance_point air_changes_per_hour rc1_step power_law_fit
);

printf "hdd_met_office %.3f\n",       hdd_met_office( 5, 20, 15.5 );
printf "balance_point %.3f\n",        balance_point( 20, 200, 100 );
printf "air_changes_per_hour %.3f\n", air_changes_per_hour( 0.05, 300 );
printf "rc1_step %.3f\n",             rc1_step( 0.01, 1_000_000, 3600, 20, 5, 1500 );
my $fit = power_law_fit( [ 1, 4, 9 ], [ 2, 4, 6 ] );
printf "power_law_fit c=%.3f n=%.3f r_squared=%.3f\n", @{$fit}{qw(c n r_squared)};

my $ok = eval { hdd_met_office( 20, 5, 15.5 ); 1; };
if ( !$ok ) {
    my $error = $@;
    croak $error if !ref $error || !$error->isa('Math::RiceMath::EnergyBasic::Error::InvalidInput');
    printf "error kind=%s field=%s position=%d\n",
        $error->kind_name, $error->field, $error->position;
}
1;
