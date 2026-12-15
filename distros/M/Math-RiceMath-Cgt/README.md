# Math::RiceMath::Cgt

Calculate exact values for combinatorial games with pure Perl.
The module supports nimbers, nim positions, subtraction games, octal games,
Hackenbush, Wythoff pairs, surreal numbers and thermographs.
It uses only Perl core modules at runtime.

Install the module:

```sh
cpanm Math::RiceMath::Cgt
```

Calculate a nimber product:

```perl
use strict;
use warnings;
use Math::RiceMath::Cgt qw(nim_product);

print nim_product(3, 7), "\n";
```

See the [full documentation](https://github.com/ricemath/ricemath-cgt/blob/HEAD/docs/perl.md).

To test a source archive, install `Test2::V0` first.
Run `perl Makefile.PL`.
Run `make test`.

Copyright (c) 2026 Kevin J. Rice.
Use this software under the MIT licence or the Apache Licence 2.0.
See `LICENSE` for both licences and the notice.
