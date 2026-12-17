# Math::RiceMath::FluidNetwork

This Perl module calculates heads, flows, head losses, and tank levels.
It calls the RiceMath fluid network C library through FFI::Platypus.
It supports Perl 5.20 or later on Linux, macOS, and Windows.
The native library is a separate download.

Get a prebuilt C archive from the [releases page](https://github.com/ricemath/ricemath-fluid-network/releases).
Extract the archive for your platform.
Set `RICEMATH_FLUIDNETWORK_LIB` to the full path of its shared library.
Use `.so` on Linux, `.dylib` on macOS, or `.dll` on Windows.
Install the Perl module:

```sh
cpanm Math::RiceMath::FluidNetwork
```

```perl
use strict;
use warnings;
use Math::RiceMath::FluidNetwork qw(reynolds emitter_flow);
print reynolds(0.05, 0.3, 1e-6), "\n";
my $result = emitter_flow(0.5, 0.5, 20);
print "Flow: $result->[0] m^3/s\n";
```

See the [Perl API guide](https://github.com/ricemath/ricemath-fluid-network/blob/HEAD/docs/perl.md).
The license is MIT OR Apache-2.0.
