# Math::RiceMath::FluidChannel

Calculate channel geometry, critical depth, uniform flow, energy, and momentum.
Calculate weir flow and full-barrel culvert flow through the RiceMath C library.
Use consistent units. Supply roughness and weir coefficients.

Install with `cpanm Math::RiceMath::FluidChannel`.
Get a prebuilt C archive from [GitHub Releases](https://github.com/ricemath/ricemath-fluid-channel/releases).
Extract it. Set `RICEMATH_FLUID_CHANNEL_LIB` to the full path of its shared library.
Linux uses `.so`. macOS uses `.dylib`. Windows uses `.dll`.

```perl
use strict;
use warnings;
use Math::RiceMath::FluidChannel qw(flow_area);
print flow_area({ kind => 0, width => 3 }, 2), "\n";
```

Read the [Perl guide](https://github.com/ricemath/ricemath-fluid-channel/blob/HEAD/docs/perl.md).
