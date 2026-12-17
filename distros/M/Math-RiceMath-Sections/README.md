# Math::RiceMath::Sections

Calculate section areas, centroids, second moments, plastic moduli and torsion constants.
Perl 5.20 and FFI::Platypus are required.

Get the C library from [GitHub Releases](https://github.com/ricemath/ricemath-sections/releases).
Extract the archive for your platform.
Set `RICEMATH_SECTIONS_LIB` to its shared library path (`.so`, `.dylib` or `.dll`).
After the CPAN release, install with `cpanm Math::RiceMath::Sections`.

```perl
use strict;
use warnings;
use Math::RiceMath::Sections qw(rectangle);
my $section = rectangle(4, 6);
printf "area=%g\n", $section->{area};
```

See the [Perl guide](https://github.com/ricemath/ricemath-sections/blob/HEAD/docs/perl.md).
