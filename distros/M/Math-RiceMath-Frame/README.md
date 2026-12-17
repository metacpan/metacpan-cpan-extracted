# Math::RiceMath::Frame v0.1.2
This Perl module calls the ricemath-frame C library through FFI::Platypus.
It calculates displacements, reactions, and member forces for linear elastic
plane frames and trusses. It makes no design check.
Get the C archive for your system from
<https://github.com/ricemath/ricemath-frame/releases>. Extract the archive.
Set `RICEMATH_FRAME_LIB` to the full path of its shared library.
Install the Perl module with `cpanm Math::RiceMath::Frame`.
```perl
use 5.020;
use strict;
use warnings;
use Math::RiceMath::Frame qw(work_len fef_uniform);
print work_len(3), "\n";
print join(q{ }, @{ fef_uniform(10, 4) }), "\n";
```
The loader searches an explicit override, optional Alien::RiceMath, installed
share directories, optional FFI::CheckLib, system paths, and a checkout build.
See [the Perl guide](https://github.com/ricemath/ricemath-frame/blob/HEAD/docs/perl.md).
The license is MIT OR Apache-2.0. See LICENSE.
