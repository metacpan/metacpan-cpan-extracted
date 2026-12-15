# Math::RiceMath::Algebras

This pure Perl library calculates products, norms and inverses in Cayley-Dickson algebras.
It supports complex numbers, quaternions, octonions, split algebras and dual numbers.
It needs Perl 5.20 or later.
It has no runtime dependency outside Perl core.
Tests need `Test2::V0`.

After the owner uploads the release, install it from CPAN:

```sh
cpanm Math::RiceMath::Algebras
```

Multiply two quaternion units:

```perl
use strict;
use warnings;
use Math::RiceMath::Algebras qw(Signature mul);

my @product = (0) x 4;
mul( Signature()->QUATERNION, [0, 1, 0, 0], [0, 0, 1, 0], \@product );
print "i * j = [@product]\n";
```

The result is `i * j = [0 0 0 1]`.
See the [Perl guide](https://github.com/ricemath/ricemath-algebras/blob/HEAD/docs/perl.md).

To test an unpacked release, run `perl Makefile.PL`.
Then run `make test`.

License: MIT OR Apache-2.0.
See LICENSE for both licenses and the notices.
