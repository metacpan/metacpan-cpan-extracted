# Math::RiceMath::Orbit

Calculate two-body orbits, Kepler anomalies, transfers, and J2 rates from Perl.
Get a native C archive from the [releases](https://github.com/ricemath/ricemath-orbit/releases).
Set `RICEMATH_ORBIT_LIB` to the full path of its `.so`, `.dylib`, or `.dll` file.
After the CPAN release, install with `cpanm Math::RiceMath::Orbit`.

```perl
use strict;
use warnings;
use Math::RiceMath::Orbit qw(hohmann);
my $transfer = hohmann(7000, 8000, 398600);
printf "Transfer time: %.3f seconds\n", $transfer->{tof};
```

Use kilometres and seconds in this example.
Read the [Perl guide](https://github.com/ricemath/ricemath-orbit/blob/HEAD/docs/perl.md).
