package Math::RiceMath::Combustion;
use 5.020;
use strict;
use warnings;
use Exporter qw(import);
use Symbol   qw(qualify_to_ref);
use Math::RiceMath::Combustion::FFI;
our $VERSION = 'v0.1.2';
our @EXPORT_OK;
our @FUNCTIONS = (
    'solve_dense void n a b',
    'equilibrium_work_len scalar elements species',
    'equilibrium_tp Equilibrium system t p_ratio options n work',
    'mixture_cp_r scalar thermo n t',
    'mixture_h_r scalar thermo n t',
    'mixture_s_r scalar thermo n t p_ratio',
    'temperature_from_enthalpy scalar thermo n h_r',
    'temperature_from_entropy scalar thermo n s_r p_ratio',
    'equilibrium_hp Equilibrium system h_r p_ratio options n work',
    'equilibrium_sp Equilibrium system s_r p_ratio options n work',
    'mixture_u_r scalar thermo n t',
    'flame_temperature_hp scalar thermo reactants t_reactants products',
    'flame_temperature_uv scalar thermo reactants t_reactants products',
    'explosion_pressure_ratio scalar reactants t_reactants products t_products',
    'flame_temperature_hp_loss scalar thermo reactants t_reactants products heat_loss_r',
    'preheat_temperature_hp scalar thermo reactants products t_flame',
    'cj_detonation Detonation gamma q_rt',
    'element_totals void formula n b',
    'stoichiometric_ratio scalar valence fuel oxidizer',
    'equivalence_ratio scalar valence fuel oxidizer ratio',
    'reaction_h_r scalar thermo nu t',
    'reaction_ln_kp scalar thermo nu t',
    'reaction_s_r scalar thermo nu t',
    'reaction_cp_r scalar thermo nu t',
    'reaction_ln_kc scalar thermo nu t p_ref',
    'arrhenius_rate scalar a b ea_r t',
    'reverse_rate_constant scalar kf ln_kc',
    'rate_of_progress scalar kf kr conc nu',
    'frozen_gamma scalar thermo n t',
    'frozen_sound_speed scalar thermo n molar_mass t',
    'rocket_frozen Rocket thermo n molar_mass t_c pc_pe',
    'characteristic_velocity scalar gamma r_specific t_c',
    'thrust_coefficient scalar gamma pe_pc ambient_pc area_ratio',
    'exhaust_velocity scalar gamma r_specific t_c pe_pc',
    'area_ratio_from_mach scalar gamma mach',
    'pressure_ratio_from_mach scalar gamma mach',
    'mach_from_area_ratio scalar gamma area_ratio supersonic',
    'normal_shock Shock gamma mach',
    'mach_from_shock_pressure_ratio scalar gamma p2_p1',
    'rocket_shifting Rocket system molar_mass h_r pc_ratio pc_pe options n work',
);

for my $row (@FUNCTIONS) {
    my ( $name, $result, @keys ) = split /\s+/xms, $row;
    for my $suffix ( '', '_f32' ) {
        my $call;
        push @EXPORT_OK, $name . $suffix;
        *{ qualify_to_ref( $name . $suffix, __PACKAGE__ ) } = sub {
            $call //= Math::RiceMath::Combustion::FFI::make_function( $name, \@keys, $result,
                $suffix );
            return $call->(@_);
        };
    }
}
1;
__END__
=head1 NAME

Math::RiceMath::Combustion - Ideal-gas combustion thermochemistry through the C library

=head1 SYNOPSIS

    use Math::RiceMath::Combustion qw(cj_detonation);
    my $state = cj_detonation(1.4, 2);

=head1 DESCRIPTION

Positional arguments use array references for slices and hashes for system/options. Mutable arrays update even on errors; returns are scalars, struct hashes or void (solve_dense and element_totals). The _f32 twins use single precision.
Thermo is an array of hashes with ctx (optional), t_low, t_high, eval. The callback (ctx, kind, t) returns cp/R, h/(Rt), s/R, g/(Rt) for kinds 0..3 and must not die. System has thermo, formula, b; options has tol, max_iter.
Rocket returns t_chamber, t_throat, pt_pc, t_exit, velocity_exit, area_ratio, cstar, cf, isp_vacuum. Normal shock returns mach, p_ratio, rho_ratio, t_ratio, p0_ratio. The supersonic selector is an integer (0 or 1); ambient_pc is the ambient/chamber pressure ratio.
Keep buffers disjoint. No species data is included. RICEMATH_COMBUSTION_LIB overrides the target/release library under the repository.

=head1 FUNCTIONS

    solve_dense(n, a, b), solve_dense_f32
    equilibrium_work_len(elements, species), equilibrium_work_len_f32
    equilibrium_tp(system, t, p_ratio, options, n, work), equilibrium_tp_f32
    mixture_cp_r(thermo, n, t), mixture_cp_r_f32
    mixture_h_r(thermo, n, t), mixture_h_r_f32
    mixture_s_r(thermo, n, t, p_ratio), mixture_s_r_f32
    temperature_from_enthalpy(thermo, n, h_r), temperature_from_enthalpy_f32
    temperature_from_entropy(thermo, n, s_r, p_ratio), temperature_from_entropy_f32
    equilibrium_hp(system, h_r, p_ratio, options, n, work), equilibrium_hp_f32
    equilibrium_sp(system, s_r, p_ratio, options, n, work), equilibrium_sp_f32
    mixture_u_r(thermo, n, t), mixture_u_r_f32
    flame_temperature_hp(thermo, reactants, t_reactants, products), flame_temperature_hp_f32
    flame_temperature_uv(thermo, reactants, t_reactants, products), flame_temperature_uv_f32
    explosion_pressure_ratio(reactants, t_reactants, products, t_products), explosion_pressure_ratio_f32
    flame_temperature_hp_loss(thermo, reactants, t_reactants, products, heat_loss_r), flame_temperature_hp_loss_f32
    preheat_temperature_hp(thermo, reactants, products, t_flame), preheat_temperature_hp_f32
    cj_detonation(gamma, q_rt), cj_detonation_f32
    element_totals(formula, n, b), element_totals_f32
    stoichiometric_ratio(valence, fuel, oxidizer), stoichiometric_ratio_f32
    equivalence_ratio(valence, fuel, oxidizer, ratio), equivalence_ratio_f32
    reaction_h_r(thermo, nu, t), reaction_h_r_f32
    reaction_ln_kp(thermo, nu, t), reaction_ln_kp_f32
    reaction_s_r(thermo, nu, t), reaction_s_r_f32
    reaction_cp_r(thermo, nu, t), reaction_cp_r_f32
    reaction_ln_kc(thermo, nu, t, p_ref), reaction_ln_kc_f32
    arrhenius_rate(a, b, ea_r, t), arrhenius_rate_f32
    reverse_rate_constant(kf, ln_kc), reverse_rate_constant_f32
    rate_of_progress(kf, kr, conc, nu), rate_of_progress_f32
    frozen_gamma(thermo, n, t), frozen_gamma_f32
    frozen_sound_speed(thermo, n, molar_mass, t), frozen_sound_speed_f32
    rocket_frozen(thermo, n, molar_mass, t_c, pc_pe), rocket_frozen_f32
    characteristic_velocity(gamma, r_specific, t_c), characteristic_velocity_f32
    thrust_coefficient(gamma, pe_pc, ambient_pc, area_ratio), thrust_coefficient_f32
    exhaust_velocity(gamma, r_specific, t_c, pe_pc), exhaust_velocity_f32
    area_ratio_from_mach(gamma, mach), area_ratio_from_mach_f32
    pressure_ratio_from_mach(gamma, mach), pressure_ratio_from_mach_f32
    mach_from_area_ratio(gamma, area_ratio, supersonic), mach_from_area_ratio_f32
    normal_shock(gamma, mach), normal_shock_f32
    mach_from_shock_pressure_ratio(gamma, p2_p1), mach_from_shock_pressure_ratio_f32
    rocket_shifting(system, molar_mass, h_r, pc_ratio, pc_pe, options, n, work), rocket_shifting_f32

=head1 ERRORS

Throws Error subclasses InvalidInput, OutOfRange, NoSolution, NoConvergence, Singular, NullPointer, Panic, UnknownError, or LibraryNotFound (both search paths).
Accessors: status (C code), kind, kind_name, field, reason, position (zero-based C argument; -1 if absent), expected, found, index, expected_value, found_value. Unset numbers are undef; each call owns its detail and errors stringify.

=head1 LICENSE

MIT OR Apache-2.0. Copyright Kevin J. Rice.

=cut
