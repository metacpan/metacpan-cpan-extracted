package Math::RiceMath::FluidTwophase;
use strict;
use warnings;
use Exporter 'import';
use Math::RiceMath::FluidTwophase::FFI;
our $VERSION = 'v0.1.2';
our @EXPORT_OK;
my $ffi       = Math::RiceMath::FluidTwophase::FFI::load();
my @functions = map { [ split /\s+/x ] } split /\n/x, <<'FUNCTIONS';
slip_void_fraction rm_fluidtwophase_slip_void_fraction x phases slip
homogeneous_void_fraction rm_fluidtwophase_homogeneous_void_fraction x phases
homogeneous_density rm_fluidtwophase_homogeneous_density x phases
mcadams_viscosity rm_fluidtwophase_mcadams_viscosity x phases
lockhart_martinelli_xtt rm_fluidtwophase_lockhart_martinelli_xtt x phases
martinelli_parameter rm_fluidtwophase_martinelli_parameter dp_liquid dp_gas
chisholm_liquid_multiplier rm_fluidtwophase_chisholm_liquid_multiplier martinelli c
chisholm_gas_multiplier rm_fluidtwophase_chisholm_gas_multiplier martinelli c
lockhart_martinelli_gradient rm_fluidtwophase_lockhart_martinelli_gradient dp_liquid dp_gas c
chisholm_b_coefficient rm_fluidtwophase_chisholm_b_coefficient gamma mass_flux
chisholm_b_multiplier rm_fluidtwophase_chisholm_b_multiplier x dp_liquid_only dp_gas_only mass_flux
chisholm_b_gradient rm_fluidtwophase_chisholm_b_gradient x dp_liquid_only dp_gas_only mass_flux
drift_flux_quality rm_fluidtwophase_drift_flux_quality alpha phases mass_flux c0 drift_velocity
total_superficial_velocity rm_fluidtwophase_total_superficial_velocity x phases mass_flux
superficial_gas_velocity rm_fluidtwophase_superficial_gas_velocity x phases mass_flux
superficial_liquid_velocity rm_fluidtwophase_superficial_liquid_velocity x phases mass_flux
equilibrium_quality rm_fluidtwophase_equilibrium_quality enthalpy h_liquid h_gas
slip_quality rm_fluidtwophase_slip_quality alpha phases slip
slip_ratio rm_fluidtwophase_slip_ratio x alpha phases
friedel_multiplier rm_fluidtwophase_friedel_multiplier x phases sigma mass_flux diameter f_liquid_only f_gas_only g
two_phase_froude_number rm_fluidtwophase_two_phase_froude_number mass_flux density diameter g
two_phase_weber_number rm_fluidtwophase_two_phase_weber_number mass_flux density diameter sigma
friction_gradient rm_fluidtwophase_friction_gradient darcy_f mass_flux diameter density
muller_steinhagen_heck_gradient rm_fluidtwophase_muller_steinhagen_heck_gradient x dp_liquid_only dp_gas_only
gronnerud_multiplier rm_fluidtwophase_gronnerud_multiplier x phases mass_flux diameter g
gronnerud_gradient rm_fluidtwophase_gronnerud_gradient x phases dp_liquid_only mass_flux diameter g
void_weighted_density rm_fluidtwophase_void_weighted_density alpha phases
momentum_density rm_fluidtwophase_momentum_density x alpha phases
acceleration_pressure_change rm_fluidtwophase_acceleration_pressure_change mass_flux x_in alpha_in phases_in x_out alpha_out phases_out
homogeneous_acceleration_pressure_change rm_fluidtwophase_homogeneous_acceleration_pressure_change mass_flux x_in phases_in x_out phases_out
hydrostatic_gradient rm_fluidtwophase_hydrostatic_gradient alpha phases g sin_angle
gas_velocity rm_fluidtwophase_gas_velocity x alpha phases mass_flux
liquid_velocity rm_fluidtwophase_liquid_velocity x alpha phases mass_flux
drift_flux_void_fraction rm_fluidtwophase_drift_flux_void_fraction x phases mass_flux c0 drift_velocity
rouhani_axelsson_void_fraction rm_fluidtwophase_rouhani_axelsson_void_fraction x phases sigma mass_flux g
gregory_scott_void_fraction rm_fluidtwophase_gregory_scott_void_fraction x phases
nicklin_wilkes_davidson_void_fraction rm_fluidtwophase_nicklin_wilkes_davidson_void_fraction x phases mass_flux diameter g
dix_void_fraction rm_fluidtwophase_dix_void_fraction x phases sigma mass_flux g
rouhani_axelsson_2_void_fraction rm_fluidtwophase_rouhani_axelsson_2_void_fraction x phases sigma mass_flux diameter g
zivi_void_fraction rm_fluidtwophase_zivi_void_fraction x phases
chisholm_void_fraction rm_fluidtwophase_chisholm_void_fraction x phases
smith_void_fraction rm_fluidtwophase_smith_void_fraction x phases
armand_void_fraction rm_fluidtwophase_armand_void_fraction x phases
lockhart_martinelli_void_fraction rm_fluidtwophase_lockhart_martinelli_void_fraction x phases
fauske_void_fraction rm_fluidtwophase_fauske_void_fraction x phases
huq_loth_void_fraction rm_fluidtwophase_huq_loth_void_fraction x phases
baroczy_void_fraction rm_fluidtwophase_baroczy_void_fraction x phases
FUNCTIONS

for my $row (@functions) {
    my ( $name, $c_name, @arguments ) = @{$row};
    for my $small ( 0, 1 ) {
        my $suffix = $small ? '_f32' : q{};
        Math::RiceMath::FluidTwophase::FFI::attach(
            $ffi,
            $name . $suffix,
            $c_name . $suffix,
            \@arguments, $small
        );
        push @EXPORT_OK, $name . $suffix;
    }
}
1;
__END__
=encoding utf8

=head1 NAME

Math::RiceMath::FluidTwophase - Gas-liquid flow, void fractions, velocities and pressure changes in pipes

=head1 VERSION

Version v0.1.2.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::FluidTwophase qw(homogeneous_void_fraction homogeneous_density);
    my $phases = { rho_liquid => 1000, rho_gas => 1,
        mu_liquid => 0.001, mu_gas => 0.000018 };
    printf "void fraction: %.6f\n", homogeneous_void_fraction(0.01, $phases);
    printf "density: %.6f\n", homogeneous_density(0.01, $phases);

=head1 DESCRIPTION

This module calculates gas-liquid flow in pipes. It provides void fractions, mixture properties, phase velocities, friction gradients and pressure changes. It calls the verified Rust core through the C shared library C<ricemath-fluid-twophase-capi> with L<FFI::Platypus>. Get prebuilt libraries from L<https://github.com/ricemath/ricemath-fluid-twophase/releases>. Set C<RICEMATH_FLUIDTWOPHASE_LIB> to the shared library path.

=head1 INSTALLATION

Use Perl 5.20 or later with double-precision numbers. Install FFI::Platypus 2.00 or later. Get the prebuilt C shared library for your platform from L<https://github.com/ricemath/ricemath-fluid-twophase/releases>. Unpack the archive. Set C<RICEMATH_FLUIDTWOPHASE_LIB> to its absolute library path. Then run:

    cpanm Math::RiceMath::FluidTwophase

The CPAN distribution does not contain the C library. Linux uses C<libricemath_fluid_twophase_capi.so>. macOS uses C<libricemath_fluid_twophase_capi.dylib>. Windows uses C<ricemath_fluid_twophase_capi.dll> or C<libricemath_fluid_twophase_capi.dll>. The legacy variable C<RICEMATH_FLUID_TWOPHASE_LIB> is also accepted. With no override, the loader searches Alien::RiceMath, installed share directories, FFI::CheckLib, system paths and the checkout's C<target/release> directory.

=head1 EXPORTS

Nothing is exported by default. Import names from C<@EXPORT_OK> with an explicit list:

    use Math::RiceMath::FluidTwophase qw(homogeneous_density homogeneous_density_f32);

=head1 FUNCTIONS

Use one consistent unit system. The examples use SI units. All scalar inputs must be finite Perl numbers. C<x> is the gas mass fraction. C<alpha> is the gas area fraction. Both are unitless. The individual domains below apply to both precisions. No published correlation range is checked. A value outside that range is an extrapolation. Each C<phases>, C<phases_in> or C<phases_out> argument is a hash reference. It has C<rho_liquid> and C<rho_gas> in kg/m³, and C<mu_liquid> and C<mu_gas> in Pa s. All four values must be finite and more than zero. The gas density must be less than the liquid density. The gas viscosity must not exceed the liquid viscosity. Each example uses the C<$phases> hash from L</SYNOPSIS>. Import the function named in the example, or use its full package name. Input gradients C<dp_liquid> and C<dp_gas> use each phase's own mass flux. Gradients C<dp_liquid_only> and C<dp_gas_only> use the total mass flux. C<mass_flux> is in kg/(m² s). Diameters are in m. Surface tension is in N/m. Gravity is in m/s². The Chisholm values 20, 12, 10 and 5 correspond to TT, VT, TV and VV. The first letter is the liquid regime. T means turbulent. V means viscous. Pass the numeric value; these constant names are not Perl exports.

=head2 slip_void_fraction

Tells you how much of the pipe cross-section the gas fills, when you know the quality and how much faster the gas moves than the liquid. Use it when you have a measured or chosen slip ratio. B<Call:> C<slip_void_fraction(x, phases, slip)>. B<Inputs:> C<x>: the quality (none). From 0 to 1, both included. C<phases> uses the phase rules above. C<slip>: the slip ratio (none). More than 0. B<Result:> A Perl number. The void fraction, no unit, from 0 to 1. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>, with the name of the first bad input). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", slip_void_fraction(0.1, $phases, 2);>.

=head2 slip_void_fraction_f32

Single-precision form of L</slip_void_fraction>. B<Call:> C<slip_void_fraction_f32(x, phases, slip)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", slip_void_fraction_f32(0.1, $phases, 2);>.

=head2 homogeneous_void_fraction

Tells you how much of the pipe cross-section the gas fills, when gas and liquid move at the same speed. Use it for a first estimate, or for a well mixed flow. B<Call:> C<homogeneous_void_fraction(x, phases)>. B<Inputs:> C<x>: the quality (none). From 0 to 1, both included. C<phases> uses the phase rules above. B<Result:> A Perl number. The void fraction, no unit, from 0 to 1. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", homogeneous_void_fraction(0.1, $phases);>.

=head2 homogeneous_void_fraction_f32

Single-precision form of L</homogeneous_void_fraction>. B<Call:> C<homogeneous_void_fraction_f32(x, phases)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", homogeneous_void_fraction_f32(0.1, $phases);>.

=head2 homogeneous_density

Tells you the density of the gas-liquid mixture, when gas and liquid move at the same speed. Use it when you need the weight of the mixture in the pipe. B<Call:> C<homogeneous_density(x, phases)>. B<Inputs:> C<x>: the quality (none). From 0 to 1, both included. C<phases> uses the phase rules above. B<Result:> A Perl number. The mixture density, in the density unit of C<phases> (for example kg/m³). B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", homogeneous_density(0.1, $phases);>.

=head2 homogeneous_density_f32

Single-precision form of L</homogeneous_density>. B<Call:> C<homogeneous_density_f32(x, phases)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", homogeneous_density_f32(0.1, $phases);>.

=head2 mcadams_viscosity

Tells you the viscosity of the gas-liquid mixture, when you treat it as one fluid. Use it when you need one viscosity for the whole flow. B<Call:> C<mcadams_viscosity(x, phases)>. B<Inputs:> C<x>: the quality (none). From 0 to 1, both included. C<phases> uses the phase rules above. B<Result:> A Perl number. The mixture viscosity, in the viscosity unit of C<phases> (for example Pa s). B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", mcadams_viscosity(0.1, $phases);>.

=head2 mcadams_viscosity_f32

Single-precision form of L</mcadams_viscosity>. B<Call:> C<mcadams_viscosity_f32(x, phases)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", mcadams_viscosity_f32(0.1, $phases);>.

=head2 lockhart_martinelli_xtt

Tells you how much the liquid dominates the flow, as one number. A small number means mostly gas. A large number means mostly liquid. Use it with the Lockhart-Martinelli methods, when both phases flow fast and in a rough, swirling way (turbulent). B<Call:> C<lockhart_martinelli_xtt(x, phases)>. B<Inputs:> C<x>: the quality (none). More than 0 and not more than 1. C<phases> uses the phase rules above. B<Result:> A Perl number. The Lockhart-Martinelli parameter C<Xtt>, no unit. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The quality is 0, or the result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", lockhart_martinelli_xtt(0.1, $phases);>.

=head2 lockhart_martinelli_xtt_f32

Single-precision form of L</lockhart_martinelli_xtt>. B<Call:> C<lockhart_martinelli_xtt_f32(x, phases)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", lockhart_martinelli_xtt_f32(0.1, $phases);>.

=head2 martinelli_parameter

Tells you how much the liquid dominates the pressure loss. Use it when you have the pressure loss of each phase alone. B<Call:> C<martinelli_parameter(dp_liquid, dp_gas)>. B<Inputs:> C<dp_liquid>: the friction pressure gradient of the liquid alone (Pa/m). 0 or more. C<dp_gas>: the friction pressure gradient of the gas alone (the same unit). More than 0. B<Result:> A Perl number. The Martinelli parameter, no unit. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", martinelli_parameter(100, 200);>.

=head2 martinelli_parameter_f32

Single-precision form of L</martinelli_parameter>. B<Call:> C<martinelli_parameter_f32(dp_liquid, dp_gas)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", martinelli_parameter_f32(100, 200);>.

=head2 chisholm_liquid_multiplier

Tells you how many times the two-phase pressure loss is bigger than the loss of the liquid alone. Use it with the Martinelli parameter. B<Call:> C<chisholm_liquid_multiplier(martinelli, c)>. B<Inputs:> C<martinelli>: the Martinelli parameter (none). More than 0. C<c>: the Chisholm constant (none). 0 or more. B<Result:> A Perl number. The liquid multiplier, no unit. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", chisholm_liquid_multiplier(1.5, 20);>.

=head2 chisholm_liquid_multiplier_f32

Single-precision form of L</chisholm_liquid_multiplier>. B<Call:> C<chisholm_liquid_multiplier_f32(martinelli, c)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", chisholm_liquid_multiplier_f32(1.5, 20);>.

=head2 chisholm_gas_multiplier

Tells you how many times the two-phase pressure loss is bigger than the loss of the gas alone. Use it with the Martinelli parameter. B<Call:> C<chisholm_gas_multiplier(martinelli, c)>. B<Inputs:> C<martinelli>: the Martinelli parameter (none). 0 or more. C<c>: the Chisholm constant (none). 0 or more. B<Result:> A Perl number. The gas multiplier, no unit. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", chisholm_gas_multiplier(1.5, 20);>.

=head2 chisholm_gas_multiplier_f32

Single-precision form of L</chisholm_gas_multiplier>. B<Call:> C<chisholm_gas_multiplier_f32(martinelli, c)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", chisholm_gas_multiplier_f32(1.5, 20);>.

=head2 lockhart_martinelli_gradient

Tells you the pressure loss for each metre of pipe for the gas-liquid flow, when you know the loss of each phase alone. Use it for a first design estimate. B<Call:> C<lockhart_martinelli_gradient(dp_liquid, dp_gas, c)>. B<Inputs:> C<dp_liquid>: the friction pressure gradient of the liquid alone (Pa/m). 0 or more. C<dp_gas>: the friction pressure gradient of the gas alone (the same unit). 0 or more. C<c>: the Chisholm constant (none). 0 or more. B<Result:> A Perl number. The two-phase friction pressure gradient, in the unit of the inputs. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", lockhart_martinelli_gradient(100, 200, 20);>.

=head2 lockhart_martinelli_gradient_f32

Single-precision form of L</lockhart_martinelli_gradient>. B<Call:> C<lockhart_martinelli_gradient_f32(dp_liquid, dp_gas, c)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", lockhart_martinelli_gradient_f32(100, 200, 20);>.

=head2 chisholm_b_coefficient

Tells you the B coefficient that the Chisholm B method needs. It depends on the ratio of the two phase-alone losses and on the mass flux. Use it only when you want to see this number. B<Call:> C<chisholm_b_coefficient(gamma, mass_flux)>. B<Inputs:> C<gamma>: the square root of the gas-only gradient divided by the square root of the liquid-only gradient (none). More than 0. C<mass_flux>: the total mass flow for each unit of pipe cross-section (kg/(m² s)). More than 0. B<Result:> A Perl number. The coefficient B, no unit. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", chisholm_b_coefficient(5, 100);>.

=head2 chisholm_b_coefficient_f32

Single-precision form of L</chisholm_b_coefficient>. B<Call:> C<chisholm_b_coefficient_f32(gamma, mass_flux)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", chisholm_b_coefficient_f32(5, 100);>.

=head2 chisholm_b_multiplier

Tells you how many times the two-phase pressure loss is bigger than the loss of the liquid alone, with the Chisholm B method. Use it for a design estimate. B<Call:> C<chisholm_b_multiplier(x, dp_liquid_only, dp_gas_only, mass_flux)>. B<Inputs:> C<x>: the quality (none). From 0 to 1, both included. C<dp_liquid_only>: the friction pressure gradient when all the flow is liquid (Pa/m). More than 0. C<dp_gas_only>: the friction pressure gradient when all the flow is gas (the same unit). More than 0. C<mass_flux>: the total mass flow for each unit of pipe cross-section (kg/(m² s)). More than 0. B<Result:> A Perl number. The multiplier, no unit. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", chisholm_b_multiplier(0.1, 100, 200, 100);>.

=head2 chisholm_b_multiplier_f32

Single-precision form of L</chisholm_b_multiplier>. B<Call:> C<chisholm_b_multiplier_f32(x, dp_liquid_only, dp_gas_only, mass_flux)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", chisholm_b_multiplier_f32(0.1, 100, 200, 100);>.

=head2 chisholm_b_gradient

Tells you the pressure loss for each metre of pipe for the gas-liquid flow, with the Chisholm B method. Use it for a design estimate. B<Call:> C<chisholm_b_gradient(x, dp_liquid_only, dp_gas_only, mass_flux)>. B<Inputs:> C<x>: the quality (none). From 0 to 1, both included. C<dp_liquid_only>: the friction pressure gradient when all the flow is liquid (Pa/m). More than 0. C<dp_gas_only>: the friction pressure gradient when all the flow is gas (the same unit). More than 0. C<mass_flux>: the total mass flow for each unit of pipe cross-section (kg/(m² s)). More than 0. B<Result:> A Perl number. The two-phase friction pressure gradient, in the unit of the inputs. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", chisholm_b_gradient(0.1, 100, 200, 100);>.

=head2 chisholm_b_gradient_f32

Single-precision form of L</chisholm_b_gradient>. B<Call:> C<chisholm_b_gradient_f32(x, dp_liquid_only, dp_gas_only, mass_flux)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", chisholm_b_gradient_f32(0.1, 100, 200, 100);>.

=head2 drift_flux_quality

Tells you the quality that gives a void fraction that you know, in the drift-flux model. It is the reverse of C<drift_flux_void_fraction>. Use it when you measured the void fraction. B<Call:> C<drift_flux_quality(alpha, phases, mass_flux, c0, drift_velocity)>. B<Inputs:> C<alpha>: the void fraction (none). From 0 to 1, both included. C<phases> uses the phase rules above. C<mass_flux>: the total mass flow for each unit of pipe cross-section (kg/(m² s)). More than 0. C<c0>: the distribution parameter (none). 1 or more. C<drift_velocity>: the speed at which the gas rises through the liquid (m/s). 0 or more. B<Result:> A Perl number. The quality, no unit, from 0 to 1. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). No quality gives that void fraction, or the quality would be more than 1 (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", drift_flux_quality(0.5, $phases, 100, 1.2, 0.2);>.

=head2 drift_flux_quality_f32

Single-precision form of L</drift_flux_quality>. B<Call:> C<drift_flux_quality_f32(alpha, phases, mass_flux, c0, drift_velocity)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", drift_flux_quality_f32(0.5, $phases, 100, 1.2, 0.2);>.

=head2 total_superficial_velocity

Tells you the speed that the whole flow would have in the pipe. It is the gas part and the liquid part added. Use it for a flow map or a drift-flux model. B<Call:> C<total_superficial_velocity(x, phases, mass_flux)>. B<Inputs:> C<x>: the quality (none). From 0 to 1, both included. C<phases> uses the phase rules above. C<mass_flux>: the total mass flow for each unit of pipe cross-section (kg/(m² s)). 0 or more. B<Result:> A Perl number. The total superficial velocity, in m/s. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", total_superficial_velocity(0.1, $phases, 100);>.

=head2 total_superficial_velocity_f32

Single-precision form of L</total_superficial_velocity>. B<Call:> C<total_superficial_velocity_f32(x, phases, mass_flux)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", total_superficial_velocity_f32(0.1, $phases, 100);>.

=head2 superficial_gas_velocity

Tells you how fast the gas would move if it filled the whole pipe cross-section alone. Use it to place a flow on a flow map. B<Call:> C<superficial_gas_velocity(x, phases, mass_flux)>. B<Inputs:> C<x>: the quality (none). From 0 to 1, both included. C<phases> uses the phase rules above. C<mass_flux>: the total mass flow for each unit of pipe cross-section (kg/(m² s)). 0 or more. B<Result:> A Perl number. The superficial gas velocity, in m/s. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", superficial_gas_velocity(0.1, $phases, 100);>.

=head2 superficial_gas_velocity_f32

Single-precision form of L</superficial_gas_velocity>. B<Call:> C<superficial_gas_velocity_f32(x, phases, mass_flux)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", superficial_gas_velocity_f32(0.1, $phases, 100);>.

=head2 superficial_liquid_velocity

Tells you how fast the liquid would move if it filled the whole pipe cross-section alone. Use it to place a flow on a flow map. B<Call:> C<superficial_liquid_velocity(x, phases, mass_flux)>. B<Inputs:> C<x>: the quality (none). From 0 to 1, both included. C<phases> uses the phase rules above. C<mass_flux>: the total mass flow for each unit of pipe cross-section (kg/(m² s)). 0 or more. B<Result:> A Perl number. The superficial liquid velocity, in m/s. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", superficial_liquid_velocity(0.1, $phases, 100);>.

=head2 superficial_liquid_velocity_f32

Single-precision form of L</superficial_liquid_velocity>. B<Call:> C<superficial_liquid_velocity_f32(x, phases, mass_flux)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", superficial_liquid_velocity_f32(0.1, $phases, 100);>.

=head2 equilibrium_quality

Tells you the quality from the heat content of the fluid. Use it for a boiling flow, when you know the enthalpy of the mixture and of each phase. B<Call:> C<equilibrium_quality(enthalpy, h_liquid, h_gas)>. B<Inputs:> C<enthalpy>: the enthalpy of the mixture (J/kg). Any finite number. C<h_liquid>: the enthalpy of the liquid (J/kg). Any finite number. C<h_gas>: the enthalpy of the gas (J/kg). It must be more than C<h_liquid>. B<Result:> A Perl number. The quality, no unit. It is not limited to the range 0 to 1. B<Errors:> An input is not finite (C<InvalidInput>). C<h_gas> is not more than C<h_liquid>, or the result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", equilibrium_quality(1500000.0, 1000000.0, 2500000.0);>.

=head2 equilibrium_quality_f32

Single-precision form of L</equilibrium_quality>. B<Call:> C<equilibrium_quality_f32(enthalpy, h_liquid, h_gas)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", equilibrium_quality_f32(1500000.0, 1000000.0, 2500000.0);>.

=head2 slip_quality

Tells you the quality from the void fraction and the slip ratio. It is the reverse of C<slip_void_fraction>. Use it when you measured the void fraction. B<Call:> C<slip_quality(alpha, phases, slip)>. B<Inputs:> C<alpha>: the void fraction (none). From 0 to 1, both included. C<phases> uses the phase rules above. C<slip>: the slip ratio (none). More than 0. B<Result:> A Perl number. The quality, no unit, from 0 to 1. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", slip_quality(0.5, $phases, 2);>.

=head2 slip_quality_f32

Single-precision form of L</slip_quality>. B<Call:> C<slip_quality_f32(alpha, phases, slip)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", slip_quality_f32(0.5, $phases, 2);>.

=head2 slip_ratio

Tells you how much faster the gas moves than the liquid, when you know the quality and the void fraction. Use it to check a void fraction that you measured. B<Call:> C<slip_ratio(x, alpha, phases)>. B<Inputs:> C<x>: the quality (none). More than 0 and less than 1. C<alpha>: the void fraction (none). More than 0 and less than 1. C<phases> uses the phase rules above. B<Result:> A Perl number. The slip ratio, no unit. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", slip_ratio(0.1, 0.5, $phases);>.

=head2 slip_ratio_f32

Single-precision form of L</slip_ratio>. B<Call:> C<slip_ratio_f32(x, alpha, phases)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", slip_ratio_f32(0.1, 0.5, $phases);>.

=head2 friedel_multiplier

Tells you how many times the two-phase pressure loss is bigger than the loss of the whole flow as liquid. Use it when you know the friction factors of the two single-phase flows. B<Call:> C<friedel_multiplier(x, phases, sigma, mass_flux, diameter, f_liquid_only, f_gas_only, g)>. B<Inputs:> C<x>: the quality (none). From 0 to 1, both included. C<phases> uses the phase rules above. C<sigma>: the surface tension of the liquid (N/m). More than 0. C<mass_flux>: the total mass flow for each unit of pipe cross-section (kg/(m² s)). More than 0. C<diameter>: the inside diameter of the pipe (m). More than 0. C<f_liquid_only>: the friction factor when all the flow is liquid (none). More than 0. C<f_gas_only>: the friction factor when all the flow is gas (none). More than 0. Use the same type of factor (Darcy or Fanning) as for the liquid. C<g>: the acceleration of gravity (m/s²). More than 0. B<Result:> A Perl number. The multiplier, no unit. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", friedel_multiplier(0.1, $phases, 0.07, 100, 0.05, 0.02, 0.03, 9.81);>.

=head2 friedel_multiplier_f32

Single-precision form of L</friedel_multiplier>. B<Call:> C<friedel_multiplier_f32(x, phases, sigma, mass_flux, diameter, f_liquid_only, f_gas_only, g)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", friedel_multiplier_f32(0.1, $phases, 0.07, 100, 0.05, 0.02, 0.03, 9.81);>.

=head2 two_phase_froude_number

Tells you how strong the push of the flow is compared to gravity, for the mixture. Use it when a correlation asks for a Froude number. B<Call:> C<two_phase_froude_number(mass_flux, density, diameter, g)>. B<Inputs:> C<mass_flux>: the total mass flow for each unit of pipe cross-section (kg/(m² s)). 0 or more. C<density>: the density of the mixture (kg/m³). More than 0. C<diameter>: the inside diameter of the pipe (m). More than 0. C<g>: the acceleration of gravity (m/s²). More than 0. B<Result:> A Perl number. The Froude number, no unit. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", two_phase_froude_number(100, 500, 0.05, 9.81);>.

=head2 two_phase_froude_number_f32

Single-precision form of L</two_phase_froude_number>. B<Call:> C<two_phase_froude_number_f32(mass_flux, density, diameter, g)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", two_phase_froude_number_f32(100, 500, 0.05, 9.81);>.

=head2 two_phase_weber_number

Tells you how strong the push of the flow is compared to surface tension, for the mixture. Use it when a correlation asks for a Weber number. B<Call:> C<two_phase_weber_number(mass_flux, density, diameter, sigma)>. B<Inputs:> C<mass_flux>: the total mass flow for each unit of pipe cross-section (kg/(m² s)). 0 or more. C<density>: the density of the mixture (kg/m³). More than 0. C<diameter>: the inside diameter of the pipe (m). More than 0. C<sigma>: the surface tension of the liquid (N/m). More than 0. B<Result:> A Perl number. The Weber number, no unit. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", two_phase_weber_number(100, 500, 0.05, 0.07);>.

=head2 two_phase_weber_number_f32

Single-precision form of L</two_phase_weber_number>. B<Call:> C<two_phase_weber_number_f32(mass_flux, density, diameter, sigma)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", two_phase_weber_number_f32(100, 500, 0.05, 0.07);>.

=head2 friction_gradient

Tells you the pressure loss for each metre of pipe for one fluid. Use it to get the liquid-only and gas-only values that the two-phase methods need. B<Call:> C<friction_gradient(darcy_f, mass_flux, diameter, density)>. B<Inputs:> C<darcy_f>: the Darcy friction factor (none). More than 0. C<mass_flux>: the mass flow for each unit of pipe cross-section (kg/(m² s)). 0 or more. C<diameter>: the inside diameter of the pipe (m). More than 0. C<density>: the density of the fluid (kg/m³). More than 0. B<Result:> A Perl number. The friction pressure gradient, in Pa/m. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", friction_gradient(0.02, 100, 0.05, 500);>.

=head2 friction_gradient_f32

Single-precision form of L</friction_gradient>. B<Call:> C<friction_gradient_f32(darcy_f, mass_flux, diameter, density)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", friction_gradient_f32(0.02, 100, 0.05, 500);>.

=head2 muller_steinhagen_heck_gradient

Tells you the pressure loss for each metre of pipe for the gas-liquid flow, from the loss of each phase alone and the quality. Use it for a quick estimate over the whole range of the quality. B<Call:> C<muller_steinhagen_heck_gradient(x, dp_liquid_only, dp_gas_only)>. B<Inputs:> C<x>: the quality (none). From 0 to 1, both included. C<dp_liquid_only>: the friction pressure gradient when all the flow is liquid (Pa/m). 0 or more. C<dp_gas_only>: the friction pressure gradient when all the flow is gas (the same unit). 0 or more. B<Result:> A Perl number. The two-phase friction pressure gradient, in the unit of the inputs. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", muller_steinhagen_heck_gradient(0.1, 100, 200);>.

=head2 muller_steinhagen_heck_gradient_f32

Single-precision form of L</muller_steinhagen_heck_gradient>. B<Call:> C<muller_steinhagen_heck_gradient_f32(x, dp_liquid_only, dp_gas_only)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", muller_steinhagen_heck_gradient_f32(0.1, 100, 200);>.

=head2 gronnerud_multiplier

Tells you how many times the two-phase pressure loss is bigger than the loss of the whole flow as liquid. Use it for refrigerant in a pipe. B<Call:> C<gronnerud_multiplier(x, phases, mass_flux, diameter, g)>. B<Inputs:> C<x>: the quality (none). From 0 to 1, both included. C<phases> uses the phase rules above. C<mass_flux>: the total mass flow for each unit of pipe cross-section (kg/(m² s)). More than 0. C<diameter>: the inside diameter of the pipe (m). More than 0. C<g>: the acceleration of gravity (m/s²). More than 0. B<Result:> A Perl number. The multiplier, no unit. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", gronnerud_multiplier(0.1, $phases, 100, 0.05, 9.81);>.

=head2 gronnerud_multiplier_f32

Single-precision form of L</gronnerud_multiplier>. B<Call:> C<gronnerud_multiplier_f32(x, phases, mass_flux, diameter, g)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", gronnerud_multiplier_f32(0.1, $phases, 100, 0.05, 9.81);>.

=head2 gronnerud_gradient

Tells you the pressure loss for each metre of pipe for the gas-liquid flow, with the Gronnerud method. Use it for refrigerant when you know the liquid-only loss. B<Call:> C<gronnerud_gradient(x, phases, dp_liquid_only, mass_flux, diameter, g)>. B<Inputs:> C<x>: the quality (none). From 0 to 1, both included. C<phases> uses the phase rules above. C<dp_liquid_only>: the friction pressure gradient when all the flow is liquid (Pa/m). 0 or more. C<mass_flux>: the total mass flow for each unit of pipe cross-section (kg/(m² s)). More than 0. C<diameter>: the inside diameter of the pipe (m). More than 0. C<g>: the acceleration of gravity (m/s²). More than 0. B<Result:> A Perl number. The two-phase friction pressure gradient, in the unit of C<dp_liquid_only>. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", gronnerud_gradient(0.1, $phases, 100, 100, 0.05, 9.81);>.

=head2 gronnerud_gradient_f32

Single-precision form of L</gronnerud_gradient>. B<Call:> C<gronnerud_gradient_f32(x, phases, dp_liquid_only, mass_flux, diameter, g)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", gronnerud_gradient_f32(0.1, $phases, 100, 100, 0.05, 9.81);>.

=head2 void_weighted_density

Tells you the average density of the gas-liquid mixture in a piece of pipe. Use it to find the weight of the contents. B<Call:> C<void_weighted_density(alpha, phases)>. B<Inputs:> C<alpha>: the void fraction (none). From 0 to 1, both included. C<phases> uses the phase rules above. B<Result:> A Perl number. The density, in the density unit of C<phases>. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", void_weighted_density(0.5, $phases);>.

=head2 void_weighted_density_f32

Single-precision form of L</void_weighted_density>. B<Call:> C<void_weighted_density_f32(alpha, phases)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", void_weighted_density_f32(0.5, $phases);>.

=head2 momentum_density

Tells you the density that gives the right momentum (the push) of the flow. Use it for the pressure change that comes from a change of speed. B<Call:> C<momentum_density(x, alpha, phases)>. B<Inputs:> C<x>: the quality (none). From 0 to 1, both included. C<alpha>: the void fraction (none). More than 0 and less than 1. C<phases> uses the phase rules above. B<Result:> A Perl number. The density, in the density unit of C<phases>. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", momentum_density(0.1, 0.5, $phases);>.

=head2 momentum_density_f32

Single-precision form of L</momentum_density>. B<Call:> C<momentum_density_f32(x, alpha, phases)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", momentum_density_f32(0.1, 0.5, $phases);>.

=head2 acceleration_pressure_change

Tells you the pressure change that comes from the flow speeding up, for example when liquid boils along the pipe. Add it to the friction and gravity terms. B<Call:> C<acceleration_pressure_change(mass_flux, x_in, alpha_in, phases_in, x_out, alpha_out, phases_out)>. B<Inputs:> C<mass_flux>: the total mass flow for each unit of pipe cross-section (kg/(m² s)). More than 0. C<x_in>: the quality at the inlet (none). From 0 to 1, both included. C<alpha_in>: the void fraction at the inlet (none). More than 0 and less than 1. C<phases_in> uses the phase rules above. C<x_out>: the quality at the outlet (none). From 0 to 1, both included. C<alpha_out>: the void fraction at the outlet (none). More than 0 and less than 1. C<phases_out> uses the phase rules above. B<Result:> A Perl number. The pressure change, in Pa. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", acceleration_pressure_change(100, 0.1, 0.4, $phases, 0.3, 0.6, $phases);>.

=head2 acceleration_pressure_change_f32

Single-precision form of L</acceleration_pressure_change>. B<Call:> C<acceleration_pressure_change_f32(mass_flux, x_in, alpha_in, phases_in, x_out, alpha_out, phases_out)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", acceleration_pressure_change_f32(100, 0.1, 0.4, $phases, 0.3, 0.6, $phases);>.

=head2 homogeneous_acceleration_pressure_change

Tells you the pressure change that comes from the flow speeding up, when gas and liquid move at the same speed. Use it for a simple estimate. B<Call:> C<homogeneous_acceleration_pressure_change(mass_flux, x_in, phases_in, x_out, phases_out)>. B<Inputs:> C<mass_flux>: the total mass flow for each unit of pipe cross-section (kg/(m² s)). More than 0. C<x_in>: the quality at the inlet (none). From 0 to 1, both included. C<phases_in> uses the phase rules above. C<x_out>: the quality at the outlet (none). From 0 to 1, both included. C<phases_out> uses the phase rules above. B<Result:> A Perl number. The pressure change, in Pa. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", homogeneous_acceleration_pressure_change(100, 0.1, $phases, 0.3, $phases);>.

=head2 homogeneous_acceleration_pressure_change_f32

Single-precision form of L</homogeneous_acceleration_pressure_change>. B<Call:> C<homogeneous_acceleration_pressure_change_f32(mass_flux, x_in, phases_in, x_out, phases_out)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", homogeneous_acceleration_pressure_change_f32(100, 0.1, $phases, 0.3, $phases);>.

=head2 hydrostatic_gradient

Tells you the pressure change for each metre of pipe that comes from the weight of the fluid. Use it for a pipe that goes up or down. B<Call:> C<hydrostatic_gradient(alpha, phases, g, sin_angle)>. B<Inputs:> C<alpha>: the void fraction (none). From 0 to 1, both included. C<phases> uses the phase rules above. C<g>: the acceleration of gravity (m/s²). More than 0. C<sin_angle>: the sine of the angle of the pipe above horizontal (none). From -1 (straight down) to 1 (straight up). B<Result:> A Perl number. The pressure gradient, in Pa/m. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", hydrostatic_gradient(0.5, $phases, 9.81, 1);>.

=head2 hydrostatic_gradient_f32

Single-precision form of L</hydrostatic_gradient>. B<Call:> C<hydrostatic_gradient_f32(alpha, phases, g, sin_angle)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", hydrostatic_gradient_f32(0.5, $phases, 9.81, 1);>.

=head2 gas_velocity

Tells you how fast the gas really moves in the pipe. Use it when you know the void fraction. B<Call:> C<gas_velocity(x, alpha, phases, mass_flux)>. B<Inputs:> C<x>: the quality (none). From 0 to 1, both included. C<alpha>: the void fraction (none). More than 0 and less than 1. C<phases> uses the phase rules above. C<mass_flux>: the total mass flow for each unit of pipe cross-section (kg/(m² s)). 0 or more. B<Result:> A Perl number. The gas speed, in m/s. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", gas_velocity(0.1, 0.5, $phases, 100);>.

=head2 gas_velocity_f32

Single-precision form of L</gas_velocity>. B<Call:> C<gas_velocity_f32(x, alpha, phases, mass_flux)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", gas_velocity_f32(0.1, 0.5, $phases, 100);>.

=head2 liquid_velocity

Tells you how fast the liquid really moves in the pipe. Use it when you know the void fraction. B<Call:> C<liquid_velocity(x, alpha, phases, mass_flux)>. B<Inputs:> C<x>: the quality (none). From 0 to 1, both included. C<alpha>: the void fraction (none). More than 0 and less than 1. C<phases> uses the phase rules above. C<mass_flux>: the total mass flow for each unit of pipe cross-section (kg/(m² s)). 0 or more. B<Result:> A Perl number. The liquid speed, in m/s. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", liquid_velocity(0.1, 0.5, $phases, 100);>.

=head2 liquid_velocity_f32

Single-precision form of L</liquid_velocity>. B<Call:> C<liquid_velocity_f32(x, alpha, phases, mass_flux)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", liquid_velocity_f32(0.1, 0.5, $phases, 100);>.

=head2 drift_flux_void_fraction

Tells you how much of the pipe the gas fills, when you know how the gas spreads over the cross-section and how fast it rises through the liquid. Use it when you have values for these two effects. B<Call:> C<drift_flux_void_fraction(x, phases, mass_flux, c0, drift_velocity)>. B<Inputs:> C<x>: the quality (none). From 0 to 1, both included. C<phases> uses the phase rules above. C<mass_flux>: the total mass flow for each unit of pipe cross-section (kg/(m² s)). More than 0. C<c0>: the distribution parameter. It tells how the gas spreads over the cross-section (none). 1 or more. C<drift_velocity>: the speed at which the gas rises through the liquid (m/s). 0 or more. B<Result:> A Perl number. The void fraction, no unit, from 0 to 1. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", drift_flux_void_fraction(0.1, $phases, 100, 1.2, 0.2);>.

=head2 drift_flux_void_fraction_f32

Single-precision form of L</drift_flux_void_fraction>. B<Call:> C<drift_flux_void_fraction_f32(x, phases, mass_flux, c0, drift_velocity)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", drift_flux_void_fraction_f32(0.1, $phases, 100, 1.2, 0.2);>.

=head2 rouhani_axelsson_void_fraction

Tells you the void fraction with a drift-flux estimate that needs no fitted constant from you. Use it when you know the surface tension. B<Call:> C<rouhani_axelsson_void_fraction(x, phases, sigma, mass_flux, g)>. B<Inputs:> C<x>: the quality (none). From 0 to 1, both included. C<phases> uses the phase rules above. C<sigma>: the surface tension of the liquid (N/m). More than 0. C<mass_flux>: the total mass flow for each unit of pipe cross-section (kg/(m² s)). More than 0. C<g>: the acceleration of gravity (m/s²). More than 0 (9.81 on Earth). B<Result:> A Perl number. The void fraction, no unit, from 0 to 1. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", rouhani_axelsson_void_fraction(0.1, $phases, 0.07, 100, 9.81);>.

=head2 rouhani_axelsson_void_fraction_f32

Single-precision form of L</rouhani_axelsson_void_fraction>. B<Call:> C<rouhani_axelsson_void_fraction_f32(x, phases, sigma, mass_flux, g)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", rouhani_axelsson_void_fraction_f32(0.1, $phases, 0.07, 100, 9.81);>.

=head2 gregory_scott_void_fraction

Tells you the void fraction with a drift-flux estimate that needs only the quality and the phase properties. Use it for a quick estimate. B<Call:> C<gregory_scott_void_fraction(x, phases)>. B<Inputs:> C<x>: the quality (none). From 0 to 1, both included. C<phases> uses the phase rules above. B<Result:> A Perl number. The void fraction, no unit, from 0 to 1. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", gregory_scott_void_fraction(0.1, $phases);>.

=head2 gregory_scott_void_fraction_f32

Single-precision form of L</gregory_scott_void_fraction>. B<Call:> C<gregory_scott_void_fraction_f32(x, phases)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", gregory_scott_void_fraction_f32(0.1, $phases);>.

=head2 nicklin_wilkes_davidson_void_fraction

Tells you the void fraction for a pipe in which the gas moves as big bubbles. You need the pipe diameter. B<Call:> C<nicklin_wilkes_davidson_void_fraction(x, phases, mass_flux, diameter, g)>. B<Inputs:> C<x>: the quality (none). From 0 to 1, both included. C<phases> uses the phase rules above. C<mass_flux>: the total mass flow for each unit of pipe cross-section (kg/(m² s)). More than 0. C<diameter>: the inside diameter of the pipe (m). More than 0. C<g>: the acceleration of gravity (m/s²). More than 0. B<Result:> A Perl number. The void fraction, no unit, from 0 to 1. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", nicklin_wilkes_davidson_void_fraction(0.1, $phases, 100, 0.05, 9.81);>.

=head2 nicklin_wilkes_davidson_void_fraction_f32

Single-precision form of L</nicklin_wilkes_davidson_void_fraction>. B<Call:> C<nicklin_wilkes_davidson_void_fraction_f32(x, phases, mass_flux, diameter, g)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", nicklin_wilkes_davidson_void_fraction_f32(0.1, $phases, 100, 0.05, 9.81);>.

=head2 dix_void_fraction

Tells you the void fraction with a drift-flux estimate in which the spread of the gas depends on the density ratio. Use it for a vertical pipe. B<Call:> C<dix_void_fraction(x, phases, sigma, mass_flux, g)>. B<Inputs:> C<x>: the quality (none). From 0 to 1, both included. C<phases> uses the phase rules above. C<sigma>: the surface tension of the liquid (N/m). More than 0. C<mass_flux>: the total mass flow for each unit of pipe cross-section (kg/(m² s)). More than 0. C<g>: the acceleration of gravity (m/s²). More than 0. B<Result:> A Perl number. The void fraction, no unit, from 0 to 1. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", dix_void_fraction(0.1, $phases, 0.07, 100, 9.81);>.

=head2 dix_void_fraction_f32

Single-precision form of L</dix_void_fraction>. B<Call:> C<dix_void_fraction_f32(x, phases, sigma, mass_flux, g)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", dix_void_fraction_f32(0.1, $phases, 0.07, 100, 9.81);>.

=head2 rouhani_axelsson_2_void_fraction

Tells you the void fraction with a second form of the Rouhani-Axelsson estimate. This form also uses the pipe diameter. Use it when you know the diameter. B<Call:> C<rouhani_axelsson_2_void_fraction(x, phases, sigma, mass_flux, diameter, g)>. B<Inputs:> C<x>: the quality (none). From 0 to 1, both included. C<phases> uses the phase rules above. C<sigma>: the surface tension of the liquid (N/m). More than 0. C<mass_flux>: the total mass flow for each unit of pipe cross-section (kg/(m² s)). More than 0. C<diameter>: the inside diameter of the pipe (m). More than 0. C<g>: the acceleration of gravity (m/s²). More than 0. B<Result:> A Perl number. The void fraction, no unit, from 0 to 1. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", rouhani_axelsson_2_void_fraction(0.1, $phases, 0.07, 100, 0.05, 9.81);>.

=head2 rouhani_axelsson_2_void_fraction_f32

Single-precision form of L</rouhani_axelsson_2_void_fraction>. B<Call:> C<rouhani_axelsson_2_void_fraction_f32(x, phases, sigma, mass_flux, diameter, g)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", rouhani_axelsson_2_void_fraction_f32(0.1, $phases, 0.07, 100, 0.05, 9.81);>.

=head2 zivi_void_fraction

Tells you the void fraction with a simple guess for how much faster the gas moves. The guess uses only the densities. Use it for a quick estimate. B<Call:> C<zivi_void_fraction(x, phases)>. B<Inputs:> C<x>: the quality (none). From 0 to 1, both included. C<phases> uses the phase rules above. B<Result:> A Perl number. The void fraction, no unit, from 0 to 1. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", zivi_void_fraction(0.1, $phases);>.

=head2 zivi_void_fraction_f32

Single-precision form of L</zivi_void_fraction>. B<Call:> C<zivi_void_fraction_f32(x, phases)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", zivi_void_fraction_f32(0.1, $phases);>.

=head2 chisholm_void_fraction

Tells you the void fraction with a guess for the speed difference that also depends on the quality. Use it when you want a result that goes to the right limits at quality 0 and 1. B<Call:> C<chisholm_void_fraction(x, phases)>. B<Inputs:> C<x>: the quality (none). From 0 to 1, both included. C<phases> uses the phase rules above. B<Result:> A Perl number. The void fraction, no unit, from 0 to 1. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", chisholm_void_fraction(0.1, $phases);>.

=head2 chisholm_void_fraction_f32

Single-precision form of L</chisholm_void_fraction>. B<Call:> C<chisholm_void_fraction_f32(x, phases)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", chisholm_void_fraction_f32(0.1, $phases);>.

=head2 smith_void_fraction

Tells you the void fraction with a model in which part of the liquid moves with the gas. Use it for a comparison with other estimates. B<Call:> C<smith_void_fraction(x, phases)>. B<Inputs:> C<x>: the quality (none). From 0 to 1, both included. C<phases> uses the phase rules above. B<Result:> A Perl number. The void fraction, no unit, from 0 to 1. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", smith_void_fraction(0.1, $phases);>.

=head2 smith_void_fraction_f32

Single-precision form of L</smith_void_fraction>. B<Call:> C<smith_void_fraction_f32(x, phases)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", smith_void_fraction_f32(0.1, $phases);>.

=head2 armand_void_fraction

Tells you the void fraction as a fixed share of the well mixed value. Use it for a quick estimate that is lower than the well mixed one. B<Call:> C<armand_void_fraction(x, phases)>. B<Inputs:> C<x>: the quality (none). From 0 to 1, both included. C<phases> uses the phase rules above. B<Result:> A Perl number. The void fraction, no unit, from 0 to 1. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", armand_void_fraction(0.1, $phases);>.

=head2 armand_void_fraction_f32

Single-precision form of L</armand_void_fraction>. B<Call:> C<armand_void_fraction_f32(x, phases)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", armand_void_fraction_f32(0.1, $phases);>.

=head2 lockhart_martinelli_void_fraction

Tells you the void fraction from the Lockhart-Martinelli parameter, which compares the liquid and the gas. Use it when you already work with the Lockhart-Martinelli method. B<Call:> C<lockhart_martinelli_void_fraction(x, phases)>. B<Inputs:> C<x>: the quality (none). From 0 to 1, both included. C<phases> uses the phase rules above. B<Result:> A Perl number. The void fraction, no unit, from 0 to 1. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", lockhart_martinelli_void_fraction(0.1, $phases);>.

=head2 lockhart_martinelli_void_fraction_f32

Single-precision form of L</lockhart_martinelli_void_fraction>. B<Call:> C<lockhart_martinelli_void_fraction_f32(x, phases)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", lockhart_martinelli_void_fraction_f32(0.1, $phases);>.

=head2 fauske_void_fraction

Tells you the void fraction with a simple guess for the speed difference. The guess uses the square root of the density ratio. Use it for a quick estimate. B<Call:> C<fauske_void_fraction(x, phases)>. B<Inputs:> C<x>: the quality (none). From 0 to 1, both included. C<phases> uses the phase rules above. B<Result:> A Perl number. The void fraction, no unit, from 0 to 1. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", fauske_void_fraction(0.1, $phases);>.

=head2 fauske_void_fraction_f32

Single-precision form of L</fauske_void_fraction>. B<Call:> C<fauske_void_fraction_f32(x, phases)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", fauske_void_fraction_f32(0.1, $phases);>.

=head2 huq_loth_void_fraction

Tells you the void fraction with a formula that uses only the quality and the density ratio. Use it when you do not know the speeds. B<Call:> C<huq_loth_void_fraction(x, phases)>. B<Inputs:> C<x>: the quality (none). From 0 to 1, both included. C<phases> uses the phase rules above. B<Result:> A Perl number. The void fraction, no unit, from 0 to 1. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", huq_loth_void_fraction(0.1, $phases);>.

=head2 huq_loth_void_fraction_f32

Single-precision form of L</huq_loth_void_fraction>. B<Call:> C<huq_loth_void_fraction_f32(x, phases)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", huq_loth_void_fraction_f32(0.1, $phases);>.

=head2 baroczy_void_fraction

Tells you the void fraction from the quality, the densities and the viscosities. Use it when the viscosity of the liquid is important. B<Call:> C<baroczy_void_fraction(x, phases)>. B<Inputs:> C<x>: the quality (none). From 0 to 1, both included. C<phases> uses the phase rules above. B<Result:> A Perl number. The void fraction, no unit, from 0 to 1. B<Errors:> An input is not finite or is outside the range above (C<InvalidInput>). The result is too big for the number (C<NoValue>). See L</ERRORS>. Example: C<printf "%.6f\n", baroczy_void_fraction(0.1, $phases);>.

=head2 baroczy_void_fraction_f32

Single-precision form of L</baroczy_void_fraction>. B<Call:> C<baroczy_void_fraction_f32(x, phases)>. It uses the same inputs, domains, units and errors. It returns the same quantity as a Perl number after calculation in f32. Example: C<printf "%.6f\n", baroczy_void_fraction_f32(0.1, $phases);>.

=head1 ERRORS

A failed C call throws an object under C<Math::RiceMath::FluidTwophase::Error::>. Each class derives from L<Math::RiceMath::FluidTwophase::Error>. Catch the object with C<eval>. Save C<$@> at once. Check C<ref> and C<< ->isa >> before you call an error method. Perl or FFI argument conversion can also fail before the C call. C<InvalidInput>: An input is not finite or fails a domain check. Read C<field> and C<position> to find the first bad input. C<NoValue>: The inputs pass validation, but no finite result exists. Examples include overflow and C<lockhart_martinelli_xtt> at quality zero. Function notes give other cases. C<NullPointer>: A required C pointer is null. C<Panic>: The C library caught an internal panic. C<UnknownError>: The status code is not known. C<LibraryNotFound>: The shared library was not found at module load. The message gives attempted locations, the environment override and the prebuilt archive URL. This error has a message only. For errors from C, methods have the same names as their fields: C<status> is the full status code. C<kind> is its low eight bits. C<kind_name> is text such as C<invalid_input>. C<field> names the core input. C<reason> gives a short cause. C<position> is the zero-based argument index, or C<undef> when no argument is named. For a phase property, C<position> names the phases argument and C<field> names its key. C<expected>, C<found>, C<index>, C<expected_value> and C<found_value> are C<undef> unless the C detail marks them as set. C<message> returns readable text. String conversion returns the same text. Each call owns a separate detail record. The library stores no error state between calls.

=head1 NUMBER TYPES AND ACCURACY

Inputs and results are Perl numbers. No number object is needed. Functions without a suffix calculate in 64-bit floating point (f64). C<_f32> functions round real inputs and phase properties to 32-bit floating point. They calculate in f32 and widen the result to a Perl number. Expect about seven decimal digits for f32. Use a Perl with double-precision numbers to retain f64 results. All numeric arguments are real values, including integer literals. The API has no exact-integer or decimal-string number type. Perl and FFI convert scalar arguments to the selected floating-point type. A numeric string does not request exact decimal arithmetic. The wrapper does not provide a separate string validation contract. The validation report compares independent mpmath calculations at 70 digits with independent numpy and C<fluids> calculations. It covers 3,578 cases per number type for 31 functions. The largest measured error is 7.2 for f64 and 20.9 for f32, in units of machine epsilon times each case's scale. These are measured errors, not percentages or a bound against measured flow data. See L<https://github.com/ricemath/ricemath-fluid-twophase/blob/main/docs/validation-report.json>.

=head1 SEE ALSO

L<Math::RiceMath::FluidTwophase::Error>, L<Math::RiceMath::FluidTwophase::FFI>, L<Math::RiceMath>, L<FFI::Platypus>, L<https://github.com/ricemath/ricemath-fluid-twophase/blob/HEAD/docs/perl.md>, L<https://ricemath.com/>.

=head1 SUPPORT

Report problems at L<https://github.com/ricemath/ricemath-fluid-twophase/issues>. Read the CPAN documentation at L<https://metacpan.org/pod/Math::RiceMath::FluidTwophase>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0, at your option. See the distribution's LICENSE file. L<https://justanyone.com>.

=cut
