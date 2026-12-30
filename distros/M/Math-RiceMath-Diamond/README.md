# Math::RiceMath::Diamond

This module calculates the diamond norm of quantum channels and related values.
It also gives the trace norm, the Helstrom success probability, the state fidelity,
Pauli and Weyl channel values, and unitary discrimination values.
It calls the ricemath-diamond C library through FFI::Platypus.

## Install

The package is not on CPAN yet. Build it from the source: see the steps in
[docs/perl.md](https://github.com/ricemath/ricemath-diamond/blob/HEAD/docs/perl.md#setup).

Set `RICEMATH_DIAMOND_LIB` to the full path of the shared library
when the module cannot find it.

## Example

    use strict;
    use warnings;
    use Math::RiceMath::Diamond qw(trace_norm);
    my $norm = trace_norm( 2, [ [ 1, 0 ], [ 0, 0 ], [ 0, 0 ], [ -1, 0 ] ] );
    printf "trace_norm %.6f\n", $norm;

## More

See [docs/perl.md](https://github.com/ricemath/ricemath-diamond/blob/HEAD/docs/perl.md).
Licence: MIT OR Apache-2.0.
