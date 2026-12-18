# Math::RiceMath::Ode

This module solves ordinary differential equations and linear systems.
It calls the RiceMath C library through FFI::Platypus.

Install the module with `cpanm Math::RiceMath::Ode`.
Download a prebuilt C archive from https://github.com/ricemath/ricemath-ode/releases.
Set `RICEMATH_ODE_LIB` to the path of the native library.

```perl
use strict;
use warnings;
use Math::RiceMath::Ode qw(solve work_len);

my $work = [ (0) x work_len( 7, 1 ) ];
my $y    = [1];
solve( 'dopri5', sub { [ -$_[1][0] ] }, 0, 1, $y, undef, $work );
printf "y(1) = %.4f\n", $y->[0];
```

The full guide is in docs/perl.md of the repository.
The licence is MIT OR Apache-2.0.
