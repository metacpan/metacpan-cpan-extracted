# Math::RiceMath::Qinfo

`Math::RiceMath::Qinfo` calculates quantum information values from density matrices and quantum
channels. It gives entropies, fidelities, distances, entanglement measures and channel
conversions. It calls a C library through FFI::Platypus.

## Install

Install the module with `cpanm Math::RiceMath::Qinfo`. This also installs the C library, through `Alien::RiceMath`.
You can also get the prebuilt C library from `https://github.com/ricemath/ricemath-qinfo/releases`.
To build the module from the source, see the [Perl install guide](https://github.com/ricemath/ricemath-qinfo/blob/main/docs/perl.md).

Set `RICEMATH_QINFO_LIB` to the path of the C library file. Use `libricemath_qinfo_capi.so` on
Linux, `libricemath_qinfo_capi.dylib` on macOS and `ricemath_qinfo_capi.dll` on Windows.

## Example

```perl
use strict;
use warnings;
use Math::RiceMath::Qinfo qw(density_from_ket purity);

my $rho = [ (0) x 8 ];
density_from_ket( 2, [ 1, 0, 0, 0 ], $rho );
printf "purity: %.6g\n", purity( 2, $rho );
```

## More

See [docs/perl.md](https://github.com/ricemath/ricemath-qinfo/blob/HEAD/docs/perl.md).

License: MIT OR Apache-2.0.
