package main;
use strict;
use warnings;
use Carp    qw(croak);
use FindBin qw($Bin);
use lib "$FindBin::Bin/../lib";
use Math::RiceMath::Gum qw(
    combined_standard_uncertainty normal_quantile coverage_factor
    type_b_rectangular type_a_evaluation
);

printf "Combined standard uncertainty: %.6f\n",
    combined_standard_uncertainty( [ 3, 2 ], [ 0.1, 0.2 ] );
printf "Normal quantile at 0.975: %.6f\n",         normal_quantile(0.975);
printf "Coverage factor at p=0.95, nu=10: %.6f\n", coverage_factor( 0.95, 10 );
printf "Rectangular standard uncertainty: %.6f\n", type_b_rectangular(0.3);
my $evaluation = type_a_evaluation( [ 9, 10, 11 ] );
printf "Type A mean: %.6f; standard uncertainty: %.6f\n",
    $evaluation->{mean}, $evaluation->{standard_uncertainty};

my $ok    = eval { normal_quantile(0); 1 };
my $error = $@;
croak 'expected an InvalidInput error'
    if $ok || !ref($error) || !$error->isa('Math::RiceMath::Gum::Error::InvalidInput');
printf "Caught %s for %s\n", $error->kind, $error->name;

1;
