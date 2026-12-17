# Math::RiceMath::PlatesShells

This module calculates thin plate and shell mechanics. It calls a native C library through FFI::Platypus.

## Install

    cpanm Math::RiceMath::PlatesShells

Get the prebuilt C archive from https://github.com/ricemath/ricemath-plates-shells/releases.
Set `RICEMATH_PLATES_SHELLS_LIB` to the path of the shared library.

## Example

    use Math::RiceMath::PlatesShells qw(circular_uniform);
    my $out = circular_uniform({e => 2e11, h => 0.02, nu => 0.3}, 0, 1, 1000, 0);
    print $out->{w}, "\n";

See the [Perl API document](https://github.com/ricemath/ricemath-plates-shells/blob/HEAD/docs/perl.md).
