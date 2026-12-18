package Math::RiceMath::Teos10;

use 5.020;
use strict;
use warnings;
use Carp                          qw(croak);
use Exporter                      qw(import);
use Math::RiceMath::Teos10::Error ();
use Math::RiceMath::Teos10::FFI   ();

our $VERSION   = 'v0.1.2';
our @EXPORT_OK = ();

# One line for each function: Rust name, then the argument names of the Rust function.
# The C name is rm_teos10_<name>; the f32 twin adds the suffix _f32.
my @TABLE = (
    (   map { [ $_, qw(sa ct p) ] }
            qw(rho specvol alpha beta sound_speed enthalpy internal_energy kappa alpha_on_beta specvol_anom_standard dynamic_enthalpy)
    ),
    ( map { [ $_, qw(sa ct) ] } qw(sigma0 sigma1 sigma2 sigma3 sigma4 pressure_freezing_ct) ),
    ( map { [ $_, qw(rho ct p) ] } qw(sa_from_rho) ),
    (   map { [ $_, qw(sa p) ] }
            qw(ct_maxdensity t_freezing ct_freezing t_freezing_dsa t_freezing_dp latentheat_melting melting_ice_equilibrium_sa_ct_ratio ct_freezing_first_derivatives pot_enthalpy_ice_freezing)
    ),
    ( map { [ $_, qw(t p) ] } qw(sa_freezing_from_t) ),
    ( map { [ $_, qw(sa ct p t_ih) ] } qw(melting_ice_sa_ct_ratio) ),
    ( map { [ $_, qw(sa ct p w_ih t_ih) ] } qw(melting_ice_into_seawater) ),
    ( map { [ $_, qw(ct p) ] } qw(sa_freezing_from_ct) ),
    ( map { [ $_, qw(sa1 ct1 p1 sa2 ct2 p2 grav) ] } qw(n_squared) ),
    ( map { [ $_, qw(sa ct p grav n2 p_mid) ] } qw(n_squared_profile) ),
    ( map { [ $_, qw(sa1 ct1 p1 sa2 ct2 p2) ] } qw(turner_angle stability_ratio) ),
    ( map { [ $_, qw(sa ct p tu rsubrho p_mid) ] } qw(turner_profile) ),
    ( map { [ $_, qw(lat z) ] } qw(grav) ),
    [ 'pt_from_t',  qw(sa t p p_ref) ],
    [ 'pt0_from_t', qw(sa t p) ],
    [ 'sr_from_sp', qw(sp) ],
    [ 'sp_from_sr', qw(sr) ],
    [ 'sa_from_sp', qw(sp delta_sa) ],
    [ 'sp_from_sa', qw(sa delta_sa) ],
    (   map { [ $_, qw(sa pt) ] }
            qw(entropy_from_pt pot_enthalpy_from_pt ct_from_pt ct_first_derivatives)
    ),
    ( map { [ $_, qw(sa ct) ] } qw(entropy_from_ct pt_from_ct pt_first_derivatives) ),
    ( map { [ $_, qw(sa entropy) ] } qw(pt_from_entropy ct_from_entropy) ),
    [ 'ct_from_t',                  qw(sa t p) ],
    [ 't_from_ct',                  qw(sa ct p) ],
    [ 'ct_first_derivatives_wrt_t', qw(sa t p) ],
    [ 'ct_from_enthalpy',           qw(sa h p) ],
    [ 'gibbs',                      qw(ns nt np sa t p) ],
    [ 'gibbs_ice',                  qw(nt np t p) ],
    [ 'pt_from_t_ice',              qw(t p p_ref) ],
    [ 't_from_pt0_ice',             qw(pt0 p) ],
    (   map { [ $_, qw(sa t p) ] }
            qw(chem_potential_water_t chem_potential_relative_t dilution_coefficient_t
            rho_t specvol_t alpha_wrt_t beta_const_t kappa_t kappa_const_t sound_speed_t
            entropy_t enthalpy_t internal_energy_t cp_t)
    ),
    (   map { [ $_, qw(t p) ] }
            qw(rho_ice entropy_ice enthalpy_ice internal_energy_ice cp_ice specvol_ice
            alpha_wrt_t_ice kappa_t_ice pt0_from_t_ice kappa_ice sound_speed_ice
            adiabatic_lapse_rate_ice pressure_coefficient_ice helmholtz_energy_ice
            chem_potential_water_ice)
    ),
);

my %OUTPUTS = (
    melting_ice_into_seawater     => 2,
    ct_freezing_first_derivatives => 2,
    ct_first_derivatives          => 2,
    ct_first_derivatives_wrt_t    => 3,
    pt_first_derivatives          => 2
);

my %ORDER = map { $_ => 1 } qw(ns nt np);

sub _make_sub {
    my ( $name, $suffix, $args ) = @_;
    return Math::RiceMath::Teos10::FFI::profile_sub( $name, $suffix ) if $name =~ /_profile\z/xms;
    my $float   = $suffix ? 'float' : 'double';
    my @types   = map { $ORDER{$_} ? 'uint32' : $float } @{$args};
    my $count   = scalar @types;
    my $outputs = $OUTPUTS{$name} // 1;
    my $call;
    return sub {
        croak "$name$suffix needs $count arguments (@{$args})" if @_ != $count;
        $call //= Math::RiceMath::Teos10::FFI::bind_function( "rm_teos10_$name$suffix",
            \@types, $float, $outputs );
        my $detail = Math::RiceMath::Teos10::FFI::new_detail();
        my $out    = $outputs == 1 ? undef : [ (0) x $outputs ];
        Math::RiceMath::Teos10::FFI::check( $call->( @_, $outputs == 1 ? \$out : $out, $detail ),
            $detail );
        return $out;
    };
}

for my $row (@TABLE) {
    my ( $name, @args ) = @{$row};
    for my $suffix ( q{}, '_f32' ) {
        no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- install subs from the table
        *{ __PACKAGE__ . "::$name$suffix" } = _make_sub( $name, $suffix, \@args );
        push @EXPORT_OK, "$name$suffix";
    }
}

1;

__END__

=head1 NAME

Math::RiceMath::Teos10 - Seawater and ice thermodynamics with TEOS-10

=head1 VERSION

Version v0.1.1.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::Teos10 qw(sa_from_sp rho_t ct_from_t);
    my $sa = sa_from_sp( 35, 0 );
    printf "Absolute Salinity: %.5f g/kg\n", $sa;
    printf "Density: %.6f kg/m^3\n", rho_t( $sa, 10, 1000 );
    printf "Conservative Temperature: %.6f C\n", ct_from_t( $sa, 10, 1000 );

=head1 DESCRIPTION

Calculate seawater density, sound speed, salinity and temperature conversions. Calculate energy, freezing, ice properties and water-column stability. The module calls the verified Rust core through the C shared library C<ricemath-teos10-capi> with L<FFI::Platypus>. It has no thermodynamic formulas. Use a prebuilt library from L<https://github.com/ricemath/ricemath-teos10/releases>. Set C<RICEMATH_TEOS10_LIB> to its file path if needed.

=head1 INSTALLATION

Install the prebuilt C<ricemath-teos10-capi> shared library from L<https://github.com/ricemath/ricemath-teos10/releases>. Install it in a system library directory, or set C<RICEMATH_TEOS10_LIB> to its file. Then run C<cpanm Math::RiceMath::Teos10>. You need Perl 5.20 or newer and FFI::Platypus 2.00 or newer. The library uses C<.so> on Linux, C<.dylib> on macOS and C<.dll> on Windows. Rust and Cargo are needed only to build the C library from source. Library lookup starts with C<RICEMATH_TEOS10_LIB>, then C<Alien::RiceMath>, the installed share directory, C<FFI::CheckLib> and system directories. A checkout also searches C<target/release>. The first call loads the library.

=head1 EXPORTS

Nothing is exported by default. All functions below are in C<@EXPORT_OK>. Use C<use Math::RiceMath::Teos10 qw(rho_t rho_t_f32);> to import selected names. You can also call C<Math::RiceMath::Teos10::rho_t(35, 10, 1000)>.

=head1 FUNCTIONS

Arguments are positional. Each heading covers both precision forms. The summary, limits, units, return type and errors apply to both forms. Floating inputs to C<_f32> calls are rounded to f32. All numeric inputs must be finite. C<sa>, C<sr> and C<delta_sa> are in g/kg; C<sp> has no unit. Temperatures C<t>, C<ct>, C<pt>, C<pt0> and C<t_ih> are in degrees C (ITS-90). C<ct> is Conservative Temperature. C<pt> and C<pt0> refer to zero sea pressure. C<p> and C<p_ref> are sea pressure in dbar: absolute pressure minus 10.1325 dbar. Pressure derivatives are per Pa. C<entropy> is in J/(kg K); C<h> is in J/kg. Unless stated otherwise, salinities and pressures must be at least zero. The caller supplies salinity anomaly and profile gravity. There is no anomaly atlas. Freezing functions describe air-free seawater. Accepted inputs do not ensure a physical state. Each entry gives its result, input limits and example after import. All calls can throw the library and FFI errors in L</ERRORS>. C<InvalidInput> means an input limit failed. C<NoValue> includes nonfinite results. C<NoConvergence> means an internal search failed. These names refer to the C<Math::RiceMath::Teos10::Error> namespace. A wrong argument count dies with text.

=head2 rho / rho_f32

Tells you the density of seawater: how many kilograms one cubic metre weighs. Call: C<rho(sa, ct, p)>. C<sa>: Any finite number, 0 or more. C<ct>: Any finite number. C<p>: Any finite number, 0 or more. Returns a Perl number in kg/m^3. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = rho(35.16504, 10, 1000);>. Single precision call: C<rho_f32(sa, ct, p)>. Example: C<my $value = rho_f32(35.16504, 10, 1000);>.

=head2 specvol / specvol_f32

Tells you how many cubic metres one kilogram of seawater fills. Call: C<specvol(sa, ct, p)>. C<sa>: Any finite number, 0 or more. C<ct>: Any finite number. C<p>: Any finite number, 0 or more. Returns a Perl number in m^3/kg. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = specvol(35.16504, 10, 1000);>. Single precision call: C<specvol_f32(sa, ct, p)>. Example: C<my $value = specvol_f32(35.16504, 10, 1000);>.

=head2 alpha / alpha_f32

Tells you how much the water expands when its Conservative Temperature rises. Call: C<alpha(sa, ct, p)>. C<sa>: Any finite number, 0 or more. C<ct>: Any finite number. C<p>: Any finite number, 0 or more. Returns a Perl number in 1/K (with respect to CT). C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = alpha(35.16504, 10, 1000);>. Single precision call: C<alpha_f32(sa, ct, p)>. Example: C<my $value = alpha_f32(35.16504, 10, 1000);>.

=head2 beta / beta_f32

Tells you how much the water shrinks when you add salt and keep Conservative Temperature constant. Call: C<beta(sa, ct, p)>. C<sa>: Any finite number, more than 0. C<ct>: Any finite number. C<p>: Any finite number, 0 or more. C<sa> must be greater than zero. Returns a Perl number in kg/g (at fixed CT). C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = beta(35.16504, 10, 1000);>. Single precision call: C<beta_f32(sa, ct, p)>. Example: C<my $value = beta_f32(35.16504, 10, 1000);>.

=head2 sound_speed / sound_speed_f32

Tells you how fast sound travels in the water. Call: C<sound_speed(sa, ct, p)>. C<sa>: Any finite number, 0 or more. C<ct>: Any finite number. C<p>: Any finite number, 0 or more. Returns a Perl number in m/s. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = sound_speed(35.16504, 10, 1000);>. Single precision call: C<sound_speed_f32(sa, ct, p)>. Example: C<my $value = sound_speed_f32(35.16504, 10, 1000);>.

=head2 enthalpy / enthalpy_f32

Specific enthalpy from C<(sa, ct, p)>, in J/kg. Call: C<enthalpy(sa, ct, p)>. All inputs must be finite. C<sa> must be at least zero. C<p> must be at least zero. Returns a Perl number in J/kg. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = enthalpy(35.16504, 10, 1000);>. Single precision call: C<enthalpy_f32(sa, ct, p)>. Example: C<my $value = enthalpy_f32(35.16504, 10, 1000);>.

=head2 internal_energy / internal_energy_f32

Specific internal energy from C<(sa, ct, p)>, in J/kg. Call: C<internal_energy(sa, ct, p)>. All inputs must be finite. C<sa> must be at least zero. C<p> must be at least zero. Returns a Perl number in J/kg. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = internal_energy(35.16504, 10, 1000);>. Single precision call: C<internal_energy_f32(sa, ct, p)>. Example: C<my $value = internal_energy_f32(35.16504, 10, 1000);>.

=head2 kappa / kappa_f32

Isentropic compressibility from C<(sa, ct, p)>, in 1/Pa. Call: C<kappa(sa, ct, p)>. All inputs must be finite. C<sa> must be at least zero. C<p> must be at least zero. Returns a Perl number in 1/Pa (isentropic). C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = kappa(35.16504, 10, 1000);>. Single precision call: C<kappa_f32(sa, ct, p)>. Example: C<my $value = kappa_f32(35.16504, 10, 1000);>.

=head2 alpha_on_beta / alpha_on_beta_f32

The ratio C<alpha> / C<beta> from C<(sa, ct, p)>, in (g/kg)/K. Call: C<alpha_on_beta(sa, ct, p)>. All inputs must be finite. C<sa> must be greater than zero. C<p> must be at least zero. Returns a Perl number in (g/kg)/K. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = alpha_on_beta(35.16504, 10, 1000);>. Single precision call: C<alpha_on_beta_f32(sa, ct, p)>. Example: C<my $value = alpha_on_beta_f32(35.16504, 10, 1000);>.

=head2 specvol_anom_standard / specvol_anom_standard_f32

Specific volume relative to Standard Ocean salinity at CT = 0, in m^3/kg. Call: C<specvol_anom_standard(sa, ct, p)>. All inputs must be finite. C<sa> must be at least zero. C<p> must be at least zero. Returns a Perl number in m^3/kg. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = specvol_anom_standard(35.16504, 10, 1000);>. Single precision call: C<specvol_anom_standard_f32(sa, ct, p)>. Example: C<my $value = specvol_anom_standard_f32(35.16504, 10, 1000);>.

=head2 dynamic_enthalpy / dynamic_enthalpy_f32

Dynamic enthalpy, C<enthalpy - CP0 CT>, in J/kg. Call: C<dynamic_enthalpy(sa, ct, p)>. All inputs must be finite. C<sa> must be at least zero. C<p> must be at least zero. Returns a Perl number in J/kg. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = dynamic_enthalpy(35.16504, 10, 1000);>. Single precision call: C<dynamic_enthalpy_f32(sa, ct, p)>. Example: C<my $value = dynamic_enthalpy_f32(35.16504, 10, 1000);>.

=head2 sigma0 / sigma0_f32

Tells you the density that the water would have at the surface, minus 1000 kg/m^3. Call: C<sigma0(sa, ct)>. C<sa>: Any finite number, 0 or more. C<ct>: Any finite number. Returns a Perl number in kg/m^3 (density at 0 dbar minus 1000). C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = sigma0(35.16504, 10);>. Single precision call: C<sigma0_f32(sa, ct)>. Example: C<my $value = sigma0_f32(35.16504, 10);>.

=head2 sigma1 / sigma1_f32

Potential density anomaly C<rho(sa, ct, 1000) - 1000>, in kg/m^3. Call: C<sigma1(sa, ct)>. All inputs must be finite. C<sa> must be at least zero. Returns a Perl number in Potential density anomaly at 1000 dbar, kg/m^3. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = sigma1(35.16504, 10);>. Single precision call: C<sigma1_f32(sa, ct)>. Example: C<my $value = sigma1_f32(35.16504, 10);>.

=head2 sigma2 / sigma2_f32

Potential density anomaly C<rho(sa, ct, 2000) - 1000>, in kg/m^3. Call: C<sigma2(sa, ct)>. All inputs must be finite. C<sa> must be at least zero. Returns a Perl number in Potential density anomaly at 2000 dbar, kg/m^3. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = sigma2(35.16504, 10);>. Single precision call: C<sigma2_f32(sa, ct)>. Example: C<my $value = sigma2_f32(35.16504, 10);>.

=head2 sigma3 / sigma3_f32

Potential density anomaly C<rho(sa, ct, 3000) - 1000>, in kg/m^3. Call: C<sigma3(sa, ct)>. All inputs must be finite. C<sa> must be at least zero. Returns a Perl number in Potential density anomaly at 3000 dbar, kg/m^3. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = sigma3(35.16504, 10);>. Single precision call: C<sigma3_f32(sa, ct)>. Example: C<my $value = sigma3_f32(35.16504, 10);>.

=head2 sigma4 / sigma4_f32

Potential density anomaly C<rho(sa, ct, 4000) - 1000>, in kg/m^3. Call: C<sigma4(sa, ct)>. All inputs must be finite. C<sa> must be at least zero. Returns a Perl number in Potential density anomaly at 4000 dbar, kg/m^3. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = sigma4(35.16504, 10);>. Single precision call: C<sigma4_f32(sa, ct)>. Example: C<my $value = sigma4_f32(35.16504, 10);>.

=head2 pressure_freezing_ct / pressure_freezing_ct_f32

Sea pressure at air-free CT freezing, dbar. Call: C<pressure_freezing_ct(sa, ct)>. All inputs must be finite. C<sa> must be at least zero. C<NoValue> means CT exceeds surface freezing or the root is negative. Within C<64 * EPSILON * (273.15 + abs(CT_limit))> of that boundary, the result is zero. Returns a Perl number in dbar. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = pressure_freezing_ct(35, -3);>. Single precision call: C<pressure_freezing_ct_f32(sa, ct)>. Example: C<my $value = pressure_freezing_ct_f32(35, -3);>.

=head2 sa_from_rho / sa_from_rho_f32

Absolute Salinity from density, Conservative Temperature and pressure, in g/kg. Call: C<sa_from_rho(rho, ct, p)>. All inputs must be finite. C<p> must be at least zero. C<rho> must be positive, in kg/m^3. A negative salinity root gives C<NoValue>. Returns a Perl number in g/kg. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = sa_from_rho(1031.432763, 10, 1000);>. Single precision call: C<sa_from_rho_f32(rho, ct, p)>. Example: C<my $value = sa_from_rho_f32(1031.432763, 10, 1000);>.

=head2 ct_maxdensity / ct_maxdensity_f32

Conservative Temperature of maximum density in the interval [-5, 10], in degrees C. Call: C<ct_maxdensity(sa, p)>. All inputs must be finite. C<sa> must be at least zero. C<p> must be at least zero. The search interval is [-5, 10] degrees C. An unbracketed maximum gives C<NoValue>. Returns a Perl number in degrees C. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = ct_maxdensity(0, 0);>. Single precision call: C<ct_maxdensity_f32(sa, p)>. Example: C<my $value = ct_maxdensity_f32(0, 0);>.

=head2 t_freezing / t_freezing_f32

Tells you the temperature at which seawater starts to freeze. Call: C<t_freezing(sa, p)>. C<sa>: Any finite number, 0 or more. C<p>: Any finite number, 0 or more. Returns a Perl number in degrees C (air-free). C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = t_freezing(35.16504, 1000);>. Single precision call: C<t_freezing_f32(sa, p)>. Example: C<my $value = t_freezing_f32(35.16504, 1000);>.

=head2 ct_freezing / ct_freezing_f32

Tells you the freezing point of seawater as a Conservative Temperature. Call: C<ct_freezing(sa, p)>. C<sa>: Any finite number, 0 or more. C<p>: Any finite number, 0 or more. Returns a Perl number in degrees C (air-free CT). C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = ct_freezing(35.16504, 1000);>. Single precision call: C<ct_freezing_f32(sa, p)>. Example: C<my $value = ct_freezing_f32(35.16504, 1000);>.

=head2 t_freezing_dsa / t_freezing_dsa_f32

Derivative of the freezing temperature with respect to Absolute Salinity, K per (g/kg). Call: C<t_freezing_dsa(sa, p)>. All inputs must be finite. C<sa> must be greater than zero. C<p> must be at least zero. Returns a Perl number in K/(g/kg). C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = t_freezing_dsa(35.16504, 1000);>. Single precision call: C<t_freezing_dsa_f32(sa, p)>. Example: C<my $value = t_freezing_dsa_f32(35.16504, 1000);>.

=head2 t_freezing_dp / t_freezing_dp_f32

Derivative of the freezing temperature with respect to sea pressure, K per Pa. Call: C<t_freezing_dp(sa, p)>. All inputs must be finite. C<sa> must be at least zero. C<p> must be at least zero. Returns a Perl number in K/Pa. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = t_freezing_dp(35.16504, 1000);>. Single precision call: C<t_freezing_dp_f32(sa, p)>. Example: C<my $value = t_freezing_dp_f32(35.16504, 1000);>.

=head2 latentheat_melting / latentheat_melting_f32

Latent heat of melting of ice into seawater at the freezing state, J/kg. Call: C<latentheat_melting(sa, p)>. All inputs must be finite. C<sa> must be at least zero. C<p> must be at least zero. Returns a Perl number in J/kg. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = latentheat_melting(35.16504, 1000);>. Single precision call: C<latentheat_melting_f32(sa, p)>. Example: C<my $value = latentheat_melting_f32(35.16504, 1000);>.

=head2 melting_ice_equilibrium_sa_ct_ratio / melting_ice_equilibrium_sa_ct_ratio_f32

The ratio C<dSA/dCT> of melting ice at the freezing state of C<(sa, p)>, g/kg per degree C. Call: C<melting_ice_equilibrium_sa_ct_ratio(sa, p)>. All inputs must be finite. C<sa> must be greater than zero. C<p> must be at least zero. Returns a Perl number in (g/kg)/K. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = melting_ice_equilibrium_sa_ct_ratio(35.16504, 1000);>. Single precision call: C<melting_ice_equilibrium_sa_ct_ratio_f32(sa, p)>. Example: C<my $value = melting_ice_equilibrium_sa_ct_ratio_f32(35.16504, 1000);>.

=head2 ct_freezing_first_derivatives / ct_freezing_first_derivatives_f32

CT freezing sensitivities C<[dCT/dSA, dCT/dp]>, per (g/kg) and per Pa. Call: C<ct_freezing_first_derivatives(sa, p)>. All inputs must be finite. C<sa> must be at least zero. C<p> must be at least zero. Returns an array reference: C<[CT_SA, CT_p]>, K/(g/kg) and K/Pa. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = ct_freezing_first_derivatives(35.16504, 1000);>. Single precision call: C<ct_freezing_first_derivatives_f32(sa, p)>. Example: C<my $value = ct_freezing_first_derivatives_f32(35.16504, 1000);>.

=head2 pot_enthalpy_ice_freezing / pot_enthalpy_ice_freezing_f32

Potential enthalpy of ice at air-free seawater freezing, J/kg. Call: C<pot_enthalpy_ice_freezing(sa, p)>. All inputs must be finite. C<sa> must be at least zero. C<p> must be at least zero. Returns a Perl number in J/kg. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = pot_enthalpy_ice_freezing(35.16504, 1000);>. Single precision call: C<pot_enthalpy_ice_freezing_f32(sa, p)>. Example: C<my $value = pot_enthalpy_ice_freezing_f32(35.16504, 1000);>.

=head2 sa_freezing_from_t / sa_freezing_from_t_f32

Absolute Salinity of seawater at its freezing point C<t> and sea pressure C<p>, g/kg. Call: C<sa_freezing_from_t(t, p)>. All inputs must be finite. C<p> must be at least zero. C<NoValue> means temperature exceeds pure-water freezing or the salinity root is negative. Returns a Perl number in g/kg. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = sa_freezing_from_t(-2, 0);>. Single precision call: C<sa_freezing_from_t_f32(t, p)>. Example: C<my $value = sa_freezing_from_t_f32(-2, 0);>.

=head2 melting_ice_sa_ct_ratio / melting_ice_sa_ct_ratio_f32

Ratio C<dSA/dCT> of seawater that takes in melting ice, in g/kg per degree C. Call: C<melting_ice_sa_ct_ratio(sa, ct, p, t_ih)>. All inputs must be finite. C<sa> must be greater than zero. C<p> must be at least zero. Returns a Perl number in (g/kg)/K. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = melting_ice_sa_ct_ratio(35.16504, 10, 1000, -10);>. Single precision call: C<melting_ice_sa_ct_ratio_f32(sa, ct, p, t_ih)>. Example: C<my $value = melting_ice_sa_ct_ratio_f32(35.16504, 10, 1000, -10);>.

=head2 melting_ice_into_seawater / melting_ice_into_seawater_f32

Final C<(SA, CT)> after ice of mass fraction C<w_ih> melts into seawater C<(sa, ct)> at C<p>. Call: C<melting_ice_into_seawater(sa, ct, p, w_ih, t_ih)>. All inputs must be finite. C<sa> must be greater than zero. C<p> must be at least zero. C<w_ih> is the ice mass fraction, from zero inclusive to one exclusive. Returns an array reference: C<[sa_f, ct_f]>, g/kg and degrees C. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = melting_ice_into_seawater(35.16504, 10, 1000, 0.01, -10);>. Single precision call: C<melting_ice_into_seawater_f32(sa, ct, p, w_ih, t_ih)>. Example: C<my $value = melting_ice_into_seawater_f32(35.16504, 10, 1000, 0.01, -10);>.

=head2 sa_freezing_from_ct / sa_freezing_from_ct_f32

Absolute Salinity at air-free CT freezing, g/kg. Call: C<sa_freezing_from_ct(ct, p)>. All inputs must be finite. C<p> must be at least zero. C<NoValue> means CT exceeds pure-water freezing or the root is negative. Within C<64 * EPSILON * (273.15 + abs(CT_limit))> of that boundary, the result is zero. Returns a Perl number in g/kg. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = sa_freezing_from_ct(-2, 0);>. Single precision call: C<sa_freezing_from_ct_f32(ct, p)>. Example: C<my $value = sa_freezing_from_ct_f32(-2, 0);>.

=head2 n_squared / n_squared_f32

Tells you how stable the layering of the water is between two measurements. Call: C<n_squared(sa1, ct1, p1, sa2, ct2, p2, grav)>. C<sa1>: Finite numbers, more than 0. C<sa2>: Finite numbers, more than 0. C<ct1>: Finite numbers. C<ct2>: Finite numbers. C<p1>: C<p1> is 0 or more, and C<p2> is more than C<p1>. C<p2>: C<p1> is 0 or more, and C<p2> is more than C<p1>. C<grav>: A finite number, more than 0. Returns a Perl number in 1/s^2. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = n_squared(35, 10, 100, 35.1, 9, 200, 9.8);>. Single precision call: C<n_squared_f32(sa1, ct1, p1, sa2, ct2, p2, grav)>. Example: C<my $value = n_squared_f32(35, 10, 100, 35.1, 9, 200, 9.8);>.

=head2 n_squared_profile / n_squared_profile_f32

Gives the stability for a whole column of measurements in one call. Call: C<n_squared_profile(sa, ct, p, grav, n2, p_mid)>. Input array references C<sa>, C<ct>, C<p> have equal length, at least two. Salinities must be positive. Pressures must increase from a nonnegative value. All elements must be finite. Each output array has one fewer element. Inputs stay unchanged. Earlier outputs remain written if a later pair fails. C<grav> is positive gravity in m/s^2. Returns undef: Writes C<n2> (1/s^2), C<p_mid> (dbar); returns undef. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = n_squared_profile([35, 35.1], [10, 9], [100, 200], 9.8, [0], [0]);>. Single precision call: C<n_squared_profile_f32(sa, ct, p, grav, n2, p_mid)>. Example: C<my $value = n_squared_profile_f32([35, 35.1], [10, 9], [100, 200], 9.8, [0], [0]);>.

=head2 turner_angle / turner_angle_f32

Turner angle of two bottles, in degrees. Call: C<turner_angle(sa1, ct1, p1, sa2, ct2, p2)>. All inputs must be finite. Salinities must be positive. Pressures must satisfy C<p2 E<gt> p1 E<gt>= 0>. Returns a Perl number in degrees. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = turner_angle(35, 10, 100, 35.1, 9, 200);>. Single precision call: C<turner_angle_f32(sa1, ct1, p1, sa2, ct2, p2)>. Example: C<my $value = turner_angle_f32(35, 10, 100, 35.1, 9, 200);>.

=head2 stability_ratio / stability_ratio_f32

Gives the density stability ratio of two bottles. Call: C<stability_ratio(sa1, ct1, p1, sa2, ct2, p2)>. All inputs must be finite. Salinities must be positive. Pressures must satisfy C<p2 E<gt> p1 E<gt>= 0>. Equal salinities give C<NoValue>. Returns a Perl number in dimensionless. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = stability_ratio(35, 10, 100, 35.1, 9, 200);>. Single precision call: C<stability_ratio_f32(sa1, ct1, p1, sa2, ct2, p2)>. Example: C<my $value = stability_ratio_f32(35, 10, 100, 35.1, 9, 200);>.

=head2 turner_profile / turner_profile_f32

Turner angle (degrees) and stability ratio for each neighbour pair of a profile. Call: C<turner_profile(sa, ct, p, tu, rsubrho, p_mid)>. Input array references C<sa>, C<ct>, C<p> have equal length, at least two. Salinities must be positive. Pressures must increase from a nonnegative value. All elements must be finite. Each output array has one fewer element. Inputs stay unchanged. Earlier outputs remain written if a later pair fails. Returns undef: Writes C<tu> (degrees), C<rsubrho> (dimensionless), C<p_mid> (dbar); returns undef. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = turner_profile([35, 35.1], [10, 9], [100, 200], [0], [0], [0]);>. Single precision call: C<turner_profile_f32(sa, ct, p, tu, rsubrho, p_mid)>. Example: C<my $value = turner_profile_f32([35, 35.1], [10, 9], [100, 200], [0], [0], [0]);>.

=head2 grav / grav_f32

Gravity from latitude and height, in m/s^2. Call: C<grav(lat, z)>. All inputs must be finite. C<lat> is in degrees, from -90 to 90. C<z> is height in metres and must be at most zero. Returns a Perl number in m/s^2. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = grav(45, -1000);>. Single precision call: C<grav_f32(lat, z)>. Example: C<my $value = grav_f32(45, -1000);>.

=head2 pt_from_t / pt_from_t_f32

Tells you what temperature a water parcel would have if you moved it, without heat exchange, to another pressure. Call: C<pt_from_t(sa, t, p, p_ref)>. C<sa>: Any finite number, 0 or more. C<t>: Any finite number. C<p>: Any finite number, 0 or more. C<p_ref>: Any finite number, 0 or more. Returns a Perl number in degrees C at C<p_ref>. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = pt_from_t(35.16504, 10, 1000, 0);>. Single precision call: C<pt_from_t_f32(sa, t, p, p_ref)>. Example: C<my $value = pt_from_t_f32(35.16504, 10, 1000, 0);>.

=head2 pt0_from_t / pt0_from_t_f32

Tells you what temperature a water parcel would have at the sea surface. Call: C<pt0_from_t(sa, t, p)>. C<sa>: Any finite number, 0 or more. C<t>: Any finite number. C<p>: Any finite number, 0 or more. Returns a Perl number in degrees C at 0 dbar. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = pt0_from_t(35.16504, 10, 1000);>. Single precision call: C<pt0_from_t_f32(sa, t, p)>. Example: C<my $value = pt0_from_t_f32(35.16504, 10, 1000);>.

=head2 sr_from_sp / sr_from_sp_f32

Changes the salinity that an instrument reports into Reference Salinity, a value in g/kg. Call: C<sr_from_sp(sp)>. C<sp>: Any finite number, 0 or more. Returns a Perl number in g/kg. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = sr_from_sp(35);>. Single precision call: C<sr_from_sp_f32(sp)>. Example: C<my $value = sr_from_sp_f32(35);>.

=head2 sp_from_sr / sp_from_sr_f32

Changes Reference Salinity back into the salinity that an instrument reports. Call: C<sp_from_sr(sr)>. C<sr>: Any finite number, 0 or more. Returns a Perl number in dimensionless. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = sp_from_sr(35.16504);>. Single precision call: C<sp_from_sr_f32(sr)>. Example: C<my $value = sp_from_sr_f32(35.16504);>.

=head2 sa_from_sp / sa_from_sp_f32

Changes the salinity that an instrument reports into Absolute Salinity, when you know the local anomaly. Call: C<sa_from_sp(sp, delta_sa)>. C<sp>: Any finite number, 0 or more. C<delta_sa>: Any finite number. Returns a Perl number in g/kg. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = sa_from_sp(35, 0);>. Single precision call: C<sa_from_sp_f32(sp, delta_sa)>. Example: C<my $value = sa_from_sp_f32(35, 0);>.

=head2 sp_from_sa / sp_from_sa_f32

Changes Absolute Salinity into the salinity that an instrument reports, when you know the local anomaly. Call: C<sp_from_sa(sa, delta_sa)>. C<sa>: Any finite number, 0 or more. C<delta_sa>: Any finite number. Returns a Perl number in dimensionless. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = sp_from_sa(35.16504, 0);>. Single precision call: C<sp_from_sa_f32(sa, delta_sa)>. Example: C<my $value = sp_from_sa_f32(35.16504, 0);>.

=head2 entropy_from_pt / entropy_from_pt_f32

Specific entropy C<-g_t(sa, pt, 0)>, J/(kg K), from potential temperature. Call: C<entropy_from_pt(sa, pt)>. All inputs must be finite. C<sa> must be at least zero. Returns a Perl number in J/(kg K). C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = entropy_from_pt(35.16504, 10);>. Single precision call: C<entropy_from_pt_f32(sa, pt)>. Example: C<my $value = entropy_from_pt_f32(35.16504, 10);>.

=head2 pot_enthalpy_from_pt / pot_enthalpy_from_pt_f32

Tells you the heat content of water at the sea surface, from its potential temperature. Call: C<pot_enthalpy_from_pt(sa, pt)>. C<sa>: Any finite number, 0 or more. C<pt>: Any finite number. Returns a Perl number in J/kg. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = pot_enthalpy_from_pt(35.16504, 10);>. Single precision call: C<pot_enthalpy_from_pt_f32(sa, pt)>. Example: C<my $value = pot_enthalpy_from_pt_f32(35.16504, 10);>.

=head2 ct_from_pt / ct_from_pt_f32

Changes potential temperature into Conservative Temperature. Call: C<ct_from_pt(sa, pt)>. C<sa>: Any finite number, 0 or more. C<pt>: Any finite number. Returns a Perl number in degrees C. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = ct_from_pt(35.16504, 10);>. Single precision call: C<ct_from_pt_f32(sa, pt)>. Example: C<my $value = ct_from_pt_f32(35.16504, 10);>.

=head2 ct_first_derivatives / ct_first_derivatives_f32

First CT derivatives C<[CT_SA, CT_pt]> at zero sea pressure. Call: C<ct_first_derivatives(sa, pt)>. All inputs must be finite. C<sa> must be at least zero. Returns an array reference: C<[CT_SA, CT_pt]>, K/(g/kg) and K/K. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = ct_first_derivatives(35.16504, 10);>. Single precision call: C<ct_first_derivatives_f32(sa, pt)>. Example: C<my $value = ct_first_derivatives_f32(35.16504, 10);>.

=head2 entropy_from_ct / entropy_from_ct_f32

Specific entropy C<entropy_from_pt(sa, pt_from_ct(sa, ct))>, J/(kg K). Call: C<entropy_from_ct(sa, ct)>. All inputs must be finite. C<sa> must be at least zero. Returns a Perl number in J/(kg K). C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = entropy_from_ct(35.16504, 10);>. Single precision call: C<entropy_from_ct_f32(sa, ct)>. Example: C<my $value = entropy_from_ct_f32(35.16504, 10);>.

=head2 pt_from_ct / pt_from_ct_f32

Changes Conservative Temperature into potential temperature. Call: C<pt_from_ct(sa, ct)>. C<sa>: Any finite number, 0 or more. C<ct>: Any finite number. Returns a Perl number in degrees C. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = pt_from_ct(35.16504, 10);>. Single precision call: C<pt_from_ct_f32(sa, ct)>. Example: C<my $value = pt_from_ct_f32(35.16504, 10);>.

=head2 pt_first_derivatives / pt_first_derivatives_f32

First potential-temperature derivatives C<[pt_SA, pt_CT]> at fixed CT or SA. Call: C<pt_first_derivatives(sa, ct)>. All inputs must be finite. C<sa> must be at least zero. Returns an array reference: C<[pt_SA, pt_CT]>, K/(g/kg) and K/K. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = pt_first_derivatives(35.16504, 10);>. Single precision call: C<pt_first_derivatives_f32(sa, ct)>. Example: C<my $value = pt_first_derivatives_f32(35.16504, 10);>.

=head2 pt_from_entropy / pt_from_entropy_f32

Potential temperature at sea pressure zero from specific entropy, degrees C. Call: C<pt_from_entropy(sa, entropy)>. All inputs must be finite. C<sa> must be at least zero. Returns a Perl number in degrees C. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = pt_from_entropy(35.16504, 140);>. Single precision call: C<pt_from_entropy_f32(sa, entropy)>. Example: C<my $value = pt_from_entropy_f32(35.16504, 140);>.

=head2 ct_from_entropy / ct_from_entropy_f32

Conservative Temperature C<ct_from_pt(sa, pt_from_entropy(sa, entropy))>, degrees C. Call: C<ct_from_entropy(sa, entropy)>. All inputs must be finite. C<sa> must be at least zero. Returns a Perl number in degrees C. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = ct_from_entropy(35.16504, 140);>. Single precision call: C<ct_from_entropy_f32(sa, entropy)>. Example: C<my $value = ct_from_entropy_f32(35.16504, 140);>.

=head2 ct_from_t / ct_from_t_f32

Changes the temperature that you measure into Conservative Temperature. Call: C<ct_from_t(sa, t, p)>. C<sa>: Any finite number, 0 or more. C<t>: Any finite number. C<p>: Any finite number, 0 or more. Returns a Perl number in degrees C. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = ct_from_t(35.16504, 10, 1000);>. Single precision call: C<ct_from_t_f32(sa, t, p)>. Example: C<my $value = ct_from_t_f32(35.16504, 10, 1000);>.

=head2 t_from_ct / t_from_ct_f32

Changes Conservative Temperature back into the temperature that a thermometer reads at a given depth. Call: C<t_from_ct(sa, ct, p)>. C<sa>: Any finite number, 0 or more. C<ct>: Any finite number. C<p>: Any finite number, 0 or more. Returns a Perl number in degrees C. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = t_from_ct(35.16504, 10, 1000);>. Single precision call: C<t_from_ct_f32(sa, ct, p)>. Example: C<my $value = t_from_ct_f32(35.16504, 10, 1000);>.

=head2 ct_first_derivatives_wrt_t / ct_first_derivatives_wrt_t_f32

First CT derivatives C<[CT_SA, CT_t, CT_p]> from in-situ temperature. Call: C<ct_first_derivatives_wrt_t(sa, t, p)>. All inputs must be finite. C<sa> must be at least zero. C<p> must be at least zero. Returns an array reference: C<[CT_SA, CT_t, CT_p]>, K/(g/kg), K/K and K/Pa. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = ct_first_derivatives_wrt_t(35.16504, 10, 1000);>. Single precision call: C<ct_first_derivatives_wrt_t_f32(sa, t, p)>. Example: C<my $value = ct_first_derivatives_wrt_t_f32(35.16504, 10, 1000);>.

=head2 ct_from_enthalpy / ct_from_enthalpy_f32

Conservative Temperature from specific enthalpy, using the exact Gibbs route. Call: C<ct_from_enthalpy(sa, h, p)>. All inputs must be finite. C<sa> must be at least zero. C<p> must be at least zero. Returns a Perl number in degrees C; C<h> in J/kg. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = ct_from_enthalpy(35.16504, 50000, 1000);>. Single precision call: C<ct_from_enthalpy_f32(sa, h, p)>. Example: C<my $value = ct_from_enthalpy_f32(35.16504, 50000, 1000);>.

=head2 gibbs / gibbs_f32

Gives the Gibbs energy of seawater, or one of its rates of change. Call: C<gibbs(ns, nt, np, sa, t, p)>. C<ns>: Whole numbers; C<ns + nt + np> is at most 2. C<nt>: Whole numbers; C<ns + nt + np> is at most 2. C<np>: Whole numbers; C<ns + nt + np> is at most 2. C<sa>: Any finite number, 0 or more. C<t>: Any finite number. C<p>: Any finite number, 0 or more. C<ns>, C<nt> and C<np> are unsigned integer orders. At zero salinity, salinity derivatives give C<NoValue>. Returns a Perl number in J/kg / ((g/kg)^ns K^nt Pa^np). C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = gibbs(0, 0, 1, 35.16504, 10, 1000);>. Single precision call: C<gibbs_f32(ns, nt, np, sa, t, p)>. Example: C<my $value = gibbs_f32(0, 0, 1, 35.16504, 10, 1000);>.

=head2 gibbs_ice / gibbs_ice_f32

Gives the Gibbs energy of ice, or one of its rates of change. Call: C<gibbs_ice(nt, np, t, p)>. C<nt>: Whole numbers; C<nt + np> is at most 2. C<np>: Whole numbers; C<nt + np> is at most 2. C<t>: Any finite number. C<p>: Any finite number, 0 or more. C<nt> and C<np> are unsigned integer orders. Returns a Perl number in J/kg / (K^nt Pa^np). C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = gibbs_ice(0, 1, 10, 1000);>. Single precision call: C<gibbs_ice_f32(nt, np, t, p)>. Example: C<my $value = gibbs_ice_f32(0, 1, 10, 1000);>.

=head2 pt_from_t_ice / pt_from_t_ice_f32

Potential temperature of ice Ih at C<p_ref>, in degrees C. Call: C<pt_from_t_ice(t, p, p_ref)>. All inputs must be finite. C<p> must be at least zero. C<p_ref> must be at least zero. Returns a Perl number in degrees C. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = pt_from_t_ice(-10, 1000, 0);>. Single precision call: C<pt_from_t_ice_f32(t, p, p_ref)>. Example: C<my $value = pt_from_t_ice_f32(-10, 1000, 0);>.

=head2 t_from_pt0_ice / t_from_pt0_ice_f32

In-situ ice temperature from potential temperature C<pt0> at zero sea pressure. Call: C<t_from_pt0_ice(pt0, p)>. All inputs must be finite. C<p> must be at least zero. Returns a Perl number in degrees C. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = t_from_pt0_ice(-10, 1000);>. Single precision call: C<t_from_pt0_ice_f32(pt0, p)>. Example: C<my $value = t_from_pt0_ice_f32(-10, 1000);>.

=head2 chem_potential_water_t / chem_potential_water_t_f32

Tells you the chemical potential of the water itself in seawater. Call: C<chem_potential_water_t(sa, t, p)>. C<sa>: Any finite number, 0 or more. C<t>: Any finite number. C<p>: Any finite number, 0 or more. Returns a Perl number in J/g. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = chem_potential_water_t(35.16504, 10, 1000);>. Single precision call: C<chem_potential_water_t_f32(sa, t, p)>. Example: C<my $value = chem_potential_water_t_f32(35.16504, 10, 1000);>.

=head2 chem_potential_relative_t / chem_potential_relative_t_f32

Tells you the chemical potential of the salt relative to the water. Call: C<chem_potential_relative_t(sa, t, p)>. C<sa>: Any finite number, more than 0. C<t>: Any finite number. C<p>: Any finite number, 0 or more. C<sa> must be greater than zero. Returns a Perl number in J/g. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = chem_potential_relative_t(35.16504, 10, 1000);>. Single precision call: C<chem_potential_relative_t_f32(sa, t, p)>. Example: C<my $value = chem_potential_relative_t_f32(35.16504, 10, 1000);>.

=head2 dilution_coefficient_t / dilution_coefficient_t_f32

Tells you how the chemical potential of the water changes when you add salt. Call: C<dilution_coefficient_t(sa, t, p)>. C<sa>: Any finite number, more than 0. C<t>: Any finite number. C<p>: Any finite number, 0 or more. C<sa> must be greater than zero. Returns a Perl number in J/g. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = dilution_coefficient_t(35.16504, 10, 1000);>. Single precision call: C<dilution_coefficient_t_f32(sa, t, p)>. Example: C<my $value = dilution_coefficient_t_f32(35.16504, 10, 1000);>.

=head2 rho_t / rho_t_f32

Tells you the density of seawater: how many kilograms one cubic metre weighs. Call: C<rho_t(sa, t, p)>. C<sa>: Any finite number, 0 or more. C<t>: Any finite number. C<p>: Any finite number, 0 or more. Returns a Perl number in kg/m^3. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = rho_t(35.16504, 10, 1000);>. Single precision call: C<rho_t_f32(sa, t, p)>. Example: C<my $value = rho_t_f32(35.16504, 10, 1000);>.

=head2 specvol_t / specvol_t_f32

Tells you how many cubic metres one kilogram of seawater fills. Call: C<specvol_t(sa, t, p)>. C<sa>: Any finite number, 0 or more. C<t>: Any finite number. C<p>: Any finite number, 0 or more. Returns a Perl number in m^3/kg. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = specvol_t(35.16504, 10, 1000);>. Single precision call: C<specvol_t_f32(sa, t, p)>. Example: C<my $value = specvol_t_f32(35.16504, 10, 1000);>.

=head2 alpha_wrt_t / alpha_wrt_t_f32

Tells you how much the water expands when it gets warmer. Call: C<alpha_wrt_t(sa, t, p)>. C<sa>: Any finite number, 0 or more. C<t>: Any finite number. C<p>: Any finite number, 0 or more. Returns a Perl number in 1/K. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = alpha_wrt_t(35.16504, 10, 1000);>. Single precision call: C<alpha_wrt_t_f32(sa, t, p)>. Example: C<my $value = alpha_wrt_t_f32(35.16504, 10, 1000);>.

=head2 beta_const_t / beta_const_t_f32

Tells you how much the water shrinks when you add salt. Call: C<beta_const_t(sa, t, p)>. C<sa>: Any finite number, 0 or more. C<t>: Any finite number. C<p>: Any finite number, 0 or more. C<sa> must be greater than zero. Returns a Perl number in kg/g. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = beta_const_t(35.16504, 10, 1000);>. Single precision call: C<beta_const_t_f32(sa, t, p)>. Example: C<my $value = beta_const_t_f32(35.16504, 10, 1000);>.

=head2 kappa_t / kappa_t_f32

Isentropic compressibility of seawater. Entropy and salinity stay constant. Call: C<kappa_t(sa, t, p)>. C<sa>: Any finite number, 0 or more. C<t>: Any finite number. C<p>: Any finite number, 0 or more. Returns a Perl number in 1/Pa (isentropic). C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = kappa_t(35.16504, 10, 1000);>. Single precision call: C<kappa_t_f32(sa, t, p)>. Example: C<my $value = kappa_t_f32(35.16504, 10, 1000);>.

=head2 kappa_const_t / kappa_const_t_f32

Isothermal compressibility of seawater. Temperature and salinity stay constant. Call: C<kappa_const_t(sa, t, p)>. C<sa>: Any finite number, 0 or more. C<t>: Any finite number. C<p>: Any finite number, 0 or more. Returns a Perl number in 1/Pa (isothermal). C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = kappa_const_t(35.16504, 10, 1000);>. Single precision call: C<kappa_const_t_f32(sa, t, p)>. Example: C<my $value = kappa_const_t_f32(35.16504, 10, 1000);>.

=head2 sound_speed_t / sound_speed_t_f32

Tells you how fast sound travels in the water. Call: C<sound_speed_t(sa, t, p)>. C<sa>: Any finite number, 0 or more. C<t>: Any finite number. C<p>: Any finite number, 0 or more. Returns a Perl number in m/s. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = sound_speed_t(35.16504, 10, 1000);>. Single precision call: C<sound_speed_t_f32(sa, t, p)>. Example: C<my $value = sound_speed_t_f32(35.16504, 10, 1000);>.

=head2 entropy_t / entropy_t_f32

Tells you the entropy of the water. Call: C<entropy_t(sa, t, p)>. C<sa>: Any finite number, 0 or more. C<t>: Any finite number. C<p>: Any finite number, 0 or more. Returns a Perl number in J/(kg K). C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = entropy_t(35.16504, 10, 1000);>. Single precision call: C<entropy_t_f32(sa, t, p)>. Example: C<my $value = entropy_t_f32(35.16504, 10, 1000);>.

=head2 enthalpy_t / enthalpy_t_f32

Tells you the heat content of the water at its pressure. Call: C<enthalpy_t(sa, t, p)>. C<sa>: Any finite number, 0 or more. C<t>: Any finite number. C<p>: Any finite number, 0 or more. Returns a Perl number in J/kg. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = enthalpy_t(35.16504, 10, 1000);>. Single precision call: C<enthalpy_t_f32(sa, t, p)>. Example: C<my $value = enthalpy_t_f32(35.16504, 10, 1000);>.

=head2 internal_energy_t / internal_energy_t_f32

Tells you the energy that is stored inside the water, without the work of the pressure. Call: C<internal_energy_t(sa, t, p)>. C<sa>: Any finite number, 0 or more. C<t>: Any finite number. C<p>: Any finite number, 0 or more. Returns a Perl number in J/kg. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = internal_energy_t(35.16504, 10, 1000);>. Single precision call: C<internal_energy_t_f32(sa, t, p)>. Example: C<my $value = internal_energy_t_f32(35.16504, 10, 1000);>.

=head2 cp_t / cp_t_f32

Tells you how much heat 1 kg of water takes in to warm up by 1 degree at a constant pressure. Call: C<cp_t(sa, t, p)>. C<sa>: Any finite number, 0 or more. C<t>: Any finite number. C<p>: Any finite number, 0 or more. Returns a Perl number in J/(kg K). C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = cp_t(35.16504, 10, 1000);>. Single precision call: C<cp_t_f32(sa, t, p)>. Example: C<my $value = cp_t_f32(35.16504, 10, 1000);>.

=head2 rho_ice / rho_ice_f32

Tells you the density of ice. Call: C<rho_ice(t, p)>. C<t>: Any finite number. C<p>: Any finite number, 0 or more. Returns a Perl number in kg/m^3. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = rho_ice(-10, 1000);>. Single precision call: C<rho_ice_f32(t, p)>. Example: C<my $value = rho_ice_f32(-10, 1000);>.

=head2 entropy_ice / entropy_ice_f32

The specific entropy of ice Ih, C<-g_t>. In J/(kg K). Call: C<entropy_ice(t, p)>. All inputs must be finite. C<p> must be at least zero. Returns a Perl number in J/(kg K). C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = entropy_ice(-10, 1000);>. Single precision call: C<entropy_ice_f32(t, p)>. Example: C<my $value = entropy_ice_f32(-10, 1000);>.

=head2 enthalpy_ice / enthalpy_ice_f32

The specific enthalpy of ice Ih, C<g - (T0 + t) g_t>. In J/kg. Call: C<enthalpy_ice(t, p)>. All inputs must be finite. C<p> must be at least zero. Returns a Perl number in J/kg. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = enthalpy_ice(-10, 1000);>. Single precision call: C<enthalpy_ice_f32(t, p)>. Example: C<my $value = enthalpy_ice_f32(-10, 1000);>.

=head2 internal_energy_ice / internal_energy_ice_f32

The specific internal energy of ice Ih, C<h - (P0 + 10^4 p) g_p>. In J/kg. Call: C<internal_energy_ice(t, p)>. All inputs must be finite. C<p> must be at least zero. Returns a Perl number in J/kg. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = internal_energy_ice(-10, 1000);>. Single precision call: C<internal_energy_ice_f32(t, p)>. Example: C<my $value = internal_energy_ice_f32(-10, 1000);>.

=head2 cp_ice / cp_ice_f32

The isobaric heat capacity of ice Ih, C<-(T0 + t) g_tt>. In J/(kg K). Call: C<cp_ice(t, p)>. All inputs must be finite. C<p> must be at least zero. Returns a Perl number in J/(kg K). C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = cp_ice(-10, 1000);>. Single precision call: C<cp_ice_f32(t, p)>. Example: C<my $value = cp_ice_f32(-10, 1000);>.

=head2 specvol_ice / specvol_ice_f32

The specific volume of ice Ih, C<g_p>. In m^3/kg. Call: C<specvol_ice(t, p)>. All inputs must be finite. C<p> must be at least zero. Returns a Perl number in m^3/kg. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = specvol_ice(-10, 1000);>. Single precision call: C<specvol_ice_f32(t, p)>. Example: C<my $value = specvol_ice_f32(-10, 1000);>.

=head2 alpha_wrt_t_ice / alpha_wrt_t_ice_f32

Thermal expansion coefficient of ice Ih with respect to in-situ temperature. Call: C<alpha_wrt_t_ice(t, p)>. All inputs must be finite. C<p> must be at least zero. Returns a Perl number in 1/K. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = alpha_wrt_t_ice(-10, 1000);>. Single precision call: C<alpha_wrt_t_ice_f32(t, p)>. Example: C<my $value = alpha_wrt_t_ice_f32(-10, 1000);>.

=head2 kappa_t_ice / kappa_t_ice_f32

The isothermal compressibility of ice Ih, C<-g_pp / g_p>. In 1/Pa. Call: C<kappa_t_ice(t, p)>. All inputs must be finite. C<p> must be at least zero. Returns a Perl number in 1/Pa (isothermal). C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = kappa_t_ice(-10, 1000);>. Single precision call: C<kappa_t_ice_f32(t, p)>. Example: C<my $value = kappa_t_ice_f32(-10, 1000);>.

=head2 pt0_from_t_ice / pt0_from_t_ice_f32

Potential temperature of ice Ih at zero sea pressure. Call: C<pt0_from_t_ice(t, p)>. All inputs must be finite. C<p> must be at least zero. Returns a Perl number in degrees C. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. C<NoConvergence> if a search fails. Example: C<my $value = pt0_from_t_ice(-10, 1000);>. Single precision call: C<pt0_from_t_ice_f32(t, p)>. Example: C<my $value = pt0_from_t_ice_f32(-10, 1000);>.

=head2 kappa_ice / kappa_ice_f32

Isentropic compressibility of ice Ih, C<(g_tp^2 - g_tt g_pp)/(g_p g_tt)>, in 1/Pa. Call: C<kappa_ice(t, p)>. All inputs must be finite. C<p> must be at least zero. Returns a Perl number in 1/Pa (isentropic). C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = kappa_ice(-10, 1000);>. Single precision call: C<kappa_ice_f32(t, p)>. Example: C<my $value = kappa_ice_f32(-10, 1000);>.

=head2 sound_speed_ice / sound_speed_ice_f32

Sound speed of ice Ih, C<g_p sqrt(g_tt/(g_tp^2 - g_tt g_pp))>, in m/s. Call: C<sound_speed_ice(t, p)>. All inputs must be finite. C<p> must be at least zero. Returns a Perl number in m/s. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = sound_speed_ice(-10, 1000);>. Single precision call: C<sound_speed_ice_f32(t, p)>. Example: C<my $value = sound_speed_ice_f32(-10, 1000);>.

=head2 adiabatic_lapse_rate_ice / adiabatic_lapse_rate_ice_f32

Adiabatic lapse rate of ice Ih, C<-g_tp/g_tt>, in K/Pa. Call: C<adiabatic_lapse_rate_ice(t, p)>. All inputs must be finite. C<p> must be at least zero. Returns a Perl number in K/Pa. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = adiabatic_lapse_rate_ice(-10, 1000);>. Single precision call: C<adiabatic_lapse_rate_ice_f32(t, p)>. Example: C<my $value = adiabatic_lapse_rate_ice_f32(-10, 1000);>.

=head2 pressure_coefficient_ice / pressure_coefficient_ice_f32

Pressure coefficient of ice Ih, C<-g_tp/g_pp>, in Pa/K. Call: C<pressure_coefficient_ice(t, p)>. All inputs must be finite. C<p> must be at least zero. Returns a Perl number in Pa/K. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = pressure_coefficient_ice(-10, 1000);>. Single precision call: C<pressure_coefficient_ice_f32(t, p)>. Example: C<my $value = pressure_coefficient_ice_f32(-10, 1000);>.

=head2 helmholtz_energy_ice / helmholtz_energy_ice_f32

Specific Helmholtz energy of ice Ih, C<g - (P0 + DBAR_TO_PA p) g_p>, in J/kg. Call: C<helmholtz_energy_ice(t, p)>. All inputs must be finite. C<p> must be at least zero. Returns a Perl number in J/kg. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = helmholtz_energy_ice(-10, 1000);>. Single precision call: C<helmholtz_energy_ice_f32(t, p)>. Example: C<my $value = helmholtz_energy_ice_f32(-10, 1000);>.

=head2 chem_potential_water_ice / chem_potential_water_ice_f32

Chemical potential of water in ice Ih, C<g>, in J/kg. Call: C<chem_potential_water_ice(t, p)>. All inputs must be finite. C<p> must be at least zero. Returns a Perl number in J/kg. C<InvalidInput> for invalid inputs; C<NoValue> for undefined or nonfinite results. Example: C<my $value = chem_potential_water_ice(-10, 1000);>. Single precision call: C<chem_potential_water_ice_f32(t, p)>. Example: C<my $value = chem_potential_water_ice_f32(-10, 1000);>.

=head1 ERRORS

Catch errors with C<eval>. Save C<$@> immediately. Check C<ref> and C<isa> before using accessors. Every nonzero C status throws a subclass of L<Math::RiceMath::Teos10::Error>. The classes below use the prefix C<Math::RiceMath::Teos10::Error::>: C<InvalidInput>: an input is outside its limits or is not finite; C<NoValue>: the result is undefined or not finite; C<NoConvergence>: an internal search did not settle; C<NullPointer>: a required C pointer was null; C<Panic>: an internal Rust fault was caught; C<UnknownError>: the C status is not recognized; C<LibraryNotFound>: lookup found no library file, or the explicit path is invalid. A wrong argument count dies with plain text. Loader failures and missing symbols can also give plain FFI errors. All error objects inherit C<new>, C<throw>, C<message> and the field accessors. They stringify to C<message>. C<new> takes named fields. C<throw> builds that object and dies with it. C<status> is the full C code. C<kind> is its low byte. C<kind_name> is the name. C<field> is the core field name or empty text. C<reason> gives the cause. C<position> is the zero-based C argument position, or -1 when unknown. It includes the profile length argument omitted from Perl calls. The C<set> bitmask identifies valid numeric fields: C<expected> (1), C<found> (2), C<index> (4), C<expected_value> (8), C<found_value> (16). Zero alone does not mean valid.

=head1 NUMBER TYPES AND ACCURACY

Unsuffixed calls pass floating inputs as C<double> and return Perl numbers. C<_f32> calls round floating inputs to C<float> and return Perl numbers. The Rust core controls intermediate arithmetic; some f32 methods use f64 internally. C<ns>, C<nt> and C<np> pass as unsigned 32-bit integers. Supply whole numbers. There is no separate decimal-string or exact-integer API. FFI::Platypus converts Perl scalars to C types. A numeric string is subject to that conversion. Strings do not preserve decimal precision through a floating call. Multiple results use array references. Profiles fill caller-provided arrays and return undef. The module has no formulas. Its tests replay stored rows for f64 and f32 through the C library. The Rust core is checked against high-precision references and the unmodified C<gsw> Python package. Printed example digits are not error bounds. The L<validation report|https://github.com/ricemath/ricemath-teos10/blob/main/docs/validation-report.json> gives the largest error for each function it covers.

=head1 SEE ALSO

L<Math::RiceMath::Teos10::Error>, L<Math::RiceMath::Teos10::FFI>, L<Math::RiceMath>, L<https://github.com/ricemath/ricemath-teos10/blob/HEAD/docs/perl.md>, L<https://ricemath.com/>.

=head1 SUPPORT

Report faults at L<https://github.com/ricemath/ricemath-teos10/issues>. See L<https://metacpan.org/pod/Math::RiceMath::Teos10> for the module page.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0, at your option. L<https://justanyone.com> is the home page of Kevin J. Rice.

=cut
