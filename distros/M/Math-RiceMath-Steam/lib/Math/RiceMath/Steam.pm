package Math::RiceMath::Steam;

use strict;
use warnings;

use Exporter 'import';
use Carp qw(croak);
use Math::RiceMath::Steam::FFI;

our $VERSION   = 'v0.1.2';
our @EXPORT_OK = ();

my @functions = (
    [ b23_pressure                    => 't' ],
    [ b23_temperature                 => 'p' ],
    [ thermal_conductivity_background => 'rho', 't' ],
    [ region1                         => 'p',   't' ],
    [ region2                         => 'p',   't' ],
    [ saturation_pressure             => 't' ],
    [ saturation_pressure_slope       => 't' ],
    [ saturation_temperature_slope    => 'p' ],
    [ vaporization_enthalpy           => 't' ],
    [ saturation_temperature          => 'p' ],
    [ region3                         => 'rho', 't' ],
    [ region3_pt                      => 'p',   't' ],
    [ saturated_liquid_region3        => 't' ],
    [ saturated_vapor_region3         => 't' ],
    [ region5                         => 'p', 't' ],
    [ region5_thermal_coefficients    => 'p', 't' ],
    [ region5_ph                      => 'p', 'h' ],
    [ region5_ps                      => 'p', 's' ],
    [ region_of                       => 'p', 't' ],
    [ state_pt                        => 'p', 't' ],
    [ saturated_liquid                => 't' ],
    [ saturated_vapor                 => 't' ],
    [ state_ph                        => 'p', 'h' ],
    [ state_ps                        => 'p', 's' ],
    [ thermal_coefficients_pt         => 'p', 't' ],
    [ quality_ph                      => 'p', 'h' ],
    [ quality_ps                      => 'p', 's' ],
    [ wet_properties_px               => 'p', 'x' ],
    [ surface_tension                 => 't' ],
    [ viscosity                       => 'rho', 't' ],
);

for my $row (@functions) {
    my ( $base, @args ) = @{$row};
    for my $suffix ( q{}, '_f32' ) {
        my $name   = $base . $suffix;
        my $number = $suffix ? 'float' : 'double';
        my $state  = $base =~ /\A(?:region[1235](?!_thermal)|state_|saturated_)/xms;
        my $length
            = $base =~ /thermal_coefficients/xms ? 3
            : $base eq 'wet_properties_px'       ? 4
            :                                      0;
        my $class = 'Math::RiceMath::Steam::FFI::State' . ( $suffix ? '32' : q{} );
        my $output
            = $state               ? ( $suffix ? 'state32' : 'state' )
            : $length              ? "${number}[$length]"
            : $base eq 'region_of' ? 'sint32*'
            :                        "$number*";
        my $function;
        no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install table functions.
        *{$name} = sub {
            croak "$name expects (" . join( ', ', @args ) . ')' if @_ != @args;
            $function
                //= Math::RiceMath::Steam::FFI::load()
                ->function( "rm_steam_$name",
                [ ( ($number) x @args ), $output, 'detail' ], 'sint32' );
            my $detail = Math::RiceMath::Steam::FFI::Detail->new;
            my $result = $state ? $class->new : $length ? [ (0) x $length ] : 0;
            my $status = $function->call( @_, $state || $length ? $result : \$result, $detail );
            Math::RiceMath::Steam::Error->from_detail($detail) if $status;
            return $state
                ? { map { $_ => $result->$_ } @Math::RiceMath::Steam::FFI::FIELDS }
                : $result;
        };
        push @EXPORT_OK, $name;
    }
}

1;

__END__

=head1 NAME

Math::RiceMath::Steam - Water and steam properties (IAPWS-IF97) for Perl, backed by a verified Rust core

=head1 VERSION

This document describes version v0.1.2.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::Steam qw(state_pt saturation_pressure viscosity);

    my $water = state_pt( 3, 300 );
    printf "Water enthalpy: %.6f kJ/kg\n", $water->{h};
    printf "Boiling pressure: %.6f MPa\n", saturation_pressure(373.15);
    printf "Viscosity: %.9f Pa s\n",       viscosity( 1000, 300 );

=head1 DESCRIPTION

This module calculates the properties of water and steam. It gives states,
saturation values, boundaries, vapor quality, thermal coefficients, surface
tension, viscosity and background thermal conductivity.

The module does not do the calculation in Perl. It calls the verified Rust core
through the C<ricemath-steam-capi> C shared library. The call uses L<FFI::Platypus>.
Prebuilt binaries are at L<https://github.com/ricemath/ricemath-steam/releases>.
Set C<RICEMATH_STEAM_LIB> to the absolute path of the shared library when the
loader cannot find it.

Units for all functions: C<p> is pressure in MPa, C<t> is temperature in K,
C<rho> is density in kg/m^3, C<h> is enthalpy in kJ/kg, C<s> is entropy in
kJ/(kg K) and C<x> is vapor mass fraction. Each function has a single precision
twin with the suffix C<_f32>.

=head1 INSTALLATION

First, install the prebuilt C<ricemath-steam-capi> shared library from
L<https://github.com/ricemath/ricemath-steam/releases>. Or set
C<RICEMATH_STEAM_LIB> to the absolute path of the library.

Then install the module:

    cpanm Math::RiceMath::Steam

You need Perl 5.20 or later and L<FFI::Platypus> 2.00 or later.

=head1 EXPORTS

The module exports nothing by default. Every function is in C<@EXPORT_OK>.
Import the functions that you need by name:

    use Math::RiceMath::Steam qw(state_pt saturation_pressure);

=head1 FUNCTIONS

State functions return a hash reference with the keys C<p t rho v u h s cp cv w>.
Coefficient functions return an array reference C<[alpha, kappa, mu]>. Wet-property
functions return an array reference C<[v, u, h, s]>.

=head2 b23_pressure

Tells you the pressure on the line between steam and dense water, when you know the temperature. You need it to see which side of the line a point is on.

Call form: C<< Math::RiceMath::Steam::b23_pressure($t) >>. The twin C<< b23_pressure_f32($t) >> uses single precision.

Inputs, domains and limits:

Input C<< $t >>: Temperature, in K (number). Limits: 623.15 to 863.15.

Return value: a number, in MPa. It is the pressure on the B23 line.

Errors: C<< InvalidInput >> if C<< $t >> is NaN, infinite or not more than 0: pass a finite number above 0. C<< OutOfRange >> if C<< $t >> is outside 623.15 to 863.15: pass a value in range. C<< NoValue >> if the result is not finite.

Example:

    use Math::RiceMath::Steam qw(b23_pressure);
    printf "p = %.6f MPa\n", b23_pressure(700);

This prints:

    p = 30.477197 MPa

Method: Evaluates the IF97 B23 equation.

=head2 b23_pressure_f32

Single precision twin of L</b23_pressure>. It takes the same inputs, gives the same kind of result and throws the same errors. The inputs and the results are rounded to single precision.

=head2 b23_temperature

Tells you the temperature on the line between steam and dense water, when you know the pressure. You need it to see which side of the line a point is on.

Call form: C<< Math::RiceMath::Steam::b23_temperature($p) >>. The twin C<< b23_temperature_f32($p) >> uses single precision.

Inputs, domains and limits:

Input C<< $p >>: Pressure, in MPa (number). Limits: 16.5291643 to 100.

Return value: a number, in K.

Errors: C<< InvalidInput >> if C<< $p >> is NaN, infinite or not more than 0: pass a finite number above 0. C<< OutOfRange >> if C<< $p >> is outside its limits: pass a value in range. C<< NoValue >> if the result is not finite.

Example:

    use Math::RiceMath::Steam qw(b23_temperature);
    printf "t = %.6f K\n", b23_temperature(25);

This prints:

    t = 676.810486 K

Method: Evaluates the inverse of the IF97 B23 equation.

=head2 b23_temperature_f32

Single precision twin of L</b23_temperature>. It takes the same inputs, gives the same kind of result and throws the same errors. The inputs and the results are rounded to single precision.

=head2 region1

Tells you the full state of liquid water, when you know its pressure and temperature. You need it when you know that the water is liquid.

Call form: C<< Math::RiceMath::Steam::region1($p, $t) >>. The twin C<< region1_f32($p, $t) >> uses single precision.

Inputs, domains and limits:

Input C<< $p >>: Pressure, in MPa (number). Limits: more than 0, at most 100.

Input C<< $t >>: Temperature, in K (number). Limits: 273.15 to 623.15.

Return value: a state hash reference with the keys C<< p >>, C<< t >>, C<< rho >>, C<< v >>, C<< u >>, C<< h >>, C<< s >>, C<< cp >>, C<< cv >> and C<< w >> (see L</"NUMBER TYPES AND ACCURACY">).

Errors: C<< InvalidInput >> if an input is NaN, infinite or not more than 0: pass finite numbers above 0. C<< OutOfRange >> if an input is outside its limits: pass values in range. C<< NoValue >> if a result field is not finite. The function does not check that the water is really liquid.

Example:

    use Math::RiceMath::Steam qw(region1);
    my $s = region1( 3, 300 );
    printf "h = %.6f kJ/kg, rho = %.6f kg/m3\n", $s->{h}, $s->{rho};

This prints:

    h = 115.331273 kJ/kg, rho = 997.852940 kg/m3

Method: Evaluates the IF97 region 1 equation and its derivatives.

=head2 region1_f32

Single precision twin of L</region1>. It takes the same inputs, gives the same kind of result and throws the same errors. The inputs and the results are rounded to single precision.

=head2 region2

Tells you the full state of steam, when you know its pressure and temperature. You need it when you know that the water is steam.

Call form: C<< Math::RiceMath::Steam::region2($p, $t) >>. The twin C<< region2_f32($p, $t) >> uses single precision.

Inputs, domains and limits:

Input C<< $p >>: Pressure, in MPa (number). Limits: more than 0, at most 100.

Input C<< $t >>: Temperature, in K (number). Limits: 273.15 to 1073.15.

Return value: a state hash reference (ten keys, see L</"NUMBER TYPES AND ACCURACY">).

Errors: C<< InvalidInput >> if an input is NaN, infinite or not more than 0: pass finite numbers above 0. C<< OutOfRange >> if an input is outside its limits: pass values in range. C<< NoValue >> if a result field is not finite. The function does not check that the water is really steam.

Example:

    use Math::RiceMath::Steam qw(region2);
    my $s = region2( 1, 500 );
    printf "h = %.6f kJ/kg, rho = %.6f kg/m3\n", $s->{h}, $s->{rho};

This prints:

    h = 2891.276565 kJ/kg, rho = 4.532542 kg/m3

Method: Evaluates the IF97 region 2 equation and its derivatives.

=head2 region2_f32

Single precision twin of L</region2>. It takes the same inputs, gives the same kind of result and throws the same errors. The inputs and the results are rounded to single precision.

=head2 region3

Tells you the full state of dense water near the critical point, when you know its density and temperature. You need density here, because pressure alone does not give one answer in this zone.

Call form: C<< Math::RiceMath::Steam::region3($rho, $t) >>. The twin C<< region3_f32($rho, $t) >> uses single precision.

Inputs, domains and limits:

Input C<< $rho >>: Density, in kg/m^3 (number). Limits: more than 0.

Input C<< $t >>: Temperature, in K (number). Limits: 623.15 to 863.15.

Return value: a state hash reference. Its key C<< p >> is the pressure that the equation gives.

Errors: C<< InvalidInput >> if an input is NaN, infinite or not more than 0: pass finite numbers above 0. C<< OutOfRange >> if an input is outside its limits: pass values in range. C<< NoValue >> if a result field is not finite. The function does not check the zone boundaries.

Example:

    use Math::RiceMath::Steam qw(region3);
    my $s = region3( 500, 650 );
    printf "p = %.6f MPa, h = %.6f kJ/kg\n", $s->{p}, $s->{h};

This prints:

    p = 25.583702 MPa, h = 1863.430190 kJ/kg

Method: Evaluates the IF97 region 3 equation and its derivatives.

=head2 region3_f32

Single precision twin of L</region3>. It takes the same inputs, gives the same kind of result and throws the same errors. The inputs and the results are rounded to single precision.

=head2 region3_pt

Tells you the full state of dense water near the critical point, when you know its pressure and temperature. The function finds the density for you.

Call form: C<< Math::RiceMath::Steam::region3_pt($p, $t) >>. The twin C<< region3_pt_f32($p, $t) >> uses single precision.

Inputs, domains and limits:

Input C<< $p >>: Pressure, in MPa (number). Limits: more than 0, at most 100, and not below the B23 line at `$t`.

Input C<< $t >>: Temperature, in K (number). Limits: 647.096 to 863.15.

Return value: a state hash reference.

Errors: C<< InvalidInput >> for NaN, infinite or not more than 0. C<< OutOfRange >> if C<< $p >> or C<< $t >> is outside its limits, or if C<< $p >> is on the steam side of the B23 line: pass a point in region 3. C<< NoValue >> if the density search fails or a field is not finite.

Example:

    use Math::RiceMath::Steam qw(region3_pt);
    my $s = region3_pt( 25, 650 );
    printf "rho = %.6f kg/m3, h = %.6f kJ/kg\n", $s->{rho}, $s->{h};

This prints:

    rho = 488.875052 kg/m3, h = 1876.359123 kJ/kg

Method: Searches the density with bisection (halving an interval), then evaluates the region 3 equation.

=head2 region3_pt_f32

Single precision twin of L</region3_pt>. It takes the same inputs, gives the same kind of result and throws the same errors. The inputs and the results are rounded to single precision.

=head2 region5

Tells you the full state of very hot steam, when you know its pressure and temperature. You need it for gas above 1073.15 K.

Call form: C<< Math::RiceMath::Steam::region5($p, $t) >>. The twin C<< region5_f32($p, $t) >> uses single precision.

Inputs, domains and limits:

Input C<< $p >>: Pressure, in MPa (number). Limits: more than 0, at most 50.

Input C<< $t >>: Temperature, in K (number). Limits: 1073.15 to 2273.15.

Return value: a state hash reference (ten keys, see L</"NUMBER TYPES AND ACCURACY">).

Errors: C<< InvalidInput >> if an input is NaN, infinite or not more than 0: pass finite numbers above 0. C<< OutOfRange >> if an input is outside its limits: pass values in range. C<< NoValue >> if a result field is not finite.

Example:

    use Math::RiceMath::Steam qw(region5);
    my $s = region5( 1, 1500 );
    printf "h = %.6f kJ/kg, rho = %.6f kg/m3\n", $s->{h}, $s->{rho};

This prints:

    h = 5218.862893 kJ/kg, rho = 1.444539 kg/m3

Method: Evaluates the IF97 region 5 equation and its derivatives.

=head2 region5_f32

Single precision twin of L</region5>. It takes the same inputs, gives the same kind of result and throws the same errors. The inputs and the results are rounded to single precision.

=head2 region5_ph

Tells you the state of very hot steam, when you know its pressure and enthalpy. The function finds the temperature for you.

Call form: C<< Math::RiceMath::Steam::region5_ph($p, $h) >>. The twin C<< region5_ph_f32($p, $h) >> uses single precision.

Inputs, domains and limits:

Input C<< $p >>: Pressure, in MPa (number). Limits: more than 0, at most 50.

Input C<< $h >>: Enthalpy, in kJ/kg (number). Limits: finite, and the temperature found must be 1073.15 to 2273.15 K.

Return value: a state hash reference.

Errors: C<< InvalidInput >> if C<< $p >> is not finite and above 0, or C<< $h >> is not finite. C<< OutOfRange >> if C<< $p >> is above 50 or the enthalpy gives a temperature outside region 5: pass an enthalpy that fits. C<< NoValue >> if a field is not finite.

Example:

    use Math::RiceMath::Steam qw(region5_ph);
    my $s = region5_ph( 1, 5000 );
    printf "t = %.6f K\n", $s->{t};

This prints:

    t = 1415.636198 K

Method: Solves the region 5 enthalpy equation for the temperature by bisection.

=head2 region5_ph_f32

Single precision twin of L</region5_ph>. It takes the same inputs, gives the same kind of result and throws the same errors. The inputs and the results are rounded to single precision.

=head2 region5_ps

Tells you the state of very hot steam, when you know its pressure and entropy. The function finds the temperature for you.

Call form: C<< Math::RiceMath::Steam::region5_ps($p, $s) >>. The twin C<< region5_ps_f32($p, $s) >> uses single precision.

Inputs, domains and limits:

Input C<< $p >>: Pressure, in MPa (number). Limits: more than 0, at most 50.

Input C<< $s >>: Entropy, in kJ/(kg K) (number). Limits: finite, and the temperature found must be 1073.15 to 2273.15 K.

Return value: a state hash reference.

Errors: C<< InvalidInput >> if C<< $p >> is not finite and above 0, or C<< $s >> is not finite. C<< OutOfRange >> if C<< $p >> is above 50 or the entropy gives a temperature outside region 5: pass an entropy that fits. C<< NoValue >> if a field is not finite.

Example:

    use Math::RiceMath::Steam qw(region5_ps);
    my $s = region5_ps( 1, 9.5 );
    printf "t = %.6f K\n", $s->{t};

This prints:

    t = 1597.450039 K

Method: Solves the region 5 entropy equation for the temperature by bisection.

=head2 region5_ps_f32

Single precision twin of L</region5_ps>. It takes the same inputs, gives the same kind of result and throws the same errors. The inputs and the results are rounded to single precision.

=head2 region5_thermal_coefficients

Tells you how very hot steam reacts to heat and pressure changes, when you know its pressure and temperature. It gives the expansion, the compressibility and the Joule-Thomson coefficient.

Call form: C<< Math::RiceMath::Steam::region5_thermal_coefficients($p, $t) >>. The twin C<< region5_thermal_coefficients_f32($p, $t) >> uses single precision.

Inputs, domains and limits:

Input C<< $p >>: Pressure, in MPa (number). Limits: more than 0, at most 50.

Input C<< $t >>: Temperature, in K (number). Limits: 1073.15 to 2273.15.

Return value: an array reference C<< [alpha, kappa, mu] >>: thermal expansion (1/K), isothermal compressibility (1/MPa) and Joule-Thomson coefficient (K/MPa).

Errors: C<< InvalidInput >> for NaN, infinite or not more than 0. C<< OutOfRange >> if an input is outside its limits. C<< NoValue >> if a value is not finite.

Example:

    use Math::RiceMath::Steam qw(region5_thermal_coefficients);
    my $c = region5_thermal_coefficients( 1, 1500 );
    printf "alpha = %.6g 1/K, kappa = %.6g 1/MPa, mu = %.6g K/MPa\n", $c->[0], $c->[1], $c->[2];

This prints:

    alpha = 0.000668411 1/K, kappa = 1.00004 1/MPa, mu = 0.691736 K/MPa

Method: Takes the derivatives of the IF97 region 5 equation.

=head2 region5_thermal_coefficients_f32

Single precision twin of L</region5_thermal_coefficients>. It takes the same inputs, gives the same kind of result and throws the same errors. The inputs and the results are rounded to single precision.

=head2 saturated_liquid_region3

Tells you the state of liquid water at its boiling point near the critical point, when you know the temperature.

Call form: C<< Math::RiceMath::Steam::saturated_liquid_region3($t) >>. The twin C<< saturated_liquid_region3_f32($t) >> uses single precision.

Inputs, domains and limits:

Input C<< $t >>: Temperature, in K (number). Limits: 623.15 to 647.0.

Return value: a state hash reference of the liquid on the saturation line.

Errors: C<< InvalidInput >> for NaN, infinite or not more than 0. C<< OutOfRange >> if C<< $t >> is outside 623.15 to 647.0: pass a value in range. C<< NoValue >> if the search fails or a field is not finite.

Example:

    use Math::RiceMath::Steam qw(saturated_liquid_region3);
    my $s = saturated_liquid_region3(630);
    printf "p = %.6f MPa, rho = %.6f kg/m3\n", $s->{p}, $s->{rho};

This prints:

    p = 17.969098 MPa, rho = 544.328377 kg/m3

Method: Searches the density at which the saturation pressure and the region 3 pressure agree.

=head2 saturated_liquid_region3_f32

Single precision twin of L</saturated_liquid_region3>. It takes the same inputs, gives the same kind of result and throws the same errors. The inputs and the results are rounded to single precision.

=head2 saturated_vapor_region3

Tells you the state of steam at its boiling point near the critical point, when you know the temperature.

Call form: C<< Math::RiceMath::Steam::saturated_vapor_region3($t) >>. The twin C<< saturated_vapor_region3_f32($t) >> uses single precision.

Inputs, domains and limits:

Input C<< $t >>: Temperature, in K (number). Limits: 623.15 to 647.0.

Return value: a state hash reference of the steam on the saturation line.

Errors: C<< InvalidInput >> for NaN, infinite or not more than 0. C<< OutOfRange >> if C<< $t >> is outside 623.15 to 647.0: pass a value in range. C<< NoValue >> if the search fails or a field is not finite.

Example:

    use Math::RiceMath::Steam qw(saturated_vapor_region3);
    my $s = saturated_vapor_region3(630);
    printf "p = %.6f MPa, rho = %.6f kg/m3\n", $s->{p}, $s->{rho};

This prints:

    p = 17.969098 MPa, rho = 132.894478 kg/m3

Method: Searches the density at which the saturation pressure and the region 3 pressure agree, on the steam side.

=head2 saturated_vapor_region3_f32

Single precision twin of L</saturated_vapor_region3>. It takes the same inputs, gives the same kind of result and throws the same errors. The inputs and the results are rounded to single precision.

=head2 saturation_pressure

Tells you at which pressure water boils, when you know the temperature. You need it to know if water at a given temperature is liquid or steam.

Call form: C<< Math::RiceMath::Steam::saturation_pressure($t) >>. The twin C<< saturation_pressure_f32($t) >> uses single precision.

Inputs, domains and limits:

Input C<< $t >>: Temperature, in K (number). Limits: 273.15 to 647.096.

Return value: a number, the pressure in MPa.

Errors: C<< InvalidInput >> if C<< $t >> is NaN, infinite or not more than 0: pass a finite number above 0. C<< OutOfRange >> if C<< $t >> is outside 273.15 to 647.096: pass a value in range. C<< NoValue >> if the result is not finite.

Example:

    use Math::RiceMath::Steam qw(saturation_pressure);
    printf "p = %.6f MPa\n", saturation_pressure(373.15);

This prints:

    p = 0.101418 MPa

Method: Evaluates the IF97 saturation equation.

=head2 saturation_pressure_f32

Single precision twin of L</saturation_pressure>. It takes the same inputs, gives the same kind of result and throws the same errors. The inputs and the results are rounded to single precision.

=head2 saturation_temperature

Tells you at which temperature water boils, when you know the pressure. You need it to set a boiler or to find the steam temperature.

Call form: C<< Math::RiceMath::Steam::saturation_temperature($p) >>. The twin C<< saturation_temperature_f32($p) >> uses single precision.

Inputs, domains and limits:

Input C<< $p >>: Pressure, in MPa (number). Limits: 0.000611212 to 22.064.

Return value: a number, the temperature in K.

Errors: C<< InvalidInput >> if C<< $p >> is NaN, infinite or not more than 0: pass a finite number above 0. C<< OutOfRange >> if C<< $p >> is outside its limits: pass a value in range. C<< NoValue >> if the result is not finite.

Example:

    use Math::RiceMath::Steam qw(saturation_temperature);
    printf "t = %.6f K\n", saturation_temperature(1);

This prints:

    t = 453.035632 K

Method: Solves the IF97 saturation equation for the temperature.

=head2 saturation_temperature_f32

Single precision twin of L</saturation_temperature>. It takes the same inputs, gives the same kind of result and throws the same errors. The inputs and the results are rounded to single precision.

=head2 saturation_pressure_slope

Tells you how fast the boiling pressure rises with temperature, when you know the temperature.

Call form: C<< Math::RiceMath::Steam::saturation_pressure_slope($t) >>. The twin C<< saturation_pressure_slope_f32($t) >> uses single precision.

Inputs, domains and limits:

Input C<< $t >>: Temperature, in K (number). Limits: 273.15 to 647.096.

Return value: a number, the slope dp/dt in MPa/K.

Errors: C<< InvalidInput >> for NaN, infinite or not more than 0. C<< OutOfRange >> if C<< $t >> is outside its limits. C<< NoValue >> if the result is not finite.

Example:

    use Math::RiceMath::Steam qw(saturation_pressure_slope);
    printf "dp/dt = %.6f MPa/K\n", saturation_pressure_slope(373.15);

This prints:

    dp/dt = 0.003619 MPa/K

Method: Takes the derivative of the IF97 saturation equation.

=head2 saturation_pressure_slope_f32

Single precision twin of L</saturation_pressure_slope>. It takes the same inputs, gives the same kind of result and throws the same errors. The inputs and the results are rounded to single precision.

=head2 saturation_temperature_slope

Tells you how fast the boiling temperature rises with pressure, when you know the pressure.

Call form: C<< Math::RiceMath::Steam::saturation_temperature_slope($p) >>. The twin C<< saturation_temperature_slope_f32($p) >> uses single precision.

Inputs, domains and limits:

Input C<< $p >>: Pressure, in MPa (number). Limits: 0.000611212 to 22.064.

Return value: a number, the slope dt/dp in K/MPa.

Errors: C<< InvalidInput >> for NaN, infinite or not more than 0. C<< OutOfRange >> if C<< $p >> is outside its limits. C<< NoValue >> if the result is not finite.

Example:

    use Math::RiceMath::Steam qw(saturation_temperature_slope);
    printf "dt/dp = %.6f K/MPa\n", saturation_temperature_slope(1);

This prints:

    dt/dp = 43.455390 K/MPa

Method: Inverts the slope of the saturation line at the saturation temperature.

=head2 saturation_temperature_slope_f32

Single precision twin of L</saturation_temperature_slope>. It takes the same inputs, gives the same kind of result and throws the same errors. The inputs and the results are rounded to single precision.

=head2 vaporization_enthalpy

Tells you how much heat turns one kilogram of boiling water into steam, when you know the temperature.

Call form: C<< Math::RiceMath::Steam::vaporization_enthalpy($t) >>. The twin C<< vaporization_enthalpy_f32($t) >> uses single precision.

Inputs, domains and limits:

Input C<< $t >>: Temperature, in K (number). Limits: 273.15 to 647.096.

Return value: a number, the enthalpy difference between steam and liquid, in kJ/kg.

Errors: C<< InvalidInput >> for NaN, infinite or not more than 0. C<< OutOfRange >> if C<< $t >> is outside its limits. C<< NoValue >> if the result is not finite.

Example:

    use Math::RiceMath::Steam qw(vaporization_enthalpy);
    printf "h_fg = %.6f kJ/kg\n", vaporization_enthalpy(373.15);

This prints:

    h_fg = 2256.472874 kJ/kg

Method: Uses the Clapeyron relation: temperature times the slope of the saturation line times the volume change.

=head2 vaporization_enthalpy_f32

Single precision twin of L</vaporization_enthalpy>. It takes the same inputs, gives the same kind of result and throws the same errors. The inputs and the results are rounded to single precision.

=head2 region_of

Tells you which IF97 zone holds a point, when you know its pressure and temperature. You need it to pick the right equation.

Call form: C<< Math::RiceMath::Steam::region_of($p, $t) >>. The twin C<< region_of_f32($p, $t) >> uses single precision.

Inputs, domains and limits:

Input C<< $p >>: Pressure, in MPa (number). Limits: more than 0, at most 100 (at most 50 when `$t` is above 1073.15).

Input C<< $t >>: Temperature, in K (number). Limits: 273.15 to 2273.15.

Return value: an integer: 1, 2, 3 or 5.

Errors: C<< InvalidInput >> if an input is NaN, infinite or not more than 0. C<< OutOfRange >> if an input is outside its limits.

Example:

    use Math::RiceMath::Steam qw(region_of);
    printf "region = %d\n", region_of( 3, 300 );

This prints:

    region = 1

Method: Compares the point with the saturation line, the B23 boundary and the temperature limits.

=head2 region_of_f32

Single precision twin of L</region_of>. It takes the same inputs, gives the same kind of result and throws the same errors. The inputs and the results are rounded to single precision.

=head2 state_pt

Tells you the state of water when you know only pressure and temperature. You do not need to know the zone first.

Call form: C<< Math::RiceMath::Steam::state_pt($p, $t) >>. The twin C<< state_pt_f32($p, $t) >> uses single precision.

Inputs, domains and limits:

Input C<< $p >>: Pressure, in MPa (number). Limits: more than 0, at most 100 (at most 50 when `$t` is above 1073.15).

Input C<< $t >>: Temperature, in K (number). Limits: 273.15 to 2273.15.

Return value: a state hash reference.

Errors: C<< InvalidInput >> if an input is NaN, infinite or not more than 0. C<< OutOfRange >> if an input is outside its limits, or if the point is in region 3 (C<< p >> is named): region 3 needs the density, so use C<< region3 >> for it.

Example:

    use Math::RiceMath::Steam qw(state_pt);
    my $s = state_pt( 3, 300 );
    printf "h = %.6f kJ/kg\n", $s->{h};

This prints:

    h = 115.331273 kJ/kg

Method: Finds the zone with C<< region_of >>, then calls the function of that zone.

=head2 state_pt_f32

Single precision twin of L</state_pt>. It takes the same inputs, gives the same kind of result and throws the same errors. The inputs and the results are rounded to single precision.

=head2 state_ph

Tells you the state of single-phase water, when you know its pressure and enthalpy. The function finds the temperature for you.

Call form: C<< Math::RiceMath::Steam::state_ph($p, $h) >>. The twin C<< state_ph_f32($p, $h) >> uses single precision.

Inputs, domains and limits:

Input C<< $p >>: Pressure, in MPa (number). Limits: more than 0, at most 100.

Input C<< $h >>: Enthalpy, in kJ/kg (number). Limits: finite; the point must be single-phase, outside region 3, with a temperature from 273.15 to 1073.15 K.

Return value: a state hash reference.

Errors: C<< InvalidInput >> if C<< $p >> is not finite and above 0, or C<< $h >> is not finite. C<< OutOfRange >> if C<< $p >> is above 100, or the enthalpy is in the two-phase zone, in region 3 or outside the temperature limits: pass a single-phase enthalpy. C<< NoValue >> if a field is not finite.

Example:

    use Math::RiceMath::Steam qw(state_ph);
    my $s = state_ph( 3, 500 );
    printf "t = %.6f K\n", $s->{t};

This prints:

    t = 391.791991 K

Method: Inverts the enthalpy equation of the zone by bisection.

=head2 state_ph_f32

Single precision twin of L</state_ph>. It takes the same inputs, gives the same kind of result and throws the same errors. The inputs and the results are rounded to single precision.

=head2 state_ps

Tells you the state of single-phase water, when you know its pressure and entropy. The function finds the temperature for you.

Call form: C<< Math::RiceMath::Steam::state_ps($p, $s) >>. The twin C<< state_ps_f32($p, $s) >> uses single precision.

Inputs, domains and limits:

Input C<< $p >>: Pressure, in MPa (number). Limits: more than 0, at most 100.

Input C<< $s >>: Entropy, in kJ/(kg K) (number). Limits: finite; the point must be single-phase, outside region 3, with a temperature from 273.15 to 1073.15 K.

Return value: a state hash reference.

Errors: C<< InvalidInput >> if C<< $p >> is not finite and above 0, or C<< $s >> is not finite. C<< OutOfRange >> if C<< $p >> is above 100, or the entropy is in the two-phase zone, in region 3 or outside the temperature limits: pass a single-phase entropy. C<< NoValue >> if a field is not finite.

Example:

    use Math::RiceMath::Steam qw(state_ps);
    my $s = state_ps( 3, 1.5 );
    printf "t = %.6f K\n", $s->{t};

This prints:

    t = 390.811580 K

Method: Inverts the entropy equation of the zone by bisection.

=head2 state_ps_f32

Single precision twin of L</state_ps>. It takes the same inputs, gives the same kind of result and throws the same errors. The inputs and the results are rounded to single precision.

=head2 saturated_liquid

Tells you the state of liquid water at its boiling point, when you know the temperature. You need it for the liquid side of a boiling or condensing process.

Call form: C<< Math::RiceMath::Steam::saturated_liquid($t) >>. The twin C<< saturated_liquid_f32($t) >> uses single precision.

Inputs, domains and limits:

Input C<< $t >>: Temperature, in K (number). Limits: 273.15 to 623.15.

Return value: a state hash reference of the liquid on the saturation line.

Errors: C<< InvalidInput >> if C<< $t >> is NaN, infinite or not more than 0: pass a finite number above 0. C<< OutOfRange >> if C<< $t >> is outside 273.15 to 623.15: pass a value in range. C<< NoValue >> if a field is not finite.

Example:

    use Math::RiceMath::Steam qw(saturated_liquid);
    my $s = saturated_liquid(373.15);
    printf "p = %.6f MPa, h = %.6f kJ/kg\n", $s->{p}, $s->{h};

This prints:

    p = 0.101418 MPa, h = 419.099155 kJ/kg

Method: Finds the saturation pressure, then evaluates the liquid equation at that point.

=head2 saturated_liquid_f32

Single precision twin of L</saturated_liquid>. It takes the same inputs, gives the same kind of result and throws the same errors. The inputs and the results are rounded to single precision.

=head2 saturated_vapor

Tells you the state of steam at its boiling point, when you know the temperature. You need it for the steam side of a boiling or condensing process.

Call form: C<< Math::RiceMath::Steam::saturated_vapor($t) >>. The twin C<< saturated_vapor_f32($t) >> uses single precision.

Inputs, domains and limits:

Input C<< $t >>: Temperature, in K (number). Limits: 273.15 to 623.15.

Return value: a state hash reference of the steam on the saturation line.

Errors: C<< InvalidInput >> if C<< $t >> is NaN, infinite or not more than 0: pass a finite number above 0. C<< OutOfRange >> if C<< $t >> is outside 273.15 to 623.15: pass a value in range. C<< NoValue >> if a field is not finite.

Example:

    use Math::RiceMath::Steam qw(saturated_vapor);
    my $s = saturated_vapor(373.15);
    printf "p = %.6f MPa, h = %.6f kJ/kg\n", $s->{p}, $s->{h};

This prints:

    p = 0.101418 MPa, h = 2675.572029 kJ/kg

Method: Finds the saturation pressure, then evaluates the steam equation at that point.

=head2 saturated_vapor_f32

Single precision twin of L</saturated_vapor>. It takes the same inputs, gives the same kind of result and throws the same errors. The inputs and the results are rounded to single precision.

=head2 thermal_coefficients_pt

Tells you how liquid water or steam reacts to heat and pressure changes, when you know its pressure and temperature. It gives the expansion, the compressibility and the Joule-Thomson coefficient.

Call form: C<< Math::RiceMath::Steam::thermal_coefficients_pt($p, $t) >>. The twin C<< thermal_coefficients_pt_f32($p, $t) >> uses single precision.

Inputs, domains and limits:

Input C<< $p >>: Pressure, in MPa (number). Limits: as for `region_of`.

Input C<< $t >>: Temperature, in K (number). Limits: as for `region_of`; the point must be in region 1, 2 or 5.

Return value: an array reference C<< [alpha, kappa, mu] >>: thermal expansion (1/K), isothermal compressibility (1/MPa) and Joule-Thomson coefficient (K/MPa).

Errors: C<< InvalidInput >> for NaN, infinite or not more than 0. C<< OutOfRange >> if an input is outside its limits, or if the point is in region 3 (C<< p >> is named): the function does not work there. C<< NoValue >> if a value is not finite.

Example:

    use Math::RiceMath::Steam qw(thermal_coefficients_pt);
    my $c = thermal_coefficients_pt( 3, 300 );
    printf "alpha = %.6g 1/K, kappa = %.6g 1/MPa, mu = %.6g K/MPa\n", $c->[0], $c->[1], $c->[2];

This prints:

    alpha = 0.000277355 1/K, kappa = 0.000446382 1/MPa, mu = -0.220169 K/MPa

Method: Takes the derivatives of the Gibbs equation of the zone.

=head2 thermal_coefficients_pt_f32

Single precision twin of L</thermal_coefficients_pt>. It takes the same inputs, gives the same kind of result and throws the same errors. The inputs and the results are rounded to single precision.

=head2 quality_ph

Tells you how much of wet steam is vapor, when you know its pressure and enthalpy. The answer is a mass fraction from 0 to 1.

Call form: C<< Math::RiceMath::Steam::quality_ph($p, $h) >>. The twin C<< quality_ph_f32($p, $h) >> uses single precision.

Inputs, domains and limits:

Input C<< $p >>: Pressure, in MPa (number). Limits: from the saturation pressure at 273.15 K to the saturation pressure at 623.15 K.

Input C<< $h >>: Enthalpy, in kJ/kg (number). Limits: finite; between the saturated liquid and the saturated vapor at `$p`.

Return value: a number, the vapor mass fraction, with no unit.

Errors: C<< InvalidInput >> if C<< $p >> is not finite and above 0, or C<< $h >> is not finite. C<< OutOfRange >> if C<< $p >> is outside its limits, or C<< $h >> is not between the liquid and the vapor value: the water is not wet steam.

Example:

    use Math::RiceMath::Steam qw(quality_ph);
    printf "x = %.6f\n", quality_ph( 1, 1500 );

This prints:

    x = 0.366017

Method: Computes (h - h_liquid) / (h_vapor - h_liquid) from the saturated states at C<< $p >>.

=head2 quality_ph_f32

Single precision twin of L</quality_ph>. It takes the same inputs, gives the same kind of result and throws the same errors. The inputs and the results are rounded to single precision.

=head2 quality_ps

Tells you how much of wet steam is vapor, when you know its pressure and entropy. The answer is a mass fraction from 0 to 1.

Call form: C<< Math::RiceMath::Steam::quality_ps($p, $s) >>. The twin C<< quality_ps_f32($p, $s) >> uses single precision.

Inputs, domains and limits:

Input C<< $p >>: Pressure, in MPa (number). Limits: from the saturation pressure at 273.15 K to the saturation pressure at 623.15 K.

Input C<< $s >>: Entropy, in kJ/(kg K) (number). Limits: finite; between the saturated liquid and the saturated vapor at `$p`.

Return value: a number, the vapor mass fraction, with no unit.

Errors: C<< InvalidInput >> if C<< $p >> is not finite and above 0, or C<< $s >> is not finite. C<< OutOfRange >> if C<< $p >> is outside its limits, or C<< $s >> is not between the liquid and the vapor value: the water is not wet steam.

Example:

    use Math::RiceMath::Steam qw(quality_ps);
    printf "x = %.6f\n", quality_ps( 1, 4 );

This prints:

    x = 0.418655

Method: Computes (s - s_liquid) / (s_vapor - s_liquid) from the saturated states at C<< $p >>.

=head2 quality_ps_f32

Single precision twin of L</quality_ps>. It takes the same inputs, gives the same kind of result and throws the same errors. The inputs and the results are rounded to single precision.

=head2 wet_properties_px

Tells you the volume, energy, enthalpy and entropy of wet steam, when you know its pressure and vapor fraction.

Call form: C<< Math::RiceMath::Steam::wet_properties_px($p, $x) >>. The twin C<< wet_properties_px_f32($p, $x) >> uses single precision.

Inputs, domains and limits:

Input C<< $p >>: Pressure, in MPa (number). Limits: from the saturation pressure at 273.15 K to the saturation pressure at 623.15 K.

Input C<< $x >>: Vapor mass fraction, in none (number). Limits: 0 to 1.

Return value: an array reference C<< [v, u, h, s] >>: volume (m^3/kg), energy (kJ/kg), enthalpy (kJ/kg) and entropy (kJ/(kg K)).

Errors: C<< InvalidInput >> for NaN, infinite or not more than 0 in C<< $p >>, or a non-finite C<< $x >>. C<< OutOfRange >> if C<< $p >> is outside its limits or C<< $x >> is outside 0 to 1.

Example:

    use Math::RiceMath::Steam qw(wet_properties_px);
    my $w = wet_properties_px( 1, 0.5 );
    printf "v = %.6g m3/kg, h = %.6f kJ/kg\n", $w->[0], $w->[2];

This prints:

    v = 0.0977381 m3/kg, h = 1769.901191 kJ/kg

Method: Mixes the saturated liquid and vapor values: liquid + x x (vapor - liquid).

=head2 wet_properties_px_f32

Single precision twin of L</wet_properties_px>. It takes the same inputs, gives the same kind of result and throws the same errors. The inputs and the results are rounded to single precision.

=head2 surface_tension

Tells you how strongly the surface of liquid water pulls, when you know the temperature. You need it for drops, bubbles and sprays.

Call form: C<< Math::RiceMath::Steam::surface_tension($t) >>. The twin C<< surface_tension_f32($t) >> uses single precision.

Inputs, domains and limits:

Input C<< $t >>: Temperature, in K (number). Limits: 273.15 to 647.096.

Return value: a number, the surface tension in N/m. It is zero at 647.096 K.

Errors: C<< InvalidInput >> if C<< $t >> is NaN, infinite or not more than 0: pass a finite number above 0. C<< OutOfRange >> if C<< $t >> is outside its limits: pass a value in range.

Example:

    use Math::RiceMath::Steam qw(surface_tension);
    printf "sigma = %.6f N/m\n", surface_tension(300);

This prints:

    sigma = 0.071686 N/m

Method: Evaluates the IAPWS surface tension equation.

=head2 surface_tension_f32

Single precision twin of L</surface_tension>. It takes the same inputs, gives the same kind of result and throws the same errors. The inputs and the results are rounded to single precision.

=head2 viscosity

Tells you how thick the water or steam is, when you know its density and temperature. You need it to calculate how fast water flows in a pipe.

Call form: C<< Math::RiceMath::Steam::viscosity($rho, $t) >>. The twin C<< viscosity_f32($rho, $t) >> uses single precision.

Inputs, domains and limits:

Input C<< $rho >>: Density, in kg/m^3 (number). Limits: 0 or more.

Input C<< $t >>: Temperature, in K (number). Limits: 273.15 to 1173.15.

Return value: a number, the viscosity in Pa s (the industrial form of the IAPWS release).

Errors: C<< InvalidInput >> if C<< $rho >> is NaN, infinite or negative, or C<< $t >> is NaN, infinite or not more than 0. C<< OutOfRange >> if C<< $t >> is outside its limits. C<< NoValue >> if the result is not finite.

Example:

    use Math::RiceMath::Steam qw(viscosity);
    printf "mu = %.9f Pa s\n", viscosity( 1000, 300 );

This prints:

    mu = 0.000853131 Pa s

Method: Evaluates the IAPWS 2008 viscosity equation.

=head2 viscosity_f32

Single precision twin of L</viscosity>. It takes the same inputs, gives the same kind of result and throws the same errors. The inputs and the results are rounded to single precision.

=head2 thermal_conductivity_background

Tells you how well water or steam carries heat, when you know its density and temperature. You need it to size a heat exchanger. The value leaves out the extra effect near the critical point.

Call form: C<< Math::RiceMath::Steam::thermal_conductivity_background($rho, $t) >>. The twin C<< thermal_conductivity_background_f32($rho, $t) >> uses single precision.

Inputs, domains and limits:

Input C<< $rho >>: Density, in kg/m^3 (number). Limits: 0 or more.

Input C<< $t >>: Temperature, in K (number). Limits: 273.15 to 1173.15.

Return value: a number, the thermal conductivity in W/(m K).

Errors: C<< InvalidInput >> if C<< $rho >> is NaN, infinite or negative, or C<< $t >> is NaN, infinite or not more than 0. C<< OutOfRange >> if C<< $t >> is outside its limits. C<< NoValue >> if the result is not finite.

Example:

    use Math::RiceMath::Steam qw(thermal_conductivity_background);
    printf "k = %.6f W/(m K)\n", thermal_conductivity_background( 1000, 300 );

This prints:

    k = 0.613785 W/(m K)

Method: Evaluates the IAPWS conductivity equation without the critical enhancement.

=head2 thermal_conductivity_background_f32

Single precision twin of L</thermal_conductivity_background>. It takes the same inputs, gives the same kind of result and throws the same errors. The inputs and the results are rounded to single precision.

=head1 ERRORS

A failed call throws an object. The object class is derived from
L<Math::RiceMath::Steam::Error>. Catch the error with C<eval>. Save C<$@> at
once, then test it with C<isa>.

=over

=item C<Math::RiceMath::Steam::Error::InvalidInput>

An input is NaN, infinite or not more than 0.

=item C<Math::RiceMath::Steam::Error::OutOfRange>

An input is outside the limits of the function.

=item C<Math::RiceMath::Steam::Error::NoValue>

The result, or a field of the result, is not finite, or a search failed.

=item C<Math::RiceMath::Steam::Error::NullPointer>

The C library got a null pointer.

=item C<Math::RiceMath::Steam::Error::Panic>

The C library reported an internal failure.

=item C<Math::RiceMath::Steam::Error::UnknownError>

The C library gave an unknown status code.

=item C<Math::RiceMath::Steam::Error::LibraryNotFound>

The shared library is missing. The message names the configured path and the
default path. The library loads on the first calculation.

=back

An error object has these methods: C<message>, C<status>, C<kind>, C<kind_name>,
C<field>, C<reason>, C<position>, C<expected>, C<found>, C<index>,
C<expected_value> and C<found_value>. C<field> is the name of the argument that
failed. C<reason> is the rule that failed. C<position> counts from zero, or is
C<undef> when no argument is named. A number field is C<undef> when the C library
does not set it. The object stringifies to C<message>. C<LibraryNotFound> has a
message and no C detail fields.

A wrong number of arguments throws a Perl exception.

    my $ok    = eval { Math::RiceMath::Steam::state_pt( 0, 300 ); 1; };
    my $error = $@;
    if ( !$ok && ref $error && $error->isa('Math::RiceMath::Steam::Error::InvalidInput') ) {
        printf "Caught %s on %s\n", $error->kind_name, $error->field;
    }

=head1 NUMBER TYPES AND ACCURACY

All numbers are ordinary Perl numbers. The unsuffixed functions use double
precision. A function with the suffix C<_f32> rounds its inputs and its results
to single precision. The calculation inside uses double precision for both types.

A state is a hash reference with ten keys: C<p> (MPa), C<t> (K), C<rho> (kg/m^3),
C<v> (m^3/kg), C<u> and C<h> (kJ/kg), C<s>, C<cp> and C<cv> (kJ/(kg K)), and
C<w> (m/s). A coefficient array is C<[alpha, kappa, mu]>: thermal expansion
(1/K), isothermal compressibility (1/MPa) and Joule-Thomson coefficient (K/MPa).
A wet-property array is C<[v, u, h, s]>, in the units of a state.

The Perl result is the result of the C library, which is the result of the Rust
code. The C<_f32> functions keep the rounding of the C library. The tests compare
the Perl results, bit for bit, with the Rust results for many test points. The
test points do not cover every possible input.

=head1 SEE ALSO

L<Math::RiceMath::Steam::Error>, L<Math::RiceMath::Steam::FFI>, L<Math::RiceMath>,
L<https://github.com/ricemath/ricemath-steam/blob/HEAD/docs/perl.md>,
L<https://ricemath.com/>

=head1 SUPPORT

Report a problem or ask a question on
L<https://github.com/ricemath/ricemath-steam/issues>. The documentation is also at
L<https://metacpan.org/pod/Math::RiceMath::Steam>.

=head1 AUTHOR

Kevin J. Rice <info@ricemath.com>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Kevin J. Rice. See L<https://justanyone.com>.

This library is licensed under MIT OR Apache-2.0.

=cut
