package Math::RiceMath::FluidFittings;

use strict;
use warnings;

use Exporter 'import';
use Carp                                 qw(croak);
use Math::RiceMath::FluidFittings::FFI   ();
use Math::RiceMath::FluidFittings::Error ();

our $VERSION   = 'v0.1.2';
our @EXPORT_OK = ();

my @functions = (
    [ 'change_k_basis',        'rm_fluidfittings_change_k_basis',        [qw(k1 d1 d2)] ],
    [ 'pressure_drop',         'rm_fluidfittings_pressure_drop',         [qw(k rho v)] ],
    [ 'k_from_pressure_drop',  'rm_fluidfittings_k_from_pressure_drop',  [qw(dp rho v)] ],
    [ 'bend_rounded',          'rm_fluidfittings_bend_rounded',          [qw(d rc angle fd)] ],
    [ 'bend_miter',            'rm_fluidfittings_bend_miter',            [qw(angle)] ],
    [ 'contraction_sudden',    'rm_fluidfittings_contraction_sudden',    [qw(d1 d2)] ],
    [ 'contraction_rounded',   'rm_fluidfittings_contraction_rounded',   [qw(d1 d2 rc)] ],
    [ 'contraction_conical',   'rm_fluidfittings_contraction_conical',   [qw(d1 d2 angle fd)] ],
    [ 'contraction_beveled',   'rm_fluidfittings_contraction_beveled',   [qw(d1 d2 l angle)] ],
    [ 'diffuser_conical',      'rm_fluidfittings_diffuser_conical',      [qw(d1 d2 angle fd)] ],
    [ 'diffuser_curved',       'rm_fluidfittings_diffuser_curved',       [qw(d1 d2 l)] ],
    [ 'diffuser_pipe_reducer', 'rm_fluidfittings_diffuser_pipe_reducer', [qw(d1 d2 l fd1 fd2)] ],
    [ 'entrance_sharp',        'rm_fluidfittings_entrance_sharp',        [qw()] ],
    [ 'entrance_rounded',      'rm_fluidfittings_entrance_rounded',      [qw(d rc)] ],
    [ 'entrance_angled',       'rm_fluidfittings_entrance_angled',       [qw(angle)] ],
    [ 'entrance_beveled',      'rm_fluidfittings_entrance_beveled',      [qw(d l angle)] ],
    [   'entrance_beveled_orifice', 'rm_fluidfittings_entrance_beveled_orifice', [qw(d d_o l angle)]
    ],
    [ 'entrance_distance', 'rm_fluidfittings_entrance_distance', [qw(d t)] ],
    [ 'exit_normal',       'rm_fluidfittings_exit_normal',       [qw()] ],
);

# The symbol of each function is its name with the prefix rm_fluidfittings_.
my %part3 = (
    expansion_sudden                   => [qw(d1 d2)],
    isa_1932_nozzle_coefficient        => [qw(d d_o re_d)],
    long_radius_nozzle_coefficient     => [qw(d d_o re_d)],
    venturi_nozzle_coefficient         => [qw(d d_o)],
    nozzle_expansibility               => [qw(d d_o p1 p2 kappa)],
    orifice_coefficient                => [qw(d d_o re_d taps)],
    orifice_expansibility              => [qw(d d_o p1 p2 kappa)],
    orifice_pressure_loss              => [qw(d d_o c dp)],
    orifice_loss_coefficient           => [qw(d d_o c)],
    orifice_quarter_circle_coefficient => [qw(d d_o)],
    orifice_coefficient_from_loss      => [qw(d d_o k)],
    mass_flow                          => [qw(meter d d_o dp rho mu epsilon)],
    differential_pressure              => [qw(meter d d_o qm rho mu epsilon)],
    cv_to_kv                           => [qw(cv)],
    kv_to_cv                           => [qw(kv)],
    k_to_kv                            => [qw(k d)],
    kv_to_k                            => [qw(kv d)],
    k_to_cv                            => [qw(k d)],
    cv_to_k                            => [qw(cv d)],
);

for my $base ( sort keys %part3 ) {
    push @functions, [ $base, "rm_fluidfittings_$base", $part3{$base} ];
}

for my $row (@functions) {
    my ( $base, $symbol, $args ) = @{$row};
    for my $suffix ( q{}, '_f32' ) {
        my $name = $base . $suffix;
        my $type = $suffix ? 'float' : 'double';
        my $call;
        no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install the table-generated public functions.
        *{$name} = sub {
            croak "$name expects " . scalar( @{$args} ) . ' arguments' if @_ != @{$args};
            $call //= Math::RiceMath::FluidFittings::FFI->function( $symbol . $suffix,
                $type, scalar @{$args} );
            my $detail = Math::RiceMath::FluidFittings::FFI::Detail->new;
            my $out    = 0;
            my $status = $call->call( @_, \$out, $detail->pointer );
            Math::RiceMath::FluidFittings::Error->throw( $status, $detail ) if $status;
            return $out;
        };
        push @EXPORT_OK, $name;
    }
}

1;

__END__

=head1 NAME

Math::RiceMath::FluidFittings - fluid fittings loss functions over the C library

=head1 SYNOPSIS

    use Math::RiceMath::FluidFittings ();
    print "version $Math::RiceMath::FluidFittings::VERSION\n";

=head1 DESCRIPTION

This module binds the C library of the ricemath-fluid-fittings crate with
L<FFI::Platypus>. Import functions explicitly from C<@EXPORT_OK>. Unsuffixed
functions compute in f64; C<_f32> twins compute in f32. Results are scalars.
Lengths use one common unit; angles use degrees. Pressure uses Pa, density
kg/m^3 and velocity m/s. Domain checks come from the Rust core.

=head1 FUNCTIONS

Each function returns dimensionless K, except C<pressure_drop>, which returns Pa.

=head2 change_k_basis(k1, d1, d2) / change_k_basis_f32(k1, d1, d2)

Returns K on the new diameter basis d2.

=head2 pressure_drop(k, rho, v) / pressure_drop_f32(k, rho, v)

Returns pressure drop in Pa from K, density and velocity.

=head2 k_from_pressure_drop(dp, rho, v) / k_from_pressure_drop_f32(dp, rho, v)

Returns K from pressure drop, density and velocity.

=head2 bend_rounded(d, rc, angle, fd) / bend_rounded_f32(d, rc, angle, fd)

Returns dimensionless K for the bend rounded correlation.

=head2 bend_miter(angle) / bend_miter_f32(angle)

Returns dimensionless K for the bend miter correlation.

=head2 contraction_sudden(d1, d2) / contraction_sudden_f32(d1, d2)

Returns dimensionless K for the contraction sudden correlation.

=head2 contraction_rounded(d1, d2, rc) / contraction_rounded_f32(d1, d2, rc)

Returns dimensionless K for the contraction rounded correlation.

=head2 contraction_conical(d1, d2, angle, fd) / contraction_conical_f32(d1, d2, angle, fd)

Returns dimensionless K for the contraction conical correlation.

=head2 contraction_beveled(d1, d2, l, angle) / contraction_beveled_f32(d1, d2, l, angle)

Returns dimensionless K for the contraction beveled correlation.

=head2 diffuser_conical(d1, d2, angle, fd) / diffuser_conical_f32(d1, d2, angle, fd)

Returns dimensionless K for the diffuser conical correlation.

=head2 diffuser_curved(d1, d2, l) / diffuser_curved_f32(d1, d2, l)

Returns dimensionless K for the diffuser curved correlation.

=head2 diffuser_pipe_reducer(d1, d2, l, fd1, fd2) / diffuser_pipe_reducer_f32(d1, d2, l, fd1, fd2)

Returns dimensionless K for the diffuser pipe reducer correlation.

=head2 entrance_sharp() / entrance_sharp_f32()

Returns sharp entrance K.

=head2 entrance_rounded(d, rc) / entrance_rounded_f32(d, rc)

Returns dimensionless K for the entrance rounded correlation.

=head2 entrance_angled(angle) / entrance_angled_f32(angle)

Returns dimensionless K for the entrance angled correlation.

=head2 entrance_beveled(d, l, angle) / entrance_beveled_f32(d, l, angle)

Returns dimensionless K for the entrance beveled correlation.

=head2 entrance_beveled_orifice(d, d_o, l, angle) / entrance_beveled_orifice_f32(d, d_o, l, angle)

Returns dimensionless K for the entrance beveled orifice correlation.

=head2 entrance_distance(d, t) / entrance_distance_f32(d, t)

Returns dimensionless K for the entrance distance correlation.

=head2 exit_normal() / exit_normal_f32()

Returns normal exit K.

=head2 expansion_sudden(d1, d2) / expansion_sudden_f32(d1, d2)

Returns dimensionless K of a sudden expansion.

=head2 isa_1932_nozzle_coefficient(d, d_o, re_d) / isa_1932_nozzle_coefficient_f32(d, d_o, re_d)

Returns the discharge coefficient C of an ISA 1932 nozzle.

=head2 long_radius_nozzle_coefficient(d, d_o, re_d) / long_radius_nozzle_coefficient_f32(d, d_o, re_d)

Returns the discharge coefficient C of a long radius nozzle.

=head2 venturi_nozzle_coefficient(d, d_o) / venturi_nozzle_coefficient_f32(d, d_o)

Returns the discharge coefficient C of a venturi nozzle.

=head2 nozzle_expansibility(d, d_o, p1, p2, kappa) / nozzle_expansibility_f32(d, d_o, p1, p2, kappa)

Returns the expansibility epsilon of a nozzle.

=head2 orifice_coefficient(d, d_o, re_d, taps) / orifice_coefficient_f32(d, d_o, re_d, taps)

Returns the discharge coefficient C of an orifice plate. C<taps> is 0 (corner),
1 (flange) or 2 (D and D/2).

=head2 orifice_expansibility(d, d_o, p1, p2, kappa) / orifice_expansibility_f32(d, d_o, p1, p2, kappa)

Returns the expansibility epsilon of an orifice plate.

=head2 orifice_pressure_loss(d, d_o, c, dp) / orifice_pressure_loss_f32(d, d_o, c, dp)

Returns the permanent pressure loss of an orifice plate in Pa.

=head2 orifice_loss_coefficient(d, d_o, c) / orifice_loss_coefficient_f32(d, d_o, c)

Returns the dimensionless loss coefficient K of an orifice plate.

=head2 orifice_quarter_circle_coefficient(d, d_o) / orifice_quarter_circle_coefficient_f32(d, d_o)

Returns the discharge coefficient C of a quarter-circle orifice.

=head2 orifice_coefficient_from_loss(d, d_o, k) / orifice_coefficient_from_loss_f32(d, d_o, k)

Returns the discharge coefficient C of an orifice plate from its loss coefficient K.

=head2 mass_flow(meter, d, d_o, dp, rho, mu, epsilon) / mass_flow_f32(meter, d, d_o, dp, rho, mu, epsilon)

Returns mass flow for a meter code: 0..2 orifice (corner, flange, D and D/2
taps), 3 ISA 1932 nozzle, 4 long radius nozzle, 5 venturi nozzle.

=head2 differential_pressure(meter, d, d_o, qm, rho, mu, epsilon) / differential_pressure_f32(meter, d, d_o, qm, rho, mu, epsilon)

Returns the differential pressure in Pa for a mass flow and a meter code.

=head2 cv_to_kv(cv) / cv_to_kv_f32(cv)

Converts a Cv flow factor to Kv.

=head2 kv_to_cv(kv) / kv_to_cv_f32(kv)

Converts a Kv flow factor to Cv.

=head2 k_to_kv(k, d) / k_to_kv_f32(k, d)

Converts K on diameter d to Kv.

=head2 kv_to_k(kv, d) / kv_to_k_f32(kv, d)

Converts Kv to K on diameter d.

=head2 k_to_cv(k, d) / k_to_cv_f32(k, d)

Converts K on diameter d to Cv.

=head2 cv_to_k(cv, d) / cv_to_k_f32(cv, d)

Converts Cv to K on diameter d.

=head1 ERRORS

Calls throw L<Math::RiceMath::FluidFittings::Error> subclasses with the C
status, kind, argument position, field and reason. Missing libraries throw
C<Math::RiceMath::FluidFittings::Error::LibraryNotFound>. Numeric detail
accessors return undef unless the corresponding C bit is set.

=head1 LICENSE

MIT OR Apache-2.0

=cut
