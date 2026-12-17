package Math::RiceMath::Cosmo;

use strict;
use warnings;

our $VERSION = 'v0.1.2';

use Exporter 'import';
use Math::RiceMath::Cosmo::FFI ();
our @EXPORT_OK;
my @table = (
    [ model                           => 'rm_cosmo_model',                           [] ],
    [ omega_matter                    => 'rm_cosmo_omega_matter',                    ['z'] ],
    [ omega_dark_energy               => 'rm_cosmo_omega_dark_energy',               ['z'] ],
    [ omega_photon                    => 'rm_cosmo_omega_photon',                    ['z'] ],
    [ omega_neutrino                  => 'rm_cosmo_omega_neutrino',                  ['z'] ],
    [ omega_curvature                 => 'rm_cosmo_omega_curvature',                 ['z'] ],
    [ critical_density                => 'rm_cosmo_critical_density',                ['z'] ],
    [ dark_energy_density_scale       => 'rm_cosmo_dark_energy_density_scale',       ['z'] ],
    [ dark_energy_w                   => 'rm_cosmo_dark_energy_w',                   ['z'] ],
    [ growth_factor                   => 'rm_cosmo_growth_factor',                   ['z'] ],
    [ growth_rate                     => 'rm_cosmo_growth_rate',                     ['z'] ],
    [ comoving_distance               => 'rm_cosmo_comoving_distance',               ['z'] ],
    [ luminosity_distance             => 'rm_cosmo_luminosity_distance',             ['z'] ],
    [ angular_diameter_distance       => 'rm_cosmo_angular_diameter_distance',       ['z'] ],
    [ e_function                      => 'rm_cosmo_e_function',                      ['z'] ],
    [ inv_e_function                  => 'rm_cosmo_inv_e_function',                  ['z'] ],
    [ hubble_parameter                => 'rm_cosmo_hubble_parameter',                ['z'] ],
    [ redshift_at_comoving_distance   => 'rm_cosmo_redshift_at_comoving_distance',   ['value'] ],
    [ redshift_at_luminosity_distance => 'rm_cosmo_redshift_at_luminosity_distance', ['value'] ],
    [ redshift_at_distance_modulus    => 'rm_cosmo_redshift_at_distance_modulus',    ['value'] ],
    [ distance_modulus                => 'rm_cosmo_distance_modulus',                ['z'] ],
    [ proper_kpc_per_arcmin           => 'rm_cosmo_proper_kpc_per_arcmin',           ['z'] ],
    [ comoving_kpc_per_arcmin         => 'rm_cosmo_comoving_kpc_per_arcmin',         ['z'] ],
    [ hubble_time                     => 'rm_cosmo_hubble_time',                     [] ],
    [ lookback_time                   => 'rm_cosmo_lookback_time',                   ['z'] ],
    [ age                             => 'rm_cosmo_age',                             ['z'] ],
    [ redshift_at_lookback_time       => 'rm_cosmo_redshift_at_lookback_time',       ['value'] ],
    [ redshift_at_age                 => 'rm_cosmo_redshift_at_age',                 ['value'] ],
    [ hubble_distance                 => 'rm_cosmo_hubble_distance',                 [] ],
    [ transverse_comoving_distance    => 'rm_cosmo_transverse_comoving_distance',    ['z'] ],
    [ comoving_distance_between       => 'rm_cosmo_comoving_distance_between', [ 'z1', 'z2' ] ],
    [   angular_diameter_distance_between => 'rm_cosmo_angular_diameter_distance_between',
        [ 'z1', 'z2' ]
    ],
    [ particle_horizon             => 'rm_cosmo_particle_horizon',             ['z'] ],
    [ sound_horizon                => 'rm_cosmo_sound_horizon',                [ 'ob0', 'z' ] ],
    [ comoving_volume              => 'rm_cosmo_comoving_volume',              ['z'] ],
    [ comoving_volume_between      => 'rm_cosmo_comoving_volume_between',      [ 'z1', 'z2' ] ],
    [ differential_comoving_volume => 'rm_cosmo_differential_comoving_volume', ['z'] ],
);

for my $row (@table) {
    my ( $name, $c_name, $args ) = @{$row};
    for my $single ( 0, 1 ) {
        my $suffix = $single ? '_f32' : q{};
        my $public = $name . $suffix;
        my $call;
        no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install the public table.
        *{$public} = sub {
            $call //= Math::RiceMath::Cosmo::FFI::binding( $c_name . $suffix, $args, $single );
            return $call->(@_);
        };
        push @EXPORT_OK, $public;
    }
}

1;

__END__

=head1 NAME

Math::RiceMath::Cosmo - Perl binding of the ricemath cosmology C library

=head1 SYNOPSIS

    use Math::RiceMath::Cosmo ();
    print "version $Math::RiceMath::Cosmo::VERSION\n";

=head1 DESCRIPTION

This dist binds the C library built by the C<capi/> crate with
L<FFI::Platypus>. Pass C<c> as a hash reference using the C parameter fields:
C<h0>, C<om0>, C<ode0>, C<t_cmb0>, C<n_eff>, C<w0>, C<wa>, C<kind>, C<dark_energy>.
Omitted fields are zero (flat Lambda, no radiation). The C library validates inputs.
Each C<_f32> twin rounds inputs and results to single precision.

=head1 FUNCTIONS

Distances are Mpc, Hubble parameter is km/s/Mpc, critical density is kg/m^3.
Times are Gyr, volumes are Mpc^3 (differential volume: per steradian),
angular scales are kpc/arcmin and distance modulus is magnitudes.
Other results are dimensionless. Growth requires Lambda, no radiation and positive matter.
Inverse distance functions return redshift from Mpc (distance modulus: magnitudes).
Inverse time functions return redshift from Gyr.
C<model> and C<model_f32> return hash references of C model values.
C<sound_horizon> requires photons and takes the baryon density parameter C<ob0>.

C<model($c)> and C<model_f32($c)>
C<omega_matter($c, $z)> and C<omega_matter_f32($c, $z)>
C<omega_dark_energy($c, $z)> and C<omega_dark_energy_f32($c, $z)>
C<omega_photon($c, $z)> and C<omega_photon_f32($c, $z)>
C<omega_neutrino($c, $z)> and C<omega_neutrino_f32($c, $z)>
C<omega_curvature($c, $z)> and C<omega_curvature_f32($c, $z)>
C<critical_density($c, $z)> and C<critical_density_f32($c, $z)>
C<dark_energy_density_scale($c, $z)> and C<dark_energy_density_scale_f32($c, $z)>
C<dark_energy_w($c, $z)> and C<dark_energy_w_f32($c, $z)>
C<growth_factor($c, $z)> and C<growth_factor_f32($c, $z)>
C<growth_rate($c, $z)> and C<growth_rate_f32($c, $z)>
C<comoving_distance($c, $z)> and C<comoving_distance_f32($c, $z)>
C<luminosity_distance($c, $z)> and C<luminosity_distance_f32($c, $z)>
C<angular_diameter_distance($c, $z)> and C<angular_diameter_distance_f32($c, $z)>
C<e_function($c, $z)> and C<e_function_f32($c, $z)>
C<inv_e_function($c, $z)> and C<inv_e_function_f32($c, $z)>
C<hubble_parameter($c, $z)> and C<hubble_parameter_f32($c, $z)>
C<redshift_at_comoving_distance($c, $value)> and C<redshift_at_comoving_distance_f32($c, $value)>
C<redshift_at_luminosity_distance($c, $value)> and C<redshift_at_luminosity_distance_f32($c, $value)>
C<redshift_at_distance_modulus($c, $value)> and C<redshift_at_distance_modulus_f32($c, $value)>
C<distance_modulus($c, $z)> and C<distance_modulus_f32($c, $z)>
C<proper_kpc_per_arcmin($c, $z)> and C<proper_kpc_per_arcmin_f32($c, $z)>
C<comoving_kpc_per_arcmin($c, $z)> and C<comoving_kpc_per_arcmin_f32($c, $z)>
C<hubble_time($c)> and C<hubble_time_f32($c)>
C<lookback_time($c, $z)> and C<lookback_time_f32($c, $z)>
C<age($c, $z)> and C<age_f32($c, $z)>
C<redshift_at_lookback_time($c, $value)> and C<redshift_at_lookback_time_f32($c, $value)>
C<redshift_at_age($c, $value)> and C<redshift_at_age_f32($c, $value)>
C<hubble_distance($c)> and C<hubble_distance_f32($c)>
C<transverse_comoving_distance($c, $z)> and C<transverse_comoving_distance_f32($c, $z)>
C<comoving_distance_between($c, $z1, $z2)> and C<comoving_distance_between_f32($c, $z1, $z2)>
C<angular_diameter_distance_between($c, $z1, $z2)> and C<angular_diameter_distance_between_f32($c, $z1, $z2)>
C<particle_horizon($c, $z)> and C<particle_horizon_f32($c, $z)>
C<sound_horizon($c, $ob0, $z)> and C<sound_horizon_f32($c, $ob0, $z)>
C<comoving_volume($c, $z)> and C<comoving_volume_f32($c, $z)>
C<comoving_volume_between($c, $z1, $z2)> and C<comoving_volume_between_f32($c, $z1, $z2)>
C<differential_comoving_volume($c, $z)> and C<differential_comoving_volume_f32($c, $z)>

=head1 ERRORS

Nonzero C codes throw L<Math::RiceMath::Cosmo::Error> subclasses with per-call
C detail fields. Missing libraries throw C<Math::RiceMath::Cosmo::Error::LibraryNotFound>.

=head1 LICENSE

MIT OR Apache-2.0

=cut
