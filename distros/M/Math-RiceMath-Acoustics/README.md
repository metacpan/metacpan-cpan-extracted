# Math::RiceMath::Acoustics

This module calculates room, building and noise acoustics values.
It calls the RiceMath C library through FFI::Platypus.

Install the module with `cpanm Math::RiceMath::Acoustics`.
Download the prebuilt C library from <https://github.com/ricemath/ricemath-acoustics/releases>.
Set `RICEMATH_ACOUSTICS_LIB` to the path of the library file.

```perl
use Math::RiceMath::Acoustics qw(speed_of_sound_air);
printf "%.2f\n", speed_of_sound_air(293.15);
```

See [docs/perl.md](https://github.com/ricemath/ricemath-acoustics/blob/HEAD/docs/perl.md) for the full guide.
