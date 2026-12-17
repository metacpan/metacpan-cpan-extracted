# Math::RiceMath::ArchGeom

Calculate roof lengths, stairs, ramps, polygon areas, volumes and shade.
Use radians for angles. Give all lengths in the same unit. Supply check limits.
Requires Perl 5.20 and FFI::Platypus 2.00. Licensed under MIT OR Apache-2.0.
Get the native `.so`, `.dylib` or `.dll` from the
[release page](https://github.com/ricemath/ricemath-arch-geom/releases).
Set `RICEMATH_ARCH_GEOM_LIB` to its full path before calling a function.
A missing explicit path causes an error.
The loader also checks optional Alien::RiceMath, installed share directories,
optional FFI::CheckLib, system paths and the checkout `target/release` directory.

After publication, install with `cpanm Math::RiceMath::ArchGeom`.

```perl
use Math::RiceMath::ArchGeom qw(rafter_length average_end_area_volume);
printf "Length: %.3f; volume: %.3f\n", rafter_length(4, 0.75), average_end_area_volume(2, 4, 3);
```

Read the [Perl guide](https://github.com/ricemath/ricemath-arch-geom/blob/HEAD/docs/perl.md).
See LICENSE for full license texts and notices.
