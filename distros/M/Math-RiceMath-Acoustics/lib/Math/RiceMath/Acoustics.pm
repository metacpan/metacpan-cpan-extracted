package Math::RiceMath::Acoustics;
use 5.020;
use strict;
use warnings;
use Exporter                       qw(import);
use Math::RiceMath::Acoustics::FFI ();
our $VERSION = 'v0.1.2';
our @EXPORT_OK;
my @functions = map { [ split /\s+/xms, $_ ] } split /\n/xms, <<'FUNCTIONS';
speed_of_sound_air rm_acoustics_speed_of_sound_air temperature
air_density rm_acoustics_air_density temperature pressure
molar_mass_humid_air rm_acoustics_molar_mass_humid_air vapour_fraction
heat_capacity_ratio_humid_air rm_acoustics_heat_capacity_ratio_humid_air vapour_fraction
speed_of_sound_humid_air rm_acoustics_speed_of_sound_humid_air temperature vapour_fraction
humid_air_density rm_acoustics_humid_air_density temperature pressure vapour_fraction
characteristic_impedance_air rm_acoustics_characteristic_impedance_air temperature pressure
wavelength rm_acoustics_wavelength speed frequency
exact_centre_frequency rm_acoustics_exact_centre_frequency fraction index
band_edges rm_acoustics_band_edges fraction index
band_index rm_acoustics_band_index fraction frequency
band_filter rm_acoustics_band_filter fraction index order sample_rate sos
clarity rm_acoustics_clarity impulse sample_rate early_time
definition rm_acoustics_definition impulse sample_rate early_time
centre_time rm_acoustics_centre_time impulse sample_rate
db_from_power_ratio rm_acoustics_db_from_power_ratio ratio
db_from_amplitude_ratio rm_acoustics_db_from_amplitude_ratio ratio
power_ratio_from_db rm_acoustics_power_ratio_from_db level
amplitude_ratio_from_db rm_acoustics_amplitude_ratio_from_db level
db_sum rm_acoustics_db_sum levels
db_mean rm_acoustics_db_mean levels
db_difference rm_acoustics_db_difference total background
schroeder_decay rm_acoustics_schroeder_decay impulse out
decay_time rm_acoustics_decay_time impulse sample_rate range scratch
decay_time_between rm_acoustics_decay_time_between impulse sample_rate start_db end_db scratch
equivalent_level rm_acoustics_equivalent_level pressures reference
exposure_level rm_acoustics_exposure_level pressures sample_rate reference
exposure_level_from_leq rm_acoustics_exposure_level_from_leq leq duration
exceedance_level rm_acoustics_exceedance_level levels percent
exponential_mean_squares rm_acoustics_exponential_mean_squares pressures sample_rate time_constant out
max_time_weighted_level rm_acoustics_max_time_weighted_level pressures sample_rate time_constant reference
peak_level rm_acoustics_peak_level pressures reference
daily_exposure_level rm_acoustics_daily_exposure_level levels durations reference_duration
noise_dose rm_acoustics_noise_dose levels durations criterion_level criterion_duration exchange_rate threshold
allowed_duration rm_acoustics_allowed_duration level criterion_level criterion_duration exchange_rate
dose_to_twa rm_acoustics_dose_to_twa dose criterion_level exchange_rate
mass_law_normal rm_acoustics_mass_law_normal surface_mass frequency impedance
mass_law_diffuse rm_acoustics_mass_law_diffuse surface_mass frequency impedance limit_angle
critical_frequency rm_acoustics_critical_frequency speed thickness young_modulus density poisson_ratio
absorption_area rm_acoustics_absorption_area areas coefficients
mean_absorption_coefficient rm_acoustics_mean_absorption_coefficient areas coefficients
sabine_reverberation_time rm_acoustics_sabine_reverberation_time volume absorption_area speed attenuation
eyring_reverberation_time rm_acoustics_eyring_reverberation_time volume surface_area mean_coefficient speed attenuation
sabine_absorption_area rm_acoustics_sabine_absorption_area volume reverberation_time speed attenuation
eyring_mean_coefficient rm_acoustics_eyring_mean_coefficient volume surface_area reverberation_time speed attenuation
millington_reverberation_time rm_acoustics_millington_reverberation_time volume areas coefficients speed attenuation
room_constant rm_acoustics_room_constant absorption_area mean_coefficient
critical_distance rm_acoustics_critical_distance directivity room_constant
direct_reverberant_level rm_acoustics_direct_reverberant_level power_level directivity distance room_constant
schroeder_frequency rm_acoustics_schroeder_frequency reverberation_time volume speed
rectangular_mode_frequency rm_acoustics_rectangular_mode_frequency lengths orders speed
mode_count rm_acoustics_mode_count volume area edge_length frequency speed
modal_density rm_acoustics_modal_density volume area edge_length frequency speed
mean_free_path rm_acoustics_mean_free_path volume area
fitzroy_reverberation_time rm_acoustics_fitzroy_reverberation_time volume areas coefficients speed
a_weighting rm_acoustics_a_weighting frequency
c_weighting rm_acoustics_c_weighting frequency
frequency_weighting rm_acoustics_frequency_weighting weighting frequency
weighting_filter rm_acoustics_weighting_filter weighting sample_rate sos
sos_response_db rm_acoustics_sos_response_db sos frequency sample_rate
sos_filter rm_acoustics_sos_filter sos state input out
weighted_band_levels rm_acoustics_weighted_band_levels weighting fraction first_index band_levels out
weighted_total_level rm_acoustics_weighted_total_level weighting fraction first_index band_levels
FUNCTIONS

for my $row (@functions) {
    for my $suffix ( q{}, '_f32' ) {
        my ( $name, $c_name, @args ) = @{$row};
        push @EXPORT_OK, $name . $suffix;
        Math::RiceMath::Acoustics::FFI::install( $name . $suffix, $c_name . $suffix, \@args );
    }
}
1;
__END__
=head1 NAME

Math::RiceMath::Acoustics - Acoustics through the RiceMath C library

=head1 FUNCTIONS

Functions use SI units and dB. Each C<_f32> twin rounds inputs and outputs to
single precision. Arrays are array references; C<sos> is an array of six-element
array references. C<state> is an array of two-element array references. Mutable
arrays (C<out>, C<scratch>, C<sos>, C<state>, exceedance C<levels>) are updated in
place, including scratch changes on error. Buffer functions return undef;
C<band_filter> and C<weighting_filter> return the section count. Other functions
return a scalar, except C<band_edges>, which returns a hash with C<lower>,
C<centre>, C<upper>. Decay C<range> codes are EarlyDecay=0, T20=1, T30=2.
Weighting codes are A=0, C=1, Z=2.

C<speed_of_sound_air>, C<speed_of_sound_air_f32(temperature)> C<air_density>, C<air_density_f32(temperature, pressure)> C<molar_mass_humid_air>, C<molar_mass_humid_air_f32(vapour_fraction)> C<heat_capacity_ratio_humid_air>, C<heat_capacity_ratio_humid_air_f32(vapour_fraction)> C<speed_of_sound_humid_air>, C<speed_of_sound_humid_air_f32(temperature, vapour_fraction)> C<humid_air_density>, C<humid_air_density_f32(temperature, pressure, vapour_fraction)>

C<characteristic_impedance_air>, C<characteristic_impedance_air_f32(temperature, pressure)> C<wavelength>, C<wavelength_f32(speed, frequency)> C<exact_centre_frequency>, C<exact_centre_frequency_f32(fraction, index)> C<band_edges>, C<band_edges_f32(fraction, index)> C<band_index>, C<band_index_f32(fraction, frequency)> C<band_filter>, C<band_filter_f32(fraction, index, order, sample_rate, sos)>

C<clarity>, C<clarity_f32(impulse, sample_rate, early_time)> C<definition>, C<definition_f32(impulse, sample_rate, early_time)> C<centre_time>, C<centre_time_f32(impulse, sample_rate)> C<db_from_power_ratio>, C<db_from_power_ratio_f32(ratio)> C<db_from_amplitude_ratio>, C<db_from_amplitude_ratio_f32(ratio)> C<power_ratio_from_db>, C<power_ratio_from_db_f32(level)>

C<amplitude_ratio_from_db>, C<amplitude_ratio_from_db_f32(level)> C<db_sum>, C<db_sum_f32(levels)> C<db_mean>, C<db_mean_f32(levels)> C<db_difference>, C<db_difference_f32(total, background)> C<schroeder_decay>, C<schroeder_decay_f32(impulse, out)> C<decay_time>, C<decay_time_f32(impulse, sample_rate, range, scratch)>

C<decay_time_between>, C<decay_time_between_f32(impulse, sample_rate, start_db, end_db, scratch)> C<equivalent_level>, C<equivalent_level_f32(pressures, reference)> C<exposure_level>, C<exposure_level_f32(pressures, sample_rate, reference)> C<exposure_level_from_leq>, C<exposure_level_from_leq_f32(leq, duration)> C<exceedance_level>, C<exceedance_level_f32(levels, percent)> C<exponential_mean_squares>, C<exponential_mean_squares_f32(pressures, sample_rate, time_constant, out)>

C<max_time_weighted_level>, C<max_time_weighted_level_f32(pressures, sample_rate, time_constant, reference)> C<peak_level>, C<peak_level_f32(pressures, reference)> C<daily_exposure_level>, C<daily_exposure_level_f32(levels, durations, reference_duration)> C<noise_dose>, C<noise_dose_f32(levels, durations, criterion_level, criterion_duration, exchange_rate, threshold)> C<allowed_duration>, C<allowed_duration_f32(level, criterion_level, criterion_duration, exchange_rate)> C<dose_to_twa>, C<dose_to_twa_f32(dose, criterion_level, exchange_rate)>

C<mass_law_normal>, C<mass_law_normal_f32(surface_mass, frequency, impedance)>
C<mass_law_diffuse>, C<mass_law_diffuse_f32(surface_mass, frequency, impedance, limit_angle)>
C<critical_frequency>
C<critical_frequency_f32(speed, thickness, young_modulus, density, poisson_ratio)>

C<absorption_area>, C<absorption_area_f32(areas, coefficients)>
C<mean_absorption_coefficient>, C<mean_absorption_coefficient_f32(areas, coefficients)>
C<sabine_reverberation_time>
C<sabine_reverberation_time_f32(volume, absorption_area, speed, attenuation)>
C<eyring_reverberation_time>
C<eyring_reverberation_time_f32(volume, surface_area, mean_coefficient, speed, attenuation)>
C<sabine_absorption_area>
C<sabine_absorption_area_f32(volume, reverberation_time, speed, attenuation)>
C<eyring_mean_coefficient>
C<eyring_mean_coefficient_f32(volume, surface_area, reverberation_time, speed, attenuation)>
C<millington_reverberation_time>
C<millington_reverberation_time_f32(volume, areas, coefficients, speed, attenuation)>
C<room_constant>, C<room_constant_f32(absorption_area, mean_coefficient)>
C<critical_distance>, C<critical_distance_f32(directivity, room_constant)>
C<direct_reverberant_level>
C<direct_reverberant_level_f32(power_level, directivity, distance, room_constant)>
C<schroeder_frequency>, C<schroeder_frequency_f32(reverberation_time, volume, speed)>
C<rectangular_mode_frequency>, C<rectangular_mode_frequency_f32(lengths, orders, speed)>
C<mode_count>, C<mode_count_f32(volume, area, edge_length, frequency, speed)>
C<modal_density>, C<modal_density_f32(volume, area, edge_length, frequency, speed)>
C<mean_free_path>, C<mean_free_path_f32(volume, area)>
C<fitzroy_reverberation_time>
C<fitzroy_reverberation_time_f32(volume, areas, coefficients, speed)>

C<a_weighting>, C<a_weighting_f32(frequency)>
C<c_weighting>, C<c_weighting_f32(frequency)>
C<frequency_weighting>, C<frequency_weighting_f32(weighting, frequency)>
C<weighting_filter>, C<weighting_filter_f32(weighting, sample_rate, sos)>
C<sos_response_db>, C<sos_response_db_f32(sos, frequency, sample_rate)>
C<sos_filter>, C<sos_filter_f32(sos, state, input, out)>
C<weighted_band_levels>
C<weighted_band_levels_f32(weighting, fraction, first_index, band_levels, out)>
C<weighted_total_level>
C<weighted_total_level_f32(weighting, fraction, first_index, band_levels)>

=head1 ERRORS

Nonzero C statuses throw a Math::RiceMath::Acoustics::Error subclass. Accessors
provide status, kind, kind_name, field, reason, position (zero-based C parameter,
including lengths), and optional numeric detail fields. Unset numbers are undef.
LibraryNotFound names the environment override and repository fallback paths.
Set RICEMATH_ACOUSTICS_LIB before loading to select a shared library.

Copyright Kevin J. Rice. Licensed under MIT OR Apache-2.0.

=cut
