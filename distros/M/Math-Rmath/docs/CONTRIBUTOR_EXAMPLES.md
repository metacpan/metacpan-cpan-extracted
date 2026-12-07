# Worked examples for numerical contributors

**Author:** Dr Suman Khanal

Read [CONTRIBUTION](../CONTRIBUTION.md) for the architecture and complete release
workflow, [API](API.md) for contracts, and [NUMERICAL_PRECISION](NUMERICAL_PRECISION.md)
for precision limits. This guide explains the implemented multinomial correction
and the accompanying remainder/log-sum regression work. It is not a claim that
all possible numerical issues or all platform builds have been verified.

## 1. Reproduce the public behavior first

From the distribution root, after configuring and building:

```sh
perl -Mblib examples/NUMERICAL_CONTRIBUTIONS.pl
```

This self-checking example covers huge multinomial weights, seeded values and
state, zero categories, invalid weights, remainder boundaries, stable log sums,
NA removal, exact cancellation and huge/tiny SD. The normal suite also executes
it through t/07-contributor-examples.t. It uses only existing core test tools and
the built module; it does not require R or modify the distribution version.

### Multinomial example

```perl
use v5.36;
use Math::Rmath;

my $rng = Math::Rmath::RNG->new(seed => 987);
my $counts = rmultinom(3, size => 10, prob => [1e308,1e308], rng => $rng);
say $counts;  # Six numbers: three consecutive two-category samples.
# Every pair sums to ten. Exact counts depend on the chosen RNG and seed.
```

Nonnegative weights need not already sum to one. Each input must be finite;
the vector must be nonempty and contain a positive value. Negative, NA, NaN,
infinite or all-zero weights are not made valid by normalization.

## 2. Fix the narrowest responsible layer

The failure was in binding-side probability preparation: a sum of individually
finite weights could overflow when long double had only double's range.
The sampling kernel itself did not need replacement.

* Rmath.xs validates the public input and output constraints.
* include/multinomial.h owns the private normalization helper.
* Ordinary finite totals keep their previous accumulation order and division.
  Changing their rounding unnecessarily can change seeded multinomial draws.
* Only an overflowing total takes the fallback: divide by the largest weight,
  sum the ratios, then divide each ratio by that scaled total.
* Ratios are at most one and category count is at most INT_MAX, so this
  scaled total cannot overflow even with double-only exponent range.
* The normalized scratch buffer still stores doubles. Tiny relative
  probabilities may underflow; arbitrary-precision or universal bit-identical
  extreme-weight results are not promised.
* Vendored R sources, RNG algorithms and public signatures are unchanged.

Private helpers read values through mv_value rather than assuming a vector's
logical first element is the allocation's first element. Preserve that
ownership/view contract and existing callback, output-buffer and cleanup guards.
For native header additions, update Makefile.PL dependencies and MANIFEST,
not generated Makefiles or Rmath.c.

## 3. Exercise the fallback without breaking the host ABI

On a host with wide long double, huge double weights might never overflow its
accumulator. An ordinary run would therefore miss the fallback entirely.
maint/multinomial-probe.c includes the **production helper**, with a private
test switch selecting double for just its accumulator.

After Makefile.PL has created build/, these are GNU-style examples:

```sh
cc -std=c11 -O2 -Iinclude maint/multinomial-probe.c -lm -o build/multinomial-native
./build/multinomial-native
cc -std=c11 -O2 -DMV_TEST_DOUBLE_TOTAL -Iinclude maint/multinomial-probe.c \
    -lm -o build/multinomial-double-total
./build/multinomial-double-total
```

t/30-distributions.t builds both variants using Perl's configured C toolchain,
which is preferable to hardcoding cc on Windows. It also exercises actual
module calls, validation, output/state behavior and callback cleanup.
The private test switch is not a public user option.
Do not globally force a different long-double ABI on Perl or system libm.
The separate reduction probe has its own narrowly bounded emulation contract;
it is not a full-module narrow-long-double test.

## 4. Choose the right numerical oracle

| Behavior | Oracle and regression coverage |
| --- | --- |
| Ordinary multinomial draws and final states | Exact pinned-R comparisons in t/60-r-reference.t |
| Equal huge weights and zero-weight categories | Known normalized probabilities, sample totals and seeded/state checks |
| Overflow normalization on a wide host | Both production-helper accumulator variants in t/30-distributions.t |
| Binary quotient-boundary remainders | Exact analytical results in t/97-boundary-review.t |
| Decimal boundaries such as 1 modulo 0.1 | Divisor sign/range and a tightly bounded distance to either endpoint; optional bounded R comparison |
| Finite log-space sums | Maximum-shifted analytical identities and scale-aware double error bounds |
| Empty, NA, NaN and infinite log sums | Exact semantic identities and precedence checks |
| Huge/tiny variance and SD | Analytical/scaled references and t/99-portable-reductions.t |

The remainder/log-sum work adds regressions and native format diagnostics;
it does **not** replace these algorithms with new arithmetic.
Do not broaden endpoint tolerance to unrelated remainder inputs, use a large
absolute tolerance that hides tiny answers, or describe bounded agreement as
universal bitwise equality.

```perl
use v5.36;
use Math::Rmath;
say mv(-5.5,5.5) % 2;                # MathVector(0.5, 1.5)
say mv(1000,1000)->logspace_sum;      # approximately 1000 + log(2)
say mv(NA,NaN,1000)->logspace_sum(na_rm => true); # MathVector(1000)
```

## 5. Report the actual native floating-point format

```sh
perl maint/fp-format.pl
```

It compiles a small program with the selected native Perl toolchain and reports
double/long-double sizes, mantissa digits, exponent ranges and FLT_EVAL_METHOD.
The Linux/macOS/Windows workflow runs it before the native suite. The canonical
workflow is maint/templates/github-actions.yml; regenerate both workflow copies
with maint/update-docs.pl and commit the generated outputs.

Native diagnostics describe the machine that actually ran them, not every
machine bearing the same operating-system name. A configured GitHub matrix is
not a successful hosted run. Comparing only the size of a type is not enough:
check precision and exponent range too.

## 6. Finish a contribution and prepare the exact archive

1. Add a minimal failing test before the correction and document its oracle.
2. Preserve normal behavior; distinguish a runtime fix from extra coverage.
3. Cover invalid input, RNG state, ownership/callback paths and edge arithmetic.
4. Update API, DESIGN, USAGE, the precision guide, this worked example when
   applicable, Changes and MANIFEST. Keep original review results historical.
5. Regenerate/check documentation, run the targeted tests and self-checking
   example, then use the matching R runtime for the complete archive check:

```sh
perl maint/update-docs.pl
perl maint/update-docs.pl --check
perl Makefile.PL
# POSIX environment-variable syntax; set appropriately on Windows:
RMATH_RSCRIPT=/absolute/path/to/R-4.6.2/bin/Rscript perl maint/ci.pl --dist
```

The archive check extracts and builds the actual source tarball, runs its tests
and main examples, validates metadata and installs into an isolated prefix.
It is not an automatic release tag, remote push or CPAN upload.
Only merged, archived and verified changes belong in an archive's claims;
separate queued or in-progress work must be merged and verified before inclusion.
If a version has already been published, prepare a higher decimal version
before another CPAN upload. See RELEASING for the complete publication gates.
