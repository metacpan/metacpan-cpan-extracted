# Math::RiceMath::Unitary

This module calculates with unitary gates.
It works on one-qubit and two-qubit matrices.
It gives Euler angles, Weyl coordinates and CNOT counts.
The module calls a native C library through FFI::Platypus.

## Install

Get the prebuilt C archive from
<https://github.com/ricemath/ricemath-unitary/releases>.
Then install the module:

    cpanm Math::RiceMath::Unitary

Set `RICEMATH_UNITARY_LIB` to the path of the native library.
The file is `libricemath_unitary_capi.so` on Linux,
`libricemath_unitary_capi.dylib` on macOS and
`ricemath_unitary_capi.dll` on Windows.

## Example

    use Math::RiceMath::Unitary qw(rx zyz_angles);
    my $euler = zyz_angles( rx(0.5) );
    print join( q{ }, sort keys %{$euler} ), "\n";

## More

See [docs/perl.md](https://github.com/ricemath/ricemath-unitary/blob/HEAD/docs/perl.md).
