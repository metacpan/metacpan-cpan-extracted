package Math::RiceMath::EnergyBasic;
use strict;
use warnings;
use Symbol qw(qualify_to_ref);
use Exporter 'import';
use Math::RiceMath::EnergyBasic::FFI;
our $VERSION = 'v0.1.2';
our @EXPORT_OK;
my @table = (
    [ 'balance_point',               [qw(t_set gains ua)] ],
    [ 'degree_day_energy',           [qw(ua degree_days efficiency)] ],
    [ 'ua_from_energy',              [qw(energy degree_days efficiency)] ],
    [ 'hdd_single_triangle',         [qw(t_min t_max base)] ],
    [ 'hdd_double_triangle',         [qw(t_min t_max t_min_next base)] ],
    [ 'hdd_mean',                    [qw(t_min t_max base)] ],
    [ 'hdd_met_office',              [qw(t_min t_max base)] ],
    [ 'cdd_single_triangle',         [qw(t_min t_max base)] ],
    [ 'cdd_double_triangle',         [qw(t_min t_max t_min_next base)] ],
    [ 'cdd_mean',                    [qw(t_min t_max base)] ],
    [ 'cdd_met_office',              [qw(t_min t_max base)] ],
    [ 'power_law_fit',               [qw(dp q)] ],
    [ 'degree_day_regression',       [qw(t_mean energy base kind)] ],
    [ 'variable_base_fit',           [qw(t_mean energy kind base_lo base_hi steps)] ],
    [ 'sherman_grimsrud_flow',       [qw(ela dt wind c_stack c_wind)] ],
    [ 'enhanced_flow',               [qw(c n dt wind c_stack c_wind shelter)] ],
    [ 'air_changes_per_hour',        [qw(flow volume)] ],
    [ 'ach_from_decay',              [qw(c0 c1 c_out dt)] ],
    [ 'ach_from_decay_series',       [qw(times conc c_out)] ],
    [ 'ach_from_constant_injection', [qw(rate conc c_out volume)] ],
    [ 'hdd_monthly_erbs',            [qw(t_mean sigma base days)] ],
    [ 'hdd_monthly_hitchin',         [qw(t_mean base k days)] ],
    [ 'cdd_monthly_erbs',            [qw(t_mean sigma base days)] ],
    [ 'cdd_monthly_hitchin',         [qw(t_mean base k days)] ],
    [ 'degree_days_hitchin_months',  [qw(months base k kind)] ],
    [ 'stack_pressure',              [qw(rho_out g height t_in t_out)] ],
    [ 'wind_pressure',               [qw(rho cp speed)] ],
    [ 'wind_speed_power_law',        [qw(speed_ref z_ref z alpha)] ],
    [ 'wind_speed_log_law',          [qw(speed_ref z_ref z z0)] ],
    [ 'wind_speed_site',             [qw(speed_met z_met alpha_met delta_met z alpha delta)] ],
    [ 'wind_pressure_at_height',     [qw(rho cp speed_ref z_ref z alpha)] ],
    [ 'power_law_flow',              [qw(c n dp)] ],
    [ 'leakage_area',                [qw(c n dp_ref rho cd)] ],
    [ 'superpose_flows',             [qw(q_stack q_wind n b)] ],
    [ 'neutral_level',               [qw(leaks rho_out g t_in t_out)] ],
    [ 'stack_flows',                 [qw(leaks rho_out g t_in t_out out)] ],
    [ 'rc1_time_constant',           [qw(r c)] ],
    [ 'rc1_steady',                  [qw(r t_out q)] ],
    [ 'rc1_step',                    [qw(r c dt t0 t_out q)] ],
    [ 'rc1_heat_for_setpoint',       [qw(r c dt t0 t_out t_set)] ],
    [ 'rc1_simulate',                [qw(r c dt t0 t_out q out)] ],
    [ 'rc1_heat_for_setpoints',      [qw(r c dt t0 t_out t_set out)] ],
    [ 'two_node_steady',             [qw(net t_out q_air q_mass)] ],
    [ 'two_node_time_constants',     [qw(net)] ],
    [ 'two_node_step',               [qw(net dt state t_out q_air q_mass)] ],
    [ 'two_node_simulate',           [qw(net dt state t_out q_air q_mass out)] ],
    [ 'hdd_single_sine',             [qw(t_min t_max base)] ],
    [ 'cdd_single_sine',             [qw(t_min t_max base)] ],
    [ 'hdd_double_sine',             [qw(t_min t_max t_min_next base)] ],
    [ 'cdd_double_sine',             [qw(t_min t_max t_min_next base)] ],
    [ 'cdd_single_sine_horizontal',  [qw(t_min t_max base upper)] ],
    [ 'cdd_single_sine_vertical',    [qw(t_min t_max base upper)] ],
    [ 'cdd_double_sine_horizontal',  [qw(t_min t_max t_min_next base upper)] ],
    [ 'cdd_double_sine_vertical',    [qw(t_min t_max t_min_next base upper)] ],
    [ 'hdd_hourly',                  [qw(temps base)] ],
    [ 'cdd_hourly',                  [qw(temps base)] ],
    [ 'degree_day_sum',              [qw(days base kind method)] ],
    [ 'temperature_bins',            [qw(temps lowest width hours)] ],
    [ 'degree_days_from_bins',       [qw(bin_temps hours base kind)] ],
    [ 'bin_energy',                  [qw(bin_temps hours ua balance efficiency)] ],
);

for my $row (@table) {
    my ( $name, $args ) = @{$row};
    for my $single ( 0, 1 ) {
        my $public = $name . ( $single ? '_f32' : q{} );
        push @EXPORT_OK, $public;
        my $bound;
        *{ qualify_to_ref( $public, __PACKAGE__ ) } = sub {
            $bound //= Math::RiceMath::EnergyBasic::FFI::make_function( $public, $args, $single );
            return $bound->(@_);
        };
    }
}
1;
__END__
=head1 NAME

Math::RiceMath::EnergyBasic - Building degree days, energy, air flow and thermal models

=head1 VERSION

Version v0.1.2.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::EnergyBasic qw(balance_point hdd_met_office degree_day_energy);
    my $base = balance_point(20, 200, 100);
    my $days = hdd_met_office(5, 20, 15.5);
    printf "Base: %.3f\nDegree days: %.3f\nEnergy: %.3f Wh\n",
        $base, $days, degree_day_energy(100, $days, 1);

This prints a base of 18.000, degree days of 4.125 and energy of 9900.000 Wh.

=head1 DESCRIPTION

Calculate heating and cooling degree days, balance temperatures and energy use. Calculate infiltration, air changes, wind and stack pressure, and leakage flow. Fit measured data. Advance one-node and two-node thermal models. The module calls the verified Rust core through the C<ricemath-energy-basic-capi> C shared library via L<FFI::Platypus>. Get prebuilt binaries at L<https://github.com/ricemath/ricemath-energy-basic/releases>. Set C<RICEMATH_ENERGYBASIC_LIB> to select a library file.

=head1 INSTALLATION

Use Perl 5.20 or later and FFI::Platypus 2.00 or later. Tests also need Test2::V0. The CPAN tarball does not contain the native library. First, get the prebuilt C<ricemath-energy-basic-capi> shared library for your platform from L<https://github.com/ricemath/ricemath-energy-basic/releases>. Install it in a library search directory. Or set C<RICEMATH_ENERGYBASIC_LIB> to its absolute path. File names are C<libricemath_energy_basic_capi.so> on Linux, C<libricemath_energy_basic_capi.dylib> on macOS, and C<ricemath_energy_basic_capi.dll> or C<libricemath_energy_basic_capi.dll> on Windows.

Then install the Perl distribution:

    cpanm Math::RiceMath::EnergyBasic

The loader checks the override first. C<RICEMATH_ENERGY_BASIC_LIB> is the older alias. It then checks Alien::RiceMath, the distribution share directory, FFI::CheckLib, system paths and the checkout build, in that order. A prebuilt library needs no Rust compiler.

=head1 EXPORTS

Nothing is exported by default. All names below are in C<@EXPORT_OK>. Import only the functions you use:

    use Math::RiceMath::EnergyBasic qw(balance_point balance_point_f32);

=head1 FUNCTIONS

Each heading names the double-precision function and its C<_f32> twin. Both use the same arguments, domains, return types and errors. The twin rounds real inputs and calculates in single precision. Call forms below use positional arguments. Inputs are Perl numbers unless an array or hash is specified. Every real input must be finite. Positive means greater than 0; nonnegative includes 0. Use consistent units. Each entry returns a Perl number unless it states a reference type.

Each entry can throw C<Math::RiceMath::EnergyBasic::Error::InvalidInput> for a domain or length violation, and C<Math::RiceMath::EnergyBasic::Error::NoValue> for overflow or no finite solution. Additional causes are given below. Loader and binding failures in C<ERRORS> apply to every function.

C<kind> is 0 for heating or 1 for cooling. C<method> is 0 for mean, 1 for Met Office or 2 for single sine. List inputs are array references. Pair and triple lists contain array references. C<net> is a hash reference with positive C<c_air> and C<c_mass>, and nonnegative C<g_air_out>, C<g_air_mass> and C<g_mass_out>. Both nodes need a path to outside. With J/K and W/K, RC time is in seconds.

Examples assume that you imported the named function. Network examples use:

    my $net = { c_air => 200000, c_mass => 5000000,
        g_air_out => 50, g_air_mass => 200, g_mass_out => 20 };

=head2 balance_point / balance_point_f32

C<balance_point($t_set, $gains, $ua)>. Balance temperature: setpoint minus gains / ua. C<t_set> and C<gains> may have either sign. C<ua> must be positive. The common errors above apply. Example: C<my $value = balance_point(20, 200, 100);>. Single-precision example: C<my $value = balance_point_f32(20, 200, 100);>.

=head2 degree_day_energy / degree_day_energy_f32

C<degree_day_energy($ua, $degree_days, $efficiency)>. Input energy: 24 ua degree_days / efficiency. C<ua> and C<degree_days> must be nonnegative. C<efficiency> must be positive and may exceed 1. With W/K and kelvin days, the result is Wh. The common errors above apply. Example: C<my $value = degree_day_energy(100, 2500, 0.9);>. Single-precision example: C<my $value = degree_day_energy_f32(100, 2500, 0.9);>.

=head2 ua_from_energy / ua_from_energy_f32

C<ua_from_energy($energy, $degree_days, $efficiency)>. Heat loss coefficient, inverse of energy. C<energy> must be nonnegative. C<degree_days> and C<efficiency> must be positive. With Wh and kelvin days, the result is W/K. The common errors above apply. Example: C<my $value = ua_from_energy(6000000, 2500, 0.9);>. Single-precision example: C<my $value = ua_from_energy_f32(6000000, 2500, 0.9);>.

=head2 hdd_single_triangle / hdd_single_triangle_f32

C<hdd_single_triangle($t_min, $t_max, $base)>. Single-triangle heating degree days. C<t_min>, C<t_max> and C<base> are temperatures on one scale. C<t_max> must be at least C<t_min>. Returns scalar degree days. The common errors above apply. Example: C<my $value = hdd_single_triangle(5, 20, 15.5);>. Single-precision example: C<my $value = hdd_single_triangle_f32(5, 20, 15.5);>.

=head2 hdd_double_triangle / hdd_double_triangle_f32

C<hdd_double_triangle($t_min, $t_max, $t_min_next, $base)>. Double-triangle heating degree days. C<t_min>, C<t_max> and C<base> are temperatures on one scale. C<t_max> must be at least C<t_min>. C<t_min_next> is the next minimum and must be at most C<t_max>. Returns scalar degree days. The common errors above apply. Example: C<my $value = hdd_double_triangle(5, 20, 7, 15.5);>. Single-precision example: C<my $value = hdd_double_triangle_f32(5, 20, 7, 15.5);>.

=head2 hdd_mean / hdd_mean_f32

C<hdd_mean($t_min, $t_max, $base)>. Heating degree days, mean method. C<t_min>, C<t_max> and C<base> are temperatures on one scale. C<t_max> must be at least C<t_min>. Returns scalar degree days. The common errors above apply. Example: C<my $value = hdd_mean(5, 20, 15.5);>. Single-precision example: C<my $value = hdd_mean_f32(5, 20, 15.5);>.

=head2 hdd_met_office / hdd_met_office_f32

C<hdd_met_office($t_min, $t_max, $base)>. Heating degree days, four-case method. C<t_min>, C<t_max> and C<base> are temperatures on one scale. C<t_max> must be at least C<t_min>. Returns scalar degree days. The common errors above apply. Example: C<my $value = hdd_met_office(5, 20, 15.5);>. Single-precision example: C<my $value = hdd_met_office_f32(5, 20, 15.5);>.

=head2 cdd_single_triangle / cdd_single_triangle_f32

C<cdd_single_triangle($t_min, $t_max, $base)>. Single-triangle cooling degree days. C<t_min>, C<t_max> and C<base> are temperatures on one scale. C<t_max> must be at least C<t_min>. Returns scalar degree days. The common errors above apply. Example: C<my $value = cdd_single_triangle(5, 20, 15.5);>. Single-precision example: C<my $value = cdd_single_triangle_f32(5, 20, 15.5);>.

=head2 cdd_double_triangle / cdd_double_triangle_f32

C<cdd_double_triangle($t_min, $t_max, $t_min_next, $base)>. Double-triangle cooling degree days. C<t_min>, C<t_max> and C<base> are temperatures on one scale. C<t_max> must be at least C<t_min>. C<t_min_next> is the next minimum and must be at most C<t_max>. Returns scalar degree days. The common errors above apply. Example: C<my $value = cdd_double_triangle(5, 20, 7, 15.5);>. Single-precision example: C<my $value = cdd_double_triangle_f32(5, 20, 7, 15.5);>.

=head2 cdd_mean / cdd_mean_f32

C<cdd_mean($t_min, $t_max, $base)>. Cooling degree days, mean method. C<t_min>, C<t_max> and C<base> are temperatures on one scale. C<t_max> must be at least C<t_min>. Returns scalar degree days. The common errors above apply. Example: C<my $value = cdd_mean(5, 20, 15.5);>. Single-precision example: C<my $value = cdd_mean_f32(5, 20, 15.5);>.

=head2 cdd_met_office / cdd_met_office_f32

C<cdd_met_office($t_min, $t_max, $base)>. Cooling degree days, four-case method. C<t_min>, C<t_max> and C<base> are temperatures on one scale. C<t_max> must be at least C<t_min>. Returns scalar degree days. The common errors above apply. Example: C<my $value = cdd_met_office(5, 20, 15.5);>. Single-precision example: C<my $value = cdd_met_office_f32(5, 20, 15.5);>.

=head2 power_law_fit / power_law_fit_f32

C<power_law_fit($dp, $q)>. Hash reference: C<c>, C<n>, C<r_squared> (log space). C<dp> and C<q> are arrays of the same length, with at least 2 positive values. Returns a hash with C<c>, C<n> and C<r_squared> in log space. Equal pressures give NoValue. The fitted exponent is not limited to (0, 1]. The common errors above apply. Example: C<my $value = power_law_fit([1, 4, 9], [2, 4, 6]);>. Single-precision example: C<my $value = power_law_fit_f32([1, 4, 9], [2, 4, 6]);>.

=head2 degree_day_regression / degree_day_regression_f32

C<degree_day_regression($t_mean, $energy, $base, $kind)>. Hash reference: C<intercept>, C<slope>, C<r_squared>. C<t_mean> and C<energy> are arrays of the same length, with at least 3 values for equal periods. C<base> is a temperature. C<kind> is 0 or 1. Returns a hash with C<intercept>, C<slope> and C<r_squared>. Degrees without spread give NoValue. The common errors above apply. Example: C<my $value = degree_day_regression([5, 10, 20], [23, 13, 3], 15, 0);>. Single-precision example: C<my $value = degree_day_regression_f32([5, 10, 20], [23, 13, 3], 15, 0);>.

=head2 variable_base_fit / variable_base_fit_f32

C<variable_base_fit($t_mean, $energy, $kind, $base_lo, $base_hi, $steps)>. Hash reference: C<base>, C<intercept>, C<slope>, C<r_squared>. C<t_mean> and C<energy> follow C<degree_day_regression>. C<kind> is 0 or 1. C<base_hi> must exceed C<base_lo>. C<steps> is an integer of at least 2. Returns a hash with C<base>, C<intercept>, C<slope> and C<r_squared>. No grid base with spread gives NoValue. A coarse grid can miss a narrow best base. The common errors above apply. Example: C<my $value = variable_base_fit([0, 5, 10, 14, 18, 22], [33, 23, 13, 5, 3, 3], 0, 5, 25, 20);>. Single-precision example: C<my $value = variable_base_fit_f32([0, 5, 10, 14, 18, 22], [33, 23, 13, 5, 3, 3], 0, 5, 25, 20);>.

=head2 sherman_grimsrud_flow / sherman_grimsrud_flow_f32

C<sherman_grimsrud_flow($ela, $dt, $wind, $c_stack, $c_wind)>. Basic infiltration flow. C<ela>, C<wind>, C<c_stack> and C<c_wind> must be nonnegative. C<dt> is the temperature difference and may have either sign. Supply coefficients in compatible units. The common errors above apply. Example: C<my $value = sherman_grimsrud_flow(100, -16, 3, 1, 1);>. Single-precision example: C<my $value = sherman_grimsrud_flow_f32(100, -16, 3, 1, 1);>.

=head2 enhanced_flow / enhanced_flow_f32

C<enhanced_flow($c, $n, $dt, $wind, $c_stack, $c_wind, $shelter)>. Enhanced infiltration flow. C<c>, C<wind>, C<c_stack>, C<c_wind> and C<shelter> must be nonnegative. C<n> must be greater than 0 and at most 1. C<dt> may have either sign. Supply coefficients in compatible units. The common errors above apply. Example: C<my $value = enhanced_flow(2, 0.5, 16, 0, 1, 0, 1);>. Single-precision example: C<my $value = enhanced_flow_f32(2, 0.5, 16, 0, 1, 0, 1);>.

=head2 air_changes_per_hour / air_changes_per_hour_f32

C<air_changes_per_hour($flow, $volume)>. 3600 flow / volume. C<flow> must be nonnegative, in volume per second. C<volume> must be positive in the same volume unit. Returns changes per hour. The common errors above apply. Example: C<my $value = air_changes_per_hour(0.05, 300);>. Single-precision example: C<my $value = air_changes_per_hour_f32(0.05, 300);>.

=head2 ach_from_decay / ach_from_decay_f32

C<ach_from_decay($c0, $c1, $c_out, $dt)>. Decay rate per unit of dt. C<c0> and C<c1> must exceed the outdoor concentration C<c_out>. C<dt> must be positive. Returns a scalar rate per unit of C<dt>; a rising concentration gives a negative rate. The common errors above apply. Example: C<my $value = ach_from_decay(1000, 500, 0, 2);>. Single-precision example: C<my $value = ach_from_decay_f32(1000, 500, 0, 2);>.

=head2 ach_from_decay_series / ach_from_decay_series_f32

C<ach_from_decay_series($times, $conc, $c_out)>. Decay rate per unit of times. C<times> and C<conc> are arrays of the same length, with at least 2 values. Times must have spread. Each concentration must exceed C<c_out>. Returns minus the fitted log-concentration slope per time unit. The common errors above apply. Example: C<my $value = ach_from_decay_series([0, 1, 2], [8, 4, 2], 0);>. Single-precision example: C<my $value = ach_from_decay_series_f32([0, 1, 2], [8, 4, 2], 0);>.

=head2 ach_from_constant_injection / ach_from_constant_injection_f32

C<ach_from_constant_injection($rate, $conc, $c_out, $volume)>. Constant-injection air change rate. C<rate> and C<volume> must be positive. C<conc> must exceed C<c_out>. Concentration and injection units must agree. Returns a scalar rate per time unit used by C<rate>. The common errors above apply. Example: C<my $value = ach_from_constant_injection(2, 5, 1, 100);>. Single-precision example: C<my $value = ach_from_constant_injection_f32(2, 5, 1, 100);>.

=head2 hdd_monthly_erbs / hdd_monthly_erbs_f32

C<hdd_monthly_erbs($t_mean, $sigma, $base, $days)>. Monthly heating degree days, Erbs. C<t_mean> and C<base> are temperatures. C<sigma> and C<days> must be positive. C<sigma> is the standard deviation of daily means. Returns scalar degree days. The common errors above apply. Example: C<my $value = hdd_monthly_erbs(10, 3, 18, 30);>. Single-precision example: C<my $value = hdd_monthly_erbs_f32(10, 3, 18, 30);>.

=head2 hdd_monthly_hitchin / hdd_monthly_hitchin_f32

C<hdd_monthly_hitchin($t_mean, $base, $k, $days)>. Hitchin heating degree days. C<t_mean> and C<base> are temperatures. C<k> and C<days> must be positive. C<k> uses inverse temperature units. At the base, degree days equal days / k. Returns scalar degree days. The common errors above apply. Example: C<my $value = hdd_monthly_hitchin(18, 18, 0.5, 30);>. Single-precision example: C<my $value = hdd_monthly_hitchin_f32(18, 18, 0.5, 30);>.

=head2 cdd_monthly_erbs / cdd_monthly_erbs_f32

C<cdd_monthly_erbs($t_mean, $sigma, $base, $days)>. Monthly cooling degree days, Erbs. C<t_mean> and C<base> are temperatures. C<sigma> and C<days> must be positive. C<sigma> is the standard deviation of daily means. Returns scalar degree days. The common errors above apply. Example: C<my $value = cdd_monthly_erbs(10, 3, 18, 30);>. Single-precision example: C<my $value = cdd_monthly_erbs_f32(10, 3, 18, 30);>.

=head2 cdd_monthly_hitchin / cdd_monthly_hitchin_f32

C<cdd_monthly_hitchin($t_mean, $base, $k, $days)>. Hitchin cooling degree days. C<t_mean> and C<base> are temperatures. C<k> and C<days> must be positive. C<k> uses inverse temperature units. At the base, degree days equal days / k. Returns scalar degree days. The common errors above apply. Example: C<my $value = cdd_monthly_hitchin(18, 18, 0.5, 30);>. Single-precision example: C<my $value = cdd_monthly_hitchin_f32(18, 18, 0.5, 30);>.

=head2 degree_days_hitchin_months / degree_days_hitchin_months_f32

C<degree_days_hitchin_months($months, $base, $k, $kind)>. Sum over n adjacent [mean temperature, days] pairs. C<months> is a nonempty array of [mean temperature, days] pairs. Each duration and C<k> must be positive. C<base> is a temperature. C<kind> is 0 or 1. Returns scalar degree days. The common errors above apply. Example: C<my $value = degree_days_hitchin_months([[18, 30]], 18, 0.5, 0);>. Single-precision example: C<my $value = degree_days_hitchin_months_f32([[18, 30]], 18, 0.5, 0);>.

=head2 stack_pressure / stack_pressure_f32

C<stack_pressure($rho_out, $g, $height, $t_in, $t_out)>. Signed stack pressure difference. C<rho_out> and C<g> must be positive. C<height> is measured from the neutral plane and may have either sign. C<t_in> and C<t_out> must be positive absolute temperatures. Returns signed pressure. The common errors above apply. Example: C<my $value = stack_pressure(1.2, 9.81, 2.5, 293.15, 273.15);>. Single-precision example: C<my $value = stack_pressure_f32(1.2, 9.81, 2.5, 293.15, 273.15);>.

=head2 wind_pressure / wind_pressure_f32

C<wind_pressure($rho, $cp, $speed)>. Signed wind pressure difference. C<rho> must be positive. C<cp> may have either sign. C<speed> must be nonnegative. Returns signed pressure. The common errors above apply. Example: C<my $value = wind_pressure(1.2, 0.6, 5);>. Single-precision example: C<my $value = wind_pressure_f32(1.2, 0.6, 5);>.

=head2 wind_speed_power_law / wind_speed_power_law_f32

C<wind_speed_power_law($speed_ref, $z_ref, $z, $alpha)>. Power-law wind profile. C<speed_ref> and C<alpha> must be nonnegative. C<z_ref> and C<z> must be positive. Returns speed in the reference speed unit. The common errors above apply. Example: C<my $value = wind_speed_power_law(4, 10, 10, 0.2);>. Single-precision example: C<my $value = wind_speed_power_law_f32(4, 10, 10, 0.2);>.

=head2 wind_speed_log_law / wind_speed_log_law_f32

C<wind_speed_log_law($speed_ref, $z_ref, $z, $z0)>. Logarithmic wind profile. C<speed_ref> must be nonnegative. C<z0> must be positive. C<z_ref> and C<z> must exceed C<z0>. Returns speed in the reference speed unit. The common errors above apply. Example: C<my $value = wind_speed_log_law(3, 10, 10, 0.1);>. Single-precision example: C<my $value = wind_speed_log_law_f32(3, 10, 10, 0.1);>.

=head2 wind_speed_site / wind_speed_site_f32

C<wind_speed_site($speed_met, $z_met, $alpha_met, $delta_met, $z, $alpha, $delta)>. Site wind profile. C<speed_met>, C<alpha_met> and C<alpha> must be nonnegative. C<z_met>, C<delta_met>, C<z> and C<delta> must be positive. Returns speed in the input speed unit. The common errors above apply. Example: C<my $value = wind_speed_site(5, 10, 0.2, 2, 10, 0.2, 2);>. Single-precision example: C<my $value = wind_speed_site_f32(5, 10, 0.2, 2, 10, 0.2, 2);>.

=head2 wind_pressure_at_height / wind_pressure_at_height_f32

C<wind_pressure_at_height($rho, $cp, $speed_ref, $z_ref, $z, $alpha)>. Wind pressure at height. C<rho> must be positive. C<cp> may have either sign. C<speed_ref> and C<alpha> must be nonnegative. C<z_ref> and C<z> must be positive. Returns signed pressure. The common errors above apply. Example: C<my $value = wind_pressure_at_height(1.2, 0.6, 5, 10, 10, 0.2);>. Single-precision example: C<my $value = wind_pressure_at_height_f32(1.2, 0.6, 5, 10, 10, 0.2);>.

=head2 power_law_flow / power_law_flow_f32

C<power_law_flow($c, $n, $dp)>. Signed flow: sign(dp) c abs(dp)^n. C<c> must be nonnegative. C<n> must be greater than 0 and at most 1. C<dp> may have either sign. Returns a scalar flow with the sign of C<dp>. The common errors above apply. Example: C<my $value = power_law_flow(0.02, 0.65, -4);>. Single-precision example: C<my $value = power_law_flow_f32(0.02, 0.65, -4);>.

=head2 leakage_area / leakage_area_f32

C<leakage_area($c, $n, $dp_ref, $rho, $cd)>. Leakage area at reference pressure. C<c> must be nonnegative. C<n> must be greater than 0 and at most 1. C<dp_ref>, C<rho> and C<cd> must be positive. Returns area in the units set by the inputs. The common errors above apply. Example: C<my $value = leakage_area(0.02, 0.65, 4, 1.2, 0.6);>. Single-precision example: C<my $value = leakage_area_f32(0.02, 0.65, 4, 1.2, 0.6);>.

=head2 superpose_flows / superpose_flows_f32

C<superpose_flows($q_stack, $q_wind, $n, $b)>. Combined stack and wind flow. C<q_stack> and C<q_wind> must be nonnegative. C<n> must be greater than 0 and at most 1. C<b> may have either sign. A negative inner sum gives NoValue. Returns combined scalar flow. The common errors above apply. Example: C<my $value = superpose_flows(0.1, 0.2, 0.65, 0);>. Single-precision example: C<my $value = superpose_flows_f32(0.1, 0.2, 0.65, 0);>.

=head2 neutral_level / neutral_level_f32

C<neutral_level($leaks, $rho_out, $g, $t_in, $t_out)>. Neutral level from leakage triples [z, c, n]. C<leaks> is a nonempty array of [height, coefficient, exponent] triples. Coefficients must be nonnegative; exponents must be greater than 0 and at most 1. C<rho_out>, C<g>, C<t_in> and C<t_out> must be positive; temperatures must be absolute. Equal temperatures, equal heights or no active leak give NoValue. Returns the neutral height. The common errors above apply. Example: C<my $value = neutral_level([[0, 0.02, 0.5], [4, 0.02, 0.5]], 1.2, 9.81, 300, 280);>. Single-precision example: C<my $value = neutral_level_f32([[0, 0.02, 0.5], [4, 0.02, 0.5]], 1.2, 9.81, 300, 280);>.

=head2 stack_flows / stack_flows_f32

C<stack_flows($leaks, $rho_out, $g, $t_in, $t_out, $out)>. Scalar total inflow; fills caller C<out> with signed opening flows. Inputs follow C<neutral_level>. C<out> is an array with at least one slot per leak. Fills it with outward-positive signed flows on success. Returns the scalar total inflow magnitude. The errors of C<neutral_level> also apply. The common errors above apply. Example: C<my $value = stack_flows([[0, 0.02, 0.5], [4, 0.02, 0.5]], 1.2, 9.81, 300, 280, [0, 0]);>. Single-precision example: C<my $value = stack_flows_f32([[0, 0.02, 0.5], [4, 0.02, 0.5]], 1.2, 9.81, 300, 280, [0, 0]);>.

=head2 rc1_time_constant / rc1_time_constant_f32

C<rc1_time_constant($r, $c)>. Time constant r c. C<r> and C<c> must be positive. Returns a scalar time constant; K/W and J/K give seconds. The common errors above apply. Example: C<my $value = rc1_time_constant(0.01, 1000000);>. Single-precision example: C<my $value = rc1_time_constant_f32(0.01, 1000000);>.

=head2 rc1_steady / rc1_steady_f32

C<rc1_steady($r, $t_out, $q)>. Steady temperature. C<r> must be positive. C<t_out> and C<q> may have either sign. Returns the scalar equilibrium temperature. The common errors above apply. Example: C<my $value = rc1_steady(0.01, 5, 1500);>. Single-precision example: C<my $value = rc1_steady_f32(0.01, 5, 1500);>.

=head2 rc1_step / rc1_step_f32

C<rc1_step($r, $c, $dt, $t0, $t_out, $q)>. Temperature after exact constant-input step. C<r> and C<c> must be positive. C<dt> must be nonnegative. C<t0> and C<t_out> are temperatures; C<q> is heat input. Returns the scalar end temperature. K/W, J/K and W require seconds. The common errors above apply. Example: C<my $value = rc1_step(0.01, 1000000, 3600, 20, 5, 1500);>. Single-precision example: C<my $value = rc1_step_f32(0.01, 1000000, 3600, 20, 5, 1500);>.

=head2 rc1_heat_for_setpoint / rc1_heat_for_setpoint_f32

C<rc1_heat_for_setpoint($r, $c, $dt, $t0, $t_out, $t_set)>. Constant heat input to reach setpoint. Inputs follow C<rc1_step>, but C<dt> must be positive and C<t_set> is the target temperature. Returns scalar heat input; negative heat means cooling. The common errors above apply. Example: C<my $value = rc1_heat_for_setpoint(0.01, 1000000, 3600, 20, 5, 21);>. Single-precision example: C<my $value = rc1_heat_for_setpoint_f32(0.01, 1000000, 3600, 20, 5, 21);>.

=head2 rc1_simulate / rc1_simulate_f32

C<rc1_simulate($r, $c, $dt, $t0, $t_out, $q, $out)>. Caller C<out> array reference: temperatures after each step. C<r> and C<c> must be positive. C<dt> must be nonnegative. C<t0> is the initial temperature. C<t_out> and C<q> are nonempty arrays of equal length. C<out> must have at least that length. Returns C<out>, filled with end temperatures. Extra slots remain unchanged. The common errors above apply. Example: C<my $value = rc1_simulate(1, 10, 1, 20, [0, 0], [0, 0], [0, 0]);>. Single-precision example: C<my $value = rc1_simulate_f32(1, 10, 1, 20, [0, 0], [0, 0], [0, 0]);>.

=head2 rc1_heat_for_setpoints / rc1_heat_for_setpoints_f32

C<rc1_heat_for_setpoints($r, $c, $dt, $t0, $t_out, $t_set, $out)>. Caller C<out> array reference: heat inputs for each setpoint. Inputs follow C<rc1_simulate>, but C<dt> must be positive. C<t_set> replaces C<q> with target temperatures. Returns C<out>, filled with heat inputs; negative heat means cooling. The common errors above apply. Example: C<my $value = rc1_heat_for_setpoints(1, 10, 1, 0, [0], [5], [0]);>. Single-precision example: C<my $value = rc1_heat_for_setpoints_f32(1, 10, 1, 0, [0], [5], [0]);>.

=head2 two_node_steady / two_node_steady_f32

C<two_node_steady($net, $t_out, $q_air, $q_mass)>. Array reference: [air, mass] steady temperatures. C<net> follows the network rules above. C<t_out> is a temperature; C<q_air> and C<q_mass> are heat inputs. Returns an array reference [air, mass] of equilibrium temperatures. A node without a path to outside gives NoValue. The common errors above apply. Example: C<my $value = two_node_steady($net, 5, 100, 0);>. Single-precision example: C<my $value = two_node_steady_f32($net, 5, 100, 0);>.

=head2 two_node_time_constants / two_node_time_constants_f32

C<two_node_time_constants($net)>. Array reference: [long, short] time constants. C<net> follows the network rules above. Returns an array reference [long, short] of time constants. A node without a path to outside gives NoValue. The common errors above apply. Example: C<my $value = two_node_time_constants($net);>. Single-precision example: C<my $value = two_node_time_constants_f32($net);>.

=head2 two_node_step / two_node_step_f32

C<two_node_step($net, $dt, $state, $t_out, $q_air, $q_mass)>. Array reference: [air, mass] temperatures after step. C<net> follows the network rules above. C<dt> must be nonnegative. C<state> is an [air, mass] pair. C<t_out> is a temperature; C<q_air> and C<q_mass> are heat inputs. Returns an [air, mass] array reference. A node without a path to outside gives NoValue, even at zero time. The common errors above apply. Example: C<my $value = two_node_step($net, 1, [20, 15], 5, 100, 0);>. Single-precision example: C<my $value = two_node_step_f32($net, 1, [20, 15], 5, 100, 0);>.

=head2 two_node_simulate / two_node_simulate_f32

C<two_node_simulate($net, $dt, $state, $t_out, $q_air, $q_mass, $out)>. Caller C<out> array reference of [air, mass] temperature pairs. C<net>, C<dt> and C<state> follow C<two_node_step>. C<t_out>, C<q_air>, C<q_mass> and C<out> must have equal nonzero lengths. C<out> contains pairs. Returns C<out>, filled with end-temperature pairs. A node without a path to outside gives NoValue. The common errors above apply. Example: C<my $value = two_node_simulate($net, 1, [20, 15], [5], [100], [0], [[0, 0]]);>. Single-precision example: C<my $value = two_node_simulate_f32($net, 1, [20, 15], [5], [100], [0], [[0, 0]]);>.

=head2 hdd_single_sine / hdd_single_sine_f32

C<hdd_single_sine($t_min, $t_max, $base)>. Heating degree days, daily sine. C<t_min>, C<t_max> and C<base> are temperatures on one scale. C<t_max> must be at least C<t_min>. Returns scalar degree days. The common errors above apply. Example: C<my $value = hdd_single_sine(5, 20, 15.5);>. Single-precision example: C<my $value = hdd_single_sine_f32(5, 20, 15.5);>.

=head2 cdd_single_sine / cdd_single_sine_f32

C<cdd_single_sine($t_min, $t_max, $base)>. Cooling degree days, daily sine. C<t_min>, C<t_max> and C<base> are temperatures on one scale. C<t_max> must be at least C<t_min>. Returns scalar degree days. The common errors above apply. Example: C<my $value = cdd_single_sine(5, 20, 15.5);>. Single-precision example: C<my $value = cdd_single_sine_f32(5, 20, 15.5);>.

=head2 hdd_double_sine / hdd_double_sine_f32

C<hdd_double_sine($t_min, $t_max, $t_min_next, $base)>. Mean of two heating single sines. C<t_min>, C<t_max> and C<base> are temperatures on one scale. C<t_max> must be at least C<t_min>. C<t_min_next> is the next minimum and must be at most C<t_max>. Returns scalar degree days. The common errors above apply. Example: C<my $value = hdd_double_sine(5, 20, 7, 15.5);>. Single-precision example: C<my $value = hdd_double_sine_f32(5, 20, 7, 15.5);>.

=head2 cdd_double_sine / cdd_double_sine_f32

C<cdd_double_sine($t_min, $t_max, $t_min_next, $base)>. Mean of two cooling single sines. C<t_min>, C<t_max> and C<base> are temperatures on one scale. C<t_max> must be at least C<t_min>. C<t_min_next> is the next minimum and must be at most C<t_max>. Returns scalar degree days. The common errors above apply. Example: C<my $value = cdd_double_sine(5, 20, 7, 15.5);>. Single-precision example: C<my $value = cdd_double_sine_f32(5, 20, 7, 15.5);>.

=head2 cdd_single_sine_horizontal / cdd_single_sine_horizontal_f32

C<cdd_single_sine_horizontal($t_min, $t_max, $base, $upper)>. Cooling degree days, temperature capped at C<upper>. C<t_min>, C<t_max> and C<base> are temperatures on one scale. C<t_max> must be at least C<t_min>. C<upper> must be at least C<base>. Temperatures above upper use upper. Returns scalar degree days. The common errors above apply. Example: C<my $value = cdd_single_sine_horizontal(5, 20, 15.5, 18);>. Single-precision example: C<my $value = cdd_single_sine_horizontal_f32(5, 20, 15.5, 18);>.

=head2 cdd_single_sine_vertical / cdd_single_sine_vertical_f32

C<cdd_single_sine_vertical($t_min, $t_max, $base, $upper)>. Cooling degree days, no contribution above C<upper>. C<t_min>, C<t_max> and C<base> are temperatures on one scale. C<t_max> must be at least C<t_min>. C<upper> must be at least C<base>. Temperatures above upper contribute zero. Returns scalar degree days. The common errors above apply. Example: C<my $value = cdd_single_sine_vertical(5, 20, 15.5, 18);>. Single-precision example: C<my $value = cdd_single_sine_vertical_f32(5, 20, 15.5, 18);>.

=head2 cdd_double_sine_horizontal / cdd_double_sine_horizontal_f32

C<cdd_double_sine_horizontal($t_min, $t_max, $t_min_next, $base, $upper)>. Mean of two horizontal cutoffs. C<t_min>, C<t_max> and C<base> are temperatures on one scale. C<t_max> must be at least C<t_min>. C<t_min_next> is the next minimum and must be at most C<t_max>. C<upper> must be at least C<base>. Temperatures above upper use upper. Returns scalar degree days. The common errors above apply. Example: C<my $value = cdd_double_sine_horizontal(5, 20, 7, 15.5, 18);>. Single-precision example: C<my $value = cdd_double_sine_horizontal_f32(5, 20, 7, 15.5, 18);>.

=head2 cdd_double_sine_vertical / cdd_double_sine_vertical_f32

C<cdd_double_sine_vertical($t_min, $t_max, $t_min_next, $base, $upper)>. Mean of two vertical cutoffs. C<t_min>, C<t_max> and C<base> are temperatures on one scale. C<t_max> must be at least C<t_min>. C<t_min_next> is the next minimum and must be at most C<t_max>. C<upper> must be at least C<base>. Temperatures above upper contribute zero. Returns scalar degree days. The common errors above apply. Example: C<my $value = cdd_double_sine_vertical(5, 20, 7, 15.5, 18);>. Single-precision example: C<my $value = cdd_double_sine_vertical_f32(5, 20, 7, 15.5, 18);>.

=head2 hdd_hourly / hdd_hourly_f32

C<hdd_hourly($temps, $base)>. Sum of hourly heating deficits divided by 24. C<temps> is a nonempty array of hourly temperatures. C<base> uses the same scale. Returns scalar degree days: the sum of positive hourly differences divided by 24. The common errors above apply. Example: C<my $value = hdd_hourly([(10) x 24], 18);>. Single-precision example: C<my $value = hdd_hourly_f32([(10) x 24], 18);>.

=head2 cdd_hourly / cdd_hourly_f32

C<cdd_hourly($temps, $base)>. Sum of hourly cooling excesses divided by 24. C<temps> is a nonempty array of hourly temperatures. C<base> uses the same scale. Returns scalar degree days: the sum of positive hourly differences divided by 24. The common errors above apply. Example: C<my $value = cdd_hourly([(10) x 24], 18);>. Single-precision example: C<my $value = cdd_hourly_f32([(10) x 24], 18);>.

=head2 degree_day_sum / degree_day_sum_f32

C<degree_day_sum($days, $base, $kind, $method)>. Sum of selected daily degree days. C<days> is a nonempty array of [minimum, maximum] temperature pairs. Each maximum must be at least its minimum. C<base> is a temperature. C<kind> is 0 or 1. C<method> is 0, 1 or 2. Returns scalar degree days. The common errors above apply. Example: C<my $value = degree_day_sum([[5, 15], [2, 12]], 18, 0, 0);>. Single-precision example: C<my $value = degree_day_sum_f32([[5, 15], [2, 12]], 18, 0, 0);>.

=head2 temperature_bins / temperature_bins_f32

C<temperature_bins($temps, $lowest, $width, $hours)>. Caller C<hours> array reference, updated bin counts. C<temps> is a nonempty array of hourly temperatures. C<lowest> is the first lower edge. C<width> must be positive. C<hours> is a nonempty array of nonnegative counts. Counts increase in place; outliers go into the endpoint bins. Returns C<hours>. An overflowing interior edge gives NoValue. The common errors above apply. Example: C<my $value = temperature_bins([-1, 1, 9], 0, 1, [0, 0]);>. Single-precision example: C<my $value = temperature_bins_f32([-1, 1, 9], 0, 1, [0, 0]);>.

=head2 degree_days_from_bins / degree_days_from_bins_f32

C<degree_days_from_bins($bin_temps, $hours, $base, $kind)>. Degree days from temperature bins. C<bin_temps> and C<hours> are nonempty arrays of equal length. Temperatures and C<base> use one scale. Hours must be nonnegative. C<kind> is 0 or 1. Returns scalar degree days. The common errors above apply. Example: C<my $value = degree_days_from_bins([10], [24], 18, 0);>. Single-precision example: C<my $value = degree_days_from_bins_f32([10], [24], 18, 0);>.

=head2 bin_energy / bin_energy_f32

C<bin_energy($bin_temps, $hours, $ua, $balance, $efficiency)>. Heating energy from bins. C<bin_temps> and C<hours> are nonempty arrays of equal length. Hours and C<ua> must be nonnegative. C<efficiency> must be positive. C<balance> is a temperature. Returns scalar heating energy; W/K and hours give Wh. The common errors above apply. Example: C<my $value = bin_energy([10], [24], 2, 18, 0.5);>. Single-precision example: C<my $value = bin_energy_f32([10], [24], 2, 18, 0.5);>.

=head1 ERRORS

C<Math::RiceMath::EnergyBasic::Error> is the base class. Objects stringify through C<message>. Catch a failure with C<eval>. Save C<$@> at once. Check C<ref> and C<isa> before you call accessors.

C<Math::RiceMath::EnergyBasic::Error::InvalidInput> means an input is not finite or violates a domain, selector or length rule. C<Math::RiceMath::EnergyBasic::Error::NoValue> means no finite result exists, for example overflow or a fit without spread. C<Math::RiceMath::EnergyBasic::Error::NullPointer> reports a null C pointer. C<Math::RiceMath::EnergyBasic::Error::Panic> reports a caught native panic. C<Math::RiceMath::EnergyBasic::Error::UnknownError> reports an unknown C error kind. These classes also inherit the base methods.

C<Math::RiceMath::EnergyBasic::Error::LibraryNotFound> means the loader found no native library, or the selected override file does not exist. Its C<message> names the override and prebuilt releases. Its C fields are absent and return C<undef>.

For C failures, accessors C<status>, C<kind> and C<kind_name> give the full status, low-byte kind and its text name. C<field> names the original core input. C<reason> explains the failure. C<position> is the zero-based C argument position, or C<undef> if none applies. Array lengths are separate C arguments, so this position can differ from the Perl argument position.

C<expected>, C<found> and C<index> give integer details. C<expected_value> and C<found_value> give real details. Each is C<undef> unless the C detail marks it as present. C<message> returns the failure text. These accessor names are also the keys of the underlying error hash.

Wrong argument counts, reference types, missing network fields and malformed pair or triple shapes can throw plain Perl text before the C call. A library loading or symbol binding failure can also throw from FFI::Platypus. Output arrays are copied back only on success. Size them before each call.

=head1 NUMBER TYPES AND ACCURACY

Real scalar inputs and results pass through C double values. The C<_f32> twins round real inputs to single precision and return the single-precision result as a Perl number. Integer-valued real inputs still use floating-point arithmetic. This interface offers no arbitrary-precision integer or decimal-string calculation. Numeric strings undergo Perl and FFI numeric conversion; pass numbers to avoid coercion surprises. Strings that are not numeric are not a supported input form. C<kind> and C<method> use C signed 32-bit selectors. Supply the integer codes listed above. C<steps> uses C<size_t>; supply an integer of at least 2 within the platform range. These integer inputs do not select the arithmetic precision. Arrays contain numbers, not references, except for the documented pairs and triples. Structures and result references follow the function entries.

The binding converts no units. Stack temperatures are absolute. Supply each handbook coefficient and shelter factor yourself. A caller output array is copied back only when the call succeeds.

The validation report covers 32 functions and 2,286 cases per precision. There are 439 double-precision error cases and 444 single-precision error cases. The largest errors are 3.389 and 2.139 units, respectively. One unit is machine epsilon times the size of the case; the allowed limit is 16 units. These are the reported validation bounds, not a bound for every possible input. The binding preserves the native Rust result bits. The checks do not establish agreement with published tables or measured buildings. See L<https://github.com/ricemath/ricemath-energy-basic/blob/HEAD/docs/validation-report.json>.

=head1 SEE ALSO

L<Math::RiceMath::EnergyBasic::Error>, L<Math::RiceMath::EnergyBasic::FFI>, L<Math::RiceMath>, L<FFI::Platypus>, L<https://github.com/ricemath/ricemath-energy-basic/blob/HEAD/docs/perl.md>, L<https://ricemath.com/>.

=head1 SUPPORT

Report problems at L<https://github.com/ricemath/ricemath-energy-basic/issues>. Read the module page at L<https://metacpan.org/pod/Math::RiceMath::EnergyBasic>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0. Choose either license. The author's home page is L<https://justanyone.com>.

=cut
