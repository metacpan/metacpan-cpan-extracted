# Perl/XS adversarial review and remediation

**Author:** Dr Suman Khanal  
**Review date:** 2026-12-04  
**Product:** Math::Rmath 0.01, vendored R 4.6.2  
**Verified environment:** Linux x86_64, threaded Perl 5.40.0, GCC 12.4.0

**Subsequent correction:** the narrow-long-double reduction risk identified in
this historical report has since been addressed. Current sum/mean and even
medians use integer superaccumulation; variance/SD use scaled double moments.
See DESIGN/API/USAGE and t/99-portable-reductions.t. The counts and remaining-risk
list below describe the earlier review snapshot, not the subsequent correction.
See [Numerical precision](NUMERICAL_PRECISION.md) for the current distinction
between double storage/API, binding-side reductions, upstream LDOUBLE internals
and other paths that still use long double.

## Executive summary

Six defects were reproduced and corrected: five Medium, one Low. No Critical
or High defect was confirmed in this review. Passing baseline tests did not
prevent finding silent numerical and callback-contract failures.

The ordinary suite passed 1,830 top-level checks/subtests in 19 files, including
the separately built R 4.6.2 reference. The 124-assertion walkthrough passed.
The actual source archive was independently extracted, built, tested and
installed in a temporary prefix; an external interpreter loaded that install.
The instrumented suite passed 1,363 top-level checks/subtests in 19 files.
GCC's native analyzer reported no diagnostics on the binding translation unit.

These are bounded observations, not an exhaustive proof, production
certification, or verification of macOS, Windows or 32-bit Perl.

## Architecture and scope

The requested product is a Perl/XS binding to a C library, not C++. There are
no C++ exceptions, destructors, smart pointers or C++ ownership transfers in
the binding. C++ exception-handling requirements therefore do not apply here.

The public Perl layer selects registry variants, validates arguments, normalizes
vectors and handles composite noncentral random formulas. XS marshals these
objects to owned native double buffers and validity bitmaps. Reference-counted
buffers support shared contiguous slices; gathers allocate. Native Mathlib
evaluation and RNG-context swaps execute under a process-wide lock. Perl scope
cleanup releases that lock on exceptional exits.

The seven uniform generators and five built-in normal generators retain their
upstream kernels. Inversion remains the default, Rejection is fixed, and
callback-backed generators have explicitly limited serialization guarantees.
Box-Muller spare normals are per object; integer R states intentionally omit
that spare, while full checkpoints/copies preserve it.

Repository reconnaissance also covered build/CI/packaging/vendor machinery
and the unrelated TypeScript workspace. That workspace built successfully and
was included in security scans; it received no speculative changes. A browser
UI review was not performed: the statistical product has no web UI.

## Findings by severity

Line references identify the corrected source tree and the affected logic.
Each item below is a confirmed defect, not a style recommendation.

### XS-001 — Medium: sequence direction validation underflowed

* **Origin:** Perl binding.
* **Location:** `lib/Math/Rmath.pm:81–84`.
* **Trigger:** tiny endpoint differences and a step pointing the wrong way.
* **Reproducer:** `seq(1e-300, 0, by => 1e-300)`.
* **Expected:** `X::Rmath::InvalidArgument`, because the step cannot reach the
  lower endpoint.
* **Before:** returned a length-one vector. Multiplying the difference and
  step produced signed zero, bypassing the negative-product test.
* **Correction:** compare endpoint ordering and step signs directly.
* **Regression:** both wrong directions, negative endpoints, and valid tiny
  ascending/descending sequences in `t/97-boundary-review.t`.

### XS-002 — Medium: callbacks changed composite-call parameters

* **Origin:** Perl composition above XS, not upstream Mathlib.
* **Location:** `lib/Math/Rmath.pm:269–289`.
* **Trigger:** a uniform/normal callback mutates a vector used later in
  noncentral rt, rf or rbeta.
* **Minimal reproducer:**

```perl
my $df = mv(8);
my $r = Math::Rmath::RNG->new(
    seed=>123, normal_kind=>'user-supplied',
    normal=>sub { $df->set(indices=>0,values=>100); return .25 },
);
rt(2,df=>$df,ncp=>1,rng=>$r);
```

* **Expected:** the result uses df=8 throughout the public call; the caller
  still sees the external callback mutation afterward.
* **Before:** a kernel-level snapshot protected only the first internal
  calculation. Subsequent draws/divisions read the mutated df=100.
  In the reproduced constant-normal fixture, output was approximately
  1.23436661519035 instead of the control's 1.2526125154346.
* **Correction:** copy all composite parameters once before the first callback,
  only for callback-backed generators, and use those copies for later kernels
  and arithmetic. Built-in generators retain their ordinary input path.
* **Regression:** all three composite families and preserved external side
  effects in `t/97-boundary-review.t`.

The fixed normal values above are a deterministic test fixture, not a
statistically valid normal generator.

### XS-003 — Medium: zero outputs bypassed cross-parameter checks

* **Origin:** Perl binding dispatch.
* **Location:** `lib/Math/Rmath.pm:103–114,192–211`.
* **Reproducers:** `runif(0,min=>2,max=>1)` and
  `rhyper(0,m=>1,n=>1,k=>3)`.
* **Expected:** invalid nonempty parameter combinations are rejected even
  when no result values are requested, as documented.
* **Before:** empty vectors were returned because cross checks were guarded by
  positive output length. Unsafe Wilcoxon parameter sums similarly escaped
  their cross check with zero draws.
* **Correction:** when output is empty, validate nonempty parameter vectors on
  their own exact-recycling grid, excluding the observation vector. Empty
  parameter vectors contribute no pairs to cross-check.
* **Regression:** random and deterministic empty-output paths, rank limits,
  parameter recycling and preserved complete RNG checkpoints.

### XS-004 — Medium: public native header lacked explicit context

* **Origin:** public XS interoperability header.
* **Location:** `include/Native.h:18–40`.
* **Trigger:** a legitimate consumer defines `PERL_NO_GET_CONTEXT`.
* **Reproducer:** compile a separate XS consumer with that define and include
  EXTERN.h, perl.h, XSUB.h and Native.h.
* **Expected:** header compiles using the caller's interpreter context.
* **Before:** `my_perl undeclared` at the helper's `hv_fetch` call.
* **Correction:** pass `pTHX_` into the field helper and `aTHX_` at its call sites.
  Descriptor layout and public borrow/release signatures remain unchanged.
* **Regression:** `t/98-native-consumer.t` compiles the same consumer with
  default and explicit-context settings.

### XS-005 — Medium: wide finite uniform intervals overflowed

* **Origin:** inherited upstream C arithmetic; independently reproduced in
  the actual R 4.6.2 runtime.
* **Locations:** `vendor/R/src/nmath/{dunif,punif,qunif,runif}.c`;
  correction in `include/uniform.h:8–37` and generated binding dispatch.
* **Trigger:** min=-1e308, max=1e308. Both bounds are finite, but max-min is Inf.
* **Expected:** qunif(.5)=0, punif(0)=.5, dunif(0) approximately 5e-309;
  random draws remain within the finite support.
* **Before:** qunif returned Inf, punif/dunif returned 0, and a user uniform
  callback returning .5 made runif return Inf.
* **Correction:** binding-side adapters use half-width scaling for density/CDF
  and convex weights for quantiles/random generation only when the finite
  interval width overflows. Ordinary intervals still call upstream kernels.
  Complementary log probabilities use expm1 where needed.
* **Regression:** all four modes, endpoints, survival/log probabilities,
  subnormal density, quantile round trips and exact uniform-stream consumption.
  R comparisons scale the problem first rather than treating R's defective
  unscaled answers as the oracle.

The 174 selected upstream source files remain byte-identical to the pinned
archive. No vendor kernel was modified to implement this correction.

### XS-006 — Low: ordinary vector interpolation threw

* **Origin:** Perl overload configuration.
* **Location:** `lib/MathVector.pm:25–32`.
* **Reproducer:** `my $v=mv(1,2,3); my $s="values=$v!";`.
* **Expected:** `values=MathVector(1, 2, 3)!`.
* **Before:** an unsupported `.` operation exception, despite documented
  interpolation/stringification.
* **Correction:** an explicit string-concatenation overload uses the bounded
  preview while retaining `fallback => 0`.
* **Regression:** prefixes, suffixes, two vectors, Unicode and continued
  rejection of ambiguous whole-vector Boolean coercion.

## Interoperability, ownership and lifecycle assessment

The new separate XS consumer does not include private vector internals. It
verifies the public borrow pointer is the original payload pointer, validity
offsets work across a byte boundary, NA remains distinct from NaN, source
mutation is visible through a borrow, and the retained owner survives after
caller references disappear. Releasing the borrow releases the last vector
owner. Empty borrows are valid. Explicit-context compilation is now covered.

This establishes the exercised read-only borrowing contract, not arbitrary
external-buffer adoption. Raw pointers remain process/interpreter-local.
Consumers must bounds-check, preserve the owner and coordinate mutations.
Forged descriptors and arbitrary caller-written native memory are not a
validated untrusted-input interface.

Callback exceptions remain catchable and the native lock is released after
failure. A separate 5,000-failure normal-callback stress run showed 0 KiB RSS
growth after warmup on this host. Existing resource-limit/RSS tests also passed
in the ordinary suite. RSS is not a proof of leak freedom.

No new confirmed use-after-free, double-free, out-of-bounds access or
interpreter-corruption defect was found by the executed checks.

## Verification evidence

| Check | Result and scope |
| --- | --- |
| Initial ordinary suite | Passed: 1,766 top-level checks/subtests, 17 files, R 4.6.2 |
| Initial TypeScript workspace build | Passed with PORT=5173 and BASE_PATH=/ |
| New regression before corrections | Failed 14 of the initial 22 checks: sequence, interpolation, composite-callback and zero-output defects |
| Explicit-context consumer before correction | Compiler failed at hv_fetch/my_perl |
| Final ordinary suite | Passed: 1,830 checks/subtests, 19 files, R 4.6.2 |
| Corrected examples | Passed: 124 assertions |
| Actual source archive and isolated install | Passed build/tests/examples/metadata and external installed-module smoke |
| ASan + UBSan + float-cast-overflow | Passed: 1,363 checks/subtests, 19 files |
| GCC 12.4 -fanalyzer | Completed with zero diagnostics on the generated binding/native translation unit |
| Dependency audit | No reported vulnerabilities |
| Static security scan | Completed, no reported findings |
| Privacy/security dataflow scan | No reported findings |
| Upstream source verification | 174 selected files match the SHA256-pinned R 4.6.2 archive |
| Repeated normal-callback failure stress | 5,000 failures; 0 KiB RSS growth after warmup; subsequent math succeeded |
| Million-element generation/transform smoke | Passed lengths, finite reduction and nonaliasing checks; about 0.061 seconds in this run |

The single timing is a smoke observation, not a benchmark guarantee or SLA.
Security scanner results do not establish complete coverage of Perl/XS/C.

The sanitizer build compiled the binding and Mathlib with:

```text
-O1 -g -fsanitize=address,undefined,float-cast-overflow -fno-omit-frame-pointer
```

The matching sanitizer runtime was preloaded into the uninstrumented host Perl.
LeakSanitizer was disabled; the host Perl and separate consumer compiler
products were not themselves fully sanitizer-instrumented. R-reference tests
were deliberately omitted from the preloaded sanitizer process and passed
separately in the ordinary run. Three Linux resource-limit/RSS assertions skip
under RMATH_SANITIZED because their assumptions conflict with sanitizer memory
reservation. Expected negative vendor-tool tests print refusal messages.

An initial manual analyzer invocation lacked this Nix environment's crypt.h
include flags and failed to compile. Re-running with the same NIX_CFLAGS_COMPILE
used by the module build succeeded. This was an analysis-command configuration
issue, not an additional module defect.

The independent final challenge found XS-004 and XS-005; both were then
reproduced and corrected, with targeted tests and the cheaper final static/
sanitizer checks above. The first review-worker attempt failed internally
without results; its replacement returned the findings. No further review
worker was launched to rubber-stamp the fixes.

## Reproduce the main verification

From the distribution directory:

```sh
RMATH_RSCRIPT=/absolute/path/to/R-4.6.2/bin/Rscript perl maint/ci.pl
RMATH_RSCRIPT=/absolute/path/to/R-4.6.2/bin/Rscript perl maint/ci.pl --dist
```

Use the configured ABI-matched compiler/make. See RELEASING.md for installation
and VENDORING.md for archive checksum verification. The sanitizer invocation
requires a compatible GCC/ASan runtime; do not preload it into a reference R
installation or infer other operating systems' results.

## Files modified and reasons

* `lib/Math/Rmath.pm`: sign-safe sequence checks, empty-result cross checks and
  whole-call composite callback snapshots.
* `lib/MathVector.pm`: explicit concatenation without weakening coercion.
* `include/Native.h`: explicit interpreter context in the public header.
* `include/uniform.h`: narrowly scoped overflow-safe uniform adapters.
* `include/engine.h`, `maint/configure.pl`: include and dispatch those adapters.
* `Makefile.PL`: track the new native-header dependency and declare the standard
  ExtUtils::CBuilder/ParseXS test tools; no new runtime dependency.
* `t/97-boundary-review.t`: adversarial functional/numerical regressions.
* `t/98-native-consumer.t`: independent XS consumer and context compilation.
* `t/60-r-reference.t`: scaled R uniform references.
* `USAGE.md`, `docs/API.md`, `docs/DESIGN.md`, `docs/NATIVE.md`,
  `docs/COVERAGE.md`: contracts, runnable examples and verification boundaries.
* `Changes`, `MANIFEST`, README and verification/report documentation:
  record and package the corrected implementation and its evidence.

## Remaining risks and readiness

* No actual macOS, Windows, alternative Perl-version, or 32-bit Perl execution
  was available here. Configured CI is not proof of platform support.
* Narrow long-double implementations can still lose range in extreme vector
  SD/variance, mean and median intermediates. Linux extended-precision success
  does not establish those platforms' numerical behavior.
* Very large counts before UV coercion deserve direct testing on 32-bit Perl.
  This is an unverified portability concern, not a reproduced local defect.
* Valgrind and Clang were not available. No complete leak audit, exhaustive
  forced-allocation-failure campaign or every-input numerical proof was run.
* Callback statistical quality and external side effects remain caller-owned;
  callback/allocation failures are not a general transaction.
* Mathlib execution remains serialized; no parallel-throughput claim is made.
  Rank caches and very large requests can require substantial memory.
* No CPAN upload, published release, writable PDL adapter, or production
  certification is implied.

**Readiness assessment:** the six reproduced defects are fixed and the exercised
Linux build, native interfaces, numerical regressions and source installation
pass. The module is more reliable for further evaluation/release preparation,
but production and advertised cross-platform support still require target
platform results and workload-specific validation.
