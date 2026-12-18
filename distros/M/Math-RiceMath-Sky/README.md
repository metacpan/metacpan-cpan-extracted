# Math::RiceMath::Sky

Math::RiceMath::Sky calculates positions in the sky. It has coordinate
conversions, sidereal time, Sun and Moon positions, rise and set times,
refraction, eclipses and calendar functions. It calls a native C library
with FFI::Platypus.

## Install

Get the prebuilt C archive for your system from
<https://github.com/ricemath/ricemath-sky/releases>. Then install the module:

    cpanm Math::RiceMath::Sky

Set `RICEMATH_SKY_LIB` to the path of the C library file. The file is
`libricemath_sky_capi.so` on Linux, `libricemath_sky_capi.dylib` on macOS and
`ricemath_sky_capi.dll` on Windows.

    export RICEMATH_SKY_LIB=/path/to/libricemath_sky_capi.so

## Example

    use strict;
    use warnings;
    use Math::RiceMath::Sky qw(julian_day mean_obliquity);

    my $jd = julian_day( 2000, 1, 1.5 );
    printf "JD %.1f, obliquity %.6f\n", $jd, mean_obliquity($jd);

## Documents

See [docs/perl.md](https://github.com/ricemath/ricemath-sky/blob/HEAD/docs/perl.md).

License: MIT OR Apache-2.0.
