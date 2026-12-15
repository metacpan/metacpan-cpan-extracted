# Math::RiceMath::FiniteFieldsCodes

This pure-Perl library calculates exact values for finite fields and polynomials.
It builds and repairs Hamming, BCH, Reed-Solomon and Reed-Muller codes.
It also calculates code bounds and weight counts.
It needs Perl 5.20 or newer.
It uses only core modules at run time.
Tests need `Test2::V0`.

Install the module from CPAN:

```sh
cpanm Math::RiceMath::FiniteFieldsCodes
```

Use the functions that you need:

```perl
use strict;
use warnings;
use Math::RiceMath::FiniteFieldsCodes qw(is_prime hamming_encode);

print is_prime(17), "\n";
print hamming_encode(3, 5), "\n";
```

For the full API, read the [Perl guide](https://github.com/ricemath/ricemath-finite-fields-codes/blob/HEAD/docs/perl.md).

You can use this software under the MIT or Apache-2.0 license.
See `LICENSE` for both license texts and the notices.
