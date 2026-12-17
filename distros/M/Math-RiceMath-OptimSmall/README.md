# Math::RiceMath::OptimSmall

This module gives Perl small, dense numerical optimization functions.
It finds minima with golden section, Brent, Nelder-Mead, Powell and Levenberg-Marquardt.
It also gives finite-difference derivatives, Cholesky factors and covariance helpers.
The module calls a C library through FFI::Platypus.

## Install

    cpanm Math::RiceMath::OptimSmall

The module needs the shared C library.
Get a prebuilt archive from <https://github.com/ricemath/ricemath-optim-small/releases>.
Set `RICEMATH_OPTIMSMALL_LIB` to the full path of the library file.
The file is `libricemath_optim_small_capi.so` on Linux, `libricemath_optim_small_capi.dylib` on macOS and `ricemath_optim_small_capi.dll` on Windows.

## Example

    use Math::RiceMath::OptimSmall qw(golden);
    my $minimum = golden( sub { ( $_[0] - 2 )**2 }, 0, 4 );
    printf "golden x = %.2f\n", $minimum->{x};

## More

Read [docs/perl.md](https://github.com/ricemath/ricemath-optim-small/blob/HEAD/docs/perl.md) for the full function list.

This module is licensed MIT OR Apache-2.0.
