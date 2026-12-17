# Math::RiceMath::Roots

Find real roots of scalar functions with bracketing and derivative methods.
The module calls the RiceMath C library through FFI::Platypus.
Perl 5.20 or later is required.

Get the native library from the [prebuilt C archives](https://github.com/ricemath/ricemath-roots/releases).
Extract the archive for your platform.
Set `RICEMATH_ROOTS_LIB` to the full path of the shared library.
Install the Perl module:

```sh
cpanm Math::RiceMath::Roots
```

```perl
use strict;
use warnings;
use Math::RiceMath::Roots qw(brent);
my $result = brent( sub { return $_[0] * $_[0] - 2; }, 0, 2 );
printf "root %.10g\n", $result->{root};
```

The loader checks `RICEMATH_ROOTS_LIB` first.
It then checks optional Alien::RiceMath, installed share directories,
optional FFI::CheckLib, system paths, and the repository release directory.
It supports `.so` on Linux, `.dylib` on macOS, and `.dll` on Windows.
An invalid explicit path stops the search.

Read the [Perl guide](https://github.com/ricemath/ricemath-roots/blob/HEAD/docs/perl.md).
The license is MIT OR Apache-2.0. See `LICENSE`.
