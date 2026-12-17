package Math::RiceMath::Qmc;
use 5.020;
use strict;
use warnings;
use Exporter qw(import);
use Math::RiceMath::Qmc::FFI;
our $VERSION = 'v0.1.2';
our @EXPORT_OK;
my @functions = map { [ split /[|]/xms, $_ ] } split /\n/xms, <<'FUNCTIONS';
weighted_l2_star_discrepancy_squared|rm_qmc_weighted_l2_star_discrepancy_squared|points:f[] dim:z weights:f[]|f
weighted_centered_discrepancy_squared|rm_qmc_weighted_centered_discrepancy_squared|points:f[] dim:z weights:f[]|f
symmetric_discrepancy_squared|rm_qmc_symmetric_discrepancy_squared|points:f[] dim:z|f
unanchored_discrepancy_squared|rm_qmc_unanchored_discrepancy_squared|points:f[] dim:z|f
l2_star_discrepancy_squared|rm_qmc_l2_star_discrepancy_squared|points:f[] dim:z|f
centered_discrepancy_squared|rm_qmc_centered_discrepancy_squared|points:f[] dim:z|f
wrap_around_discrepancy_squared|rm_qmc_wrap_around_discrepancy_squared|points:f[] dim:z|f
mixture_discrepancy_squared|rm_qmc_mixture_discrepancy_squared|points:f[] dim:z|f
star_discrepancy_1d|rm_qmc_star_discrepancy_1d|points:f[] work:f[]|f
star_discrepancy_2d|rm_qmc_star_discrepancy_2d|points:f[] work:f[]|f
mix64|rm_qmc_mix64|x:u|u
dimension_seed|rm_qmc_dimension_seed|seed:u j:z|u
lattice_point|rm_qmc_lattice_point|n:u n_points:u generator:u[] out:f[]|void
korobov_generator|rm_qmc_korobov_generator|a:u n_points:u out:u[]|void
shifted_lattice_point|rm_qmc_shifted_lattice_point|n:u n_points:u generator:u[] shift:f[] out:f[]|void
cbc_generator|rm_qmc_cbc_generator|n_points:u weights:f[] out:u[] work:f[]|f
lattice_criterion|rm_qmc_lattice_criterion|n_points:u generator:u[] weights:f[]|f
embedded_lattice_point|rm_qmc_embedded_lattice_point|i:u m_max:b generator:u[] out:f[]|void
embedded_lattice_point_u64|rm_qmc_embedded_lattice_point_u64|i:u m_max:b generator:u[] out:u[]|void
owen_scramble_u64|rm_qmc_owen_scramble_u64|x:u seed:u|u
owen_van_der_corput|rm_qmc_owen_van_der_corput|n:u seed:u|f
radical_inverse_exact|rm_qmc_radical_inverse_exact|n:u base:b|r
radical_inverse|rm_qmc_radical_inverse|n:u base:b|f
van_der_corput|rm_qmc_van_der_corput|n:u|f
unit_from_u64|rm_qmc_unit_from_u64|x:u|f
nth_prime|rm_qmc_nth_prime|j:z|b
halton_point|rm_qmc_halton_point|n:u out:f[]|void
hammersley_point|rm_qmc_hammersley_point|i:u n_points:u out:f[]|void
halton_points|rm_qmc_halton_points|start:u dim:z out:f[]|void
scrambled_radical_inverse|rm_qmc_scrambled_radical_inverse|n:u base:b seed:u|f
scrambled_halton_point|rm_qmc_scrambled_halton_point|n:u seed:u out:f[]|void
leaped_halton_point|rm_qmc_leaped_halton_point|n:u leap:u out:f[]|void
permuted_radical_inverse|rm_qmc_permuted_radical_inverse|n:u base:b seed:u|f
permuted_halton_point|rm_qmc_permuted_halton_point|n:u seed:u out:f[]|void
owen_sobol_point|rm_qmc_owen_sobol_point|n:u seed:u out:f[]|void
digital_shift_sobol_point|rm_qmc_digital_shift_sobol_point|n:u seed:u out:f[]|void
lms_sobol_point_u64|rm_qmc_lms_sobol_point_u64|n:u seed:u out:u[]|void
lms_sobol_point|rm_qmc_lms_sobol_point|n:u seed:u out:f[]|void
sobol_point_u64|rm_qmc_sobol_point_u64|n:u out:u[]|void
sobol_point|rm_qmc_sobol_point|n:u out:f[]|void
interlaced_sobol_point_u64|rm_qmc_interlaced_sobol_point_u64|n:u alpha:b out:u[]|void
interlaced_sobol_point|rm_qmc_interlaced_sobol_point|n:u alpha:b out:f[]|void
sobol_point_u64_with|rm_qmc_sobol_point_u64_with|table:t n:u out:u[]|void
sobol_point_with|rm_qmc_sobol_point_with|table:t n:u out:f[]|void
sobol_points_with|rm_qmc_sobol_points_with|table:t start:u count:z out:f[]|void
sobol_table_init|rm_qmc_sobol_table_init|dim:z|t
FUNCTIONS

for my $row (@functions) {
    my ( $name, $cname, $args, $result ) = @{$row};
    for my $suffix ( q{}, ( $args =~ /:f/xms || $result eq 'f' ? '_f32' : () ) ) {
        my $public = $name . $suffix;
        push @EXPORT_OK, $public;
        ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install public subs from the ABI table.
        no strict 'refs';
        *{$public}
            = Math::RiceMath::Qmc::FFI->binding( $cname . $suffix, $args, $result, length $suffix );
    }
}
1;
__END__
=head1 NAME

Math::RiceMath::Qmc - Quasi-Monte Carlo functions through the RiceMath C library

=head1 SYNOPSIS

    use Math::RiceMath::Qmc qw(lattice_point);
    my $point = [0, 0];
    lattice_point(1, 7, [1, 3], $point);

=head1 DESCRIPTION

The native library loads on the first call. Slices are array references. Functions update out and work on success. Point and
integer generator functions return no value; CBC returns its criterion. Other
functions return a scalar. Floating functions use double precision unless their
name ends in _f32. Discrepancy points are row-major coordinates in [0, 1].

=head1 FUNCTIONS

=over 4

=item weighted_l2_star_discrepancy_squared(points, dim, weights), weighted_l2_star_discrepancy_squared_f32(points, dim, weights)

=item weighted_centered_discrepancy_squared(points, dim, weights), weighted_centered_discrepancy_squared_f32(points, dim, weights)

=item symmetric_discrepancy_squared(points, dim), symmetric_discrepancy_squared_f32(points, dim)

=item unanchored_discrepancy_squared(points, dim), unanchored_discrepancy_squared_f32(points, dim)

=item l2_star_discrepancy_squared(points, dim), l2_star_discrepancy_squared_f32(points, dim)

=item centered_discrepancy_squared(points, dim), centered_discrepancy_squared_f32(points, dim)

=item wrap_around_discrepancy_squared(points, dim), wrap_around_discrepancy_squared_f32(points, dim)

=item mixture_discrepancy_squared(points, dim), mixture_discrepancy_squared_f32(points, dim)

=item star_discrepancy_1d(points, work), star_discrepancy_1d_f32(points, work)

=item star_discrepancy_2d(points, work), star_discrepancy_2d_f32(points, work)

=item mix64(x)

=item dimension_seed(seed, j)

=item lattice_point(n, n_points, generator, out), lattice_point_f32(n, n_points, generator, out)

=item korobov_generator(a, n_points, out)

=item shifted_lattice_point(n, n_points, generator, shift, out), shifted_lattice_point_f32(n, n_points, generator, shift, out)

=item cbc_generator(n_points, weights, out, work), cbc_generator_f32(n_points, weights, out, work)

=item lattice_criterion(n_points, generator, weights), lattice_criterion_f32(n_points, generator, weights)

=item embedded_lattice_point(i, m_max, generator, out), embedded_lattice_point_f32(i, m_max, generator, out)

=item embedded_lattice_point_u64(i, m_max, generator, out)

=item owen_scramble_u64(x, seed)

=item owen_van_der_corput(n, seed), owen_van_der_corput_f32(n, seed)

=item radical_inverse_exact(n, base)

=item radical_inverse(n, base), radical_inverse_f32(n, base)

=item van_der_corput(n), van_der_corput_f32(n)

=item unit_from_u64(x), unit_from_u64_f32(x)

=item nth_prime(j)

=item halton_point(n, out), halton_point_f32(n, out)

=item hammersley_point(i, n_points, out), hammersley_point_f32(i, n_points, out)

=item halton_points(start, dim, out), halton_points_f32(start, dim, out)

=item scrambled_radical_inverse(n, base, seed), scrambled_radical_inverse_f32(n, base, seed)

=item scrambled_halton_point(n, seed, out), scrambled_halton_point_f32(n, seed, out)

=item leaped_halton_point(n, leap, out), leaped_halton_point_f32(n, leap, out)

=item permuted_radical_inverse(n, base, seed), permuted_radical_inverse_f32(n, base, seed)

=item permuted_halton_point(n, seed, out), permuted_halton_point_f32(n, seed, out)

=item owen_sobol_point(n, seed, out), owen_sobol_point_f32(n, seed, out)

=item digital_shift_sobol_point(n, seed, out), digital_shift_sobol_point_f32(n, seed, out)

=item lms_sobol_point_u64(n, seed, out)

=item lms_sobol_point(n, seed, out), lms_sobol_point_f32(n, seed, out)

=item sobol_point_u64(n, out)

=item sobol_point(n, out), sobol_point_f32(n, out)

=item interlaced_sobol_point_u64(n, alpha, out)

=item interlaced_sobol_point(n, alpha, out), interlaced_sobol_point_f32(n, alpha, out)

=item sobol_point_u64_with(table, n, out)

=item sobol_point_with(table, n, out), sobol_point_with_f32(table, n, out)

=item sobol_points_with(table, start, count, out), sobol_points_with_f32(table, start, count, out)

=item sobol_table_init(dim)

radical_inverse_exact returns a Fraction record with num_lo, num_hi, den_lo and
den_hi accessors: each integer is lo + 2^64 * hi. nth_prime uses a zero-based
index. sobol_table_init(dim) returns an owned table for 1 through 64 dimensions;
pass it unchanged to the *_with functions. Single points may use a coordinate
prefix; batches require count times the table dimension outputs in row order.
Tables can be reused across calls. Fixed-point outputs represent x / 2^64.
Permuted Halton accepts the first 54 prime bases and at most 54 coordinates.
Interlacing accepts alpha 1 through 4. Sobol uses the crate's own direction
numbers; its high-dimensional quality is not tuned.

=back

=head1 ERRORS

Nonzero C status throws a Math::RiceMath::Qmc::Error subclass: InvalidInput,
LengthMismatch, NullPointer, Panic or UnknownError. Each call owns its detail.
See L<Math::RiceMath::Qmc::Error> for accessors. Missing libraries throw
LibraryNotFound, naming RICEMATH_QMC_LIB and the repository default location.

=head1 LICENSE

Copyright Kevin J. Rice. Licensed under MIT OR Apache-2.0.
=cut
