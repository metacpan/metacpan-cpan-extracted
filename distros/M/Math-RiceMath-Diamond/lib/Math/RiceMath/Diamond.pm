package Math::RiceMath::Diamond;
use strict;
use warnings;
our $VERSION = 'v0.2.0';
use Exporter 'import';
use Math::RiceMath::Diamond::FFI;
our @EXPORT_OK;

# D: size, R: real, c/r: complex/real input, C/V: complex/real output, B/S: result.
my @functions = (
    [ 'choi_from_kraus',                           'd_in:D d_out:D kraus:c out:C' ],
    [ 'choi_of_unitary',                           'd:D u:c out:C' ],
    [ 'choi_output_trace',                         'd_in:D d_out:D j:c out:C' ],
    [ 'hermitian_eigenvalues',                     'd:D a:c values:V' ],
    [ 'hermitian_eigen',                           'd:D a:c values:V vectors:C' ],
    [ 'psd_sqrt',                                  'd:D a:c out:C' ],
    [ 'diamond_bounds',                            'd_in:D d_out:D j:c out:B' ],
    [ 'diamond_distance_bounds',                   'd_in:D d_out:D j1:c j2:c out:B' ],
    [ 'trace_norm',                                'd:D a:c out:S' ],
    [ 'operator_norm',                             'd:D a:c out:S' ],
    [ 'helstrom_success',                          'd:D prior:R rho:c sigma:c out:S' ],
    [ 'schatten_norm',                             'd:D a:c p:R out:S' ],
    [ 'state_fidelity',                            'd:D rho:c sigma:c out:S' ],
    [ 'pauli_diagonal_diamond',                    'n:D c:r out:S' ],
    [ 'pauli_channel_diamond',                     'n:D p:r q:r out:S' ],
    [ 'qubit_ptm_diamond',                         'a:r b:r out:S' ],
    [ 'depolarizing_diamond',                      'd:D p:R q:R out:S' ],
    [ 'weyl_channel_diamond',                      'd:D p:r q:r out:S' ],
    [ 'dephasing_diamond',                         'd:D p:R q:R out:S' ],
    [ 'weyl_channel_choi',                         'd:D p:r out:C' ],
    [ 'pauli_twirl',                               'n:D j:c out:V' ],
    [ 'average_gate_fidelity',                     'd:D j:c out:S' ],
    [ 'pauli_transfer_matrix',                     'n:D j:c out:V' ],
    [ 'process_fidelity',                          'd:D j:c out:S' ],
    [ 'unitarity',                                 'n:D j:c out:S' ],
    [ 'unitary_diamond_from_phases',               'phases:r out:S' ],
    [ 'unitary_diamond_qubit',                     'u:c v:c out:S' ],
    [ 'unitary_discrimination_from_phases',        'prior:R phases:r out:S' ],
    [ 'unitary_discrimination_qubit',              'prior:R u:c v:c out:S' ],
    [ 'unitary_diamond_copies_from_phases',        'phases:r copies:U out:S' ],
    [ 'unitary_discrimination_copies_from_phases', 'prior:R phases:r copies:U out:S' ],
    [ 'copies_for_perfect_discrimination',         'phases:r out:N' ],
    [ 'pauli_channel_discrimination',              'prior:R n:D p:r q:r out:S' ],
    [ 'depolarizing_discrimination',               'prior:R d:D p:R q:R out:S' ],
    [ 'qubit_ptm_discrimination',                  'prior:R a:r b:r out:S' ],
    [ 'diamond_lower_at',                          'd_in:D d_out:D j:c sigma:c out:S' ],
    [ 'diamond_lower_product',                     'd_in:D d_out:D j:c ket:c out:S' ],
);
for my $row (@functions) {
    my ( $name, $args ) = @{$row};
    for my $suffix ( q{}, '_f32' ) {
        my $public = $name . $suffix;
        no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Install the fixed public binding table.
        *{$public}
            = Math::RiceMath::Diamond::FFI::make( 'rm_diamond_' . $public, $args, length $suffix );
        push @EXPORT_OK, $public;
    }
}
1;
__END__

=head1 NAME

Math::RiceMath::Diamond - diamond norm distances between quantum channels, with bounds from Choi matrices

=head1 VERSION

This document describes version v0.2.0.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::Diamond qw(trace_norm depolarizing_diamond unitary_diamond_from_phases);

    my $norm = trace_norm( 2, [ [ 1, 0 ], [ 0, 0 ], [ 0, 0 ], [ -1, 0 ] ] );
    printf "trace_norm %.6f\n", $norm;
    printf "depolarizing %.6f\n", depolarizing_diamond( 2, 0.1, 0.2 );
    printf "phases %.6f\n", unitary_diamond_from_phases( [ 0, 1.0 ] );

This prints:

    trace_norm 2.000000
    depolarizing 0.150000
    phases 0.958851

=head1 DESCRIPTION

C<Math::RiceMath::Diamond> calculates diamond-norm distances between quantum channels.
It also gives bounds on the diamond norm from a Choi matrix.

Some machines change a small quantum system in a known way.
Two such machines can look alike and still act a little differently.
This library gives a number for how different they are.
A small number means that nothing can tell them apart easily.
A large number means that a test can tell them apart almost every time.

The module has no C or XS code of its own.
It calls the verified Rust core through the C shared library C<ricemath-diamond-capi>.
It uses L<FFI::Platypus> for the calls.
Prebuilt binaries are at L<https://github.com/ricemath/ricemath-diamond/releases>.
Or set the environment variable C<RICEMATH_DIAMOND_LIB> to the path of the library file.

Arguments follow Rust order.
Complex entries are C<[re, im]> pairs, and matrices are row-major array references.
Output arrays are filled on success and returned.
Bounds return C<{lower, upper}>; other results are scalars.
Dimensions are at most 16, with C<d_in * d_out E<lt>= 16> for Choi matrices.

=head1 INSTALLATION

Install the module with C<cpanm>. It installs the C library through the
runtime prerequisite L<Alien::RiceMath>:

    cpanm Math::RiceMath::Diamond

The loader selects the Diamond library from L<Alien::RiceMath>.
To use a library that you installed yourself, set C<RICEMATH_DIAMOND_LIB>
to its file path. This variable takes precedence over Alien discovery.
Prebuilt libraries are available from
L<https://github.com/ricemath/ricemath-diamond/releases>.

The module needs Perl 5.20 or later and L<FFI::Platypus> 2.00 or later.

=head1 EXPORTS

The module exports nothing by default.
Put the names that you need in the import list:

    use Math::RiceMath::Diamond qw(trace_norm);

Every public function and its C<_f32> twin is in C<@EXPORT_OK>.

=head1 FUNCTIONS

Each function has a twin with the end C<_f32> that works in single precision.
The twin takes the same arguments and gives the same kind of result.

=head2 choi_from_kraus

Makes the Choi matrix of a channel from its Kraus operators.

    my $result = choi_from_kraus($d_in, $d_out, $kraus, $out);

Inputs:

C<$d_in> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$d_out> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$kraus> is array reference of C<[re, im]> pairs, row by row.

Returns the filled array reference C<$out>.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(choi_from_kraus);
    my $result = choi_from_kraus($d_in, $d_out, $kraus, $out);

=head2 choi_from_kraus_f32

The single-precision twin of L</choi_from_kraus>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(choi_from_kraus_f32);
    my $result = choi_from_kraus_f32($d_in, $d_out, $kraus, $out);

=head2 choi_of_unitary

Makes the Choi matrix of one gate.

    my $result = choi_of_unitary($d, $u, $out);

Inputs:

C<$d> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$u> is array reference of C<[re, im]> pairs, row by row.

Returns the filled array reference C<$out>.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(choi_of_unitary);
    my $result = choi_of_unitary($d, $u, $out);

=head2 choi_of_unitary_f32

The single-precision twin of L</choi_of_unitary>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(choi_of_unitary_f32);
    my $result = choi_of_unitary_f32($d, $u, $out);

=head2 choi_output_trace

Sums out the output part of a Choi matrix.

    my $result = choi_output_trace($d_in, $d_out, $j, $out);

Inputs:

C<$d_in> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$d_out> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$j> is array reference of C<[re, im]> pairs, row by row.

Returns the filled array reference C<$out>.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(choi_output_trace);
    my $result = choi_output_trace($d_in, $d_out, $j, $out);

=head2 choi_output_trace_f32

The single-precision twin of L</choi_output_trace>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(choi_output_trace_f32);
    my $result = choi_output_trace_f32($d_in, $d_out, $j, $out);

=head2 hermitian_eigenvalues

Finds the eigenvalues of a Hermitian matrix, from the smallest to the largest.

    my $result = hermitian_eigenvalues($d, $a, $values);

Inputs:

C<$d> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$a> is array reference of C<[re, im]> pairs, row by row.

Returns the filled array reference C<$values>.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(hermitian_eigenvalues);
    my $result = hermitian_eigenvalues($d, $a, $values);

=head2 hermitian_eigenvalues_f32

The single-precision twin of L</hermitian_eigenvalues>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(hermitian_eigenvalues_f32);
    my $result = hermitian_eigenvalues_f32($d, $a, $values);

=head2 hermitian_eigen

Finds the eigenvalues and the eigenvectors of a Hermitian matrix.

    my $result = hermitian_eigen($d, $a, $values, $vectors);

Inputs:

C<$d> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$a> is array reference of C<[re, im]> pairs, row by row.

Returns the filled array references C<$values>, C<$vectors>.
Each array is filled and returned.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(hermitian_eigen);
    my $result = hermitian_eigen($d, $a, $values, $vectors);

=head2 hermitian_eigen_f32

The single-precision twin of L</hermitian_eigen>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(hermitian_eigen_f32);
    my $result = hermitian_eigen_f32($d, $a, $values, $vectors);

=head2 psd_sqrt

Finds the square root of a matrix that has no negative eigenvalue.

    my $result = psd_sqrt($d, $a, $out);

Inputs:

C<$d> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$a> is array reference of C<[re, im]> pairs, row by row.

Returns the filled array reference C<$out>.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(psd_sqrt);
    my $result = psd_sqrt($d, $a, $out);

=head2 psd_sqrt_f32

The single-precision twin of L</psd_sqrt>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(psd_sqrt_f32);
    my $result = psd_sqrt_f32($d, $a, $out);

=head2 diamond_bounds

Gives a lower and an upper limit of the diamond norm of a Choi matrix.

    my $result = diamond_bounds($d_in, $d_out, $j);

Inputs:

C<$d_in> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$d_out> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$j> is array reference of C<[re, im]> pairs, row by row.

Returns a hash reference with the keys C<lower> and C<upper>.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(diamond_bounds);
    my $result = diamond_bounds($d_in, $d_out, $j);

=head2 diamond_bounds_f32

The single-precision twin of L</diamond_bounds>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(diamond_bounds_f32);
    my $result = diamond_bounds_f32($d_in, $d_out, $j);

=head2 diamond_distance_bounds

Gives limits of the diamond distance of two channels.

    my $result = diamond_distance_bounds($d_in, $d_out, $j1, $j2);

Inputs:

C<$d_in> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$d_out> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$j1> is array reference of C<[re, im]> pairs, row by row.

C<$j2> is array reference of C<[re, im]> pairs, row by row.

Returns a hash reference with the keys C<lower> and C<upper>.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(diamond_distance_bounds);
    my $result = diamond_distance_bounds($d_in, $d_out, $j1, $j2);

=head2 diamond_distance_bounds_f32

The single-precision twin of L</diamond_distance_bounds>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(diamond_distance_bounds_f32);
    my $result = diamond_distance_bounds_f32($d_in, $d_out, $j1, $j2);

=head2 trace_norm

Finds the trace norm of a matrix: the sum of the absolute eigenvalues.

    my $result = trace_norm($d, $a);

Inputs:

C<$d> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$a> is array reference of C<[re, im]> pairs, row by row.

Returns a number.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(trace_norm);
    my $result = trace_norm($d, $a);

=head2 trace_norm_f32

The single-precision twin of L</trace_norm>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(trace_norm_f32);
    my $result = trace_norm_f32($d, $a);

=head2 operator_norm

Finds the operator norm of a matrix: the largest absolute eigenvalue.

    my $result = operator_norm($d, $a);

Inputs:

C<$d> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$a> is array reference of C<[re, im]> pairs, row by row.

Returns a number.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(operator_norm);
    my $result = operator_norm($d, $a);

=head2 operator_norm_f32

The single-precision twin of L</operator_norm>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(operator_norm_f32);
    my $result = operator_norm_f32($d, $a);

=head2 helstrom_success

Finds the best chance to name one of two states.

    my $result = helstrom_success($d, $prior, $rho, $sigma);

Inputs:

C<$d> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$prior> is real number.

C<$rho> is array reference of C<[re, im]> pairs, row by row.

C<$sigma> is array reference of C<[re, im]> pairs, row by row.

Returns a number.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(helstrom_success);
    my $result = helstrom_success($d, $prior, $rho, $sigma);

=head2 helstrom_success_f32

The single-precision twin of L</helstrom_success>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(helstrom_success_f32);
    my $result = helstrom_success_f32($d, $prior, $rho, $sigma);

=head2 schatten_norm

Finds a Schatten norm of a matrix.

    my $result = schatten_norm($d, $a, $p);

Inputs:

C<$d> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$a> is array reference of C<[re, im]> pairs, row by row.

C<$p> is real number.

Returns a number.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(schatten_norm);
    my $result = schatten_norm($d, $a, $p);

=head2 schatten_norm_f32

The single-precision twin of L</schatten_norm>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(schatten_norm_f32);
    my $result = schatten_norm_f32($d, $a, $p);

=head2 state_fidelity

Finds the fidelity of two states.

    my $result = state_fidelity($d, $rho, $sigma);

Inputs:

C<$d> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$rho> is array reference of C<[re, im]> pairs, row by row.

C<$sigma> is array reference of C<[re, im]> pairs, row by row.

Returns a number.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(state_fidelity);
    my $result = state_fidelity($d, $rho, $sigma);

=head2 state_fidelity_f32

The single-precision twin of L</state_fidelity>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(state_fidelity_f32);
    my $result = state_fidelity_f32($d, $rho, $sigma);

=head2 pauli_diagonal_diamond

Finds the diamond norm of weighted Pauli operations.

    my $result = pauli_diagonal_diamond($n, $c);

Inputs:

C<$n> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$c> is array reference of real numbers.

Returns a number.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(pauli_diagonal_diamond);
    my $result = pauli_diagonal_diamond($n, $c);

=head2 pauli_diagonal_diamond_f32

The single-precision twin of L</pauli_diagonal_diamond>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(pauli_diagonal_diamond_f32);
    my $result = pauli_diagonal_diamond_f32($n, $c);

=head2 pauli_channel_diamond

Finds the diamond distance of two Pauli channels.

    my $result = pauli_channel_diamond($n, $p, $q);

Inputs:

C<$n> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$p> is array reference of real numbers.

C<$q> is array reference of real numbers.

Returns a number.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(pauli_channel_diamond);
    my $result = pauli_channel_diamond($n, $p, $q);

=head2 pauli_channel_diamond_f32

The single-precision twin of L</pauli_channel_diamond>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(pauli_channel_diamond_f32);
    my $result = pauli_channel_diamond_f32($n, $p, $q);

=head2 qubit_ptm_diamond

Finds the diamond distance of two one-qubit Pauli channels.

    my $result = qubit_ptm_diamond($a, $b);

Inputs:

C<$a> is array reference of real numbers.

C<$b> is array reference of real numbers.

Returns a number.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(qubit_ptm_diamond);
    my $result = qubit_ptm_diamond($a, $b);

=head2 qubit_ptm_diamond_f32

The single-precision twin of L</qubit_ptm_diamond>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(qubit_ptm_diamond_f32);
    my $result = qubit_ptm_diamond_f32($a, $b);

=head2 depolarizing_diamond

Finds the diamond distance of two depolarizing channels.

    my $result = depolarizing_diamond($d, $p, $q);

Inputs:

C<$d> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$p> is real number.

C<$q> is real number.

Returns a number.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(depolarizing_diamond);
    my $result = depolarizing_diamond($d, $p, $q);

=head2 depolarizing_diamond_f32

The single-precision twin of L</depolarizing_diamond>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(depolarizing_diamond_f32);
    my $result = depolarizing_diamond_f32($d, $p, $q);

=head2 weyl_channel_diamond

Finds the diamond distance of Weyl channels.

    my $result = weyl_channel_diamond($d, $p, $q);

Inputs:

C<$d> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$p> is array reference of real numbers.

C<$q> is array reference of real numbers.

Returns a number.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(weyl_channel_diamond);
    my $result = weyl_channel_diamond($d, $p, $q);

=head2 weyl_channel_diamond_f32

The single-precision twin of L</weyl_channel_diamond>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(weyl_channel_diamond_f32);
    my $result = weyl_channel_diamond_f32($d, $p, $q);

=head2 dephasing_diamond

Finds the diamond distance of dephasing channels.

    my $result = dephasing_diamond($d, $p, $q);

Inputs:

C<$d> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$p> is real number.

C<$q> is real number.

Returns a number.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(dephasing_diamond);
    my $result = dephasing_diamond($d, $p, $q);

=head2 dephasing_diamond_f32

The single-precision twin of L</dephasing_diamond>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(dephasing_diamond_f32);
    my $result = dephasing_diamond_f32($d, $p, $q);

=head2 weyl_channel_choi

Makes the Choi matrix of a Weyl channel.

    my $result = weyl_channel_choi($d, $p, $out);

Inputs:

C<$d> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$p> is array reference of real numbers.

Returns the filled array reference C<$out>.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(weyl_channel_choi);
    my $result = weyl_channel_choi($d, $p, $out);

=head2 weyl_channel_choi_f32

The single-precision twin of L</weyl_channel_choi>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(weyl_channel_choi_f32);
    my $result = weyl_channel_choi_f32($d, $p, $out);

=head2 pauli_twirl

Finds the Pauli channel with the same average error.

    my $result = pauli_twirl($n, $j, $out);

Inputs:

C<$n> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$j> is array reference of C<[re, im]> pairs, row by row.

Returns the filled array reference C<$out>.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(pauli_twirl);
    my $result = pauli_twirl($n, $j, $out);

=head2 pauli_twirl_f32

The single-precision twin of L</pauli_twirl>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(pauli_twirl_f32);
    my $result = pauli_twirl_f32($n, $j, $out);

=head2 average_gate_fidelity

Finds how close a channel is to doing nothing.

    my $result = average_gate_fidelity($d, $j);

Inputs:

C<$d> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$j> is array reference of C<[re, im]> pairs, row by row.

Returns a number.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(average_gate_fidelity);
    my $result = average_gate_fidelity($d, $j);

=head2 average_gate_fidelity_f32

The single-precision twin of L</average_gate_fidelity>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(average_gate_fidelity_f32);
    my $result = average_gate_fidelity_f32($d, $j);

=head2 pauli_transfer_matrix

Finds the Pauli transfer matrix of a channel.

    my $result = pauli_transfer_matrix($n, $j, $out);

Inputs:

C<$n> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$j> is array reference of C<[re, im]> pairs, row by row.

Returns the filled array reference C<$out>.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(pauli_transfer_matrix);
    my $result = pauli_transfer_matrix($n, $j, $out);

=head2 pauli_transfer_matrix_f32

The single-precision twin of L</pauli_transfer_matrix>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(pauli_transfer_matrix_f32);
    my $result = pauli_transfer_matrix_f32($n, $j, $out);

=head2 process_fidelity

Finds the process fidelity of a channel.

    my $result = process_fidelity($d, $j);

Inputs:

C<$d> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$j> is array reference of C<[re, im]> pairs, row by row.

Returns a number.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(process_fidelity);
    my $result = process_fidelity($d, $j);

=head2 process_fidelity_f32

The single-precision twin of L</process_fidelity>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(process_fidelity_f32);
    my $result = process_fidelity_f32($d, $j);

=head2 unitarity

Finds the unitarity of a channel.

    my $result = unitarity($n, $j);

Inputs:

C<$n> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$j> is array reference of C<[re, im]> pairs, row by row.

Returns a number.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(unitarity);
    my $result = unitarity($n, $j);

=head2 unitarity_f32

The single-precision twin of L</unitarity>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(unitarity_f32);
    my $result = unitarity_f32($n, $j);

=head2 unitary_diamond_from_phases

Finds the diamond distance of two gates from phases.

    my $result = unitary_diamond_from_phases($phases);

Inputs:

C<$phases> is array reference of real numbers.

Returns a number.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(unitary_diamond_from_phases);
    my $result = unitary_diamond_from_phases($phases);

=head2 unitary_diamond_from_phases_f32

The single-precision twin of L</unitary_diamond_from_phases>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(unitary_diamond_from_phases_f32);
    my $result = unitary_diamond_from_phases_f32($phases);

=head2 unitary_diamond_qubit

Finds the diamond distance of two one-qubit gates.

    my $result = unitary_diamond_qubit($u, $v);

Inputs:

C<$u> is array reference of C<[re, im]> pairs, row by row.

C<$v> is array reference of C<[re, im]> pairs, row by row.

Returns a number.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(unitary_diamond_qubit);
    my $result = unitary_diamond_qubit($u, $v);

=head2 unitary_diamond_qubit_f32

The single-precision twin of L</unitary_diamond_qubit>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(unitary_diamond_qubit_f32);
    my $result = unitary_diamond_qubit_f32($u, $v);

=head2 unitary_discrimination_from_phases

Finds the best guess chance for two gates, from phases.

    my $result = unitary_discrimination_from_phases($prior, $phases);

Inputs:

C<$prior> is real number.

C<$phases> is array reference of real numbers.

Returns a number.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(unitary_discrimination_from_phases);
    my $result = unitary_discrimination_from_phases($prior, $phases);

=head2 unitary_discrimination_from_phases_f32

The single-precision twin of L</unitary_discrimination_from_phases>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(unitary_discrimination_from_phases_f32);
    my $result = unitary_discrimination_from_phases_f32($prior, $phases);

=head2 unitary_discrimination_qubit

Finds the best guess chance for two one-qubit gates.

    my $result = unitary_discrimination_qubit($prior, $u, $v);

Inputs:

C<$prior> is real number.

C<$u> is array reference of C<[re, im]> pairs, row by row.

C<$v> is array reference of C<[re, im]> pairs, row by row.

Returns a number.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(unitary_discrimination_qubit);
    my $result = unitary_discrimination_qubit($prior, $u, $v);

=head2 unitary_discrimination_qubit_f32

The single-precision twin of L</unitary_discrimination_qubit>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(unitary_discrimination_qubit_f32);
    my $result = unitary_discrimination_qubit_f32($prior, $u, $v);

=head2 unitary_diamond_copies_from_phases

Finds the diamond distance of two gates used many times, from phases.

    my $result = unitary_diamond_copies_from_phases($phases, $copies);

Inputs:

C<$phases> is array reference of real numbers.

C<$copies> is integer count.

Returns a number.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(unitary_diamond_copies_from_phases);
    my $result = unitary_diamond_copies_from_phases($phases, $copies);

=head2 unitary_diamond_copies_from_phases_f32

The single-precision twin of L</unitary_diamond_copies_from_phases>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(unitary_diamond_copies_from_phases_f32);
    my $result = unitary_diamond_copies_from_phases_f32($phases, $copies);

=head2 unitary_discrimination_copies_from_phases

Finds the best guess chance for two gates used many times, from phases.

    my $result = unitary_discrimination_copies_from_phases($prior, $phases, $copies);

Inputs:

C<$prior> is real number.

C<$phases> is array reference of real numbers.

C<$copies> is integer count.

Returns a number.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(unitary_discrimination_copies_from_phases);
    my $result = unitary_discrimination_copies_from_phases($prior, $phases, $copies);

=head2 unitary_discrimination_copies_from_phases_f32

The single-precision twin of L</unitary_discrimination_copies_from_phases>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(unitary_discrimination_copies_from_phases_f32);
    my $result = unitary_discrimination_copies_from_phases_f32($prior, $phases, $copies);

=head2 copies_for_perfect_discrimination

Finds how many uses of a gate give a perfect guess.

    my $result = copies_for_perfect_discrimination($phases);

Inputs:

C<$phases> is array reference of real numbers.

Returns an integer.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(copies_for_perfect_discrimination);
    my $result = copies_for_perfect_discrimination($phases);

=head2 copies_for_perfect_discrimination_f32

The single-precision twin of L</copies_for_perfect_discrimination>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(copies_for_perfect_discrimination_f32);
    my $result = copies_for_perfect_discrimination_f32($phases);

=head2 pauli_channel_discrimination

Finds the best guess chance for two Pauli channels.

    my $result = pauli_channel_discrimination($prior, $n, $p, $q);

Inputs:

C<$prior> is real number.

C<$n> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$p> is array reference of real numbers.

C<$q> is array reference of real numbers.

Returns a number.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(pauli_channel_discrimination);
    my $result = pauli_channel_discrimination($prior, $n, $p, $q);

=head2 pauli_channel_discrimination_f32

The single-precision twin of L</pauli_channel_discrimination>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(pauli_channel_discrimination_f32);
    my $result = pauli_channel_discrimination_f32($prior, $n, $p, $q);

=head2 depolarizing_discrimination

Finds the best guess chance for two depolarizing channels.

    my $result = depolarizing_discrimination($prior, $d, $p, $q);

Inputs:

C<$prior> is real number.

C<$d> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$p> is real number.

C<$q> is real number.

Returns a number.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(depolarizing_discrimination);
    my $result = depolarizing_discrimination($prior, $d, $p, $q);

=head2 depolarizing_discrimination_f32

The single-precision twin of L</depolarizing_discrimination>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(depolarizing_discrimination_f32);
    my $result = depolarizing_discrimination_f32($prior, $d, $p, $q);

=head2 qubit_ptm_discrimination

Finds the best guess chance for two one-qubit Pauli channels.

    my $result = qubit_ptm_discrimination($prior, $a, $b);

Inputs:

C<$prior> is real number.

C<$a> is array reference of real numbers.

C<$b> is array reference of real numbers.

Returns a number.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(qubit_ptm_discrimination);
    my $result = qubit_ptm_discrimination($prior, $a, $b);

=head2 qubit_ptm_discrimination_f32

The single-precision twin of L</qubit_ptm_discrimination>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(qubit_ptm_discrimination_f32);
    my $result = qubit_ptm_discrimination_f32($prior, $a, $b);

=head2 diamond_lower_at

Gives a lower limit of the diamond norm for one input state.

    my $result = diamond_lower_at($d_in, $d_out, $j, $sigma);

Inputs:

C<$d_in> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$d_out> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$j> is array reference of C<[re, im]> pairs, row by row.

C<$sigma> is array reference of C<[re, im]> pairs, row by row.

Returns a number.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(diamond_lower_at);
    my $result = diamond_lower_at($d_in, $d_out, $j, $sigma);

=head2 diamond_lower_at_f32

The single-precision twin of L</diamond_lower_at>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(diamond_lower_at_f32);
    my $result = diamond_lower_at_f32($d_in, $d_out, $j, $sigma);

=head2 diamond_lower_product

Gives a lower limit of the diamond norm for one pure input state.

    my $result = diamond_lower_product($d_in, $d_out, $j, $ket);

Inputs:

C<$d_in> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$d_out> is integer size (matrix side at most 16; for a Choi matrix d_in * d_out is at most 16).

C<$j> is array reference of C<[re, im]> pairs, row by row.

C<$ket> is array reference of C<[re, im]> pairs, row by row.

Returns a number.

Throws C<Math::RiceMath::Diamond::Error::InvalidInput> for an input outside its limits,
and C<Math::RiceMath::Diamond::Error::NoValue> when the calculation gives no value.
See L</ERRORS>.

Usage example:

    use Math::RiceMath::Diamond qw(diamond_lower_product);
    my $result = diamond_lower_product($d_in, $d_out, $j, $ket);

=head2 diamond_lower_product_f32

The single-precision twin of L</diamond_lower_product>.
It takes the same arguments, gives the same kind of result, and throws the same errors.

    use Math::RiceMath::Diamond qw(diamond_lower_product_f32);
    my $result = diamond_lower_product_f32($d_in, $d_out, $j, $ket);

=head1 ERRORS

A function that fails throws an object.
Catch it with C<eval>.
Each class is under C<Math::RiceMath::Diamond::Error>, which is the base class.

=over 4

=item C<Math::RiceMath::Diamond::Error::InvalidInput>

Thrown for a bad argument.

=item C<Math::RiceMath::Diamond::Error::NoValue>

Thrown when a calculation has no value.

=item C<Math::RiceMath::Diamond::Error::NullPointer>, C<Panic> and C<UnknownError>

Thrown for faults of the C library.
They do not come from a normal bad input.

=item C<Math::RiceMath::Diamond::Error::LibraryNotFound>

Thrown when the C library file is missing.
The message names C<RICEMATH_DIAMOND_LIB> and the repository default path.

=back

Each object has these methods.
Printing the object gives a message with the kind, the field and the reason.

=over 4

=item C<status>

The status number of the C library.

=item C<kind>, C<kind_name>

The kind as a number and as a name.

=item C<field>

The name of the argument that is wrong.

=item C<reason>

What is wrong.

=item C<position>

The place of the argument in the call, or C<undef>.

=item C<expected>, C<found>, C<index>, C<expected_value>, C<found_value>

Numbers about a length or a value.
They are C<undef> when the library gives none.

=back

Example:

    my $values = eval { hermitian_eigenvalues( 2, [ [ 1, 0 ], [ 2, 0 ], [ 0, 0 ], [ 1, 0 ] ], [ 0, 0 ] ) };
    if ( my $error = $@ ) {
        print $error->kind_name, ' ', $error->field, "\n";    # invalid_input a
    }

=head1 NUMBER TYPES AND ACCURACY

A number is a Perl number.
A complex number is an array reference C<[re, im]>.
A matrix is an array reference of these pairs, row by row.
The functions with the end C<_f32> calculate in single precision.
The other functions calculate in double precision.
The largest matrix side is 16.
For a Choi matrix, C<d_in * d_out> is at most 16.
A function that gives a bound gives a hash reference with C<lower> and C<upper>.

The module calls the same C library as the other bindings.
Each Perl result was compared with the result of the Rust code for the same inputs, in single and in double precision.
The tests accept a result that is inside the tolerance of its row, the same tolerance as in the Rust tests.

=head1 SEE ALSO

L<Math::RiceMath::Diamond::FFI>, L<Math::RiceMath::Diamond::Error>, L<Math::RiceMath>,
L<https://github.com/ricemath/ricemath-diamond/blob/HEAD/docs/perl.md>,
L<https://ricemath.com/>.

=head1 SUPPORT

Report a fault or ask a question at
L<https://github.com/ricemath/ricemath-diamond/issues>.
The documentation is also at L<https://metacpan.org/pod/Math::RiceMath::Diamond>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Kevin J. Rice.
Licensed under MIT OR Apache-2.0, at your option.
See L<https://justanyone.com>.

=cut
