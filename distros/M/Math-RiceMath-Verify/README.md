# Math::RiceMath::Verify

This module calculates float errors, ULP distances, vector norms, and tolerance results. It calls the RiceMath C library through FFI::Platypus. Use Perl 5.20 or newer. Get a prebuilt C archive for your system from [GitHub Releases](https://github.com/ricemath/ricemath-verify/releases). Extract the archive. Set `RICEMATH_VERIFY_LIB` to the full path of its shared library. Use `.so` on Linux, `.dylib` on macOS, or `.dll` on Windows. Install the Perl module with this command:

```sh
cpanm Math::RiceMath::Verify
```

```perl
use strict;
use warnings;
use Math::RiceMath::Verify qw(abs_error l2_norm);
printf "absolute error: %g\n", abs_error(1, 1.25);
printf "vector norm: %g\n", l2_norm([3, 4]);
```

The results are `0.25` and `5`. The loader checks `RICEMATH_VERIFY_LIB` first. A missing explicit path raises `LibraryNotFound`. It then checks optional Alien::RiceMath, installed share directories, optional FFI::CheckLib, system library paths, and the repository build directory. No native library is included in this distribution. No network access is used by the build or tests. Read the [Perl guide](https://github.com/ricemath/ricemath-verify/blob/HEAD/docs/perl.md) for the full API. This software uses the MIT OR Apache-2.0 license. See `LICENSE`.
