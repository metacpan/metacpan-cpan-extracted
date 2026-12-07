# Math::Rmath — API Reference

**Author:** Dr Suman Khanal

For a tutorial with extensive random-generation examples, see [USAGE](../USAGE.md).

<!-- BEGIN RMATH:release -->
**Module:** Math::Rmath 0.80 · **Vendored Mathlib:** R 4.6.2 · **Perl:** 5.36+
<!-- END RMATH:release -->

This is the user-facing reference for the requested vector-based interface.
See [DESIGN](DESIGN.md) for architecture and rationale,
[NATIVE](NATIVE.md) for other XS libraries, and
[EXAMPLES.pl](../examples/EXAMPLES.pl) for a runnable walkthrough.

## Contents

* [Quick start](#quick-start)
* [Imports and conventions](#imports-and-conventions)
* [Construction and conversion](#construction-and-conversion)
* [Distribution functions](#distribution-functions)
* [Special functions and numeric utilities](#special-functions-and-numeric-utilities)
* [Chaining and output buffers](#chaining-and-output-buffers)
* [Indexing, slicing, and assignment](#indexing-slicing-and-assignment)
* [Missing values and filtering](#missing-values-and-filtering)
* [Operators and coercion](#operators-and-coercion)
* [Statistics and quantiles](#statistics-and-quantiles)
* [Sorting and ordering](#sorting-and-ordering)
* [Random-number generators](#random-number-generators)
* [Native interoperability](#native-interoperability)
* [Errors and validation](#errors-and-validation)
* [Building and testing](#building-and-testing)
* [Compatibility boundaries](#compatibility-boundaries)

## Quick start

```perl
use v5.36;
use Math::Rmath;

set_seed(123);
my $samples = rnorm(100_000, mean => 2, sd => 0.5);
my $density = $samples->dnorm(mean => 2, sd => 0.5);
say $density->mean->to_scalar;

my $v = mv(10, 20, 30, 40, 50);
say $v->where($v > 25);                     # MathVector(30, 40, 50)
say $v->slice('0:-1:2');                    # MathVector(10, 30, 50)
say Math::Rmath::sort(mv(3, 1, 2));         # MathVector(1, 2, 3)
```

Numerical functions and reductions return `MathVector`, including for scalar
inputs and in list context. Convert explicitly when ordinary Perl values are
needed.

## Imports and conventions

### Namespaces and exports

```perl
use v5.36;
use Math::Rmath qw(mv dnorm pnorm rnorm set_seed);

my $v = mv(0, 1, 2);
my $p = pnorm($v);
```

`use Math::Rmath` imports distributions, most registered special functions,
constructors/helpers, summary helpers, RNG helpers, and the constants `NA`,
`NaN`, `Inf`, `true`, and `false`. Explicit import lists and `:all` are supported.

`abs`, `sqrt`, `exp`, and `log` are optional exports, not default imports.
Perl's corresponding builtins also dispatch through the vector overloads.
Use vector methods or qualified functions when an explicitly vector-valued
interface is wanted.

**Sorting is not exported.** Use only `$v->sort(...)` or
`Math::Rmath::sort($v, ...)`; do not use Perl's built-in sort for numeric vectors.

`Rmath` is a compatibility namespace for function imports only.
The only RNG class and scoped binding are `Math::Rmath::RNG` and
`$Math::Rmath::RNG`; use `Math::Rmath` for new function imports.

### Arguments and types

For registered math functions, only the first observation/count argument may
be positional. All remaining arguments are named. Fully named calls are also
accepted. R dots become underscores: `lower.tail` → `lower_tail`,
`log.p` → `log_p`, `na.rm` → `na_rm`.

Numeric inputs accept:

* A numeric Perl scalar, including numeric strings recognized by
  `Scalar::Util::looks_like_number`.
* `undef` or `NA` for a missing value.
* An array reference of numeric/missing values.
* A MathVector.

Wrap a plain Perl list in `mv(...)` or an array reference. Arbitrary strings,
unrelated objects, and other reference types are rejected. Control flags such
as `lower_tail`, `log_p`, `log`, and `na_rm` are scalar 0/1 values; the exported
`true` and `false` constants may be used.

### Return types and recycling

| Operation | Return |
| --- | --- |
| Math functions, arithmetic, masks, reductions, quantiles, slices | MathVector |
| `set`, `inplace`, `not_inplace` | The same MathVector object |
| `length`, `at`, `to_scalar`, capability queries | Ordinary Perl values |
| `to_arrayref`, `to_list` | Explicit Perl data conversion |
| RNG controls and state methods | See the RNG tables below |
| `as_native` | An owning native descriptor hash reference |

For ordinary elementwise functions and binary arithmetic, the longest input
determines the result length. Every nonempty shorter length must divide it
exactly. Any empty numeric input produces an empty result. Fractional recycling
throws instead of silently truncating or merely warning.

Generators use their explicit sample count; each parameter length must divide
that count when it is positive. A count of zero returns an empty vector only
after parameter validation. Cross checks (uniform min/max, hypergeometric sample
size, and rank safety limits) apply even for zero draws or empty observations.
For an empty result, nonempty cross-parameter vectors recycle to their longest
length exactly; an empty parameter vector supplies no pairs to cross-check.

```perl
use v5.36;
use Math::Rmath;

my $d = dnorm([0, 1, 2, 3], mean => mv(0, 1));  # lengths 4 and 2
my @one_vector = dnorm([0, 1]);                 # one MathVector, not two numbers
my @numbers = dnorm([0, 1])->to_list;           # explicit conversion
die "unexpected context conversion" unless @one_vector == 1 && @numbers == 2;
```

## Construction and conversion

### Constructors

| Call | Behavior |
| --- | --- |
| `mv(@items)` | Combine scalars, arrayrefs, and vectors into contiguous storage. |
| `mv()` | Empty vector. |
| `MathVector->from(@items)` | Constructor equivalent to `mv(@items)`. |
| `MathVector->zeros($n)` | Preallocate `$n` valid numeric zeroes. |
| `$v->copy()` | Independent deep copy; inplace mode is not retained. |

`mv($existing_vector)` creates an independent copy. Concatenation allocates:
it cannot combine unrelated allocations into one contiguous zero-copy buffer.

### Sequences

`seq($from, $to, length => $n)` includes both endpoints when `$n > 1`.
`length_out` is an alias for `length`. `by => $step` instead produces a fixed
step, stopping before it would exceed the endpoint in that direction.
Choose only one of `length`, `length_out`, or `by`.

Endpoints must be finite. A step must be finite, nonzero, and have the correct
direction. Zero-length sequences are allowed; a length-one sequence contains
the start value. With no option, length defaults to `int(abs(to-from)) + 1`.

```perl
use v5.36;
use Math::Rmath;

my $a = mv(1, 2);
my $b = MathVector->from(3, 4);
say mv($a, $b, 5, 6);               # MathVector(1, 2, 3, 4, 5, 6)
say seq(-3, 3, length => 7);
say seq(5, 1, by => -2);            # MathVector(5, 3, 1)
```

### Explicit conversions

| Method | Contract |
| --- | --- |
| `$v->length()` | Ordinary integer element count. |
| `$v->to_arrayref()` | New array reference; NA becomes `undef`, NaN stays numeric NaN. |
| `$v->to_list()` | Perl list of the same converted values. |
| `$v->to_scalar()` | Ordinary scalar; requires exactly one element. |
| `$v->at($index)` | One ordinary scalar using checked indexing. |
| `$v->as_native()` | Borrowing descriptor; no numeric payload conversion. |

Perl imports and explicit exports necessarily copy/convert data. Native vector
arguments do not need such conversion between mathematical calls.

## Distribution functions

### Common call forms

| Prefix | First argument | Common options |
| --- | --- | --- |
| `d*` | `x` | `log => false`, `out => $buffer` |
| `p*` | `q` | `lower_tail => true`, `log_p => false`, `out => $buffer` |
| `q*` | `p` | `lower_tail => true`, `log_p => false`, `out => $buffer` |
| `r*` | `n`, except the `nn` cases below | `rng => $generator`, `out => $buffer` |

`lower_tail => false` selects the upper tail. With `log_p => true`, probability
inputs/outputs are on the natural-log scale. Quantile inputs must be in `[0,1]`,
or `[-Inf,0]` on the log-probability scale; NA/NaN propagate.

### Family parameters

Required parameters have no default shown. All listed families have `d/p/q/r`
forms except `tukey`, which has only `ptukey` and `qtukey`.

Every implemented name is spelled out below. All non-random registered names
also have MathVector methods; there are no `r*` vector methods. See
[coverage inventory](COVERAGE.md) for the complete mapping to regression tests.

| Family | Implemented functions | Named distribution parameters | Random count name |
| --- | --- | --- | --- |
| `norm` | `dnorm`, `pnorm`, `qnorm`, `rnorm` | `mean=0`, `sd=1` | `n` |
| `unif` | `dunif`, `punif`, `qunif`, `runif` | `min=0`, `max=1` | `n` |
| `gamma` | `dgamma`, `pgamma`, `qgamma`, `rgamma` | `shape`, `scale=1`; alternatively `rate` | `n` |
| `beta` | `dbeta`, `pbeta`, `qbeta`, `rbeta` | `shape1`, `shape2` | `n` |
| `lnorm` | `dlnorm`, `plnorm`, `qlnorm`, `rlnorm` | `meanlog=0`, `sdlog=1` | `n` |
| `chisq` | `dchisq`, `pchisq`, `qchisq`, `rchisq` | `df` | `n` |
| `f` | `df`, `pf`, `qf`, `rf` | `df1`, `df2` | `n` |
| `t` | `dt`, `pt`, `qt`, `rt` | `df` | `n` |
| `binom` | `dbinom`, `pbinom`, `qbinom`, `rbinom` | `size`, `prob` | `n` |
| `cauchy` | `dcauchy`, `pcauchy`, `qcauchy`, `rcauchy` | `location=0`, `scale=1` | `n` |
| `exp` | `dexp`, `pexp`, `qexp`, `rexp` | `rate=1` | `n` |
| `geom` | `dgeom`, `pgeom`, `qgeom`, `rgeom` | `prob` | `n` |
| `hyper` | `dhyper`, `phyper`, `qhyper`, `rhyper` | `m`, `n`, `k` | `nn` |
| `nbinom` | `dnbinom`, `pnbinom`, `qnbinom`, `rnbinom` | `size`, and either `prob` or `mu` | `n` |
| `pois` | `dpois`, `ppois`, `qpois`, `rpois` | `lambda` | `n` |
| `weibull` | `dweibull`, `pweibull`, `qweibull`, `rweibull` | `shape`, `scale=1` | `n` |
| `logis` | `dlogis`, `plogis`, `qlogis`, `rlogis` | `location=0`, `scale=1` | `n` |
| `wilcox` | `dwilcox`, `pwilcox`, `qwilcox`, `rwilcox` | `m`, `n` | `nn` |
| `signrank` | `dsignrank`, `psignrank`, `qsignrank`, `rsignrank` | `n` | `nn` |
| `tukey` | `ptukey`, `qtukey` | `nmeans`, `df`, `nranges=1` | Not available |

The `nn` name prevents collision with the distribution's own `n` parameter,
matching R. A positional random count is accepted in all these cases.

Gamma's `rate` is reciprocal scale; do not supply both. Exponential functions
take R's `rate`, not the C Mathlib scale argument. Negative binomial functions
accept `prob` or `mu`, but not both.

Integer-backed rank kernels have checked implementation limits. Wilcoxon `m`
and `n` must fit signed C integers, their sum must be at most `INT_MAX`, and
`d/p/q` additionally require `m*n <= INT_MAX`. Signrank random counts must fit
`INT_MAX`; its `d/p/q` cache requires distribution `n <= 46340` because upstream
evaluates `n*(n+1)` as a C integer. Unsupported ranges throw before sampling
or output mutation instead of narrowing silently or terminating Perl.

### Noncentral forms

`chisq`, `beta`, `f`, and `t` accept `ncp` with their ordinary R names, including
random generation. Omission uses the central algorithm; explicit `ncp => 0`
selects the noncentral path. Noncentral `rt`, `rf`, and `rbeta` use native-vector
compositions in R's batch draw order rather than invented C entry points.

```perl
use v5.36;
use Math::Rmath;

my $d = dnorm(x => [0, 1], mean => 0, sd => 1, log => true);
my $p = pnorm(q => [0, 1], lower_tail => false);
my $q = qnorm(log(.025), lower_tail => false, log_p => true);
my $x = rnorm(n => 10, mean => 5, sd => 2);
my $h = rhyper(nn => 4, m => 8, n => 12, k => 5);
my $g = pgamma(3, shape => 2, rate => .5);
my $t = rt(5, df => 7, ncp => 2);
```

### Multinomial

`rmultinom($n, size => $size, prob => $prob, rng => $rng, out => $buffer)`
returns a **flat MathVector**, not a matrix.

* `size` must be a single integer from 0 through `2147483647`.
* `prob` must be nonempty, finite, nonnegative, and have positive sum.
* Probabilities are normalized internally.
* With `k` categories, output length is `n*k`.
* Sample `j` occupies zero-based indices `j*k .. (j+1)*k-1`; this is the
  flattened column-major layout of R's categories-by-samples result.
* The count is positional for this helper.

```perl
use v5.36;
use Math::Rmath;

set_seed(123);
my $counts = rmultinom(4, size => 10, prob => [.2, .3, .5]);
my $first_sample = $counts->slice(0, 1, 2);
die "invalid sample total" unless $first_sample->sum->to_scalar == 10;
```

Multinomial weights are normalized by the binding. If their accumulated total
overflows, max scaling prevents that intermediate failure even on platforms
where long double has only double's range. For example,
`rmultinom(3,size=>10,prob=>[1e308,1e308])` works without manual rescaling.
Ordinary finite totals retain their original arithmetic and seeded R behavior.
Extremely tiny normalized probabilities may still round to zero; arbitrary
extreme-weight streams are not promised bit-identical across platforms.
See [contributor examples](CONTRIBUTOR_EXAMPLES.md) for the implementation,
validation/state tests and ABI-safe fallback probe.

## Special functions and numeric utilities

These functions follow the same scalar/vector normalization, exact recycling,
and MathVector return contract. Their first parameter can be positional; the
remaining parameters are named. Registered elementwise functions accept `out`.

| Function(s) | Parameters / defaults |
| --- | --- |
| `gamma`, `lgamma`, `digamma`, `trigamma` | `x` |
| `psigamma` | `x`, `deriv=0` |
| `beta`, `lbeta` | `a`, `b` |
| `choose`, `lchoose` | `n`, `k` |
| `besselI`, `besselK` | `x`, `nu`, `expon_scaled=false` |
| `besselJ`, `besselY` | `x`, `nu` |
| `round` | `x`, `digits=0` |
| `signif` | `x`, `digits=6` |
| `trunc`, `sign` | `x` |
| `sinpi`, `cospi`, `tanpi` | `x` |
| `log1pmx`, `log1pexp`, `log1mexp`, `lgamma1p` | `x` |
| `logspace_add`, `logspace_sub` | `logx`, `logy` |
| `pow1p` | `x`, `y` |
| `log1p`, `expm1`, `floor`, `ceiling` | `x` |
| `abs`, `sqrt`, `exp`, `log` | `x`; optional exports, always available as methods |

`expon_scaled` uses Boolean R semantics, not the internal C Bessel selector.
`logspace_sum` is a reduction, documented under statistics, rather than an
elementwise binary function.

`tanpi(x)` uses R's NaN-at-half-integers contract: for example, `tanpi(.5)`
and `tanpi(-.5)` are numeric NaN, not infinities and not missing values.
Integer inputs produce zero; quarter-period inputs such as `.25` and `-.25`
produce exactly `1` and `-1`. NA inputs remain NA.

The native registry binds this public function to upstream `Rtanpi`, not the
potentially conflicting system-libm symbol `tanpi`. No new Perl function name
or vendored-source modification is needed.

```perl
use v5.36;
use Math::Rmath;

say mv(.5, 1, 2)->gamma;
say beta(2, b => 3);
say besselI([.5, 1, 2], nu => .5, expon_scaled => true);
say Math::Rmath::log1p(mv(0, 1e-12, 1));
```

## Chaining and output buffers

Registered non-random math functions are also vector methods; the invocant
supplies their first numeric argument.

```perl
use v5.36;
use Math::Rmath;

my $p = rnorm(100_000)->dnorm(log => true)->pnorm;
my $summary = $p->mean;

my $v = rnorm(100_000)->inplace;
my $pointer = $v->as_native->{data_ptr};
$v->dnorm(log => true)->pnorm;
die "buffer changed" if $pointer != $v->as_native->{data_ptr};
$v->not_inplace;

my $out = MathVector->zeros(100_000);
pnorm($p, out => $out);
```

| Mode | Allocation and mutation |
| --- | --- |
| Default | New output; input unchanged. |
| `$v->inplace()` | Sticky flag; subsequent registered transforms overwrite and return `$v`. |
| `$v->not_inplace()` | Clear that flag; return `$v`. |
| `out => $buffer` | Explicit destination takes precedence over inplace mode. |

Output length must match exactly. An output allocation with outstanding shared
slice views is rejected. Overlap with recycled or differently offset input is
also rejected. Use `copy()` to obtain independent storage.

Ordinary Perl aliases observe inplace mutations. Inplace mode does **not**
turn operators, summaries, sorting, or filtering into mutating operations.
Summaries and vector operators do not accept `out`. Composite noncentral
`rt/rf/rbeta` use intermediate vectors and a final native copy for `out`.

## Indexing, slicing, and assignment

Indexing is zero-based. `-1` means the last element, `-2` the penultimate element.
Indices must resolve to finite integral in-bounds positions.

| Call | Meaning |
| --- | --- |
| `$v->at($i)` | Extract one ordinary Perl value. |
| `$v->slice(0, 2, 4)` | Gather specified indices into a new vector. |
| `$v->slice(\@indices)` | Same using an array reference. |
| `$v->slice($index_vector)` | Same using a MathVector. |
| `$v->slice('1:3')` | Inclusive forward contiguous shared view. |
| `$v->slice('0:-1:2')` | Inclusive stepped gather. |
| `$v->slice('-1:0')` | Reverse gather; omitted step follows resolved direction. |

Range expressions must be quoted valid Perl strings. A step of zero is invalid.
Calling `slice()` with no indices creates an empty gather. A range whose explicit
step points away from its endpoint produces an empty result after bounds checks.

`set(indices => ..., values => ...)` mutates and returns self. Values recycle
exactly to index length. Duplicate indices use the last assigned value. All
indices are checked before writing, and overlapping RHS/index data is
snapshotted when necessary.

```perl
use v5.36;
use Math::Rmath;

my $parent = mv(10, 20, 30, 40, 50);
my $view = $parent->slice('1:3');
$view->set(indices => 0, values => 100);
die "view was not shared" unless $parent->at(1) == 100;

my $independent = $parent->copy;
$independent->set(indices => [1, 3], values => [200, 400]);
say $parent->slice(-2, -4);
```

Views retain their parent allocation even after the original lexical variable
goes out of scope. A gathered or explicitly copied vector is independent.

## Missing values and filtering

`NA` is represented by a cleared validity bit; `NaN` is a valid numeric IEEE
NaN. They remain distinct in storage and on explicit Perl export.

| Input element | `is_na` | `is_nan` | `to_arrayref` element |
| --- | --- | --- | --- |
| Ordinary number / infinity | 0 | 0 | Numeric scalar |
| `undef` / `NA` | 1 | 0 | `undef` |
| `NaN` | 1 | 1 | Numeric NaN |

Both predicate methods return numeric MathVectors containing 0/1.

### Native mask filtering

`$v->where($mask)` retains values at true/nonzero conditions. A mask length
must divide the source length. Unknown conditions—NA or NaN—emit NA in the
result, rather than selecting a known original value.

```perl
use v5.36;
use Math::Rmath;

my $v = mv(10, 20, 30, NaN, NA, 50);
say $v->is_na;                     # MathVector(0, 0, 0, 1, 1, 0)
say $v->is_nan;                    # MathVector(0, 0, 0, 1, 0, 0)
say $v->where($v > 25);            # MathVector(30, NA, NA, 50)
```

### Coderef operations

* `$v->select(sub ($value, $index) { ... })` keeps original values for which the
  callback returns a true scalar. Handle `undef` and numeric NaN deliberately.
* `$v->select_map(sub ($value, $index) { ... })` imports the callback's mapped
  values into a new vector.

These convenience paths call Perl per element and allocate; they are not the
native zero-copy math path. Callback exceptions propagate.

```perl
use v5.36;
use Math::Rmath;

my $v = mv(1, NA, NaN, 4, 5);
my $selected = $v->select(sub ($x, $i) {
    return defined($x) && $x == $x && $x > 2;
});
say $selected;                     # MathVector(4, 5)
```

## Operators and coercion

Vector addition, subtraction, and multiplication are supported directly:
`mv(1,2,3)+mv(10,20,30)` yields `[11,22,33]`,
subtraction yields `[-9,-18,-27]`, and multiplication yields `[10,40,90]`.
These are new MathVectors, not Perl arrayrefs; the brackets here describe values.
Multiplication is elementwise, not a dot or matrix product. Operators do not
inherit the registered-transform `inplace` behavior.

| Operators | Behavior |
| --- | --- |
| `+ - * / ** %` | Elementwise arithmetic with exact recycling; reverse operands work. |
| `< <= > >= == !=` | Elementwise comparisons; missing/NaN inputs yield unknown logical entries. |
| `&` and `|` | Elementwise three-valued logical operations, not double-bit manipulation. |
| Unary `-`, `abs`, `sqrt`, `exp`, `log` | Vector-valued operations. |
| String interpolation / concatenation | Bounded `MathVector(...)` preview, at most 12 displayed elements; surrounding text and Unicode prefixes are supported. |
| Numeric scalar coercion | Requires length one; NA is converted to numeric NaN. |
| Whole-vector Boolean coercion | Throws because truth is ambiguous. |

Use `to_scalar` to preserve NA as `undef`. Do not use numeric coercion as a
lossless missing-value conversion. `&&` and `||` are Perl control flow, not
vectorized logical operators. Use comparisons/masks and explicit reductions.
String comparison operators are not a numeric vector equality interface.

NA normally propagates ahead of NaN. R identities such as `NA ** 0 == 1`,
`1 ** NA == 1`, `NA & 0 == 0`, and `NA | 1 == 1` are preserved.
`Inf + (-Inf)`, `Inf - Inf`, and `Inf * 0` produce NaN.

```perl
use v5.36;
use Math::Rmath;

my $v = mv(1, 2, 3, 4);
say ($v + 5) ** 2;
say 10 / mv(2, 5);                # MathVector(5, 2)
say mv(NA, NaN) ** 0;             # MathVector(1, 1)
say mv(NA, NaN) & 0;              # MathVector(0, 0)
```

## Statistics and quantiles

Array imports also support tied arrays and tied scalar elements. Each magical
element is fetched once before missingness and numeric validation; undef stays
NA, NaN stays NaN, and invalid/throwing FETCH values raise an error.
Native internal entry points are not a public API, but malformed array
containers, missing entries and mismatched operation arity now fail safely.
See [XS boundary remediation](XS_BOUNDARY_REMEDIATION.md) for examples and scope.

### Scalar reductions

`sum`, `mean`, `min`, `max`, `median`, `var`, `sd`, and `logspace_sum`
accept `na_rm => false` and return a length-one MathVector. They are available
as methods and free functions, for example `$v->sum(...)` and `sum($v, ...)`.

`var` and `sd` use sample denominator `n-1`. `logspace_sum` computes
`log(sum(exp(x)))` using a stable shifted reduction.

Variance uses power-of-two-scaled, origin-shifted Welford accumulation. At very large offsets it can
be more accurate mathematically than R's rounded-double-centered `var`:
`[1e16, 1e16+2, 1e16+2]` returns `4/3` here and `2` in the tested R 4.6.2 runtime.
Variance is an additional vector algorithm, not a standalone Mathlib binding;
this deliberate difference is not a claim of exact R equality.

The double-based Rmath API is unchanged. `sd` square-roots scaled moments
before rescaling, rather than square-rooting the returned variance: for
`mv(-1e200,1e200)`, variance is Inf but SD is about 1.414213562373095e200;
for `mv(0,1e-200)`, variance is zero but SD is about 7.071067811865475e-201.
The moments use double, not long double; sum/mean/even median use integer limbs.
Other paths still use long double. See [Numerical precision](NUMERICAL_PRECISION.md)
for the exact scope, upstream LDOUBLE internals and remaining limits.

Without removal, an NA result takes precedence over NaN if both occur.
With `na_rm => true`, both NA and NaN are removed first.

| Reduction | No remaining observations |
| --- | --- |
| `sum` | 0 |
| `mean` | NaN |
| `min` / `max` | Inf / -Inf |
| `median`, `var`, `sd` | NA |
| `logspace_sum` | -Inf |

Sample variance/sd also return NA for one remaining observation.

### Quantiles and IQR

`$v->quantile(probs => [0,.25,.5,.75,1], na_rm => false, type => 7)`
returns one value per requested probability. A positional probability vector
is also accepted. Omitted or undefined `probs` selects the defaults.
`quantiles` is an alias.

Only R type 7 is supported. For `n` sorted retained observations and probability
`p`, interpolation uses zero-based position `(n-1)*p`. Probabilities must be
finite, valid numeric values in `[0,1]`; an NA/NaN probability inside the input
vector is invalid. Missing observations propagate unless removed.

`$v->IQR(na_rm => ..., type => 7)` computes Q.75 − Q.25. Do not pass `probs`
to `IQR`; its probability pair is fixed.

```perl
use v5.36;
use Math::Rmath;

say mv(2, 2, 3, NaN, NA)->sd(na_rm => true);  # approximately 0.577350269
say mv(1, 2, 3, 4)->quantiles;               # 1, 1.75, 2.5, 3.25, 4
say mv(1, 2, 3, 4)->IQR;                     # MathVector(1.5)
say mv(1000, 1000)->logspace_sum;             # about 1000.69314718
```

## Sorting and ordering

Use `$v->sort(...)` or `Math::Rmath::sort($v, ...)`, never Perl's built-in sort.
Sorting and ordering return new MathVectors and do not mutate the source.

All three operations accept `na_last`, `decreasing => false`, and
`na_rm => false`:

| Operation | Result |
| --- | --- |
| `$v->sort(...)` | Sorted values. |
| `$v->argsort(...)` | Zero-based original positions. |
| `$v->order(...)` | Zero-based original positions, like `argsort` and native Perl. |

| Missing-value option | Placement |
| --- | --- |
| `na_last` omitted or `undef` | Drop NA and NaN. |
| `na_last => true` | Numeric values, then NA, then NaN. |
| `na_last => false` | NA, then NaN, then numeric values. |
| `na_rm => true` | Drop both, overriding `na_last`. |

Ascending numeric order is `-Inf < finite < Inf`. Descending reverses numeric
order only; requested missing placement is retained. Equal values retain
original order, including for descending ordering.

```perl
use v5.36;
use Math::Rmath;

my $v = mv(3, NA, 6, NaN, 2, 1);
say $v->sort(na_last => true);
say Math::Rmath::sort($v, na_last => true, decreasing => true);
say $v->argsort(na_last => true);   # MathVector(5, 4, 0, 2, 1, 3)
say $v->order(na_last => true);     # MathVector(5, 4, 0, 2, 1, 3)
```

## Random-number generators

### Global and dynamically scoped controls

Resolution for random generation is non-undefined `rng =>`, then
`$Math::Rmath::RNG`, then the interpreter
default. Explicit RNG objects do not share their state.

| Function | Contract / return |
| --- | --- |
| `set_seed($seed)` | Seed resolved RNG; return that RNG object. |
| `RNGkind()` | Return resolved uniform kind string. |
| `RNGkind($name)` | Replace resolved RNG, using R's old-uniform-to-new-seed transition; return new kind string. |
| `Random_seed()` | Full state: list in list context, arrayref in scalar context. |
| `Random_seed(@state)` / `Random_seed(\@state)` | Replace resolved RNG using full state; return state according to context. |
| `nextRNGStream(@state)` / `nextRNGStream(\@state)` | New CMRG state after a `2^127` jump; source/global state unchanged. |
| `nextRNGSubStream(@state)` / arrayref equivalent | New CMRG state after a `2^76` jump. |

Functional jump results follow the same list/arrayref context rule.
`RNGkind($kind, $normal_kind)` optionally selects both uniform and normal kinds.
`RNGkind(undef, 'Box-Muller')` changes only normal generation, without consuming
uniform state. A uniform-only change preserves the selected normal algorithm.
The return remains the current uniform-kind string, not R's three-element vector.
Only Rejection sample mode is supported; a third argument is rejected.
Custom uniform/normal callbacks must be supplied through an object.
When callback normals are active, switch that object to a built-in normal kind
before replacing its uniform kind through RNGkind.

```perl
use v5.36;
use Math::Rmath;

RNGkind("L'Ecuyer-CMRG");
set_seed(123);
my @state = Random_seed();
my @next = nextRNGStream(@state);
my $sub = nextRNGSubStream(\@next);   # arrayref in scalar context

my $rng = Math::Rmath::RNG->new(seed => \@next);
my $x = rnorm(10, rng => $rng);
{
    local $Math::Rmath::RNG = $rng;
    my $u = runif(10);
}
```

### RNG objects

`Math::Rmath::RNG->new(kind => 'Mersenne-Twister', seed => $seed,
normal_kind => 'Inversion')`
accepts either a scalar seed or a full-state arrayref. With full state and no
explicit kind, kind is inferred from its header. A scalar seed defaults to a
time/process-derived value when omitted; seed explicitly for reproducibility.

| Canonical kind | Full native state words, including header | Streams |
| --- | --- | --- |
| `Mersenne-Twister` | 626 | No |
| `L'Ecuyer-CMRG` | 7 | Yes |
| `Wichmann-Hill` | 4 | No |
| `Marsaglia-Multicarry` | 3 | No |
| `Super-Duper` | 3 | No |
| `Knuth-TAOCP` | 102 | No |
| `Knuth-TAOCP-2002` | 102 | No |
| `user-supplied` | Callback-managed | No |

Full names are case-insensitive; do not rely on R-style name abbreviations.
Historical kinds are provided for reproducibility. None is cryptographically
secure.

| Method | Return / behavior |
| --- | --- |
| `$rng->kind()` | Canonical name. |
| `$rng->normal_kind()` | Canonical normal algorithm name. |
| `$rng->normal_kind($name)` | Change normal algorithm, clear cache, preserve uniform state; return canonical normal name. |
| `$rng->normal_kind('user-supplied', normal => $callback)` | Install an explicit standard-normal callback. |
| `$rng->set_seed($seed)` | Mutate scalar seed; return self. |
| `$rng->state()` | Full state arrayref. |
| `$rng->state(\@state)` | Validate/restore state; return state arrayref, **not self**. |
| `$rng->copy()` | Independent generator with identical full native state, including Box-Muller cache. |
| `$rng->checkpoint()` | Version-1 hash with `version`, integer `state`, and `box_muller` cache. |
| `$rng->checkpoint($hash)` | Validate and restore a complete checkpoint of the same uniform kind; return self. |
| `$rng->supports('streams')` | True only for CMRG. |
| `$rng->supports('substreams')` | True only for CMRG. |
| `$rng->supports('state')` | True except for user-supplied callbacks. |
| `$rng->supports('checkpoint')` | True only when both uniform and normal generation are built-in. |
| `$rng->next_stream()` | Mutate CMRG state by `2^127`; return self. |
| `$rng->next_substream()` | Mutate CMRG state by `2^76`; return self. |

Unknown capability names return false. Unsupported jumps throw
`X::Rmath::Unsupported`.

Scalar seeds are signed 32-bit integers excluding R's NA integer `-2147483648`.
Full states are signed 32-bit words with validated kind, length, positions, and
component ranges. Header `10000 + 100 * normal_id + uniform_id` identifies
Rejection sampling and the selected normal method. Normal IDs are 0=Buggy
Kinderman-Ramage, 1=Ahrens-Dieter, 2=Box-Muller, 4=Inversion, 5=Kinderman-Ramage.
ID 3 is callback-owned and not accepted for integer-state serialization.
Rounding sample headers are rejected. The default remains `10400 + uniform_id`.
The constructor infers both kinds from an integer state; an explicitly conflicting
normal_kind is rejected. An object's state setter requires the same uniform kind
but restores the normal kind encoded in the header.

#### Normal-generation choices and checkpoints

Built-in names are case-insensitive and must be complete: `Inversion` (default),
`Box-Muller`, `Ahrens-Dieter`, `Kinderman-Ramage`, and `Buggy Kinderman-Ramage`.
The buggy algorithm is provided only to reproduce historical results.
Selection affects every kernel that internally draws standard normals, not just
rnorm; it does not change uniform-only calls or requested distribution parameters.
Set the kinds before seeding for reproducible R comparisons.

Each RNG owns its Box-Muller spare value. R's `.Random.seed` cannot encode that
spare. This binding's `state(...)`, Random_seed restoration, and constructor
integer-state import clear it; therefore they are not exact Box-Muller
checkpoints after an odd number of normal draws. Use `checkpoint` or `copy`
for exact continuation. Checkpoint hashes contain only version, signed integer
state, and finite cached double, and can be JSON-encoded without raw pointers.
Do not edit fields; restore requires the same uniform kind. Reseeding,
normal-kind selection (including selecting the same kind), and stream/substream
jumps clear the spare. Invalid restore data is rejected before destination mutation.

**This is not a fix for erroneous Box-Muller probabilities or samples in R.**
The upstream algorithm transforms two uniforms into a pair of standard normals,
returns one and caches the other for efficiency. The spare is one double and
is independent of rnorm's mean/SD; the consuming call applies its own parameters.
Any kernel calling norm_rand can consume it. An odd output count in an arbitrary
random distribution need not mean an odd number of internal normal requests.

R's cache is hidden process state, not part of `.Random.seed`. Restoring that
integer vector in R does not restore the spare and can leave the session's
existing cache in effect. This binding deliberately clears the spare on
integer-state import. It does not claim that R's direct assignment does the same.
The added engineering safeguards are per-object isolation and an explicit
complete checkpoint, not altered upstream Box-Muller arithmetic. This cache is
unrelated to the Wilcoxon cache-invalidation defect.

| Operation | Cache/state contract |
| --- | --- |
| state getter or checkpoint getter | Observes without consuming randomness or clearing the spare. |
| Consuming a spare normal | Does not advance uniform state. |
| runif or another uniform-only path | Advances uniform state but does not consume the spare. |
| copy | Copies the spare and integer state; it does not create an independent stream. |
| Complete checkpoint restore | Restores both uniform state and spare. |
| Integer state restore / Random_seed setter | Restores uniform state and normal selection, clears spare. |
| Reseed, normal-kind selection, uniform-kind replacement, object CMRG jump | Clears spare. |

R's zero cache sentinel is retained: an exactly zero spare is treated as empty.
The other built-in normal kinds do not use this spare. See the executable
[cache/restore walkthrough](../USAGE.md#exact-box-muller-checkpoints) for R and
Perl examples, current-parameter application, and exact checkpoint recovery.

For `normal_kind => 'user-supplied'`, provide `normal => sub { ... }`.
The callback takes no arguments and returns a finite numeric standard normal
value (zero and negative values are allowed). rnorm applies mean and SD.
This is independent of `uniform => coderef`, which still requires 0 < u < 1.
Supplying a normal callback with a built-in normal kind is an error. Statistical
normality cannot be validated by checking numeric values; the caller guarantees it.
Callback-backed generators do not support state/checkpoint/copy; manage their
external state yourself. A built-in uniform kind still permits reseeding its
uniform component, but does not reset closure-owned normal callback state.
No callbacks run for zero draws; kernels may bypass draws for degenerate
parameters. Parameters are snapshotted for either callback type. Composite
noncentral rt/rf/rbeta snapshot parameters for the entire public call, including
later internal draws and arithmetic; callback changes to caller-owned vectors
remain visible externally but cannot change those snapshots. Exceptions and
nonfinite/nonnumeric returns are captured and raised after kernel cleanup.
Callbacks must not recursively call Mathlib or reseed/change/restore/jump RNGs.

### User-supplied uniform generator

```perl
use v5.36;
use Math::Rmath;

# Demonstration of the callback interface, not a statistical-quality generator.
my $state = 1;
my $rng = Math::Rmath::RNG->new(
    kind => 'user-supplied',
    seed => 123,
    init => sub ($seed) { $state = $seed },
    uniform => sub {
        $state = (16807 * $state) % 2147483647;
        return $state / 2147483647;
    },
);
say runif(5, rng => $rng);
```

`uniform` is required and must return a finite numeric scalar strictly in
`(0,1)`. `init` is optional and receives the scalar seed. Callback state is
owned by user code: native serialization, state restoration, and automatic
copying are unsupported.

Do not recursively call Mathlib from a uniform callback. Reentrant calls throw
instead of deadlocking. If a callback throws during generation, its state and
the partially written result are not rolled back.

The error is deferred until the current native kernel releases its scratch
allocations. No further user callback is invoked after the pending failure;
the kernel uses a private cleanup-only stream and its result is discarded.
Standalone native fatal/allocation errors are converted to catchable Perl
errors rather than exiting the host interpreter.

### Threads and compatibility

Create vectors and generators inside the thread that uses them. Native objects
skip ithread cloning; child interpreter defaults are reset. Upstream Mathlib
kernels are serialized because of static caches/state.

Seeded compatibility targets R 4.6.2 with the selected built-in normal algorithm and Rejection sample
mode. Match kind, seed/state, parameters, and call order. No claim is made that
independent unseeded sessions or different RNG modes produce identical streams.

## Native interoperability

`$v->as_native()` returns:

| Field | Meaning |
| --- | --- |
| `abi_version` | Currently 1. |
| `dtype` | `double`. |
| `length` | Number of exposed elements. |
| `data_ptr` | Address of the first exposed double, including a view's offset. |
| `validity_ptr` | Address of the corresponding bitmap byte. |
| `validity_bit_offset` | Starting bit within that byte, from 0 through 7. |
| `owner` | Perl reference retaining the vector and allocation. |

Treat pointers as read-only and keep the descriptor/owner alive throughout the
borrow. Do not serialize addresses, resize/free storage, or assume the descriptor
is a snapshot. NA is a cleared validity bit; `isnan(data[i])` alone is not enough.

`Math::Rmath::include_dir()` returns the installation directory containing
`Native.h` for other XS libraries. It is not a default export.
See [NATIVE](NATIVE.md) for the C helper and release protocol.

A PDL adapter is not bundled. Future integration must explicitly preserve
ownership and the validity bitmap, not silently collapse NA and NaN into a
single BAD-value convention.

## Errors and validation

Exceptions stringify to messages and inherit from `X::Rmath`:

| Class | Examples |
| --- | --- |
| `X::Rmath::InvalidArgument` | Unknown/duplicate names, unsupported input type, bad count, incompatible lengths, invalid index, wrong output size/state. |
| `X::Rmath::Domain` | Named distribution parameter rejected by native domain checks. |
| `X::Rmath::Unsupported` | Unsupported RNG jump/state operation or quantile type. |

Perl allocation failures use Perl's native failure handling. User callback
exceptions propagate without forced reclassification.

Invalid observation values can legitimately produce NaN under Mathlib rules;
this differs from rejected named distribution parameters. Boolean flags are
validated separately. Bad quantile probabilities are rejected.

Checked parameter/length/alias/index errors are validated before writes or
random consumption for the relevant operation. There is no transaction across
arbitrary user callbacks.

```perl
use v5.36;
use Math::Rmath;

eval { dnorm(0, sd => -1) };
if (my $error = $@) {
    die "wrong exception class" unless ref($error) && $error->isa('X::Rmath::Domain');
    say "$error";
}
```

### Numerical and callback edge policies

For dunif/punif/qunif/runif, finite valid bounds with overflowing `max-min`
use binding-side scaled arithmetic. This preserves representable densities,
tail/log probabilities, finite quantiles and random support. At bounds
`[-1e308,1e308]`, qunif(.5)=0, punif(0)=.5 and dunif(0)=5e-309.
The direct R 4.6.2 functions overflow this interval; comparisons therefore use
analytical/scaled R references, not its erroneous unscaled results. Ordinary
intervals retain upstream code and random-state consumption. Upper/log tails,
endpoints, out buffers and vectorization follow the normal API.

Coverage is per registered dispatch variant, not just per family name. See the
[function-to-test inventory](COVERAGE.md) and
[verification limits](VERIFICATION.md). Passing tests is not a guarantee over
all doubles, allocations, callbacks, or operating systems.
The documented boundary categories include zero/invalid counts; empty, NA, NaN,
and infinite inputs; exact/invalid recycling; option/domain validation; tail and
quantile endpoints; output lengths/aliasing; shared slices and overlapping
assignment; RNG state/jump/callback restrictions; and the numerical policies below.
Source-archive and vendoring validation belong to maintainer tooling, not the
Mathlib numerical API; see [RELEASING](RELEASING.md) and [VENDORING](VENDORING.md).

See [USAGE edge examples](../USAGE.md#edge-cases-and-intentional-r-differences)
for executable assertions. In particular:

* `log1mexp(x)` is `log(1-exp(-x))`, with nonnegative real domain. It returns
  `-Inf` at zero, zero at positive infinity, and NaN for negative observations.
* `psigamma` rejects `deriv` outside finite integral `[0, INT_MAX]` before
  native narrowing; Mathlib's computational order limit remains 100.
* Wilcoxon cache invalidation occurs whenever dimensions change, including
  per-element changes. We do not reproduce R 4.6.2's mixed-size vector bug.
* Sum/mean and even median midpoints use an integer superaccumulator, including
  cancellation of otherwise overflowing partial sums. Mean division precedes
  rounding. Sample variance/SD use scaled double-precision moments; SD takes its
  square root before final rescaling. These reductions do not require wider
  long double. Genuine final overflow/underflow still returns Inf/zero.
  Large-offset variance retains the documented analytical policy.
* Custom-uniform random kernels copy validated parameter vectors before
  invoking callbacks. Callback side effects are not rolled back; built-in RNG
  kernels use the ordinary native input path.

## Building and testing

From the project root:

```sh
cd perl/Math-Rmath
perl Makefile.PL
make -j4
make test
perl -Mblib examples/EXAMPLES.pl
```

R is not a module build/runtime dependency. Set `RMATH_RSCRIPT` to enable
reference comparisons; otherwise those comparisons are explicitly skipped.
From the project root, with the reference runtime built in this workspace:

```sh
RMATH_RSCRIPT="$PWD/generated-artifacts/R-4.6.2/bin/Rscript" \
  make -C perl/Math-Rmath test
```

The reference suite reports the actual runtime version. Use R 4.6.2 for the
pinned comparison; do not treat a successful comparison against another R
version as verification of this release. Most numerical reference cases use
`5e-12 * (1 + abs(R_value))`; strict tail/scaled cases use a relative tolerance
plus a smallest-subnormal allowance. This is not a universal bit-identical
floating-point guarantee. Test counts change as coverage grows; run the suite
rather than relying on a historical count.

Retained local evidence, when available:

* `generated-artifacts/r-4.6.2-runtime-identity.log`
* `generated-artifacts/rmath-vs-r-4.6.2-tests.log`

Build/test artifacts and the reference interpreter are not shipped as required
parts of the Perl distribution.

## Compatibility boundaries

* The original pseudocode has been converted to valid Perl: `=`, `->`, `=>`,
  quoted slice ranges, and explicit conversions.
* Numerical results stay vectors in list context; there is no implicit list
  compatibility shortcut.
* All indexing, including `order` and `argsort`, is zero-based, unlike R's `order`.
* Sorting drops missing values by default as requested; it is never a Perl
  built-in sort call.
* Only quantile type 7 and Rejection sample mode are supported. Callback RNG
  state is not automatically serializable; integer Box-Muller state omits its cache.
* Counts are caller-selected but bounded by checked integer/address limits and
  available memory; results are contiguous, not streaming or unbounded.
* The public boundary is double-only. PDL, matrices, dataframes, and writable
  external-buffer adoption are not implemented here.
* Native payloads are not round-tripped through Perl, but imports, exports,
  gathers, concatenation, sorting, and some composite functions require
  allocations/copies as described in [DESIGN](DESIGN.md).
