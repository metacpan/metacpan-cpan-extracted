# Math::RiceMath::Helmholtz

Calculate Helmholtz energy, pressure, heat capacities, saturation, and flash states.
The Perl binding calls the RiceMath C library through FFI::Platypus.
Fluid coefficients are caller inputs. No real-fluid data are included.
Use Perl 5.20 or later.

Download a native C archive for your system from
[the releases page](https://github.com/ricemath/ricemath-helmholtz/releases).
Extract the archive. Set `RICEMATH_HELMHOLTZ_LIB` to the full library path.
Use `.so` on Linux, `.dylib` on macOS, or `.dll` on Windows.
Install the Perl distribution with this command after its CPAN release:

```sh
cpanm Math::RiceMath::Helmholtz
```

Run this Perl example with the native library installed:

```perl
use strict;
use warnings;
use Math::RiceMath::Helmholtz qw(ancillary_pressure);
my $pressure = ancillary_pressure([], 300, 1e6, 300);
print "$pressure Pa\n";
```

The empty sum tests the critical-pressure endpoint. It is not a real-fluid model.
The loader checks the environment override first. It then checks Alien::RiceMath,
installed share directories, FFI::CheckLib, system paths, and the checkout build.
Alien::RiceMath and FFI::CheckLib are optional.
See [the Perl guide](https://github.com/ricemath/ricemath-helmholtz/blob/HEAD/docs/perl.md).
See `LICENSE` for the MIT OR Apache-2.0 terms.
