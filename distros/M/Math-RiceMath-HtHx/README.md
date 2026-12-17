# Math::RiceMath::HtHx

Calculate heat exchanger effectiveness, NTU, heat duty and outlet temperatures.
The module calls the RiceMath C library through FFI::Platypus.
Perl 5.20 or later is required.

Get the native archive for your system from
[GitHub Releases](https://github.com/ricemath/ricemath-ht-hx/releases).
Extract the archive. Set `RICEMATH_HT_HX_LIB` to the full path of its shared library.
Use `.so` on Linux, `.dylib` on macOS, or `.dll` on Windows.

Install the Perl module:

```sh
cpanm Math::RiceMath::HtHx
```

Run this example after you set the library path:

```perl
use Math::RiceMath::HtHx qw(counterflow_effectiveness);
printf "Effectiveness: %.6f\n", counterflow_effectiveness(1, 1);
```

The result is `Effectiveness: 0.500000`.

The loader checks the environment override first.
It then checks optional Alien::RiceMath, installed share folders, optional
FFI::CheckLib, system library paths, and the repository release folder.
The optional modules are not required dependencies.
A missing explicit override causes an error.

Read the [Perl API guide](https://github.com/ricemath/ricemath-ht-hx/blob/HEAD/docs/perl.md).
The license is MIT OR Apache-2.0. See `LICENSE`.
