package Math::RiceMath::Dimensional::Catalog;

use 5.020;
use strict;
use warnings;
use Exporter qw(import);
use Math::RiceMath::Dimensional::Error;
use Math::RiceMath::Dimensional::Dimension;

our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(catalog find);

package Math::RiceMath::Dimensional::Catalog::Factor;    ## no critic (Modules::ProhibitMultiplePackages) -- Keep the types in the catalog module.

sub new {
    my ( $class, %field ) = @_;
    return bless {%field}, $class;
}

package Math::RiceMath::Dimensional::Catalog::Number;    ## no critic (Modules::ProhibitMultiplePackages) -- Keep the types in the catalog module.

sub new {
    my ( $class, %field ) = @_;
    return bless {%field}, $class;
}

package Math::RiceMath::Dimensional::Catalog;            ## no critic (Modules::ProhibitMultiplePackages) -- Keep the types in the catalog module.

# symbol|name|function|definition|denominator|factor exponent DIMENSION, ...
my @TABLE = split /\n/x, <<'END';
Re|Reynolds number|reynolds|rho v l / mu|1|rho 1 DENSITY,v 1 SPEED,l 1 LENGTH,mu -1 DYNAMIC_VISCOSITY
Ma|Mach number|mach|v / c|1|v 1 SPEED,c -1 SPEED
Fr|Froude number|froude|v / sqrt(g l)|2|v 2 SPEED,g -1 ACCELERATION,l -1 LENGTH
Eu|Euler number|euler|dp / (rho v^2)|1|dp 1 PRESSURE,rho -1 DENSITY,v -2 SPEED
Sr|Strouhal number|strouhal|f l / v|1|f 1 FREQUENCY,l 1 LENGTH,v -1 SPEED
Kn|Knudsen number|knudsen|lambda / l|1|lambda 1 LENGTH,l -1 LENGTH
We|Weber number|weber|rho v^2 l / sigma|1|rho 1 DENSITY,v 2 SPEED,l 1 LENGTH,sigma -1 SURFACE_TENSION
Ca|capillary number|capillary|mu v / sigma|1|mu 1 DYNAMIC_VISCOSITY,v 1 SPEED,sigma -1 SURFACE_TENSION
Bo|Bond number|bond|drho g l^2 / sigma|1|drho 1 DENSITY,g 1 ACCELERATION,l 2 LENGTH,sigma -1 SURFACE_TENSION
Sc|Schmidt number|schmidt|nu / d|1|nu 1 DIFFUSIVITY,d -1 DIFFUSIVITY
Sh|Sherwood number|sherwood|hm l / d|1|hm 1 SPEED,l 1 LENGTH,d -1 DIFFUSIVITY
Le|Lewis number|lewis|alpha / d|1|alpha 1 DIFFUSIVITY,d -1 DIFFUSIVITY
Pe_m|mass transfer Peclet number|mass_peclet|v l / d|1|v 1 SPEED,l 1 LENGTH,d -1 DIFFUSIVITY
Pr|Prandtl number|prandtl|cp mu / k|1|cp 1 SPECIFIC_HEAT,mu 1 DYNAMIC_VISCOSITY,k -1 THERMAL_CONDUCTIVITY
Nu|Nusselt number|nusselt|h l / k|1|h 1 HEAT_TRANSFER_COEFFICIENT,l 1 LENGTH,k -1 THERMAL_CONDUCTIVITY
Bi|Biot number|biot|h l / k|1|h 1 HEAT_TRANSFER_COEFFICIENT,l 1 LENGTH,k -1 THERMAL_CONDUCTIVITY
Pe|heat transfer Peclet number|peclet|v l / alpha|1|v 1 SPEED,l 1 LENGTH,alpha -1 DIFFUSIVITY
St|Stanton number|stanton|h / (rho v cp)|1|h 1 HEAT_TRANSFER_COEFFICIENT,rho -1 DENSITY,v -1 SPEED,cp -1 SPECIFIC_HEAT
Fo|Fourier number|fourier|alpha t / l^2|1|alpha 1 DIFFUSIVITY,t 1 TIME,l -2 LENGTH
Gr|Grashof number|grashof|g beta dt l^3 / nu^2|1|g 1 ACCELERATION,beta 1 EXPANSION_COEFFICIENT,dt 1 TEMPERATURE,l 3 LENGTH,nu -2 DIFFUSIVITY
Ra|Rayleigh number|rayleigh|g beta dt l^3 / (nu alpha)|1|g 1 ACCELERATION,beta 1 EXPANSION_COEFFICIENT,dt 1 TEMPERATURE,l 3 LENGTH,nu -1 DIFFUSIVITY,alpha -1 DIFFUSIVITY
Ri|Richardson number|richardson|g beta dt l / v^2|1|g 1 ACCELERATION,beta 1 EXPANSION_COEFFICIENT,dt 1 TEMPERATURE,l 1 LENGTH,v -2 SPEED
Ec|Eckert number|eckert|v^2 / (cp dt)|1|v 2 SPEED,cp -1 SPECIFIC_HEAT,dt -1 TEMPERATURE
END

my $D = 'Math::RiceMath::Dimensional::Dimension';
my $F = 'Math::RiceMath::Dimensional::Catalog::Factor';
my $N = 'Math::RiceMath::Dimensional::Catalog::Number';

sub _number {
    my ($line) = @_;
    my ( $symbol, $name, $function, $definition, $denominator, $factors ) = split /[|]/x, $line;
    my @factors;
    for my $factor ( split /,/x, $factors ) {
        my ( $fname, $exponent, $dimension ) = split ' ', $factor;
        push @factors,
            $F->new(
            name      => $fname,
            dimension => $D->named($dimension),
            exponent  => $exponent + 0
            );
    }
    return $N->new(
        symbol      => $symbol,
        name        => $name,
        function    => $function,
        definition  => $definition,
        denominator => $denominator + 0,
        factors     => \@factors
    );
}

my @NUMBERS = map { _number($_) } @TABLE;

sub catalog { return @NUMBERS }

sub find {
    my ($symbol) = @_;
    for my $number (@NUMBERS) {
        return $number if $number->{symbol} eq $symbol;
    }
    ('Math::RiceMath::Dimensional::Error::InvalidInput')
        ->throw( name => 'symbol', reason => 'must be a known catalog symbol' );
    return;
}

1;

__END__
=head1 NAME

Math::RiceMath::Dimensional::Catalog - The 23 named dimensionless numbers

=head1 SYNOPSIS

 use Math::RiceMath::Dimensional::Catalog qw(catalog find); my $re = find('Re');    # a Number with symbol, name, function, definition, denominator, factors

=head1 DESCRIPTION

Look up definitions and factor dimensions. See L<Math::RiceMath::Dimensional/Math::RiceMath::Dimensional::Catalog> for call forms, inputs, results, errors and examples.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0.

=cut
