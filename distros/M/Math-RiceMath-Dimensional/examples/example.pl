package main;
use 5.020;
use strict;
use warnings;
use Carp    qw(croak);
use FindBin qw($Bin);
use lib "$Bin/../lib";
use Math::RiceMath::Dimensional::Flow     qw(reynolds);
use Math::RiceMath::Dimensional::Heat     qw(prandtl);
use Math::RiceMath::Dimensional::Matrix   qw(rank);
use Math::RiceMath::Dimensional::Notation qw(format_dimension);
use Math::RiceMath::Dimensional::Catalog  qw(find);

# Test numbers only; these are not material property data.
my $dimension = 'Math::RiceMath::Dimensional::Dimension';
printf "Re: %.6g\n", reynolds( 2, 3, 4, 2 ) or croak 'Cannot print Reynolds number';
printf "Pr: %.6g\n", prandtl( 2, 3, 4 )     or croak 'Cannot print Prandtl number';
my @variables = map { $dimension->named($_) } qw(AREA LENGTH TIME);
printf "rank: %d\n", rank( \@variables ) or croak 'Cannot print rank';
my @buffer = (0) x 64;
printf "pressure: %s\n", format_dimension( $dimension->named('PRESSURE'), \@buffer )
    or croak 'Cannot print dimension';
printf "catalog: %s\n", find('Re')->{name} or croak 'Cannot print catalog entry';
my $success = eval { reynolds( 2, 3, 4, 0 ); 1 };
my $error   = $@;

if ( !$success ) {
    croak $error
        if !ref($error) || !$error->isa('Math::RiceMath::Dimensional::Error::InvalidInput');
    printf "error: %s; field %s\n", $error->kind, $error->name or croak 'Cannot print error';
}
else {
    croak 'Expected an invalid viscosity error';
}
1;
