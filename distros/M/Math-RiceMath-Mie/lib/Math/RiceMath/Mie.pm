package Math::RiceMath::Mie;

use strict;
use warnings;
use Exporter qw(import);
use Math::RiceMath::Mie::Error;
use Math::RiceMath::Mie::FFI;

our $VERSION = 'v0.1.2';

# One row per function: name, C name, kind of result, argument names.
my @TABLE = (
    [ 'terms',                    'rm_mie_terms',                    'size',    'x' ],
    [ 'work_len',                 'rm_mie_work_len',                 'size',    'x' ],
    [ 'coefficients',             'rm_mie_coefficients',             'coef',    qw(x m a b) ],
    [ 'internal_coefficients',    'rm_mie_internal_coefficients',    'coef',    qw(x m c d) ],
    [ 'forward_amplitude',        'rm_mie_forward_amplitude',        'complex', qw(x m work) ],
    [ 'back_amplitude',           'rm_mie_back_amplitude',           'complex', qw(x m work) ],
    [ 'q_ext_optical_theorem',    'rm_mie_q_ext_optical_theorem',    'real',    qw(x m work) ],
    [ 'amplitude_s1',             'rm_mie_amplitude_s1',             'complex', qw(x m mu work) ],
    [ 'amplitude_s2',             'rm_mie_amplitude_s2',             'complex', qw(x m mu work) ],
    [ 'asymmetry',                'rm_mie_asymmetry',                'real',    qw(x m work) ],
    [ 'q_pr',                     'rm_mie_q_pr',                     'real',    qw(x m work) ],
    [ 'q_back',                   'rm_mie_q_back',                   'real',    qw(x m work) ],
    [ 'lidar_ratio',              'rm_mie_lidar_ratio',              'real',    qw(x m work) ],
    [ 'q_ext',                    'rm_mie_q_ext',                    'real',    qw(x m work) ],
    [ 'q_sca',                    'rm_mie_q_sca',                    'real',    qw(x m work) ],
    [ 'q_abs',                    'rm_mie_q_abs',                    'real',    qw(x m work) ],
    [ 'single_scattering_albedo', 'rm_mie_single_scattering_albedo', 'real',    qw(x m work) ],
    [ 'mean_q_ext',               'rm_mie_mean_q_ext', 'real', qw(xs weights m work) ],
    [ 'mean_q_sca',               'rm_mie_mean_q_sca', 'real', qw(xs weights m work) ],
    [ 'mean_q_abs',               'rm_mie_mean_q_abs', 'real', qw(xs weights m work) ],
    [ 'anomalous_diffraction_q_ext', 'rm_mie_anomalous_diffraction_q_ext', 'real', qw(x m) ],
    [ 'anomalous_diffraction_q_abs', 'rm_mie_anomalous_diffraction_q_abs', 'real', qw(x m) ],
    [ 'mueller_s11',                 'rm_mie_mueller_s11',              'real', qw(x m mu work) ],
    [ 'mueller_s12',                 'rm_mie_mueller_s12',              'real', qw(x m mu work) ],
    [ 'mueller_s33',                 'rm_mie_mueller_s33',              'real', qw(x m mu work) ],
    [ 'mueller_s34',                 'rm_mie_mueller_s34',              'real', qw(x m mu work) ],
    [ 'phase_function',              'rm_mie_phase_function',           'real', qw(x m mu work) ],
    [ 'linear_polarization',         'rm_mie_linear_polarization',      'real', qw(x m mu work) ],
    [ 'henyey_greenstein_phase',     'rm_mie_henyey_greenstein_phase',  'real', qw(g mu) ],
    [ 'henyey_greenstein_sample',    'rm_mie_henyey_greenstein_sample', 'real', qw(g u) ],
    [ 'rayleigh_phase',              'rm_mie_rayleigh_phase',           'real', qw(mu) ],
    [ 'rayleigh_phase_sample',       'rm_mie_rayleigh_phase_sample',    'real', qw(u) ],
    [ 'size_parameter', 'rm_mie_size_parameter', 'real',    qw(radius wavelength n_medium) ],
    [ 'relative_index', 'rm_mie_relative_index', 'complex', qw(m_particle n_medium) ],
    [ 'cross_section',  'rm_mie_cross_section',  'real',    qw(q radius) ],
    [   'radius_from_size_parameter', 'rm_mie_radius_from_size_parameter',
        'real',                       qw(x wavelength n_medium)
    ],
    [   'wavelength_from_size_parameter', 'rm_mie_wavelength_from_size_parameter',
        'real',                           qw(x radius n_medium)
    ],
    [   'efficiency_from_cross_section', 'rm_mie_efficiency_from_cross_section',
        'real',                          qw(c radius)
    ],
    [   'mass_extinction_coefficient', 'rm_mie_mass_extinction_coefficient',
        'real',                        qw(q_ext radius density)
    ],
    [ 'rayleigh_q_sca',              'rm_mie_rayleigh_q_sca',              'real', qw(x m) ],
    [ 'rayleigh_q_abs',              'rm_mie_rayleigh_q_abs',              'real', qw(x m) ],
    [ 'rayleigh_q_ext',              'rm_mie_rayleigh_q_ext',              'real', qw(x m) ],
    [ 'rayleigh_q_back',             'rm_mie_rayleigh_q_back',             'real', qw(x m) ],
    [ 'rayleigh_q_ext_second_order', 'rm_mie_rayleigh_q_ext_second_order', 'real', qw(x m) ],
);

our @EXPORT_OK = map { ( $_->[0], $_->[0] . '_f32' ) } @TABLE;

for my $row (@TABLE) {
    my ( $name, $cname, $out, @names ) = @{$row};
    for my $f32 ( 0, 1 ) {
        my $suffix = $f32 ? '_f32' : q{};
        my $spec   = { cname => $cname . $suffix, f32 => $f32, out => $out, names => \@names };
        no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install table-driven symbols.
        *{ $name . $suffix } = sub {
            my %args;
            @args{@names} = @_;
            return Math::RiceMath::Mie::FFI::invoke( $spec, \%args );
        };
    }
}

1;

__END__

=head1 NAME

Math::RiceMath::Mie - light scattering and absorption by a homogeneous sphere

=head1 VERSION

Version v0.1.1.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::Mie qw(size_parameter q_ext q_sca);
    my $x = size_parameter( 0.5, 0.55, 1.0 );
    printf "size_parameter = %.15g\n", $x;
    printf "q_ext = %.15g\n", q_ext( $x, 1.33 );
    printf "q_sca = %.15g\n", q_sca( $x, 1.33 );

=head1 DESCRIPTION

This library calculates how a homogeneous sphere scatters and absorbs light. The incident light is a plane wave. The surrounding medium does not absorb light. Results include efficiencies, wave amplitudes, polarization and physical helpers. The module calls the verified Rust core through the C shared library C<ricemath-mie-capi> with L<FFI::Platypus>. It contains no scattering formulas. Get prebuilt binaries from L<https://github.com/ricemath/ricemath-mie/releases>. Set C<RICEMATH_MIE_LIB> to the shared library file path when needed.

=head1 INSTALLATION

Use Perl 5.20 or later and L<FFI::Platypus> 2.00 or later. Install the prebuilt C<ricemath-mie-capi> shared library from L<https://github.com/ricemath/ricemath-mie/releases>. Set C<RICEMATH_MIE_LIB> to its file path, or configure the system library search path. Then install the Perl module:

    cpanm Math::RiceMath::Mie

The Perl binding needs no C compiler or XS code. A missing library throws C<Math::RiceMath::Mie::Error::LibraryNotFound>.

=head1 EXPORTS

Nothing is exported by default. Select names from C<@EXPORT_OK>:

    use Math::RiceMath::Mie qw(terms q_ext);

Every function below and its C<_f32> twin is in C<@EXPORT_OK>.

=head1 FUNCTIONS

Arguments are positional. Shared input rules below apply wherever named. C<x> is dimensionless and finite, in [2^-20, 1e4], unless stated otherwise. C<m> is the relative index. Its parts must be finite and nonnegative. Its modulus must be greater than zero and at most 1000. Give a complex input as a real number, C<[re, im]> or C<{re, im}>. C<mu> is the scattering-angle cosine, finite in [-1, 1]. C<g> is a finite forward bias strictly between -1 and 1. C<u> is a finite uniform sample in [0, 1]. C<work> is an optional positive integer count of complex work elements. Omit it to allocate the required count. A supplied count must be sufficient. For one size, the required count is C<work_len(x)>. For means, use the largest size in C<xs> to size the work buffer. Lengths must use one common unit. All other limits are given with each call.

Each call can throw the library and C errors in L</ERRORS>. An input outside its domain throws C<Math::RiceMath::Mie::Error::InvalidInput>. An undefined or nonfinite calculation throws C<Math::RiceMath::Mie::Error::NoValue>. Catch exception objects with C<eval>. Read their C<field> and C<reason> methods. Examples use the default precision. Import each function as shown in L</EXPORTS>.

=head2 terms

Tells you how many wave contributions the calculation needs. Call: C<< terms( $x ) >>. Returns: an integer. An integer element count. Throws C<Math::RiceMath::Mie::Error::InvalidInput> for an invalid C<x>. Example: C<< terms( 5.71198664289053 ) >>.

=head2 terms_f32

Single-precision form of L</terms>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< terms_f32( 5.71198664289053 ) >>.

=head2 work_len

Tells you how much temporary memory a full scattering calculation needs. Call: C<< work_len( $x ) >>. Returns: an integer. An integer count of complex elements, twice C<< terms(x) >>. Throws C<Math::RiceMath::Mie::Error::InvalidInput> for an invalid C<x>. Example: C<< work_len( 5.71198664289053 ) >>.

=head2 work_len_f32

Single-precision form of L</work_len>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< work_len_f32( 5.71198664289053 ) >>.

=head2 coefficients

Gives the separate wave contributions outside the particle. Use them when you need to build your own scattering calculation. Call: C<< coefficients( $x, $m, $a, $b ) >>. C<a> is an optional buffer count, at least C<terms(x)>; the default is C<terms(x)>. C<b> is an optional buffer count, at least C<terms(x)>; the default is C<terms(x)>. Returns: A hash ref C<{count, a, b}>. C<count> is an integer. Each other value is an array ref of C<{re, im}> hash refs. Order 1 starts at index 0. Only C<count> elements are returned. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). Example: C<< coefficients( 5.71198664289053, { re => 1.33, im => 0.01 } ) >>.

=head2 coefficients_f32

Single-precision form of L</coefficients>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< coefficients_f32( 5.71198664289053, { re => 1.33, im => 0.01 } ) >>.

=head2 internal_coefficients

Gives the separate wave contributions inside the particle. Use them to study the light within the material. Call: C<< internal_coefficients( $x, $m, $c, $d ) >>. C<c> is an optional buffer count, at least C<terms(x)>; the default is C<terms(x)>. C<d> is an optional buffer count, at least C<terms(x)>; the default is C<terms(x)>. Returns: A hash ref C<{count, c, d}>. C<count> is an integer. Each other value is an array ref of C<{re, im}> hash refs. Order 1 starts at index 0. Only C<count> elements are returned. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). A large imaginary part of the internal size can cause overflow. Example: C<< internal_coefficients( 5.71198664289053, { re => 1.33, im => 0.01 } ) >>.

=head2 internal_coefficients_f32

Single-precision form of L</internal_coefficients>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< internal_coefficients_f32( 5.71198664289053, { re => 1.33, im => 0.01 } ) >>.

=head2 q_ext

Tells you how much light the particle removes from the original beam. Call: C<< q_ext( $x, $m, $work ) >>. Returns: a number. Dimensionless extinction efficiency. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). Example: C<< q_ext( 5.71198664289053, { re => 1.33, im => 0.01 } ) >>.

=head2 q_ext_f32

Single-precision form of L</q_ext>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< q_ext_f32( 5.71198664289053, { re => 1.33, im => 0.01 } ) >>.

=head2 q_sca

Tells you how much light the particle sends into other directions. Call: C<< q_sca( $x, $m, $work ) >>. Returns: a number. Dimensionless scattering efficiency. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). Example: C<< q_sca( 5.71198664289053, { re => 1.33, im => 0.01 } ) >>.

=head2 q_sca_f32

Single-precision form of L</q_sca>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< q_sca_f32( 5.71198664289053, { re => 1.33, im => 0.01 } ) >>.

=head2 q_abs

Tells you how much light energy the particle takes in. Call: C<< q_abs( $x, $m, $work ) >>. Returns: a number. Dimensionless absorption efficiency; rounding can give a small negative value for a nonabsorbing sphere. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). Example: C<< q_abs( 5.71198664289053, { re => 1.33, im => 0.01 } ) >>.

=head2 q_abs_f32

Single-precision form of L</q_abs>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< q_abs_f32( 5.71198664289053, { re => 1.33, im => 0.01 } ) >>.

=head2 q_back

Tells you how strongly the particle returns light toward its source. Call: C<< q_back( $x, $m, $work ) >>. Returns: a number. Dimensionless backscattering efficiency: four pi times the backward cross section per steradian, divided by the circular outline area. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). Example: C<< q_back( 5.71198664289053, { re => 1.33, im => 0.01 } ) >>.

=head2 q_back_f32

Single-precision form of L</q_back>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< q_back_f32( 5.71198664289053, { re => 1.33, im => 0.01 } ) >>.

=head2 q_pr

Tells you how strongly light pushes the particle along the incoming beam. Call: C<< q_pr( $x, $m, $work ) >>. Returns: a number. Dimensionless radiation pressure efficiency. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). Example: C<< q_pr( 5.71198664289053, { re => 1.33, im => 0.01 } ) >>.

=head2 q_pr_f32

Single-precision form of L</q_pr>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< q_pr_f32( 5.71198664289053, { re => 1.33, im => 0.01 } ) >>.

=head2 asymmetry

Tells you whether scattered light mostly goes forward or backward. Call: C<< asymmetry( $x, $m, $work ) >>. Returns: a number. Dimensionless mean cosine of the scattering angle. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). Zero scattering makes the mean undefined. Example: C<< asymmetry( 5.71198664289053, { re => 1.33, im => 0.01 } ) >>.

=head2 asymmetry_f32

Single-precision form of L</asymmetry>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< asymmetry_f32( 5.71198664289053, { re => 1.33, im => 0.01 } ) >>.

=head2 lidar_ratio

Tells you how beam loss compares with the light returned to its source. Call: C<< lidar_ratio( $x, $m, $work ) >>. Returns: a number. Extinction cross section divided by the backward cross section per steradian, in sr. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). Zero backward return makes the ratio undefined. Example: C<< lidar_ratio( 5.71198664289053, { re => 1.33, im => 0.01 } ) >>.

=head2 lidar_ratio_f32

Single-precision form of L</lidar_ratio>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< lidar_ratio_f32( 5.71198664289053, { re => 1.33, im => 0.01 } ) >>.

=head2 single_scattering_albedo

Tells you what share of the removed light is redirected rather than taken in. Call: C<< single_scattering_albedo( $x, $m, $work ) >>. Returns: a number. Dimensionless scattering-to-extinction ratio, limited to [0, 1] after rounding. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). Zero extinction or an index equal to the medium makes the ratio undefined. Example: C<< single_scattering_albedo( 5.71198664289053, { re => 1.33, im => 0.01 } ) >>.

=head2 single_scattering_albedo_f32

Single-precision form of L</single_scattering_albedo>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< single_scattering_albedo_f32( 5.71198664289053, { re => 1.33, im => 0.01 } ) >>.

=head2 mean_q_ext

Tells you the mean efficiency for light removed from the beam by particles of different sizes. Call: C<< mean_q_ext( $xs, $weights, $m, $work ) >>. C<xs>: nonempty array ref of dimensionless size parameters; each must be finite and meet the C<< x >> limit of [2^-20, 1e4]. C<weights>: array ref with the same length as C<< xs >>; finite nonnegative weights in any one common unit. Returns: a number. Dimensionless efficiency weighted by both the supplied weights and particle outline areas. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). All-zero weights give C<NoValue>. The function does not choose points or estimate integration error. Example: C<< mean_q_ext( [ 4.0, 5.0, 6.0 ], [ 0.2, 0.5, 0.3 ], { re => 1.33, im => 0.01 } ) >>.

=head2 mean_q_ext_f32

Single-precision form of L</mean_q_ext>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< mean_q_ext_f32( [ 4.0, 5.0, 6.0 ], [ 0.2, 0.5, 0.3 ], { re => 1.33, im => 0.01 } ) >>.

=head2 mean_q_sca

Tells you the mean efficiency for light redirected by particles of different sizes. Call: C<< mean_q_sca( $xs, $weights, $m, $work ) >>. C<xs>: nonempty array ref of dimensionless size parameters; each must be finite and meet the C<< x >> limit of [2^-20, 1e4]. C<weights>: array ref with the same length as C<< xs >>; finite nonnegative weights in any one common unit. Returns: a number. Dimensionless efficiency weighted by both the supplied weights and particle outline areas. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). All-zero weights give C<NoValue>. The function does not choose points or estimate integration error. Example: C<< mean_q_sca( [ 4.0, 5.0, 6.0 ], [ 0.2, 0.5, 0.3 ], { re => 1.33, im => 0.01 } ) >>.

=head2 mean_q_sca_f32

Single-precision form of L</mean_q_sca>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< mean_q_sca_f32( [ 4.0, 5.0, 6.0 ], [ 0.2, 0.5, 0.3 ], { re => 1.33, im => 0.01 } ) >>.

=head2 mean_q_abs

Tells you the mean efficiency for light taken in by particles of different sizes. Call: C<< mean_q_abs( $xs, $weights, $m, $work ) >>. C<xs>: nonempty array ref of dimensionless size parameters; each must be finite and meet the C<< x >> limit of [2^-20, 1e4]. C<weights>: array ref with the same length as C<< xs >>; finite nonnegative weights in any one common unit. Returns: a number. Dimensionless efficiency weighted by both the supplied weights and particle outline areas. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). All-zero weights give C<NoValue>. The function does not choose points or estimate integration error. Example: C<< mean_q_abs( [ 4.0, 5.0, 6.0 ], [ 0.2, 0.5, 0.3 ], { re => 1.33, im => 0.01 } ) >>.

=head2 mean_q_abs_f32

Single-precision form of L</mean_q_abs>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< mean_q_abs_f32( [ 4.0, 5.0, 6.0 ], [ 0.2, 0.5, 0.3 ], { re => 1.33, im => 0.01 } ) >>.

=head2 amplitude_s1

Tells you the scattered wave strength and timing for light polarized perpendicular to the scattering plane. Call: C<< amplitude_s1( $x, $m, $mu, $work ) >>. Returns: a hash ref C<< {re, im} >> with two numbers. A dimensionless complex amplitude. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). Example: C<< amplitude_s1( 5.71198664289053, { re => 1.33, im => 0.01 }, 0.5 ) >>.

=head2 amplitude_s1_f32

Single-precision form of L</amplitude_s1>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< amplitude_s1_f32( 5.71198664289053, { re => 1.33, im => 0.01 }, 0.5 ) >>.

=head2 amplitude_s2

Tells you the scattered wave strength and timing for light polarized parallel to the scattering plane. Call: C<< amplitude_s2( $x, $m, $mu, $work ) >>. Returns: a hash ref C<< {re, im} >> with two numbers. A dimensionless complex amplitude. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). Example: C<< amplitude_s2( 5.71198664289053, { re => 1.33, im => 0.01 }, 0.5 ) >>.

=head2 amplitude_s2_f32

Single-precision form of L</amplitude_s2>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< amplitude_s2_f32( 5.71198664289053, { re => 1.33, im => 0.01 }, 0.5 ) >>.

=head2 forward_amplitude

Tells you the wave strength and timing straight ahead. Call: C<< forward_amplitude( $x, $m, $work ) >>. Returns: a hash ref C<< {re, im} >> with two numbers. Dimensionless complex amplitude, equal to both S1 and S2 in the forward direction. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). Example: C<< forward_amplitude( 5.71198664289053, { re => 1.33, im => 0.01 } ) >>.

=head2 forward_amplitude_f32

Single-precision form of L</forward_amplitude>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< forward_amplitude_f32( 5.71198664289053, { re => 1.33, im => 0.01 } ) >>.

=head2 back_amplitude

Tells you the wave strength and timing straight back toward the source. Call: C<< back_amplitude( $x, $m, $work ) >>. Returns: a hash ref C<< {re, im} >> with two numbers. Dimensionless complex S1 amplitude; backward S2 has the opposite sign. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). Example: C<< back_amplitude( 5.71198664289053, { re => 1.33, im => 0.01 } ) >>.

=head2 back_amplitude_f32

Single-precision form of L</back_amplitude>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< back_amplitude_f32( 5.71198664289053, { re => 1.33, im => 0.01 } ) >>.

=head2 q_ext_optical_theorem

Tells you the beam loss from the wave that travels straight ahead. Call: C<< q_ext_optical_theorem( $x, $m, $work ) >>. Returns: a number. Dimensionless extinction efficiency. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). Example: C<< q_ext_optical_theorem( 5.71198664289053, { re => 1.33, im => 0.01 } ) >>.

=head2 q_ext_optical_theorem_f32

Single-precision form of L</q_ext_optical_theorem>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< q_ext_optical_theorem_f32( 5.71198664289053, { re => 1.33, im => 0.01 } ) >>.

=head2 mueller_s11

Tells you the scattered intensity factor for light with no preferred polarization. Call: C<< mueller_s11( $x, $m, $mu, $work ) >>. Returns: a number. Dimensionless S11 intensity element. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). Example: C<< mueller_s11( 5.71198664289053, { re => 1.33, im => 0.01 }, 0.5 ) >>.

=head2 mueller_s11_f32

Single-precision form of L</mueller_s11>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< mueller_s11_f32( 5.71198664289053, { re => 1.33, im => 0.01 }, 0.5 ) >>.

=head2 mueller_s12

Tells you how two perpendicular linear polarizations differ in intensity. Call: C<< mueller_s12( $x, $m, $mu, $work ) >>. Returns: a number. Dimensionless S12 element, with the S2 intensity minus the S1 intensity convention. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). Example: C<< mueller_s12( 5.71198664289053, { re => 1.33, im => 0.01 }, 0.5 ) >>.

=head2 mueller_s12_f32

Single-precision form of L</mueller_s12>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< mueller_s12_f32( 5.71198664289053, { re => 1.33, im => 0.01 }, 0.5 ) >>.

=head2 mueller_s33

Tells you how scattering keeps part of the relation between two polarization directions. Call: C<< mueller_s33( $x, $m, $mu, $work ) >>. Returns: a number. Dimensionless S33 element. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). Example: C<< mueller_s33( 5.71198664289053, { re => 1.33, im => 0.01 }, 0.5 ) >>.

=head2 mueller_s33_f32

Single-precision form of L</mueller_s33>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< mueller_s33_f32( 5.71198664289053, { re => 1.33, im => 0.01 }, 0.5 ) >>.

=head2 mueller_s34

Tells you how scattering transfers between tilted linear and circular polarization. Call: C<< mueller_s34( $x, $m, $mu, $work ) >>. Returns: a number. Dimensionless S34 element, for time factor C<< exp(-i omega t) >> and positive imaginary index for absorption. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). Example: C<< mueller_s34( 5.71198664289053, { re => 1.33, im => 0.01 }, 0.5 ) >>.

=head2 mueller_s34_f32

Single-precision form of L</mueller_s34>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< mueller_s34_f32( 5.71198664289053, { re => 1.33, im => 0.01 }, 0.5 ) >>.

=head2 phase_function

Tells you which directions scattered light is likely to take. Call: C<< phase_function( $x, $m, $mu, $work ) >>. Returns: a number. Phase function in sr^-1, with integral 1 over all directions for unpolarized incident light. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). Zero scattering makes the function undefined. Example: C<< phase_function( 5.71198664289053, { re => 1.33, im => 0.01 }, 0.5 ) >>.

=head2 phase_function_f32

Single-precision form of L</phase_function>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< phase_function_f32( 5.71198664289053, { re => 1.33, im => 0.01 }, 0.5 ) >>.

=head2 linear_polarization

Tells you how strongly scattered light prefers one linear polarization direction. Call: C<< linear_polarization( $x, $m, $mu, $work ) >>. Returns: a number. Dimensionless degree of linear polarization; positive values prefer the direction perpendicular to the scattering plane. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). Zero intensity makes polarization undefined. Example: C<< linear_polarization( 5.71198664289053, { re => 1.33, im => 0.01 }, 0.5 ) >>.

=head2 linear_polarization_f32

Single-precision form of L</linear_polarization>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< linear_polarization_f32( 5.71198664289053, { re => 1.33, im => 0.01 }, 0.5 ) >>.

=head2 henyey_greenstein_phase

Gives a simple estimate of the chance of scattering in a direction. Call: C<< henyey_greenstein_phase( $g, $mu ) >>. Returns: a number. Phase function in sr^-1, with integral 1 over all directions. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). Example: C<< henyey_greenstein_phase( 0.7, 0.5 ) >>.

=head2 henyey_greenstein_phase_f32

Single-precision form of L</henyey_greenstein_phase>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< henyey_greenstein_phase_f32( 0.7, 0.5 ) >>.

=head2 henyey_greenstein_sample

Chooses a scattering direction from a random number and a forward bias. Call: C<< henyey_greenstein_sample( $g, $u ) >>. Returns: a number. Dimensionless scattering-angle cosine; sample a separate uniform azimuth to obtain a full direction. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). Example: C<< henyey_greenstein_sample( 0.7, 0.25 ) >>.

=head2 henyey_greenstein_sample_f32

Single-precision form of L</henyey_greenstein_sample>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< henyey_greenstein_sample_f32( 0.7, 0.25 ) >>.

=head2 rayleigh_phase

Gives the relative chance of each direction for scattering by a very small sphere. Call: C<< rayleigh_phase( $mu ) >>. Returns: a number. Phase function in sr^-1, with integral 1 over all directions. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). Example: C<< rayleigh_phase( 0.5 ) >>.

=head2 rayleigh_phase_f32

Single-precision form of L</rayleigh_phase>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< rayleigh_phase_f32( 0.5 ) >>.

=head2 rayleigh_phase_sample

Chooses a scattering direction for a very small sphere from a random number. Call: C<< rayleigh_phase_sample( $u ) >>. Returns: a number. Dimensionless scattering-angle cosine; sample a separate uniform azimuth to obtain a full direction. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). Example: C<< rayleigh_phase_sample( 0.25 ) >>.

=head2 rayleigh_phase_sample_f32

Single-precision form of L</rayleigh_phase_sample>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< rayleigh_phase_sample_f32( 0.25 ) >>.

=head2 rayleigh_q_sca

Estimates how much light a very small sphere redirects. Call: C<< rayleigh_q_sca( $x, $m ) >>. C<x>: dimensionless size parameter; finite and greater than 0; no upper input limit. Returns: a number. Dimensionless scattering efficiency. Small-size validity is not checked. No work slice is needed. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). A zero denominator in the small-sphere response also gives no value. Example: C<< rayleigh_q_sca( 0.1, { re => 1.33, im => 0.01 } ) >>.

=head2 rayleigh_q_sca_f32

Single-precision form of L</rayleigh_q_sca>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< rayleigh_q_sca_f32( 0.1, { re => 1.33, im => 0.01 } ) >>.

=head2 rayleigh_q_abs

Estimates how much light energy a very small sphere takes in. Call: C<< rayleigh_q_abs( $x, $m ) >>. C<x>: dimensionless size parameter; finite and greater than 0; no upper input limit. Returns: a number. Dimensionless absorption efficiency. Small-size validity is not checked. No work slice is needed. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). A zero denominator in the small-sphere response also gives no value. Example: C<< rayleigh_q_abs( 0.1, { re => 1.33, im => 0.01 } ) >>.

=head2 rayleigh_q_abs_f32

Single-precision form of L</rayleigh_q_abs>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< rayleigh_q_abs_f32( 0.1, { re => 1.33, im => 0.01 } ) >>.

=head2 rayleigh_q_ext

Estimates how much light a very small sphere removes from a beam. Call: C<< rayleigh_q_ext( $x, $m ) >>. C<x>: dimensionless size parameter; finite and greater than 0; no upper input limit. Returns: a number. Dimensionless extinction efficiency. Small-size validity is not checked. No work slice is needed. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). A zero denominator in the small-sphere response also gives no value. Example: C<< rayleigh_q_ext( 0.1, { re => 1.33, im => 0.01 } ) >>.

=head2 rayleigh_q_ext_f32

Single-precision form of L</rayleigh_q_ext>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< rayleigh_q_ext_f32( 0.1, { re => 1.33, im => 0.01 } ) >>.

=head2 rayleigh_q_back

Estimates how much light a very small sphere returns toward its source. Call: C<< rayleigh_q_back( $x, $m ) >>. C<x>: dimensionless size parameter; finite and greater than 0; no upper input limit. Returns: a number. Dimensionless backscattering efficiency with the same convention as q_back. Small-size validity is not checked. No work slice is needed. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). A zero denominator in the small-sphere response also gives no value. Example: C<< rayleigh_q_back( 0.1, { re => 1.33, im => 0.01 } ) >>.

=head2 rayleigh_q_back_f32

Single-precision form of L</rayleigh_q_back>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< rayleigh_q_back_f32( 0.1, { re => 1.33, im => 0.01 } ) >>.

=head2 rayleigh_q_ext_second_order

Estimates beam loss with a correction to the simplest small-sphere model. Call: C<< rayleigh_q_ext_second_order( $x, $m ) >>. C<x>: dimensionless size parameter; finite and greater than 0; no upper input limit. Returns: a number. Dimensionless corrected extinction efficiency. Small-size validity is not checked. No work slice is needed. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). A zero denominator in the small-sphere response also gives no value. Example: C<< rayleigh_q_ext_second_order( 0.1, { re => 1.33, im => 0.01 } ) >>.

=head2 rayleigh_q_ext_second_order_f32

Single-precision form of L</rayleigh_q_ext_second_order>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< rayleigh_q_ext_second_order_f32( 0.1, { re => 1.33, im => 0.01 } ) >>.

=head2 anomalous_diffraction_q_ext

Estimates how much light a large sphere removes from the beam. Call: C<< anomalous_diffraction_q_ext( $x, $m ) >>. C<x>: dimensionless size parameter; finite and greater than 0; no upper input limit. Returns: a number. Dimensionless efficiency. The approximation needs x much greater than 1 and an index close to 1; these conditions are not checked. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). Example: C<< anomalous_diffraction_q_ext( 5.71198664289053, { re => 1.33, im => 0.01 } ) >>.

=head2 anomalous_diffraction_q_ext_f32

Single-precision form of L</anomalous_diffraction_q_ext>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< anomalous_diffraction_q_ext_f32( 5.71198664289053, { re => 1.33, im => 0.01 } ) >>.

=head2 anomalous_diffraction_q_abs

Estimates how much light a large sphere takes in. Call: C<< anomalous_diffraction_q_abs( $x, $m ) >>. C<x>: dimensionless size parameter; finite and greater than 0; no upper input limit. Returns: a number. Dimensionless efficiency. The approximation needs x much greater than 1 and an index close to 1; these conditions are not checked. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). Example: C<< anomalous_diffraction_q_abs( 5.71198664289053, { re => 1.33, im => 0.01 } ) >>.

=head2 anomalous_diffraction_q_abs_f32

Single-precision form of L</anomalous_diffraction_q_abs>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< anomalous_diffraction_q_abs_f32( 5.71198664289053, { re => 1.33, im => 0.01 } ) >>.

=head2 size_parameter

Compares the particle size with the light wavelength in its surroundings. Call: C<< size_parameter( $radius, $wavelength, $n_medium ) >>. C<radius>: particle radius in your chosen length unit; finite and greater than 0. C<wavelength>: vacuum wavelength in the same length unit as radius; finite and greater than 0. C<n_medium>: dimensionless real index of the surrounding medium; finite and greater than 0. Returns: a number. Dimensionless size parameter; the result is not restricted to the Mie input range. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). Example: C<< size_parameter( 0.5, 0.55, 1.0 ) >>.

=head2 size_parameter_f32

Single-precision form of L</size_parameter>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< size_parameter_f32( 0.5, 0.55, 1.0 ) >>.

=head2 relative_index

Compares the optical material of the particle with its surroundings. Call: C<< relative_index( $m_particle, $n_medium ) >>. C<m_particle>: dimensionless particle complex index; finite nonnegative parts, with modulus greater than 0 and at most 1000. C<n_medium>: dimensionless real index of the surrounding medium; finite and greater than 0. Returns: a hash ref C<< {re, im} >> with two numbers. Dimensionless complex relative index; its modulus is not capped, so check its range before a Mie call. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). Example: C<< relative_index( { re => 1.33, im => 0.01 }, 1.0 ) >>.

=head2 relative_index_f32

Single-precision form of L</relative_index>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< relative_index_f32( { re => 1.33, im => 0.01 }, 1.0 ) >>.

=head2 cross_section

Turns an efficiency into an effective area. Call: C<< cross_section( $q, $radius ) >>. C<q>: dimensionless efficiency; finite and at least 0. C<radius>: particle radius in your chosen length unit; finite and greater than 0. Returns: a number. Effective area in your length unit squared. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). Example: C<< cross_section( 3.9, 0.5 ) >>.

=head2 cross_section_f32

Single-precision form of L</cross_section>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< cross_section_f32( 3.9, 0.5 ) >>.

=head2 radius_from_size_parameter

Tells you the particle radius for a chosen optical size. Call: C<< radius_from_size_parameter( $x, $wavelength, $n_medium ) >>. C<x>: dimensionless size parameter; finite and greater than 0; no upper input limit. C<wavelength>: vacuum wavelength in the same length unit as radius; finite and greater than 0. C<n_medium>: dimensionless real index of the surrounding medium; finite and greater than 0. Returns: a number. Radius in the wavelength length unit; no Mie size-range check is applied. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). Example: C<< radius_from_size_parameter( 5.71198664289053, 0.55, 1.0 ) >>.

=head2 radius_from_size_parameter_f32

Single-precision form of L</radius_from_size_parameter>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< radius_from_size_parameter_f32( 5.71198664289053, 0.55, 1.0 ) >>.

=head2 wavelength_from_size_parameter

Tells you which vacuum wavelength gives a chosen optical size. Call: C<< wavelength_from_size_parameter( $x, $radius, $n_medium ) >>. C<x>: dimensionless size parameter; finite and greater than 0; no upper input limit. C<radius>: particle radius in your chosen length unit; finite and greater than 0. C<n_medium>: dimensionless real index of the surrounding medium; finite and greater than 0. Returns: a number. Vacuum wavelength in the radius length unit; no Mie size-range check is applied. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). Example: C<< wavelength_from_size_parameter( 5.71198664289053, 0.5, 1.0 ) >>.

=head2 wavelength_from_size_parameter_f32

Single-precision form of L</wavelength_from_size_parameter>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< wavelength_from_size_parameter_f32( 5.71198664289053, 0.5, 1.0 ) >>.

=head2 efficiency_from_cross_section

Turns an effective area into an efficiency. Call: C<< efficiency_from_cross_section( $c, $radius ) >>. C<c>: cross section in the radius length unit squared; finite and at least 0. C<radius>: particle radius in your chosen length unit; finite and greater than 0. Returns: a number. Dimensionless efficiency. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). Example: C<< efficiency_from_cross_section( 3.0, 0.5 ) >>.

=head2 efficiency_from_cross_section_f32

Single-precision form of L</efficiency_from_cross_section>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< efficiency_from_cross_section_f32( 3.0, 0.5 ) >>.

=head2 mass_extinction_coefficient

Tells you the beam loss per unit mass of particles. Call: C<< mass_extinction_coefficient( $q_ext, $radius, $density ) >>. C<q_ext>: dimensionless extinction efficiency; finite and at least 0. C<radius>: particle radius in your chosen length unit; finite and greater than 0. C<density>: particle material mass per volume in units consistent with radius; finite and greater than 0. Returns: a number. Area per mass; metres and kg/m^3 give m^2/kg. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite calculation (see L</ERRORS>). Example: C<< mass_extinction_coefficient( 3.9, 0.5, 1000.0 ) >>.

=head2 mass_extinction_coefficient_f32

Single-precision form of L</mass_extinction_coefficient>. The same arguments, limits, return structure and errors apply. See L</NUMBER TYPES AND ACCURACY>. Example: C<< mass_extinction_coefficient_f32( 3.9, 0.5, 1000.0 ) >>.

=head1 ERRORS

A failed C call throws a subclass of L<Math::RiceMath::Mie::Error>. All classes inherit the methods below. Test a class with C<< $error->isa(...) >>.

=over 4

=item Math::RiceMath::Mie::Error::InvalidInput

Kind 1, C<invalid_input>: an argument breaks its domain or a buffer is too short.

=item Math::RiceMath::Mie::Error::NoValue

Kind 2, C<no_value>: valid inputs give no defined finite result.

=item Math::RiceMath::Mie::Error::NullPointer

Kind 3, C<null_pointer>: a C pointer argument is null.

=item Math::RiceMath::Mie::Error::Panic

Kind 4, C<panic>: the Rust core panicked.

=item Math::RiceMath::Mie::Error::UnknownError

Kind 5, C<unknown_error>: an unknown C error kind was returned.

=item Math::RiceMath::Mie::Error::LibraryNotFound

C<library_not_found>: the native library cannot be found. This also occurs if C<RICEMATH_MIE_LIB> names a missing file. Its C<reason> gives the library search failure. C status fields are not set.

=back

C<status> gives the full C code. C<kind> gives its numeric kind. C<kind_name> gives the kind name. C<field> names the invalid argument. C<reason> explains the failure. C<position> is the zero-based argument position, or C<undef> if none is encoded. C<expected>, C<found>, C<index>, C<expected_value> and C<found_value> give optional C details. Each is C<undef> when the C library supplies no value. C<message> joins the defined, nonempty kind name, field and reason with C<: >. String conversion calls C<message>. Exception objects are true in boolean context. The C<new> class method accepts field/value pairs. C<throw> creates and dies with an object. C<throw_status> converts a C status and detail hash to an exception.

    my $ok = eval { terms(0); 1 };
    my $error = $@;
    if (!$ok && ref $error && $error->isa('Math::RiceMath::Mie::Error::InvalidInput')) {
        print $error->field, ': ', $error->reason, "\n";
    }

=head1 NUMBER TYPES AND ACCURACY

Real inputs and results are Perl numbers (double precision). The C<_f32> functions round inputs to single precision and compute in single precision. Results return as normal Perl numbers. Counts remain Perl integers. The term count is calculated in C<f64>, also for the C<_f32> form. Complex results are hash refs C<{re, im}>. Complex inputs also accept an array ref C<[re, im]> or a real number. Coefficient results contain an integer count and array refs of complex hash refs. Counts select buffer sizes, not byte sizes. No arbitrary-precision integer or decimal-string interface is provided. Numeric strings undergo the normal Perl/FFI conversion to machine numbers. They do not preserve extra decimal precision.

Every numerical result comes from the C library and the Rust core. For the same machine inputs, it has the same bits as the Rust result. The tests replay reference rows and compare bits. The Rust validation report covers 46 entries and 16,075 rows in both precisions. References come from mpmath, scipy and numpy. The largest measured error is 3.597 times C<eps * scale>. This bound applies only to the tested rows. It is not a guarantee for all inputs. Batch functions are Rust-only.

=head1 SEE ALSO

L<Math::RiceMath::Mie::Error>, L<Math::RiceMath::Mie::FFI>, L<Math::RiceMath>, L<FFI::Platypus>, L<https://github.com/ricemath/ricemath-mie/blob/HEAD/docs/perl.md>, L<https://ricemath.com/>.

=head1 SUPPORT

Report faults at L<https://github.com/ricemath/ricemath-mie/issues>. Read the CPAN documentation at L<https://metacpan.org/pod/Math::RiceMath::Mie>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0, at your option. See the distribution LICENSE. The author's home page is L<https://justanyone.com>.

=cut
