# Math::RiceMath::Dimensional

This pure Perl module calculates dimensionless numbers and Buckingham pi groups.
It uses exact rational arithmetic for dimension matrices.
It requires Perl 5.20 or later and only core modules at runtime.
Tests require Test2::V0.

Install from CPAN:

```sh
cpanm Math::RiceMath::Dimensional
```

Calculate a Reynolds number with test numbers:

```perl
use strict;
use warnings;
use Math::RiceMath::Dimensional::Flow qw(reynolds);

print reynolds(2, 3, 4, 2), "\n"; # Prints 12.
```

Read the [Perl guide](https://github.com/ricemath/ricemath-dimensional/blob/HEAD/docs/perl.md).

Use this software under the MIT or Apache-2.0 license.
See LICENSE for both licenses and the notice.
