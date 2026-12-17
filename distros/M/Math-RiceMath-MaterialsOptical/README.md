# Math::RiceMath::MaterialsOptical
This module calculates refractive index, permittivity, dispersion and absorption.
It calls the RiceMath C library through FFI::Platypus.
Download the native archive for your platform from
[the release page](https://github.com/ricemath/ricemath-materials-optical/releases).
Extract the archive. Set `RICEMATH_MATOPTICAL_LIB` to the full shared library path.
Use `.so` on Linux, `.dylib` on macOS, or `.dll` on Windows.
Install the Perl module:
```sh
cpanm Math::RiceMath::MaterialsOptical
```
Run this example after you set the library path:
```perl
use strict;
use warnings;
use Math::RiceMath::MaterialsOptical qw(cauchy photon_energy_ev);
# Test coefficients. The wavelength is in micrometres.
printf "refractive index = %.6f\n", cauchy(2, 1.5, [0.04, -2]);
printf "photon energy = %.6f eV\n", photon_energy_ev(0.5);
```
The loader also checks optional Alien::RiceMath libraries, installed share
directories, optional FFI::CheckLib, system paths, and a local Rust build.
No optional loader module is required.
Read [the Perl guide](https://github.com/ricemath/ricemath-materials-optical/blob/HEAD/docs/perl.md)
for the full API and error details.
License: MIT OR Apache-2.0. See LICENSE for both licenses and NOTICE.
