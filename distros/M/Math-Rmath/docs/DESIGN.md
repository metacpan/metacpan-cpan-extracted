# Math::Rmath — Design

**Author:** Dr Suman Khanal

<!-- BEGIN RMATH:release -->
**Scope:** Perl distribution 0.80, standalone Mathlib from R 4.6.2.
<!-- END RMATH:release -->

This document turns the requested [design](DESIGN.original.md) and
[examples](EXAMPLES.original.pl) into an implementation-oriented specification.
It incorporates the subsequent requirements to use R 4.6.2 and explicit vector
sorting APIs. The original input documents remain unchanged for reference.

The [API reference](API.md) describes how to use the library.
[Native interoperability](NATIVE.md) describes the public borrowing interface.

## 1. Purpose and requirements

Math::Rmath provides R's distribution functions, special functions, and numeric
utilities to Perl 5.36 or later. Its shared numeric representation is
`MathVector`: an owned or shared, contiguous buffer of C doubles with a separate
validity bitmap.

The design priorities are:

1. Keep numerical payloads in native storage across operations.
2. Run elementwise numerical work in C, not a Perl loop.
3. Preserve the distinction between missing NA and ordinary numeric NaN.
4. Use R function and parameter names, replacing dots with underscores.
5. Reproduce seeded R random streams using R's kernels and initialization.
6. Support explicit ownership, safe mutation, chaining, and native borrowing.
7. Keep vector storage reusable by future matrix and dataframe libraries.

Production suitability is a quality goal, not a claim of independent audit or
certification. Supported-platform and numerical coverage must remain explicit.

### Requirement decisions

| Requested behavior | Design decision |
| --- | --- |
| Scalar and vector inputs | Normalize scalars and array references to MathVector; borrow existing MathVectors. |
| Numerical output is always a vector | Return MathVector even for a single result and in Perl list context. |
| Zero-copy chaining | Never round-trip native values through Perl arrays; use `inplace` or `out` when output-buffer reuse is required. |
| Missing values | NA is an invalid bitmap entry; NaN is a valid IEEE NaN. |
| Slicing and indexing | Zero-based indices, negative indices, quoted inclusive ranges. |
| Combining vectors | Allocate one resulting contiguous vector; concatenation is not a zero-copy view. |
| Efficient statistics | Native scans, integer superaccumulation, scaled shifted Welford variance, quickselect median, native sorting for quantiles. |
| R-compatible RNG | R's seed scrambling, built-in uniform kernels, default Inversion normals, and CMRG jumps. |
| Sorting | Only `$v->sort(...)` and `Math::Rmath::sort(...)`; no Perl built-in sort or ambiguous sort export. |
| PDL reuse | Supply an owning native borrowing interface; an actual PDL adapter remains future work. |

## 2. Upstream source and build

### 2.1 Pinned release

The source of truth is the official release archive requested by the user:

```text
https://cloud.r-project.org/src/base/R-4/R-4.6.2.tar.gz
R version:       4.6.2
SVN revision:    90784
Release date:    2026-10-29
Archive SHA256:  c297040f6392b1dac6e5c0eb398422cfdaedf540ae2205edb9ad0d10cb10ee00
```

This supersedes the original proposal to depend on a Git mirror release tag.
The checked-in subset includes the Mathlib sources, required public headers,
R's RNG source, CMRG jump source, the original Knuth initializer, and upstream
version/revision metadata. Original notices and `COPYING` are retained.
See [provenance](../vendor/PROVENANCE.md).

### 2.2 Build contract

An ordinary module build needs Perl 5.36+, its matching development headers and
core ExtUtils modules, GNU make, GCC with C11 support, and the system math
library. It does not need R, an installed libRmath, Fortran, CPAN packages, or
network access. Building a separate R interpreter for reference testing has
additional requirements; those are not module runtime dependencies.

`Makefile.PL` invokes the configuration generator, which:

1. Reads upstream `VERSION` rather than hard-coding a different header version.
2. Creates standalone `Rmath.h` and configuration headers.
3. Uses upstream's standalone source manifest to select compilation units.
4. Extracts computational RNG kernels and jump matrices, replacing interpreter
   glue with the module's ownership and callback interfaces.
5. Generates C dispatch from the Perl API registry.

Upstream standalone `sunif.c` is deliberately excluded: its default generator
is not R's default Mersenne-Twister generator.

### XS header initialization

The XS entry point initializes EXTERN.h, perl.h and XSUB.h before Rmath.h or
any system header. The private vector header follows the same rule. Perl's
config.h may enable libc features needed for its configured types; defining
them after math.h has already initialized libc feature selection is too late
under strict C11. Do not rely on threaded Perl's incidental compiler flags:
the packaging job intentionally uses non-threaded Perl as additional coverage.
The regression compiles real generated XS with incidental feature flags
cancelled, without changing or loading an alternative Perl ABI.

### 2.3 System math symbol semantics

The public `tanpi` entry maps explicitly to upstream `Rtanpi`. A system libm
may export the same C name `tanpi` but use infinity at half-integer poles,
whereas R deliberately returns NaN. On ELF platforms an earlier-loaded system
symbol can preempt a definition in the XS shared object. Calling `Rtanpi`
avoids both this symbol conflict and dependence on the system function's
contract without changing the unmodified vendor source or private operation
ordering.

The regression checks pole/quarter/integer/NA cases on every OS, compares a
boundary vector with an installed R when enabled, and on Linux preloads an
incompatible `tanpi` into an isolated child. A constructor marker proves that
the test library actually loaded; the child must still return R's results.
This test changes no numerical precision or host ABI.

## 3. Architecture

```text
Perl caller
  |
  +-- Math::Rmath / compatibility namespace Rmath
  |     named arguments, defaults, R parameterization, RNG resolution
  |
  +-- MathVector / Math::Rmath::RNG
        chaining, explicit conversions, vector and generator controls
                  |
                  v
             XS boundary
        validation, ownership, native pointers
                  |
        +---------+------------------+
        |                            |
  Native vector algorithms     Standalone R Mathlib
  scans, gathers, masks,       distributions and special functions
  ordering, reductions                |
                               Owned RNG context
                               R kernels and CMRG jumps
```

Responsibilities are separated as follows:

| Area | Responsibility |
| --- | --- |
| `lib/Math/Rmath.pm` | Public functions, named arguments, coercion, aliases, composite random distributions. |
| `lib/Math/Rmath/Registry.pm` | Function families, C entry points, parameter names and defaults. |
| `lib/MathVector.pm` | Perl vector methods, overloads, callback adapters. |
| `lib/Math/Rmath/RNG.pm` | Generator construction, state and capability API. |
| `Rmath.xs` | Bulk execution and Perl/native entry points. |
| `include/vector.h` | Private storage, validity, lifetime, and checked indexing. |
| `include/engine.h` | Native arithmetic, reductions, quickselect, quantiles, ordering. |
| `include/reductions.h` | Range-safe binary64 sum/mean, even-midpoint and scaled-moment helpers; no wider floating-point type required. |
| `include/multinomial.h` | Private weight normalization: retain ordinary finite totals; max-scale only overflowing totals, without changing the sampling kernel. |
| `include/rng.h` | Owned RNG state, synchronization, callbacks, seed validation, jumps. |
| `include/Native.h` | Public, read-only native borrowing helper. |
| `vendor/R/` | Pinned, unmodified upstream source subset. |

Private underscore-prefixed entry points and private storage structs are not
extension APIs. Other libraries must use the public native interface.

## 4. Numeric representation and lifetime

### 4.1 Allocation and view

A buffer owns a double allocation and a validity allocation. A vector refers
to that buffer with an offset, a length, and an inplace flag.

```text
MathVector                         Shared buffer
  buffer ----------------------->   reference count
  offset                            capacity
  length                            double data[capacity]
  inplace                           validity bitmap
```

The numeric storage cost is approximately `8*n` bytes plus `ceil(n/8)` bitmap
bytes, metadata, and small allocation overhead. Logical masks use the same
double representation for 0/1 values plus validity; they are not a separate
bit-packed Boolean vector type.

Native pointers are attached through module-owned Perl magic. Destruction
releases a vector's reference and frees the allocation after its last owner
or shared view is released.

### 4.2 Import and export

Existing vectors are borrowed without copying their numeric payload during
ordinary function argument normalization. Scalars and Perl array references
must be converted into native storage. Concatenating mixed inputs may also use
temporary native parts before constructing the final contiguous allocation.

Conversions back to Perl occur only through explicit boundary APIs such as
`to_arrayref`, `to_list`, `to_scalar`, or `at`. There is no implicit full-list
conversion and no array-dereference overload.

### 4.3 Shared views and mutation

Forward unit-step range slices share storage and retain its owner. Arbitrary
gathers, reversed slices, and stepped slices produce independent contiguous
allocations.

`set` is explicitly mutating. Setting through a shared view changes its parent.
Overlapping assignment snapshots the necessary right-hand-side/index data so
earlier writes do not corrupt later reads.

Inplace math and `out` reject allocations with outstanding shared slice views.
This is an error rather than a silent copy-on-write fallback. Ordinary Perl
aliases to one vector are not independent snapshots: they observe mutations.

A native borrowing descriptor extends lifetime, not snapshot isolation. A
consumer of that descriptor must coordinate with any code mutating its owner.

## 5. Evaluation, recycling, and zero-copy semantics

Vector `+`, `-`, and `*` are elementwise native operations, with scalar
broadcasting and exact recycling. They allocate a new result rather than
mutating either operand, including when a vector's registered-transform
`inplace` flag is enabled. Multiplication does not implement dot or matrix
products. Empty operands yield empty output; incompatible nonempty lengths
raise an error. NA/NaN and exceptional IEEE results follow the documented
operator policies rather than an assumption of finite output.

An ordinary mathematical call proceeds through argument selection, validation,
normalization, output selection, and one bulk native evaluation loop. Per-element
parameter values are read using modulo indexing over compatible input lengths.
There is no per-element Perl call in the ordinary math loop.

Validation and parameter adaptation may themselves invoke native helpers.
Therefore “zero-copy” describes payload ownership and movement, not a guarantee
that every public call enters XS exactly once.

For non-random elementwise functions, output length is the longest input length;
an empty input makes the result empty. Each nonempty input length must divide
the output length. Generators use the explicit observation count instead.
Fractional recycling is rejected rather than warned about.

Zero outputs do not bypass cross-parameter validation: nonempty parameter
vectors are checked on their own exact-recycling grid when observations or
draw count are empty. Empty parameter vectors have no pairs to cross-check.
Sequence direction is compared by endpoint/step signs directly, never by a
product that can underflow to zero. Text concatenation has an explicit overload
so ordinary interpolation remains supported without enabling fallback Boolean
or numeric operators.

### Allocation policy

| Operation | Payload handling |
| --- | --- |
| Default native transform | Borrow inputs; allocate and fill a new output. |
| Transform after `inplace` | Overwrite the original allocation; preserve object identity. |
| `out => $buffer` | Write to an existing, correctly sized allocation. |
| Contiguous forward range | Share allocation and bitmap with an offset. |
| Gather, filter, concatenate, explicit copy | Allocate new contiguous output. |
| Median/quantiles/order | Use native scratch; do not materialize Perl arrays. |
| Perl conversion/callback | Explicitly create/pass Perl scalars. |
| Custom-uniform random kernel | Snapshot validated parameter vectors before callbacks can mutate them. |

```perl
use v5.36;
use Math::Rmath;

# No native-to-Perl array conversion, but each transform allocates its output.
my $p = rnorm(100_000)->dnorm(log => true)->pnorm;

# The transforms reuse the sample's allocation.
my $q = rnorm(100_000)->inplace->dnorm(log => true)->pnorm;

# Caller-controlled destination.
my $out = MathVector->zeros(100_000);
pnorm($p, out => $out);
```

The inplace flag is sticky on the vector object. It affects registered
elementwise math transforms, not every method or overloaded expression.
Arithmetic operators, filters, sorting, and reductions still return new vectors.
The implementation does not fuse a chain into one mathematical pass.

Composite noncentral `rt`, `rf`, and `rbeta` use documented batch formulas with
native intermediate vectors; exact R elementwise random consumption is not a
general guarantee. Their `out` form makes a final native-to-native
copy. Callback filters and custom uniform generators necessarily invoke Perl
per selected operation or draw.

## 6. Missing and exceptional values

| Element | Validity | Numeric payload |
| --- | --- | --- |
| Finite value / infinity | 1 | Corresponding double |
| NaN | 1 | IEEE NaN |
| NA | 0 | Not semantically meaningful |

`undef` and `NA` import as NA. `NaN` imports as a valid numeric NaN. Both are
reported by `is_na`; only valid NaN is reported by `is_nan`.

Ordinary math propagates NA ahead of NaN. Arithmetic preserves these categories
while retaining R's power identities such as `NA ** 0 == 1`. Comparisons involving
NA or NaN produce an unknown logical entry. Elementwise logical operations
implement three-valued decisions, including `NA & 0 == 0` and `NA | 1 == 1`.

`where` emits NA for unknown conditions. A callback `select` instead applies
the callback's scalar decision and retains any selected original value.

Summaries propagate NA/NaN unless `na_rm => true` removes both. Ordinary IEEE
results such as `Inf - Inf` remain NaN. Parameter-validation errors are distinct
from valid computations that produce exceptional numeric results.

## 7. Native algorithms

Uniform kernels normally delegate directly to upstream Mathlib. When two finite
ordered bounds have an overflowing difference, a separate binding adapter uses
half-width scaling for density/CDF and convex endpoint weights for quantiles
and random draws. Log probabilities retain stable complementary weights.
This fixes a reproduced R 4.6.2 numerical defect without changing vendor files
or the number of uniform draws. No extended long-double range is needed.

* **Sum/mean:** signed fixed-limb integer superaccumulation in units of the
  smallest binary64 subnormal. Positive/negative magnitudes cancel exactly;
  integer division precedes final nearest/ties-even rounding for means.
  Extra limbs cover the largest size_t-count sum. No heap allocation, int128
  extension or wider floating-point range is required.
* **Variance/sd:** power-of-two scaling before origin-shifted Welford accumulation,
  with the sample denominator `n-1`. Normalized moments use double, preserving
  small differences at large offsets. SD is square-rooted before final exponent
  rescaling; variance is rescaled separately.
  These are binding-side vector reductions, not standalone Rmath routines.
  They do not extend the double storage or Rmath ABI. For the derivation,
  superseded long-double fixes, remaining long-double paths and accuracy
  limits, see [Numerical precision](NUMERICAL_PRECISION.md).
* **Median:** median-of-three, three-way quickselect over private scratch;
  expected linear work, not a guaranteed worst-case linear algorithm.
  Even midpoints use the integer accumulator and divide before rounding.
* **Quantiles:** one native sort followed by R type-7 interpolation.
* **IQR:** difference of the 0.75 and 0.25 type-7 quantiles.
* **Log-space sum:** maximum-shifted long-double exponential accumulation.
  Bounded analytical/R regressions cover extreme finite inputs and missing/
  infinite semantics; this is not an exact or universally correctly-rounded
  algorithm. Native floating-point format diagnostics run in each CI job.
  See [contributor examples](CONTRIBUTOR_EXAMPLES.md) for the distinction
  between the multinomial runtime fix and remainder/log-sum test additions.
* **Sorting/ordering:** native C `qsort` over value/index/missing-class records.
  Original indices break ties so the exposed order is stable. Numeric order,
  missing placement, and descending direction are handled separately.
* **Filtering:** native mask scans and a compact output allocation. Coderef
  filtering is an explicit slower interoperability path.

Perl array import fetches magical elements before testing definedness and
retains owners during callbacks. Native container snapshots are shallow:
they stabilize references and initial lengths without copying numerical
payloads. Generated dispatch arity/mode metadata prevents private malformed
calls reading missing arguments. See [XS boundary remediation](XS_BOUNDARY_REMEDIATION.md).

Sorting's ascending retained order is `-Inf < finite < Inf < NA < NaN`.
`argsort` and `order` both return zero-based positions like native Perl;
`sort` returns sorted values, not indices. Perl's built-in sort is not
part of these algorithms.

## 8. Random-number design

### 8.1 Owned contexts

Each RNG object owns a kind and its full state. Explicit objects are independent.
Resolution is:

1. Non-undefined `rng => $generator`.
2. Dynamically scoped `$Math::Rmath::RNG`.
3. Lazily initialized default for the interpreter.

`Math::Rmath::RNG` is the only RNG class and scoped RNG namespace.

Mersenne-Twister is the default uniform kind. All seven requested built-in kinds
are supported, as are explicit user-supplied uniform callbacks. Historical
generators exist for reproducibility, not as recommendations for new work.

### 8.2 R compatibility

Uniform transitions come from R's source. Scalar seeds use R's initialization
and scrambling. Inversion remains the default normal algorithm. The other
built-in choices are Box-Muller, Ahrens-Dieter, Kinderman-Ramage, and
Buggy Kinderman-Ramage (legacy reproduction only). Each object owns its normal
selection and Box-Muller cache; alternating objects cannot share cached values.
The unmodified upstream snorm.c is included in the owning translation unit,
not separately linked, so its private cache can be switched under the same lock
as the uniform state. This avoids editing vendor files or duplicating algorithms.

Serialized states use signed 32-bit `.Random.seed` words with header
`10000 + 100 * normal_id + uniform_id`, where normal IDs are 0=Buggy
Kinderman-Ramage, 1=Ahrens-Dieter, 2=Box-Muller, 4=Inversion, 5=Kinderman-Ramage.
Rejection remains fixed; Rounding headers and user-normal headers are rejected.
The default header remains `10400 + uniform_id`, preserving existing streams.

As in R, the integer array cannot encode Box-Muller's spare normal. This binding
clears that cache on integer-state restoration. For exact continuation, the
versioned `checkpoint` hash includes both integer state and cached normal;
`copy` uses that complete checkpoint. Reseeding, normal selection, and CMRG
jumps clear cached normals. A normal-only switch preserves uniform state.
An unseeded default is not expected to match an independently started R session.

#### Box-Muller cache rationale and R distinction

Box-Muller computes two standard normal variates from two uniforms. Returning
one and retaining its partner avoids repeating the transformation for the next
normal request. The retained value is one standard-normal double, not an input
parameter cache or unbounded sample history. The consuming kernel applies its
current distribution parameters. Internal normal requests from different
distribution families can consume the same object's spare.

This is correct upstream behavior, not a newly discovered R numerical defect.
Unlike R's ordinary shared-generator interface, this binding exposes independent
RNG objects; therefore the upstream process-local spare must be loaded/saved
alongside the selected object's uniform state under the existing lock.
The safeguard prevents cross-object sequence contamination without altering
the vendored algorithm. It is separate from the Wilcoxon stale-cache correction.

R 4.6.2 does not serialize this spare in `.Random.seed`. Directly assigning an
integer seed vector can leave whatever hidden spare remains in the R session;
it does not restore the earlier spare. The binding chooses deterministic cache
clearing on integer import, and a separate complete-checkpoint contract for
exact continuation. Reading state is nonmutating. Consuming a cached normal
does not advance uniform state; uniform-only calls can advance that state
while retaining the spare. copy preserves both parts but does not allocate a
statistically independent stream. Reseeding resets both stream and spare.

The upstream zero-as-empty sentinel is preserved, including the exceptional
case of an exactly zero computed spare not being reused. "Odd draws" refers to
actual internal normal requests, not arbitrary distribution output lengths.
No extra Box-Muller state is required for Inversion or the other built-in
normal methods. [USAGE](../USAGE.md#exact-box-muller-checkpoints) gives the
verified R reproducer and runnable Perl checkpoint tests; [API](API.md#normal-generation-choices-and-checkpoints)
defines the reset, copy, restore, and callback boundaries.

User-supplied normals are explicit: `normal_kind => 'user-supplied'` with
`normal => coderef`. They can use a built-in or custom uniform generator;
the callback supplies standard normal values, not uniforms. Statistical quality
and callback-owned state remain the caller's responsibility. Callback generators
cannot automatically serialize, checkpoint, or copy their complete state.
The public namespace remains Math::Rmath::RNG.

CMRG stream and substream jumps use R's matrix constants and modular arithmetic:
`2^127` and `2^76` respectively. Functional jump helpers copy state; object jump
methods mutate and return the generator. Unsupported generators throw a typed
exception instead of pretending to jump.

### 8.3 Synchronization and callbacks

Upstream kernels and caches use process-wide static state. Bulk Mathlib calls
are serialized by a native lock. An RNG call loads its owned context before
execution and saves it on exit. Scope cleanup releases the lock even if a
callback fails. Uniform/normal callback exceptions and invalid returns are captured;
the current kernel finishes using a private cleanup-only stream, then the
original error is raised before that result is published. This permits upstream
kernels to free temporary allocations rather than jumping past their cleanup.

For composite noncentral rt/rf/rbeta, callback-backed parameters are snapshotted
before the first internal draw, not separately after callbacks may already have
modified later parameters. The same snapshots feed later arithmetic. Built-in
generators do not require this defensive copy.
No further user callback is invoked after a pending failure.

Custom uniform callbacks must return a finite number strictly inside `(0,1)`.
Their state belongs to the callback implementation; automatic full-state
serialization and cloning are unsupported. Reentrant Mathlib calls from a
uniform callback are rejected rather than deadlocking.

Native vector/RNG objects must not be transferred between Perl ithreads.
Objects skip cloning, and child interpreters reset default RNG references.
Each thread creates its own objects; native Mathlib calls remain serialized.

## 9. Errors and validation

The Perl layer rejects unsupported types, unknown or duplicate argument names,
missing required arguments, invalid counts, and incompatible lengths. Native
checks cover parameter domains, indices, allocation-size arithmetic, and output
aliasing. Error categories are described in [API](API.md#errors-and-validation).

Checked input errors are handled before output mutation or random-state
consumption. This is not a transaction across arbitrary user code: a uniform
callback that fails partway through can leave advanced callback state and a
partially filled output. Perl allocation failures use Perl's native handling.
A forced-include integration shim replaces standalone Mathlib's process-exiting
error path with a catchable Perl error without editing vendored source.
Integer-backed rank kernels reject unsafe argument sums/products before dispatch.

“Any number of samples” means a caller-selected count within integer,
address-space, and available-memory limits. This implementation materializes
contiguous results; it does not promise unbounded allocation or streaming.

## 10. Native interoperability and future scope

`as_native` returns ABI-versioned pointers, length, bitmap bit offset, and an
owning Perl reference. The installed `Native.h` helper allows another XS library
to borrow this representation without a payload copy. It is a read-only borrowing
contract, not a public writable struct or serialized pointer format.

Future matrix/dataframe libraries can retain that owner and interpret the same
double/validity storage. A PDL bridge additionally needs an explicit ownership
and missing-value policy: PDL BAD values alone cannot preserve both NA and NaN.
No PDL adapter, arbitrary external-buffer adoption, matrix type, or dataframe
type is claimed in the current implementation.

Other limits include double-only storage, type-7 quantiles only, serialized
Mathlib execution, Rejection-only sampling mode, and no cross-platform
certification beyond the exercised Linux/GCC environment.

## 11. Verification

### Edge-case coverage contract

The [coverage inventory](COVERAGE.md) maps every public numerical function,
dispatch variant, vector method, and RNG method to regression tests.
The [API boundary policies](API.md#numerical-and-callback-edge-policies) define
the expected behavior; [USAGE](../USAGE.md#edge-cases-and-intentional-r-differences)
provides executable examples.

The suite covers count/domain/option errors, empty inputs and exact recycling,
NA versus NaN, infinities and probability endpoints, output reuse and aliases,
slice lifetimes and overlapping writes, RNG replay/state/jumps/callbacks,
Wilcoxon cache changes and rank limits, derivative narrowing, large-offset
variance and extreme SD. Release-tool tests separately cover archive entry
types/paths and checksum-pinned vendor staging.

These are known boundary classes, not exhaustive proof of numerical correctness.
Independent analytical fixtures and corrected R references supplement shared
contract checks. Allocation failures, every floating-point input, arbitrary
callbacks, and unexercised platforms remain outside that claim.

The normal-algorithm expansion was tested against a separately
built **R 4.6.2 runtime**, including distributions, special functions, all seven
built-in uniform RNGs crossed with all five built-in normal algorithms, state
operations, kind changes, dependent normal-based kernels, and CMRG jumps.
See [VERIFICATION](VERIFICATION.md) for the verification baseline and limits.

Reference floating-point checks use:

```text
abs(perl_value - R_value) <= 5e-12 * (1 + abs(R_value))
```

This is tested numerical compatibility, not a universal bit-for-bit guarantee
across all functions, inputs, compilers, and platforms. Native-buffer identity,
missing-value distinction, mutation rules, and thread isolation have separate
tests. See [API testing instructions](API.md#building-and-testing).

Variance is an additional vector algorithm, not a standalone Mathlib kernel.
Origin shifting improves mathematical accuracy but can differ from R's
rounded-double-centered variance at very large offsets. For the exactly
representable sample `[1e16, 1e16+2, 1e16+2]`, this implementation returns `4/3`;
the tested R 4.6.2 `var` returns `2`. This difference is deliberate and is checked
against the analytical sample variance rather than silently advertised as R
equality.

Sum/mean, sample variance/SD and even medians do not depend on long-double
precision or exponent range. Genuine unrepresentable results still become
Inf or zero: e.g. variance can overflow while SD remains finite. The standalone
maint/reduction-probe.c also passes when GCC explicitly gives long double the
same precision/range as double; this is range emulation, not actual macOS or
Windows execution. Ordinary platform CI remains necessary.
Wilcoxon parameter changes invalidate the upstream cache even
between vector elements, rather than reproducing R 4.6.2's mixed-size cache bug.

When refreshing upstream sources, verify the archive fingerprint, replace the
complete selected source subset, remove obsolete files, review extraction and
dispatch assumptions, rebuild, and compare against the matching R interpreter.
See [COVERAGE](COVERAGE.md), [VENDORING](VENDORING.md), and
[RELEASING](RELEASING.md) for the executable coverage and maintenance procedures.
