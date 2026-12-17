package Math::RiceMath::Solar;

use 5.020;
use strict;
use warnings;

use Exporter qw(import);

our $VERSION = 'v0.1.2';
use Math::RiceMath::Solar::FFI;
our @EXPORT_OK;
my @table = map { [ split /\s+/xms, $_ ] } split /\n/xms, <<'FUNCTIONS';
cos_angle_of_incidence rm_solar_cos_angle_of_incidence surface_tilt surface_azimuth solar_zenith solar_azimuth
relative_air_mass rm_solar_relative_air_mass zenith
absolute_air_mass rm_solar_absolute_air_mass relative_air_mass pressure
extraterrestrial_irradiance rm_solar_extraterrestrial_irradiance day_of_year solar_constant
haurwitz_ghi rm_solar_haurwitz_ghi zenith
ineichen_perez rm_solar_ineichen_perez zenith air_mass linke_turbidity altitude dni_extra
clearness_index rm_solar_clearness_index ghi zenith dni_extra
erbs_diffuse_fraction rm_solar_erbs_diffuse_fraction clearness_index
erbs rm_solar_erbs ghi zenith dni_extra
sandia_module_temperature rm_solar_sandia_module_temperature poa_global temp_air wind_speed a b
sandia_cell_temperature rm_solar_sandia_cell_temperature poa_global temp_air wind_speed a b delta_t
faiman_temperature rm_solar_faiman_temperature poa_global temp_air wind_speed u0 u1
pvsyst_temperature rm_solar_pvsyst_temperature poa_global temp_air wind_speed u_c u_v module_efficiency alpha_absorption
ross_temperature rm_solar_ross_temperature poa_global temp_air noct
noct_simple_temperature rm_solar_noct_simple_temperature poa_global temp_air noct module_efficiency transmittance_absorptance
generic_linear_temperature rm_solar_generic_linear_temperature poa_global temp_air wind_speed u_const du_wind module_efficiency absorptance
boland_diffuse_fraction rm_solar_boland_diffuse_fraction clearness_index a b
boland rm_solar_boland ghi zenith dni_extra a b
orgill_hollands_diffuse_fraction rm_solar_orgill_hollands_diffuse_fraction clearness_index
orgill_hollands rm_solar_orgill_hollands ghi zenith dni_extra
closure_dni rm_solar_closure_dni ghi dhi zenith
closure_ghi rm_solar_closure_ghi dni dhi zenith
closure_dhi rm_solar_closure_dhi ghi dni zenith
clearsky_index rm_solar_clearsky_index ghi clearsky_ghi max_index
tracker_ideal_rotation rm_solar_tracker_ideal_rotation solar_zenith solar_azimuth axis_tilt axis_azimuth
profile_angle rm_solar_profile_angle solar_zenith solar_azimuth surface_azimuth
masking_angle rm_solar_masking_angle surface_tilt gcr slant_height
row_shaded_fraction rm_solar_row_shaded_fraction profile_angle surface_tilt gcr
masked_sky_view_factor rm_solar_masked_sky_view_factor surface_tilt masking_angle
tracker_rotation rm_solar_tracker_rotation solar_zenith solar_azimuth axis_tilt axis_azimuth max_angle gcr backtrack
tracker_surface rm_solar_tracker_surface rotation axis_tilt axis_azimuth
FUNCTIONS
for my $row (@table) {
    for my $suffix ( q{}, '_f32' ) {
        my ( $name, $c_name, @args ) = @{$row};
        my $call;
        push @EXPORT_OK, "$name$suffix";
        no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install table exports.
        *{"$name$suffix"} = sub {
            $call
                //= Math::RiceMath::Solar::FFI::binding( "$c_name$suffix", \@args, length $suffix );
            return $call->(@_);
        };
    }
}

# Part 3 names stay out of @EXPORT_OK; call them by full name or through can().
our @EXPORT_PART3;
my @part3 = map { [ split /\s+/xms, $_ ] } split /\n/xms, <<'PART3';
schlick_iam rm_solar_schlick_iam aoi
ashrae_iam rm_solar_ashrae_iam aoi b0
martin_ruiz_iam rm_solar_martin_ruiz_iam aoi a_r
physical_iam rm_solar_physical_iam aoi n extinction thickness
hour_angle rm_solar_hour_angle hours_ut longitude equation_of_time
sunset_hour_angle rm_solar_sunset_hour_angle latitude declination
daily_extraterrestrial_horizontal rm_solar_daily_extraterrestrial_horizontal latitude declination dni_extra
isotropic_sky_diffuse rm_solar_isotropic_sky_diffuse surface_tilt dhi
ground_diffuse rm_solar_ground_diffuse surface_tilt ghi albedo
beam_component rm_solar_beam_component surface_tilt surface_azimuth solar_zenith solar_azimuth dni
hay_davies_sky_diffuse rm_solar_hay_davies_sky_diffuse surface_tilt surface_azimuth solar_zenith solar_azimuth dni dhi dni_extra
reindl_sky_diffuse rm_solar_reindl_sky_diffuse surface_tilt surface_azimuth solar_zenith solar_azimuth dni ghi dhi dni_extra
klucher_sky_diffuse rm_solar_klucher_sky_diffuse surface_tilt surface_azimuth solar_zenith solar_azimuth ghi dhi
king_sky_diffuse rm_solar_king_sky_diffuse surface_tilt solar_zenith ghi dhi
PART3
my %twin = map { $_ => 1 } qw(analytic_sun_position sapm_iam table_iam);

sub install_part3 {
    my ( $name, $maker ) = @_;
    push @EXPORT_PART3, $name;
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install table functions.
    *{$name} = sub { return ( $maker->() )->(@_) };
    return;
}

for my $row (@part3) {
    my ( $name, $c_name, @args ) = @{$row};
    for my $suffix ( q{}, '_f32' ) {
        my $call;
        install_part3(
            "$name$suffix",
            sub {
                return $call //= Math::RiceMath::Solar::FFI::binding( "$c_name$suffix", \@args,
                    length $suffix );
            }
        );
    }
}
for my $name ( Math::RiceMath::Solar::FFI::special_names() ) {
    for my $suffix ( q{}, ( $twin{$name} ? '_f32' : () ) ) {
        my $call;
        install_part3(
            "$name$suffix",
            sub {
                return $call
                    //= Math::RiceMath::Solar::FFI::binding_special( $name, length $suffix );
            }
        );
    }
}

1;

__END__

=head1 NAME

Math::RiceMath::Solar - Solar calculations through the RiceMath C library

=head1 SYNOPSIS

    use Math::RiceMath::Solar;

=head1 DESCRIPTION

This distribution provides Perl bindings to the RiceMath solar C library
using FFI::Platypus 2.x. Functions take positional arguments. Angles are degrees,
irradiance W/m^2, temperatures degrees Celsius, wind m/s and pressure Pa.
The _f32 functions round inputs and results to single precision. Component
results are hash references (ghi, dni, dhi); tracker_surface returns
surface_tilt and surface_azimuth. All other results are numbers.
Set RICEMATH_SOLAR_LIB to the full path of a shared library.
A missing explicit path raises LibraryNotFound.
Without an override, the loader checks Alien::RiceMath, installed share directories,
FFI::CheckLib, system library paths, and the repository target/release directory,
in that order. The optional helper modules are not required.
Linux uses .so files. macOS uses .dylib files. Windows uses .dll files.
Get a prebuilt C archive from L<https://github.com/ricemath/ricemath-solar/releases>.


=head1 FUNCTIONS

    cos_angle_of_incidence / cos_angle_of_incidence_f32 (surface_tilt, surface_azimuth, solar_zenith, solar_azimuth)
    relative_air_mass / relative_air_mass_f32 (zenith)
    absolute_air_mass / absolute_air_mass_f32 (relative_air_mass, pressure)
    extraterrestrial_irradiance / extraterrestrial_irradiance_f32 (day_of_year, solar_constant)
    haurwitz_ghi / haurwitz_ghi_f32 (zenith)
    ineichen_perez / ineichen_perez_f32 (zenith, air_mass, linke_turbidity, altitude, dni_extra)
    clearness_index / clearness_index_f32 (ghi, zenith, dni_extra)
    erbs_diffuse_fraction / erbs_diffuse_fraction_f32 (clearness_index)
    erbs / erbs_f32 (ghi, zenith, dni_extra)
    sandia_module_temperature / sandia_module_temperature_f32 (poa_global, temp_air, wind_speed, a, b)
    sandia_cell_temperature / sandia_cell_temperature_f32 (poa_global, temp_air, wind_speed, a, b, delta_t)
    faiman_temperature / faiman_temperature_f32 (poa_global, temp_air, wind_speed, u0, u1)
    pvsyst_temperature / pvsyst_temperature_f32 (poa_global, temp_air, wind_speed, u_c, u_v, module_efficiency, alpha_absorption)
    ross_temperature / ross_temperature_f32 (poa_global, temp_air, noct)
    noct_simple_temperature / noct_simple_temperature_f32 (poa_global, temp_air, noct, module_efficiency, transmittance_absorptance)
    generic_linear_temperature / generic_linear_temperature_f32 (poa_global, temp_air, wind_speed, u_const, du_wind, module_efficiency, absorptance)
    boland_diffuse_fraction / boland_diffuse_fraction_f32 (clearness_index, a, b)
    boland / boland_f32 (ghi, zenith, dni_extra, a, b)
    orgill_hollands_diffuse_fraction / orgill_hollands_diffuse_fraction_f32 (clearness_index)
    orgill_hollands / orgill_hollands_f32 (ghi, zenith, dni_extra)
    closure_dni / closure_dni_f32 (ghi, dhi, zenith)
    closure_ghi / closure_ghi_f32 (dni, dhi, zenith)
    closure_dhi / closure_dhi_f32 (ghi, dni, zenith)
    clearsky_index / clearsky_index_f32 (ghi, clearsky_ghi, max_index)
    tracker_ideal_rotation / tracker_ideal_rotation_f32 (solar_zenith, solar_azimuth, axis_tilt, axis_azimuth)
    profile_angle / profile_angle_f32 (solar_zenith, solar_azimuth, surface_azimuth)
    masking_angle / masking_angle_f32 (surface_tilt, gcr, slant_height)
    row_shaded_fraction / row_shaded_fraction_f32 (profile_angle, surface_tilt, gcr)
    masked_sky_view_factor / masked_sky_view_factor_f32 (surface_tilt, masking_angle)
    tracker_rotation / tracker_rotation_f32 (solar_zenith, solar_azimuth, axis_tilt, axis_azimuth, max_angle, gcr, backtrack)
    tracker_surface / tracker_surface_f32 (rotation, axis_tilt, axis_azimuth)

The functions below are in @Math::RiceMath::Solar::EXPORT_PART3. Call them by full
name. Records are hash references. The time, spa and position functions have no
_f32 twin in the C library.

    schlick_iam / schlick_iam_f32 (aoi)
    ashrae_iam / ashrae_iam_f32 (aoi, b0)
    martin_ruiz_iam / martin_ruiz_iam_f32 (aoi, a_r)
    physical_iam / physical_iam_f32 (aoi, n, extinction, thickness)
    sapm_iam / sapm_iam_f32 (aoi, b) where b is an array reference of 6 numbers
    table_iam / table_iam_f32 (aoi, angles, values) where both are array references
    spa_geocentric (jd, delta_t) returns the 11 geocentric fields
    spa_topocentric (geocentric, site) takes the hash references of the two records
    solar_position (jd, delta_t, site) returns the 7 topocentric fields
    sun_rise_transit_set (jd_0h_ut, delta_t, site) returns transit, sunrise, sunset
    hour_angle / hour_angle_f32 (hours_ut, longitude, equation_of_time)
    analytic_sun_position / analytic_sun_position_f32 (latitude, declination, hour_angle) returns zenith and azimuth
    sunset_hour_angle / sunset_hour_angle_f32 (latitude, declination)
    daily_extraterrestrial_horizontal / daily_extraterrestrial_horizontal_f32 (latitude, declination, dni_extra)
    julian_day (year, month, day)
    unix_to_julian_day (seconds)
    isotropic_sky_diffuse / isotropic_sky_diffuse_f32 (surface_tilt, dhi)
    ground_diffuse / ground_diffuse_f32 (surface_tilt, ghi, albedo)
    beam_component / beam_component_f32 (surface_tilt, surface_azimuth, solar_zenith, solar_azimuth, dni)
    hay_davies_sky_diffuse / hay_davies_sky_diffuse_f32 (surface_tilt, surface_azimuth, solar_zenith, solar_azimuth, dni, dhi, dni_extra)
    reindl_sky_diffuse / reindl_sky_diffuse_f32 (surface_tilt, surface_azimuth, solar_zenith, solar_azimuth, dni, ghi, dhi, dni_extra)
    klucher_sky_diffuse / klucher_sky_diffuse_f32 (surface_tilt, surface_azimuth, solar_zenith, solar_azimuth, ghi, dhi)
    king_sky_diffuse / king_sky_diffuse_f32 (surface_tilt, solar_zenith, ghi, dhi)

=head1 ERRORS

Failures throw Math::RiceMath::Solar::Error subclasses: InvalidInput,
NoValue, NullPointer, Panic, UnknownError, or LibraryNotFound. See
L<Math::RiceMath::Solar::Error> for status, kind, kind_name, field, reason,
position and optional numeric detail accessors. Each call owns its detail.

=head1 LICENSE

MIT OR Apache-2.0

Copyright Kevin J. Rice.

=cut
