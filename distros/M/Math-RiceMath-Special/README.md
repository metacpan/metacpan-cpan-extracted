# Math::RiceMath::Special

Calculate real gamma, beta, error, probability, zeta, and related functions. Requires FFI::Platypus 2.00 and Perl 5.20 or later.
Get the C library archive for your system from [GitHub Releases](https://github.com/ricemath/ricemath-special/releases).
Extract the archive. Set `RICEMATH_SPECIAL_LIB` to the full shared library path (`.so`, `.dylib`, or `.dll`).
Install the Perl distribution when it is available on CPAN:

```sh
cpanm Math::RiceMath::Special
export RICEMATH_SPECIAL_LIB=/absolute/path/libricemath_special_capi.so
perl -MMath::RiceMath::Special=erf,gamma -E 'say erf(0); say gamma(1)'
```

See the [Perl guide](https://github.com/ricemath/ricemath-special/blob/HEAD/docs/perl.md). This distribution is licensed under MIT OR Apache-2.0. See `LICENSE`.
