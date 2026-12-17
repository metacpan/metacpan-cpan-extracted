# Math::RiceMath::Conjunction

Calculate spacecraft conjunction geometry and collision probability with Perl 5.20 or newer.
The module uses FFI::Platypus.
Get the C library from the [release page](https://github.com/ricemath/ricemath-conjunction/releases).
Set `RICEMATH_CONJUNCTION_LIB` to its full path (`.so`, `.dylib`, or `.dll`).

```sh
cpanm Math::RiceMath::Conjunction
```

```perl
use strict;
use warnings;
use Math::RiceMath::Conjunction qw(normal_interval);
printf "Normal mass: %.12g\n", normal_interval(-1, 1);
```

Read the [Perl guide](https://github.com/ricemath/ricemath-conjunction/blob/HEAD/docs/perl.md).
The licence is MIT OR Apache-2.0. Copyright Kevin J. Rice.
