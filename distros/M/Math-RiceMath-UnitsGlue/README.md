# Math::RiceMath::UnitsGlue

This pure-Perl module converts units and checks dimensions.
It provides exact rational arithmetic, unit algebra, and a unit parser.
It also checks the units of function arguments against bundled signature tables.
It requires Perl 5.20 or later. It needs no compiler.

Install with:

```sh
cpanm Math::RiceMath::UnitsGlue
```

Convert a length:

```perl
use strict;
use warnings;
use Math::RiceMath::UnitsGlue qw(convert_text);

my $metres = convert_text(3, 'ft', 'm');
printf "3 ft = %.4f m\n", $metres;
```

The result is `3 ft = 0.9144 m`.
Read the [Perl guide](https://github.com/ricemath/ricemath-units-glue/blob/HEAD/docs/perl.md)
for the API and more examples.

To test a source distribution, run `perl Makefile.PL`.
Then run `make test`. Tests require Test2::V0.
No network access is used by the build or tests.

Copyright (c) 2026 Kevin J. Rice.
Use this module under the MIT OR Apache-2.0 license.
See `LICENSE` for both license texts and the notices.
