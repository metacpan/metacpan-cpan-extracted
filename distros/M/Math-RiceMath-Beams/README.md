# Math::RiceMath::Beams

Calculate influence lines, moving loads, beam extremes and continuous spans through FFI::Platypus.
Install it with `cpanm Math::RiceMath::Beams`. This also installs the C library, through `Alien::RiceMath`.
To use another copy of the C library, get an archive from <https://github.com/ricemath/ricemath-beams/releases>
and set `RICEMATH_BEAMS_LIB` to its path: `libricemath_beams_capi.so` (Linux),
`libricemath_beams_capi.dylib` (macOS), or `ricemath_beams_capi.dll` (Windows).

    use Math::RiceMath::Beams qw(influence_moment); print influence_moment( 6, 3, 2 ), "\n";

See [the full guide](https://github.com/ricemath/ricemath-beams/blob/HEAD/docs/perl.md).
