package Math::RiceMath::Helmholtz;
use strict;
use warnings;
use Exporter 'import';
use Math::RiceMath::Helmholtz::FFI ();
use File::Basename                 qw(dirname);
use File::Spec                     ();
our $VERSION = 'v0.1.2';
our @EXPORT_OK;
my $module_dir = File::Spec->rel2abs( dirname(__FILE__) );

sub library_names {
    my ($os) = @_;
    return qw(ricemath_helmholtz_capi.dll libricemath_helmholtz_capi.dll) if $os eq 'MSWin32';
    return ('libricemath_helmholtz_capi.dylib')                           if $os eq 'darwin';
    return ('libricemath_helmholtz_capi.so');
}

sub first_library {
    my ( $names, @dirs ) = @_;
    for my $dir (@dirs) {
        next if !defined $dir || !length $dir;
        for my $name ( @{$names} ) {
            my $path = File::Spec->catfile( $dir, $name );
            return $path if -f $path;
        }
    }
    return;
}

sub alien_library {
    my @paths = eval { require Alien::RiceMath; Alien::RiceMath->dynamic_libs; };
    return ( grep { defined $_ && -f $_ } @paths )[0];
}

sub checked_library {
    my $path = eval {
        require FFI::CheckLib;
        FFI::CheckLib::find_lib( lib => 'ricemath_helmholtz_capi' );
    };
    return $path if defined $path && -f $path;
    return;
}

sub library_path {
    my $override = $ENV{RICEMATH_HELMHOLTZ_LIB};
    return $override if defined $override && length $override && -f $override;
    my @names = library_names($^O);
    my $root  = $module_dir;
    $root = dirname($root) for 1 .. 4;
    my $fallback = File::Spec->catdir( $root, 'target', 'release' );
    if ( !defined $override || !length $override ) {
        my $path = alien_library();
        return $path if defined $path;
        $path = first_library( \@names,
            map { File::Spec->catdir( $_, 'auto', 'share', 'dist', 'Math-RiceMath-Helmholtz' ) }
            grep { !ref $_ } @INC );
        return $path if defined $path;
        $path = checked_library();
        return $path if defined $path;
        my $variable
            = $^O eq 'MSWin32' ? 'PATH'
            : $^O eq 'darwin'  ? 'DYLD_LIBRARY_PATH'
            :                    'LD_LIBRARY_PATH';
        my $separator = $^O eq 'MSWin32' ? qr/;/xms : qr/:/xms;
        $path = first_library( \@names, split( $separator, $ENV{$variable} // q{} ),
            '/usr/local/lib', '/usr/lib', '/opt/homebrew/lib', $fallback );
        return $path if defined $path;
    }
    Math::RiceMath::Helmholtz::Error::LibraryNotFound->throw(
              message => 'C library missing: RICEMATH_HELMHOLTZ_LIB='
            . ( $override // '(unset)' )
            . '; expected='
            . join( q{,}, @names )
            . "; fallback=$fallback; get a C archive from "
            . 'https://github.com/ricemath/ricemath-helmholtz/releases' );
    return;
}

my @table = (
    [qw(ancillary_pressure scalar terms:ancillary[] t_crit:real p_crit:real t:real)],
    [qw(ancillary_liquid_density scalar terms:ancillary[] t_crit:real rho_crit:real t:real)],
    [qw(ancillary_vapor_density scalar terms:ancillary[] t_crit:real rho_crit:real t:real)],
    [qw(surface_tension scalar terms:ancillary[] t_crit:real t:real)],
    [qw(surface_tension_dt scalar terms:ancillary[] t_crit:real t:real)],
    [qw(ancillary_pressure_dt scalar terms:ancillary[] t_crit:real p_crit:real t:real)],
    [qw(ancillary_liquid_density_dt scalar terms:ancillary[] t_crit:real rho_crit:real t:real)],
    [qw(ancillary_vapor_density_dt scalar terms:ancillary[] t_crit:real rho_crit:real t:real)],
    [qw(alpha0 derivs ideal:ideal delta:real tau:real)],
    [qw(sinh_cosh_terms derivs sinh:planck[] cosh:planck[] tau:real)],
    [qw(power_terms derivs terms:power[] delta:real tau:real)],
    [qw(gauss_terms derivs terms:gauss[] delta:real tau:real)],
    [qw(nonanalytic_terms derivs terms:nonanalytic[] delta:real tau:real)],
    [qw(alphar derivs res:residual delta:real tau:real)],
    [qw(double_exp_terms derivs terms:double_exp[] delta:real tau:real)],
    [qw(density_pt scalar fluid:fluid p:real t:real phase:sint32)],
    [qw(spinodal_densities spinodal fluid:fluid t:real)],
    [qw(saturation_p saturation fluid:fluid p:real t0:real rho_l0:real vapor_start:real)],
    [qw(ancillary_temperature scalar terms:ancillary[] t_crit:real p_crit:real t_min:real p:real)],
    [   qw(saturation_p_from_ancillary saturation fluid:fluid pressure:ancillary[] liquid:ancillary[] vapor:ancillary[] t_min:real p:real)
    ],
    [qw(state_derived state_derived fluid:fluid t:real rho:real)],
    [qw(state state fluid:fluid t:real rho:real)],
    [qw(vaporization vaporization fluid:fluid t:real rho_l0:real rho_v0:real)],
    [qw(saturation_slopes saturation_slopes fluid:fluid t:real liquid0:real vapor0:real)],
    [qw(saturation_t saturation_t fluid:fluid t:real rho_l0:real vapor_start:real)],
    [qw(flash_pt flash fluid:fluid p:real t:real)],
    [qw(flash_ph px_flash fluid:fluid p:real h:real t_lo:real t_hi:real)],
    [qw(flash_ps px_flash fluid:fluid p:real s:real t_lo:real t_hi:real)],
    [qw(flash_tq quality_flash fluid:fluid t:real quality:real rho_l0:real vapor_start:real)],
    [   qw(flash_pq quality_flash fluid:fluid p:real quality:real t0:real rho_l0:real vapor_start:real)
    ],
    [qw(flash_trho density_flash fluid:fluid t:real rho:real rho_l0:real vapor_start:real)],
    [qw(virial_b scalar fluid:fluid t:real)],
    [qw(virial_c scalar fluid:fluid t:real)],
    [qw(boyle_temperature scalar fluid:fluid t_lo:real t_hi:real)],
    [qw(virial_b_dt scalar fluid:fluid t:real)],
    [qw(joule_thomson_zero_density scalar fluid:fluid t:real)],
    [qw(joule_thomson_inversion_zero_density scalar fluid:fluid t_lo:real t_hi:real)],
);

for my $row (@table) {
    for my $precision (qw(double float)) {
        my $name = $row->[0] . ( $precision eq 'float' ? '_f32' : q{} );
        push @EXPORT_OK, $name;
        ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install the fixed public function table.
        no strict 'refs';
        *{$name} = sub { return Math::RiceMath::Helmholtz::FFI::call( $row, $precision, @_ ); };
    }
}
1;
__END__
=head1 NAME

Math::RiceMath::Helmholtz - Helmholtz energy equations of state, calculated by a verified Rust core

=head1 VERSION

Version v0.1.1

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::Helmholtz qw(alpha0 power_terms ancillary_pressure);
    my $ideal = { a1 => 0, a2 => 0, c => 2.5, power => [], planck => [] };
    printf "Reduced ideal energy: %.3f\n", alpha0($ideal, 1, 1)->{a};
    printf "Empty residual energy: %.3f\n", power_terms([], 1, 1)->{a};
    printf "Critical pressure: %.3f Pa\n", ancillary_pressure([], 300, 1e6, 300);

=head1 DESCRIPTION

This module calculates Helmholtz energy equations of state. It gives state properties, saturation, flashes, virial coefficients and ancillary equations. All quantities use molar SI units. The module has no second implementation of the maths. It calls the verified Rust core through the C<ricemath-helmholtz-capi> C shared library. It uses L<FFI::Platypus> to do this. Get prebuilt binaries from L<https://github.com/ricemath/ricemath-helmholtz/releases>. Or set C<RICEMATH_HELMHOLTZ_LIB> to the path of the shared library file. Release 0.1 ships no real-fluid coefficient data. Fluid coefficients are caller inputs. Each function also has a C<_f32> twin with the same arguments. Without an override, the loader checks optional C<Alien::RiceMath>, installed share directories, optional C<FFI::CheckLib>, system library paths, and the C<target/release/> folder of a checkout. The library loads on the first call. Linux uses C<.so>, macOS uses C<.dylib>, and Windows uses C<.dll>.

=head1 INSTALLATION

First, install the prebuilt C<ricemath-helmholtz-capi> shared library from L<https://github.com/ricemath/ricemath-helmholtz/releases>. Or set C<RICEMATH_HELMHOLTZ_LIB> to the absolute path of the library file.

Then install the module:

    cpanm Math::RiceMath::Helmholtz

This needs Perl 5.20 or later and C<FFI::Platypus> 2.00 or later.

=head1 EXPORTS

Nothing is exported by default. Name each function in the C<use> line. These names are in C<@EXPORT_OK>:

    use Math::RiceMath::Helmholtz qw(state flash_pt virial_b);

=head1 FUNCTIONS

Arguments follow the order in the call form. Terms come first, then scalar arguments. Terms are arrayrefs of hashrefs. Fluid, ideal and residual inputs are hashrefs. A fluid has the fields C<t_red, rho_red, r, molar_mass, t_crit, p_crit, rho_crit, rho_max, ideal, residual>. Every field is required, but array lengths are calculated. Empty arrays are allowed. All quantities use molar SI units (K, Pa, mol/m^3, J/mol). Equation validity is the duty of the caller. Each function throws a L<Math::RiceMath::Helmholtz::Error> subclass when the C library reports a failure. Each C<_f32> twin takes the same arguments, rounds inputs to f32 and computes in f32.

=head2 ancillary_pressure

C<ancillary_pressure>: Saturation pressure in Pa from an ancillary equation at temperature C<t>. Call: C<$result = ancillary_pressure($terms, $t_crit, $p_crit, $t);> Returns: A plain number. Twin: C<ancillary_pressure_f32>.

=head2 ancillary_pressure_f32

C<ancillary_pressure_f32> uses f32 with the inputs, result shape, domains and errors of L</ancillary_pressure>. Example: C<$result = ancillary_pressure_f32($terms, $t_crit, $p_crit, $t);>

=head2 ancillary_liquid_density

C<ancillary_liquid_density>: Saturated liquid density in mol/m^3 from an ancillary equation. Call: C<$result = ancillary_liquid_density($terms, $t_crit, $rho_crit, $t);> Returns: A plain number. Twin: C<ancillary_liquid_density_f32>.

=head2 ancillary_liquid_density_f32

C<ancillary_liquid_density_f32> uses f32 with the inputs, result shape, domains and errors of L</ancillary_liquid_density>. Example: C<$result = ancillary_liquid_density_f32($terms, $t_crit, $rho_crit, $t);>

=head2 ancillary_vapor_density

C<ancillary_vapor_density>: Saturated vapor density in mol/m^3 from an ancillary equation. Call: C<$result = ancillary_vapor_density($terms, $t_crit, $rho_crit, $t);> Returns: A plain number. Twin: C<ancillary_vapor_density_f32>.

=head2 ancillary_vapor_density_f32

C<ancillary_vapor_density_f32> uses f32 with the inputs, result shape, domains and errors of L</ancillary_vapor_density>. Example: C<$result = ancillary_vapor_density_f32($terms, $t_crit, $rho_crit, $t);>

=head2 surface_tension

C<surface_tension>: Surface tension in N/m from a surface tension term list. Call: C<$result = surface_tension($terms, $t_crit, $t);> Returns: A plain number. Twin: C<surface_tension_f32>.

=head2 surface_tension_f32

C<surface_tension_f32> uses f32 with the inputs, result shape, domains and errors of L</surface_tension>. Example: C<$result = surface_tension_f32($terms, $t_crit, $t);>

=head2 surface_tension_dt

C<surface_tension_dt>: Derivative of surface tension with respect to temperature (N/(m K)). Call: C<$result = surface_tension_dt($terms, $t_crit, $t);> Returns: A plain number. Twin: C<surface_tension_dt_f32>.

=head2 surface_tension_dt_f32

C<surface_tension_dt_f32> uses f32 with the inputs, result shape, domains and errors of L</surface_tension_dt>. Example: C<$result = surface_tension_dt_f32($terms, $t_crit, $t);>

=head2 ancillary_pressure_dt

C<ancillary_pressure_dt>: Derivative of the ancillary pressure with respect to temperature (Pa/K). Call: C<$result = ancillary_pressure_dt($terms, $t_crit, $p_crit, $t);> Returns: A plain number. Twin: C<ancillary_pressure_dt_f32>.

=head2 ancillary_pressure_dt_f32

C<ancillary_pressure_dt_f32> uses f32 with the inputs, result shape, domains and errors of L</ancillary_pressure_dt>. Example: C<$result = ancillary_pressure_dt_f32($terms, $t_crit, $p_crit, $t);>

=head2 ancillary_liquid_density_dt

C<ancillary_liquid_density_dt>: Derivative of the ancillary liquid density with respect to temperature. Call: C<$result = ancillary_liquid_density_dt($terms, $t_crit, $rho_crit, $t);> Returns: A plain number. Twin: C<ancillary_liquid_density_dt_f32>.

=head2 ancillary_liquid_density_dt_f32

C<ancillary_liquid_density_dt_f32> uses f32 with the inputs, result shape, domains and errors of L</ancillary_liquid_density_dt>. Example: C<$result = ancillary_liquid_density_dt_f32($terms, $t_crit, $rho_crit, $t);>

=head2 ancillary_vapor_density_dt

C<ancillary_vapor_density_dt>: Derivative of the ancillary vapor density with respect to temperature. Call: C<$result = ancillary_vapor_density_dt($terms, $t_crit, $rho_crit, $t);> Returns: A plain number. Twin: C<ancillary_vapor_density_dt_f32>.

=head2 ancillary_vapor_density_dt_f32

C<ancillary_vapor_density_dt_f32> uses f32 with the inputs, result shape, domains and errors of L</ancillary_vapor_density_dt>. Example: C<$result = ancillary_vapor_density_dt_f32($terms, $t_crit, $rho_crit, $t);>

=head2 alpha0

C<alpha0>: Reduced ideal-gas Helmholtz energy and its partial derivatives. Call: C<$result = alpha0($ideal, $delta, $tau);> Returns: A hashref with C<a, a_d, a_t, a_dd, a_dt, a_tt>. Twin: C<alpha0_f32>.

=head2 alpha0_f32

C<alpha0_f32> uses f32 with the inputs, result shape, domains and errors of L</alpha0>. Example: C<$result = alpha0_f32($ideal, $delta, $tau);>

=head2 sinh_cosh_terms

C<sinh_cosh_terms>: Sum of the Planck-Einstein sinh and cosh ideal terms and their derivatives. Call: C<$result = sinh_cosh_terms($sinh, $cosh, $tau);> Returns: A hashref with C<a, a_d, a_t, a_dd, a_dt, a_tt>. Twin: C<sinh_cosh_terms_f32>.

=head2 sinh_cosh_terms_f32

C<sinh_cosh_terms_f32> uses f32 with the inputs, result shape, domains and errors of L</sinh_cosh_terms>. Example: C<$result = sinh_cosh_terms_f32($sinh, $cosh, $tau);>

=head2 power_terms

C<power_terms>: Sum of the power terms of the residual energy and its derivatives. Call: C<$result = power_terms($terms, $delta, $tau);> Returns: A hashref with C<a, a_d, a_t, a_dd, a_dt, a_tt>. Twin: C<power_terms_f32>.

=head2 power_terms_f32

C<power_terms_f32> uses f32 with the inputs, result shape, domains and errors of L</power_terms>. Example: C<$result = power_terms_f32($terms, $delta, $tau);>

=head2 gauss_terms

C<gauss_terms>: Sum of the Gaussian terms of the residual energy and its derivatives. Call: C<$result = gauss_terms($terms, $delta, $tau);> Returns: A hashref with C<a, a_d, a_t, a_dd, a_dt, a_tt>. Twin: C<gauss_terms_f32>.

=head2 gauss_terms_f32

C<gauss_terms_f32> uses f32 with the inputs, result shape, domains and errors of L</gauss_terms>. Example: C<$result = gauss_terms_f32($terms, $delta, $tau);>

=head2 nonanalytic_terms

C<nonanalytic_terms>: Sum of the nonanalytic terms of the residual energy and its derivatives. Call: C<$result = nonanalytic_terms($terms, $delta, $tau);> Returns: A hashref with C<a, a_d, a_t, a_dd, a_dt, a_tt>. Twin: C<nonanalytic_terms_f32>.

=head2 nonanalytic_terms_f32

C<nonanalytic_terms_f32> uses f32 with the inputs, result shape, domains and errors of L</nonanalytic_terms>. Example: C<$result = nonanalytic_terms_f32($terms, $delta, $tau);>

=head2 alphar

C<alphar>: Reduced residual Helmholtz energy and its partial derivatives. Call: C<$result = alphar($res, $delta, $tau);> Returns: A hashref with C<a, a_d, a_t, a_dd, a_dt, a_tt>. Twin: C<alphar_f32>.

=head2 alphar_f32

C<alphar_f32> uses f32 with the inputs, result shape, domains and errors of L</alphar>. Example: C<$result = alphar_f32($res, $delta, $tau);>

=head2 double_exp_terms

C<double_exp_terms>: Sum of the double exponential terms of the residual energy and its derivatives. Call: C<$result = double_exp_terms($terms, $delta, $tau);> Returns: A hashref with C<a, a_d, a_t, a_dd, a_dt, a_tt>. Twin: C<double_exp_terms_f32>.

=head2 double_exp_terms_f32

C<double_exp_terms_f32> uses f32 with the inputs, result shape, domains and errors of L</double_exp_terms>. Example: C<$result = double_exp_terms_f32($terms, $delta, $tau);>

=head2 density_pt

C<density_pt>: Density in mol/m^3 at a given pressure and temperature. Argument C<phase> is 0 for liquid (largest stable root), 1 for vapor (smallest), or 2 for stable (least Gibbs energy, vapor on a tie). Call: C<$result = density_pt($fluid, $p, $t, $phase);> Returns: A plain number. Twin: C<density_pt_f32>.

=head2 density_pt_f32

C<density_pt_f32> uses f32 with the inputs, result shape, domains and errors of L</density_pt>. Example: C<$result = density_pt_f32($fluid, $p, $t, $phase);>

=head2 spinodal_densities

C<spinodal_densities>: Vapor and liquid spinodal densities at a temperature. Call: C<$result = spinodal_densities($fluid, $t);> Returns: A hashref with C<rho_v, rho_l>. Twin: C<spinodal_densities_f32>.

=head2 spinodal_densities_f32

C<spinodal_densities_f32> uses f32 with the inputs, result shape, domains and errors of L</spinodal_densities>. Example: C<$result = spinodal_densities_f32($fluid, $t);>

=head2 saturation_p

C<saturation_p>: Saturation state found from a pressure, with start values for the solver. Call: C<$result = saturation_p($fluid, $p, $t0, $rho_l0, $vapor_start);> Returns: A hashref with C<t, rho_l, rho_v, iterations>. Twin: C<saturation_p_f32>.

=head2 saturation_p_f32

C<saturation_p_f32> uses f32 with the inputs, result shape, domains and errors of L</saturation_p>. Example: C<$result = saturation_p_f32($fluid, $p, $t0, $rho_l0, $vapor_start);>

=head2 ancillary_temperature

C<ancillary_temperature>: Temperature in K at a pressure, by inverting the ancillary pressure equation. Call: C<$result = ancillary_temperature($terms, $t_crit, $p_crit, $t_min, $p);> Returns: A plain number. Twin: C<ancillary_temperature_f32>.

=head2 ancillary_temperature_f32

C<ancillary_temperature_f32> uses f32 with the inputs, result shape, domains and errors of L</ancillary_temperature>. Example: C<$result = ancillary_temperature_f32($terms, $t_crit, $p_crit, $t_min, $p);>

=head2 saturation_p_from_ancillary

C<saturation_p_from_ancillary>: Saturation state at a pressure, started from ancillary equations. Call: C<$result = saturation_p_from_ancillary($fluid, $pressure, $liquid, $vapor, $t_min, $p);> Returns: A hashref with C<t, rho_l, rho_v, iterations>. Twin: C<saturation_p_from_ancillary_f32>.

=head2 saturation_p_from_ancillary_f32

C<saturation_p_from_ancillary_f32> uses f32 with the inputs, result shape, domains and errors of L</saturation_p_from_ancillary>. Example: C<$result = saturation_p_from_ancillary_f32($fluid, $pressure, $liquid, $vapor, $t_min, $p);>

=head2 state_derived

C<state_derived>: Derived response quantities (compressibility, expansivity, Joule-Thomson and related) at T and rho. Call: C<$result = state_derived($fluid, $t, $rho);> Returns: A hashref with C<kappa_t, alpha_p, mu_jt, kappa_s, gamma, kappa_isentropic>. Twin: C<state_derived_f32>.

=head2 state_derived_f32

C<state_derived_f32> uses f32 with the inputs, result shape, domains and errors of L</state_derived>. Example: C<$result = state_derived_f32($fluid, $t, $rho);>

=head2 state

C<state>: Thermodynamic state (pressure, energies, heat capacities, speed of sound and more) at temperature and density. Call: C<$result = state($fluid, $t, $rho);> Returns: A hashref with C<p, z, u, h, s, a, g, cv, cp, w, dp_drho, dp_dt, ln_phi>. Twin: C<state_f32>.

=head2 state_f32

C<state_f32> uses f32 with the inputs, result shape, domains and errors of L</state>. Example: C<$result = state_f32($fluid, $t, $rho);>

=head2 vaporization

C<vaporization>: Saturation state at a temperature, plus enthalpy and entropy of vaporization. Call: C<$result = vaporization($fluid, $t, $rho_l0, $rho_v0);> Returns: A hashref with saturation keys prefixed C<sat_>, plus C<dh, ds, dp_dt>. Twin: C<vaporization_f32>.

=head2 vaporization_f32

C<vaporization_f32> uses f32 with the inputs, result shape, domains and errors of L</vaporization>. Example: C<$result = vaporization_f32($fluid, $t, $rho_l0, $rho_v0);>

=head2 saturation_slopes

C<saturation_slopes>: Vaporization result plus the slopes of the saturation curves. Call: C<$result = saturation_slopes($fluid, $t, $liquid0, $vapor0);> Returns: A hashref with vaporization keys prefixed C<vap_>, plus C<drho_l_dt, drho_v_dt, dh_l_dt, dh_v_dt, c_sat_l, c_sat_v>. Twin: C<saturation_slopes_f32>.

=head2 saturation_slopes_f32

C<saturation_slopes_f32> uses f32 with the inputs, result shape, domains and errors of L</saturation_slopes>. Example: C<$result = saturation_slopes_f32($fluid, $t, $liquid0, $vapor0);>

=head2 saturation_t

C<saturation_t>: Saturation state found from a temperature, with start values for the solver. Call: C<$result = saturation_t($fluid, $t, $rho_l0, $vapor_start);> Returns: A hashref with C<p, rho_l, rho_v, iterations>. Twin: C<saturation_t_f32>.

=head2 saturation_t_f32

C<saturation_t_f32> uses f32 with the inputs, result shape, domains and errors of L</saturation_t>. Example: C<$result = saturation_t_f32($fluid, $t, $rho_l0, $vapor_start);>

=head2 flash_pt

C<flash_pt>: Pressure-temperature flash: phase, density and state. Call: C<$result = flash_pt($fluid, $p, $t);> Returns: A hashref with C<phase, rho> and state keys prefixed C<state_>. Phase 0 is liquid, 1 vapor, 2 supercritical. Twin: C<flash_pt_f32>.

=head2 flash_pt_f32

C<flash_pt_f32> uses f32 with the inputs, result shape, domains and errors of L</flash_pt>. Example: C<$result = flash_pt_f32($fluid, $p, $t);>

=head2 flash_ph

C<flash_ph>: Pressure-enthalpy flash inside a temperature bracket. Call: C<$result = flash_ph($fluid, $p, $h, $t_lo, $t_hi);> Returns: A hashref with C<t, rho, quality>. Quality is NaN for a single phase. Twin: C<flash_ph_f32>.

=head2 flash_ph_f32

C<flash_ph_f32> uses f32 with the inputs, result shape, domains and errors of L</flash_ph>. Example: C<$result = flash_ph_f32($fluid, $p, $h, $t_lo, $t_hi);>

=head2 flash_ps

C<flash_ps>: Pressure-entropy flash inside a temperature bracket. Call: C<$result = flash_ps($fluid, $p, $s, $t_lo, $t_hi);> Returns: A hashref with C<t, rho, quality>. Quality is NaN for a single phase. Twin: C<flash_ps_f32>.

=head2 flash_ps_f32

C<flash_ps_f32> uses f32 with the inputs, result shape, domains and errors of L</flash_ps>. Example: C<$result = flash_ps_f32($fluid, $p, $s, $t_lo, $t_hi);>

=head2 flash_tq

C<flash_tq>: Temperature-quality flash. Call: C<$result = flash_tq($fluid, $t, $quality, $rho_l0, $vapor_start);> Returns: A hashref with C<t, p, rho_l, rho_v, rho, u, h, s>. Twin: C<flash_tq_f32>.

=head2 flash_tq_f32

C<flash_tq_f32> uses f32 with the inputs, result shape, domains and errors of L</flash_tq>. Example: C<$result = flash_tq_f32($fluid, $t, $quality, $rho_l0, $vapor_start);>

=head2 flash_pq

C<flash_pq>: Pressure-quality flash. Call: C<$result = flash_pq($fluid, $p, $quality, $t0, $rho_l0, $vapor_start);> Returns: A hashref with C<t, p, rho_l, rho_v, rho, u, h, s>. Twin: C<flash_pq_f32>.

=head2 flash_pq_f32

C<flash_pq_f32> uses f32 with the inputs, result shape, domains and errors of L</flash_pq>. Example: C<$result = flash_pq_f32($fluid, $p, $quality, $t0, $rho_l0, $vapor_start);>

=head2 flash_trho

C<flash_trho>: Temperature-density flash: phase, quality and state. Call: C<$result = flash_trho($fluid, $t, $rho, $rho_l0, $vapor_start);> Returns: A hashref with C<phase, quality>, state keys prefixed C<state_>, and quality flash keys prefixed C<flash_>. Phase 0 is a single state, 1 is two phases. Inactive fields are zero. Twin: C<flash_trho_f32>.

=head2 flash_trho_f32

C<flash_trho_f32> uses f32 with the inputs, result shape, domains and errors of L</flash_trho>. Example: C<$result = flash_trho_f32($fluid, $t, $rho, $rho_l0, $vapor_start);>

=head2 virial_b

C<virial_b>: Second virial coefficient in m^3/mol. Call: C<$result = virial_b($fluid, $t);> Returns: A plain number. Twin: C<virial_b_f32>.

=head2 virial_b_f32

C<virial_b_f32> uses f32 with the inputs, result shape, domains and errors of L</virial_b>. Example: C<$result = virial_b_f32($fluid, $t);>

=head2 virial_c

C<virial_c>: Third virial coefficient in m^6/mol^2. Call: C<$result = virial_c($fluid, $t);> Returns: A plain number. Twin: C<virial_c_f32>.

=head2 virial_c_f32

C<virial_c_f32> uses f32 with the inputs, result shape, domains and errors of L</virial_c>. Example: C<$result = virial_c_f32($fluid, $t);>

=head2 boyle_temperature

C<boyle_temperature>: Boyle temperature in K, searched in the bracket C<t_lo> to C<t_hi>. Call: C<$result = boyle_temperature($fluid, $t_lo, $t_hi);> Returns: A plain number. Twin: C<boyle_temperature_f32>.

=head2 boyle_temperature_f32

C<boyle_temperature_f32> uses f32 with the inputs, result shape, domains and errors of L</boyle_temperature>. Example: C<$result = boyle_temperature_f32($fluid, $t_lo, $t_hi);>

=head2 virial_b_dt

C<virial_b_dt>: Derivative of the second virial coefficient with respect to K. Call: C<$result = virial_b_dt($fluid, $t);> Returns: A plain number. Twin: C<virial_b_dt_f32>.

=head2 virial_b_dt_f32

C<virial_b_dt_f32> uses f32 with the inputs, result shape, domains and errors of L</virial_b_dt>. Example: C<$result = virial_b_dt_f32($fluid, $t);>

=head2 joule_thomson_zero_density

C<joule_thomson_zero_density>: Zero-density Joule-Thomson coefficient in K/Pa. Call: C<$result = joule_thomson_zero_density($fluid, $t);> Returns: A plain number. Twin: C<joule_thomson_zero_density_f32>.

=head2 joule_thomson_zero_density_f32

C<joule_thomson_zero_density_f32> uses f32 with the inputs, result shape, domains and errors of L</joule_thomson_zero_density>. Example: C<$result = joule_thomson_zero_density_f32($fluid, $t);>

=head2 joule_thomson_inversion_zero_density

C<joule_thomson_inversion_zero_density>: Zero-density Joule-Thomson inversion temperature in K, searched in a bracket. Call: C<$result = joule_thomson_inversion_zero_density($fluid, $t_lo, $t_hi);> Returns: A plain number. Twin: C<joule_thomson_inversion_zero_density_f32>.

=head2 joule_thomson_inversion_zero_density_f32

C<joule_thomson_inversion_zero_density_f32> uses f32 with the inputs, result shape, domains and errors of L</joule_thomson_inversion_zero_density>. Example: C<$result = joule_thomson_inversion_zero_density_f32($fluid, $t_lo, $t_hi);>

=head1 ERRORS

A failed call throws an object. Its class is under C<Math::RiceMath::Helmholtz::Error::>. All classes inherit from L<Math::RiceMath::Helmholtz::Error>. Catch them with C<eval> and test with C<< ->isa >>. Rethrow unexpected errors. C<InvalidInput>: An input is outside the domain of the C function. Example: a negative temperature. C<NoValue>: The calculation has no value for these inputs. C<NoConvergence>: A solver did not converge. C<NullPointer>: The C library got a null pointer. C<Panic>: The Rust core panicked. C<UnknownError>: The C status code has no known kind. C<LibraryNotFound>: The shared library file is missing. The message names C<RICEMATH_HELMHOLTZ_LIB> and the fallback path.  Methods: C<status>, C<kind>, C<kind_name>, C<field>, C<reason>, and the zero-based C<position> (undefined when absent). The fields C<expected>, C<found>, C<index>, C<expected_value> and C<found_value> are undefined unless the detail bit is set. An exception stringifies to a message. No global error state is used.

=head1 NUMBER TYPES AND ACCURACY

Inputs are Perl numbers. Scalar results are plain numbers. Other results are hashrefs with flat keys. Nested C records use prefixes, not nested hashrefs. The unsuffixed function computes in f64. The C<_f32> function rounds inputs to f32 and computes in f32. Both keep the bits of the Rust core. Perl gets f32 results promoted to its own numeric type. Equation validity stays the duty of the caller.

=head1 SEE ALSO

L<Math::RiceMath::Helmholtz::Error>, L<Math::RiceMath::Helmholtz::FFI>, L<Math::RiceMath>, L<https://github.com/ricemath/ricemath-helmholtz/blob/HEAD/docs/perl.md>, L<https://ricemath.com/>.

=head1 SUPPORT

Report bugs at L<https://github.com/ricemath/ricemath-helmholtz/issues>. Read the documentation at L<https://metacpan.org/pod/Math::RiceMath::Helmholtz>.

=head1 AUTHOR

Kevin J. Rice <info@ricemath.com>

=head1 COPYRIGHT AND LICENSE

Copyright (c) Kevin J. Rice. See L<https://justanyone.com>. This library is licensed under MIT OR Apache-2.0.

=cut
