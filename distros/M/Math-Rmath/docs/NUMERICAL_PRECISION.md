# Numerical precision: double, long double, and vector reductions

**Author:** Dr Suman Khanal

## Short answer

The real-valued public Rmath interface uses C `double`. MathVector also stores
C doubles, not long doubles. Nothing in these fixes changes the public Rmath
ABI, creates a long-double MathVector, or adds arbitrary-precision results.

The corrected `sum`, `mean`, `median`, `var` and `sd` operations are additional
binding-side vector algorithms. They are not calls to standalone Rmath's
distribution functions, nor to R interpreter functions such as `stats::sd`.
Better algorithms can avoid unnecessary intermediate overflow and cancellation
while still accepting and returning doubles.

Also, a double-based public interface does **not** imply double-only internals.
Upstream R Mathlib uses `LDOUBLE` in selected kernels. Its nmath.h defines that
as `long double` when HAVE_LONG_DOUBLE is enabled, and as `double` otherwise.
This distribution's generated configuration enables HAVE_LONG_DOUBLE; that
does not assert that the platform's long double is wider than double.
For example, upstream phyper/pnbeta/pnt and multinomial internals contain
LDOUBLE accumulators. Their public real-valued inputs/results remain doubles.
The vendored sources have not been rewritten to change their precision.

## What the earlier “long-double fixes” meant

Early corrections used wider intermediate arithmetic where the host supplied
it. For example, the original review's even-median correction averaged in long
double before storing a double. That avoided a reproduced subnormal rounding
problem on that host, but was not a portable solution by itself.

The later portability correction **superseded that approach for these
reductions**:

| Operation | Current binding implementation |
| --- | --- |
| `sum`, `mean` | Signed fixed-limb integer superaccumulator; round to double at the end |
| Even-length `median` | Same integer accumulator for the two middle values, divide before rounding |
| `var`, `sd` | Power-of-two scaling and origin-shifted Welford moments, using double |
| Vector elements and numerical results | C double throughout the public vector interface |

Thus “we fixed dependence on a wider long double” is accurate.
“We changed Rmath to use long double,” “all arithmetic is now long double,”
and “all long-double-related risks everywhere are eliminated” are not.

## How sample variance and SD work

For at least two retained finite observations:

1. Find the largest absolute observation. Use frexp to obtain a power-of-two
   exponent e, and scalbn to form scaled observations y[i] = x[i] * 2**(-e).
   These are small enough to avoid overflowing ordinary squared deviations.
2. Subtract the first retained scaled observation as an origin. This preserves
   small representable differences around a large common offset better than
   subtracting a rounded large mean from every original observation.
3. Accumulate the mean of the shifted observations and their second central
   moment with Welford's recurrence, all in double:

   ```
   delta = shifted_value - running_mean
   running_mean += delta / count
   M2 += delta * (shifted_value - running_mean)
   scaled_sample_variance = M2 / (n - 1)
   ```

4. For variance, return scalbn(scaled_sample_variance, 2*e).
5. For SD, return scalbn(sqrt(scaled_sample_variance), e).

The important distinction in step 5 is that SD does **not** compute
`sqrt(the already rescaled/rounded variance result)`. Variance can be outside
double's range while its square root is well inside that range.
These algorithms use sample denominator n-1, not population denominator n.

### Examples

```perl
use v5.36;
use Math::Rmath;

my $large = mv(-1e200, 1e200);
say $large->var->to_scalar;  # Inf: mathematical variance is approximately 2e400
say $large->sd->to_scalar;   # approximately 1.414213562373095e200

my $small = mv(0, 1e-200);
say $small->var->to_scalar;  # 0: mathematical variance is approximately 5e-401
say $small->sd->to_scalar;   # approximately 7.071067811865475e-201

say mv(1e308, 1e308)->sd->to_scalar;  # 0, not NaN from an overflowing mean
say mv(1e16, 1e16+2, 1e16+2)->var->to_scalar; # approximately 4/3
```

The Inf/zero variance results above are correct range-limited double results,
not evidence that their SD must also be Inf/zero.

For the last sample, tested R 4.6.2 `var` returns 2 because of rounded-double
centering. The mathematical sample variance of those exactly representable
inputs is 4/3. This binding deliberately prefers the analytical result for
its added vector reduction; it does not promise universal/bitwise R parity.
No R installation or R source was patched by this decision.

## How sum, mean and even median avoid wider floating-point range

Every finite binary64 double is an integer multiple of the least subnormal,
2**(-1074). The accumulator represents those multiples using arrays of
32-bit integer limbs, with separate positive and negative totals.
Carry handling uses 64-bit integers; no compiler-specific int128 is required.
Its capacity covers sums up to the vector's addressable size bound.

Positive and negative contributions cancel before rounding. Mean divides
the exact integer total by the retained count before the final nearest,
ties-to-even conversion. An even median does the same with its two middle
values and divisor two. Temporary integer precision is an implementation
detail, **not an arbitrary-precision public number type**.

```perl
say mv(1e308, 1e308, -1e308)->sum->to_scalar; # 1e308, no lost cancellation
say mv(1e308, 1e-308, -1e308)->sum->to_scalar; # 1e-308
say mv(1e308, 1e308)->mean->to_scalar;         # 1e308, though their sum is Inf
say mv(1e308, 1.5e308)->median->to_scalar;     # 1.25e308
say mv(5e-324, 1e-323)->median->to_scalar;    # 1e-323, midpoint ties to even
say mv(1e308, 1e308)->sum->to_scalar;         # Inf: true final overflow
```

Odd medians select an existing retained value. The exact-accumulator claim is
not a claim about quantile interpolation, IQR, variance, every other operation,
or signed-zero preservation in every reduction.

## Where long double still appears

The following is the current binding-side inventory, separate from upstream
Mathlib's own selected LDOUBLE internals:

| Path | Purpose and remaining limitation |
| --- | --- |
| `logspace_sum` | Maximum-shifted exp/log accumulation in long double, then converted to double. Wider precision is platform-dependent; this is not an exact reduction or a universal correctly-rounded guarantee. |
| Vector `%` | R-style floor-remainder correction uses long double and LDBL_EPSILON. Boundary rounding can depend on the platform's long-double format and math library. This is not Perl's scalar integer remainder. |
| `rmultinom` probability preparation | Sum nonnegative weights in long double and normalize into a double scratch array. If that total overflows, automatically normalize via the largest weight instead. No wider exponent range is required. |

Multinomial weights must still be finite, nonnegative, nonempty, and include at
least one positive value. For an overflowing total, the binding divides each
weight by the finite positive maximum, sums those ratios, and divides by that
scaled total. Each ratio is at most one and the category count is bounded by
`INT_MAX`, so the scaled total cannot overflow even with double-only range.
Very small relative probabilities can still underflow when stored as doubles;
this is not an exact or universally correctly-rounded normalization.

```perl
my $weights = mv(1e308, 1e308);
my $counts = rmultinom(3, size => 10, prob => $weights);
# Three consecutive two-category samples, each summing to ten.
```

Manual rescaling is no longer required to prevent total overflow. When the
ordinary total is finite, its accumulation order and division are unchanged,
preserving ordinary-input R 4.6.2 seeded behavior. The overflow fallback can
round differently across platforms; bit-identical extreme-weight streams are
not promised for arbitrary ratios. Vendored R sources and their sampling
algorithm are unchanged. Validation still precedes output writes and RNG
consumption; callback errors and reentrancy keep their existing handling.

The distribution tests compile the production normalization helper twice,
including a double-only accumulator to exercise the overflow fallback on
wide-long-double hosts. This changes only a standalone probe's accumulator
type, not the host Perl/libm ABI.

## Other numerical corrections are not long-double conversions

The wide-finite-uniform adapter is another binding-side correction:
when b-a would overflow, density/CDF use scaled half-width arithmetic and
quantiles/random values use suitable endpoint weights in double.
It does not alter the stored doubles or rewrite upstream Mathlib sources.
Ordinary intervals still use the ordinary upstream kernels.

Likewise, Wilcoxon cache invalidation, argument-to-integer validation and
missing-value handling are separate correctness issues, not evidence of a
long-double public interface. See DESIGN/API/USAGE for their exact contracts.

## Limits that remain

* Inputs are rounded to double on import. Distinct mathematical numbers can
  already be indistinguishable: 1e16 and 1e16+1 are not distinct binary64 values.
  No reduction can reconstruct information lost before/during import.
* Variance/SD moments are floating-point approximations, not exact rational
  arithmetic or a proof of correct rounding for every vector. Extremely small
  normalized contributions can round away or underflow in mixed-scale data.
  Scaling is range protection, not an unlimited accuracy guarantee.
* Finite mathematical answers outside double's range still overflow/underflow
  on final conversion/rescaling. Do not infer SD by taking sqrt of a returned
  overflowed/underflowed variance when the direct SD is needed.
* With `na_rm => true`, both NA and NaN are removed. Otherwise NA dominates
  NaN. Fewer than two retained observations give NA for var/sd; retained
  infinities give NaN when there are at least two observations.
* Extended-precision width, compiler behavior and math libraries still matter
  in other paths and upstream kernels. No claim covers every platform,
  arbitrary `-ffast-math`/flush-to-zero builds or all IEEE environment changes.
* These fixes do not change RNG kind, seed/checkpoint formats, draw order,
  vector ownership, or the native double-buffer ABI.

## Verification and what it does not prove

`t/99-portable-reductions.t` exercises constants through DBL_MAX and the least
subnormal, exact cancellation, midpoint ties, enormous/tiny SD, unavoidable
variance overflow/underflow and NA/NaN/infinity rules.
`t/60-r-reference.t` uses the actual pinned R runtime and scaled R references
where unscaled intermediate variance would make R an unsuitable oracle.

`t/97-boundary-review.t` also checks floor remainders immediately around
integer quotients and maximum-shifted log sums at extreme finite inputs,
including NA/NaN/infinity precedence. Exact binary remainders use analytical
identities. Decimal quotient boundaries permit tightly bounded rounding at
either remainder endpoint; finite log sums use double-precision error bounds,
not a universal bitwise match to R. These fixtures do not assume
`LDBL_MANT_DIG > DBL_MANT_DIG` and run as part of every native test suite.
The optional R comparisons in `t/60-r-reference.t` use the same bounded policy.

Each Linux/macOS/Windows workflow job runs `perl maint/fp-format.pl` with its
native Perl toolchain before building. It reports actual `sizeof` values,
mantissa digits, exponent ranges and `FLT_EVAL_METHOD`, explicitly showing
whether long double and double have equal mantissa precision. This is a
native format report, not evidence of a hosted platform run until that job
actually executes, and it does not change compiler arithmetic modes.

`maint/reduction-probe.c` separately compiles just the reduction helpers with
GCC's narrow-long-double option and compile-time assertions:

```sh
# Run from the distribution root on a GCC target supporting this option.
gcc -std=c11 -O2 -mlong-double-64 -DRMATH_EXPECT_NARROW_LONG_DOUBLE \
    -Iinclude maint/reduction-probe.c -lm -o reduction-probe
./reduction-probe
```

This probe does not link Perl or call the host's long-double libm ABI. It is
not a narrow-long-double build/test of the entire module, not a test of the
remaining long-double paths above, and not a substitute for actual Windows,
macOS or other-platform CI. Do not apply that flag indiscriminately to a
Perl/library installation whose ABI expects a different long-double format.

See [VERIFICATION](VERIFICATION.md) for bounded historical results and
[USAGE](../USAGE.md) for the complete user API. Historical review statements
describe their original implementation stage; this guide describes the
current precision boundary.
