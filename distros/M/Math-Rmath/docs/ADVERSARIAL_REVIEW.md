# Adversarial review and remediation report

**Date:** 2026-12-03  
**Product:** Math::Rmath 0.01, Perl/XS, vendored standalone R 4.6.2  
**Reference interpreter:** actual R 4.6.2 (2026-10-29), including stats/parallel  
**Environment exercised:** Linux x86-64, Perl 5.40.0, GCC 12.4.0

## Executive summary

The initial implementation was not ready for a clean reliability verdict.
An independent code review reproduced host-process termination and native
scratch leakage despite all 393 original checks passing. Additional probes
found incorrect numerical results and argument coercion.

This review addressed **12 findings**: one critical dependency advisory with
conditional Windows exposure, two high-severity native failures, six medium
findings, and three low findings. The latter include test-oracle and incremental
build defects, not just runtime defects. Details and evidence are below.

Final results:

* **563 checks across 10 files passed**, with actual R 4.6.2 reference testing.
* An isolated ASan/UBSan build passed its **350-check harness**: 347 executed,
  three resource/RSS checks skipped; the separate R-reference file was skipped.
* GCC `-fanalyzer` reported no diagnostics for the generated XS translation unit.
* Dependency, static security, and privacy/dataflow scans reported no findings.
* API code generation, all workspace typechecks, and configured artifact builds
  passed. Both managed services restarted; API health and sandbox HTTP checks
  succeeded.

This is evidence of improved reliability in the exercised environment, **not
exhaustive verification, security certification, or cross-platform readiness**.
No confirmed reproduced finding listed here remains uncorrected. Residual
limitations and untested conditions are stated separately.

## Scope and approach

The repository was inventoried before remediation: native source, Perl modules,
vendored source metadata, compilation/configuration, packaging, tests,
documentation, TypeScript shared libraries, API scaffold, canvas scaffold, and
dependency/configuration boundaries.

One independent analytical review was obtained before native fixes. Its five
confirmed findings were reproduced/covered by targeted regressions. The main
review added numerical, coercion, dependency, and test-oracle investigations.
No second reviewer was run after fixes; the final adversarial pass consisted of
new probes, stricter reference cases, analyzer/sanitizer runs, and inspection
of related paths.

The user-requested constraints were preserved:

* Vendored R 4.6.2 sources remain unchanged.
* Numeric sorting remains `$v->sort(...)` or `Math::Rmath::sort(...)`.
* Numerical results remain MathVectors, with the existing public call shapes.
* Corrections are targeted; the vector representation was not replaced.
* No new Perl runtime dependency, database migration, deployment, or external
  user-data operation was introduced.

The TypeScript components are repository scaffolding, not the Perl library's
public product. Their build, generation, dependency and service boundaries were
checked without inventing new application features.

## Architecture assessment

The main architecture remains appropriate for the stated goals: owned
contiguous doubles and validity bits, shared contiguous views, explicit gathers
and conversion, a registry-driven public interface, and native bulk dispatch.
RNG contexts isolate owned states while serializing upstream static kernels.

The major weakness was integration with standalone C code. Its `exit` paths
assumed a disposable process; its local `calloc/free` scratch assumed ordinary
C returns. A Perl exception from a user uniform callback violated those
assumptions. Releasing the native lock alone did not release kernel-owned scratch.

The correction preserves upstream code. A compile-time shim turns native
standalone exits into Perl exceptions. Uniform callback failures are captured
until the current native kernel returns and releases scratch. A private
cleanup-only stream lets that kernel finish without invoking user code again;
its result is discarded and the original error is raised. This is not a
transaction or a substitute for application resource budgets.

## Findings

Reproducers describe the **baseline** behavior. After correction they must
return the stated corrected result or throw a catchable error. Perl examples
assume `cd perl/Math-Rmath` and `perl -Mblib -MMath::Rmath -E '...'`.
Line numbers refer to current corrective locations or explicitly named,
unchanged upstream source sites.

### A01 — Critical advisory: Windows command injection in development dependency

**Location:** `pnpm-lock.yaml` cross-spawn entry;
`lib/api-spec/package.json:10`.  
**Evidence:** dependency scanner reported `GHSA-ghv9-86vm-4v8m`,
`CVE-2026-137199`, cross-spawn 7.0.6, with critical advisory severity.

* **Trigger:** on Windows, a caller forwards untrusted arguments to a batch
  command through the vulnerable spawning implementation.
* **Minimal exposure check:** `pnpm why cross-spawn -r` showed
  orval → execa → cross-spawn 7.0.6.
* **Expected:** patched argument escaping.
* **Actual:** advisory-defined command injection was possible under its Windows
  batch-file prerequisites. Exploitation was not attempted on this Linux host.
* **Correction:** upgraded direct development dependency orval 8.41.0 → 8.51.0,
  then refreshed its compatible transitive dependency to cross-spawn 7.1.2.
  The parent upgrade alone still retained 7.0.6; that was verified and corrected.
* **Status:** fixed; final dependency audit is clear. This was a development-tool
  exposure, not evidence of an exploited Linux runtime service.

### A02 — High: standalone native errors terminate the Perl host

**Location:** unchanged `vendor/R/src/nmath/nmath.h:107`,
`wilcox.c:193–198`; correction `Rmath.xs:7`,
`include/mathlib-bridge.h`, `Makefile.PL:54–61`.

* **Trigger:** a rank parameter exceeds a kernel integer range, or native
  allocation fails.
* **Reproducer:** `eval { dwilcox(1,m=>2147483648,n=>1) }; say "survived"`.
  Allocation reproducer was run in a child with `ulimit -v 160000`:
  `eval { besselI(1,nu=>100000000) }; say "survived"`.
* **Expected:** catchable failure; subsequent native calls still work.
* **Actual:** baseline exits with status 1; Perl `eval` cannot catch it.
* **Correction:** validate rank limits before dispatch and force-include an
  integration header replacing standalone `exit` with a Perl error.
* **Status:** fixed. The resource-limited subprocess catches the allocation
  error and successfully runs `dnorm` afterwards.

### A03 — High: callback exceptions leak Wilcoxon native scratch

**Location:** unchanged `vendor/R/src/nmath/wilcox.c:330–341`;
correction `include/rng.h:48` and post-kernel checks in `Rmath.xs`.

* **Trigger:** user uniform callback throws while `rwilcox` owns a scratch array.
* **Reproducer:** repeat twenty times:
  `eval { rwilcox(1,m=>1000000,n=>1,rng=>$throwing_rng) }`.
* **Expected:** scratch freed and the original error remains catchable.
* **Actual:** independent baseline probe observed RSS grow from about 8.5 MiB
  to 85 MiB; Perl unwinding bypassed `free(x)`.
* **Correction:** capture callback exceptions/invalid returns using `G_EVAL`;
  finish only the current kernel with a varying cleanup-only stream; raise
  afterwards. Covered `rnorm`, `rmultinom`, and RNG-kind transition paths too.
* **Status:** fixed. A warmed 20-call regression stays below 16 MiB growth and
  verifies that subsequent Mathlib calls are not locked out. ASan/UBSan also
  exercised callback failures. This is not a general proof of zero leaks.

### A04 — Medium: integer-backed rank kernels narrow/overflow silently

**Location:** unchanged `signrank.c:245–247`, `signrank.c:59–63`,
`wilcox.c:137`; correction `Rmath.xs:205` and parameter validation.

* **Trigger:** signrank count above `INT_MAX`, or unsafe rank cache arithmetic.
* **Reproducer:** `rsignrank(3,n=>2147483648)`; non-random
  `dsignrank(1,n=>46341)` and `dwilcox(1,m=>50000,n=>50000)`.
* **Expected:** valid computations or explicit range rejection before mutation.
* **Actual:** baseline large random signrank returned three fabricated zeroes;
  cache expressions could overflow C integers or request invalid allocations.
* **Correction:** signed integer count checks; Wilcoxon sum/product checks;
  non-random signrank cap 46340 because `n*(n+1)` is evaluated before division.
  Hypergeometric large-count behavior was not unnecessarily restricted.
* **Status:** fixed with range regressions and documented limits.

### A05 — Medium: floor remainder is numerically incorrect

**Location:** `include/engine.h:70–86`.

* **Trigger:** infinite divisors or floating-point quotient cancellation.
* **Reproducer:** `mv(1)%Inf`, `mv(1)%0.1`, `mv(1)%1e-308`.
* **Expected:** R floor-remainder results 1, approximately 0.1, and 0 respectively
  for those cases; R warns about accuracy loss in the last case.
* **Actual:** baseline returns NaN, zero, and approximately `1.11e-16`.
* **Correction:** R interpreter-style extended-precision remainder correction
  with its large/infinite-divisor special case.
* **Status:** fixed; direct and R-runtime regressions cover signs and extremes.
  Enormous quotients can still lose accuracy as in R. Warning wording/delivery
  is not asserted as identical to R.

### A06 — Medium: invalid public indices are coerced into valid positions

**Location:** `Rmath.xs:432–438`.

* **Trigger:** undefined or malformed nonnumeric scalar index.
* **Reproducer:** `mv(10,20)->at(undef)`, `->at("garbage")`, `->at("1foo")`.
* **Expected:** InvalidArgument exception.
* **Actual:** baseline returns 10, 10, and 20 because XS double conversion runs
  before index validation.
* **Correction:** receive the original SV, validate numeric type/definedness,
  then apply integral and bounds checks.
* **Status:** fixed. Valid numeric strings and negative indices remain supported.

### A07 — Low: subnormal median rounds twice

**Location:** `include/engine.h:173`.

* **Trigger:** even-length sample with tiny subnormal values.
* **Reproducer:** `mv(5e-324,1e-323)->median`.
* **Expected:** approximately `9.88131291682493e-324`, matching R median.
* **Actual:** baseline gives approximately `4.94065645841247e-324`.
* **Initial correction:** average in long double and round once to the stored double.
  This historical implementation has since been superseded by the integer
  midpoint accumulator, which does not require wider long double; see
  [Numerical precision](NUMERICAL_PRECISION.md).
* **Status:** fixed with an exact subnormal assertion, not merely an absolute
  tolerance that would accept both results.

### A08 — Medium: unshifted variance loses low-order differences

**Location:** `include/engine.h:123–136`.

* **Trigger:** small spread around a large representable offset.
* **Reproducer:** `mv(1e16,1e16+2,1e16+2)->var`.
* **Expected mathematical sample variance:** `4/3`.
* **Actual:** baseline gives `1.33349609375` from accumulated rounding.
* **Correction:** shift observations by the first retained value before Welford
  updates, keeping differences near the sample's scale.
  The later range-portable implementation also scales by a power of two and
  accumulates moments in double; see [Numerical precision](NUMERICAL_PRECISION.md).
* **Status:** fixed against the analytical fixture.
* **Important R boundary:** R 4.6.2 `var` gives `2` for this sample because its
  centering mean is rounded to a double. The corrected additional vector
  algorithm deliberately favors mathematical accuracy; DESIGN/API document
  this difference. It is not silently described as exact R equality.

### A09 — Medium: huge quoted slice stride wraps its sign

**Location:** `lib/MathVector.pm:58–61`.

* **Trigger:** a decimal stride beyond signed IV range.
* **Reproducer:** `mv(10,20,30)->slice("0:2:18446744073709551615")`.
* **Expected:** one selected value, 10.
* **Actual:** baseline coerces the positive UV to negative IV and returns empty.
* **Correction:** normalize a stride larger than the entire vector to an
  equivalent signed bounded stride before XS conversion.
* **Status:** fixed for both positive and negative huge strides.

### A10 — Low: malformed quantile type is accepted

**Location:** `lib/MathVector.pm:100–105`.

* **Trigger/reproducer:** `mv(1,2,3)->quantile(type=>"7garbage")`.
* **Expected:** invalid numeric control argument.
* **Actual:** baseline warns, numerically coerces the string to 7, and succeeds.
* **Correction:** validate scalar numeric type before checking supported type 7.
* **Status:** fixed; legitimate unsupported numeric types still throw.

### A11 — Medium: reference oracle treats NA and NaN as interchangeable

**Location:** `t/60-r-reference.t:154–161`.

* **Trigger:** R emits NA while the module emits NaN, or vice versa.
* **Minimal assertion failure:** the old branch accepted either `undef` or
  `x != x` for both R tokens, contrary to the documented bitmap distinction.
* **Expected:** NA requires `undef`; NaN requires a defined numeric NaN.
* **Actual:** either category passed the same test.
* **Correction:** separate checks, add missing-value d/p/q reference fixtures,
  and use scale-relative/subnormal-aware tolerances for new extreme cases.
* **Status:** fixed. This was a test defect; no new NA/NaN runtime mismatch was
  confirmed by the corrected oracle.

### A12 — Low: incremental build omits native-header dependencies

**Location:** `Makefile.PL:54–61`.

* **Trigger:** change `Native.h` or generated jump matrices without touching XS.
* **Reproducer:** after a build, update either header and run `make Rmath.o`.
* **Expected:** recompile the dependent XS translation unit.
* **Actual:** the baseline explicit rule omitted these headers and could retain
  stale interoperability/jump code. This is confirmed from its dependency rule,
  not a claim that a shipped seeded stream had already been wrong.
* **Correction:** add both prerequisites and the new bridge header to affected
  compilation rules.
* **Status:** fixed; new rules include the required dependencies.

## Tests added and strengthened

`t/70-adversarial.t` adds **143 checks**, including:

* Invalid/valid index types, quantile-type parsing, oversized signed strides.
* Infinite/decimal remainder, subnormal median, shifted variance.
* Rank integer overflow boundaries.
* Throwing and invalid-return callbacks across multiple kernels.
* Post-error lock recovery and resource-limited host survival.
* Warmed RSS growth after repeated allocating callback failures.
* 100 quickselect-versus-native-order fixtures using deterministic random inputs.

`t/60-r-reference.t` adds **27 reference cases**: distinct NA/NaN d/p/q inputs,
remainder/median, extreme tails/log probabilities, tiny gamma/beta probabilities,
scaled Bessel values, stable-log arithmetic, and extreme signed scalar seeds
for all seven built-in generators. New extreme comparisons use
`5e-12*abs(expected) + 5e-324`, rather than an absolute tolerance that hides
underflow-sized errors. Older reference cases retain their established tolerance.

`log1pmx` is a Mathlib helper, not an exported R function. An initial added
reference expression incorrectly called it directly in R and failed. That
test-harness error was corrected to a short series evaluated by R; it was not
hidden or worked around by weakening the numerical test.

## Build and verification evidence

All paths below are retained workspace evidence under ignored
`generated-artifacts/`, not runtime dependencies or shipped binary objects.

| Check | Result / evidence |
| --- | --- |
| Native build | PASS, `adversarial-build-final.log` |
| Full ordinary suite with R 4.6.2 | PASS: 563 checks / 10 files, `adversarial-tests-final.log` |
| Runnable supplied examples | PASS, `adversarial-examples.log` |
| Isolated instrumented build | PASS, `adversarial-sanitizer-build.log`; libasan/libubsan linkage verified |
| ASan/UBSan suite | PASS: 350 harness checks, `adversarial-sanitizer-tests.log` |
| GCC `-fanalyzer` | No diagnostics, `adversarial-gcc-analysis.log` |
| Security scans before/after | `adversarial-security-before.json`, `adversarial-security-after.json` |
| Independent baseline review | `adversarial-independent-review.txt` |
| OpenAPI generation | PASS, `adversarial-codegen.log` |
| Workspace build/typechecks | PASS with build-time PORT/BASE_PATH, `adversarial-workspace-build-configured.log` |
| Unconfigured workspace build | Failed as designed because PORT was absent, `adversarial-workspace-build.log` |
| API health / sandbox | HTTP success after managed-service restarts |

The configured shell build used `PORT=5173 BASE_PATH=/` solely for compilation.
Actual managed services inject their own ports/base paths and were restarted
separately; no production routing setting was changed.

Package regeneration initially refused to overwrite an existing tarball.
The previous archive was retained as an ignored backup before rebuilding;
this was a packaging-output collision, not a compilation or test failure.

### Verification limits

* LeakSanitizer was disabled for the uninstrumented Perl host. ASan/UBSan check
  memory access/undefined behavior in the instrumented extension, not all Perl
  internals. RSS regressions independently cover the confirmed scratch leak.
* ASan reserves a large virtual address space and quarantines freed memory;
  the three ordinary resource/RSS assertions were therefore skipped there.
  They passed in the ordinary build.
* The R-reference file was skipped under sanitizer preload to avoid claiming
  validation of the separately built, uninstrumented R process. It passed
  against the ordinary extension in the full run.
* ThreadSanitizer, Valgrind, exhaustive allocation-failure injection, full
  property-based fuzzing, Windows/macOS, and other Perl/compiler versions were
  not exercised.
* No live production deployment/database or authenticated browser journey was
  tested. This product has no implemented payment/sign-in journey.
* Scanner silence is not proof of absence, especially for native C/XS behavior.

## Modified files and reasons

| Files | Reason |
| --- | --- |
| `Rmath.xs` | Native abort bridge, rank bounds, original-SV indexing, post-kernel callback errors. |
| `include/mathlib-bridge.h` | Compile-time standalone exit interception without vendor changes. |
| `include/rng.h` | Deferred callback failures and retained error cleanup. |
| `include/vector.h` | Shared typed-exception construction for deferred errors. |
| `include/engine.h` | Checked integer parameters, corrected remainder, shifted variance, one-round median. |
| `lib/Math/Rmath.pm` | Rank cross-parameter checks before dispatch. |
| `lib/MathVector.pm` | Bounded stride conversion and strict quantile type. |
| `Makefile.PL` | Bridge compilation and incremental header prerequisites. |
| `t/70-adversarial.t`, `t/60-r-reference.t` | New regressions and stronger R oracle. |
| `docs/API.md`, `docs/DESIGN.md`, this report, README | Current behavior, limitations, evidence, and navigation. |
| `MANIFEST` | Package the bridge, tests, and review report. |
| `lib/api-spec/package.json`, `pnpm-lock.yaml` | Safe compatible development-tool dependency chain. |
| `lib/api-client-react/src/generated/*`, `lib/api-zod/src/generated/*` | Outputs regenerated and typechecked with upgraded Orval. |
| `.agents/memory/` | Retained the non-obvious R-versus-analytical variance caveat for future reference work. |

No vendored R file was changed. Generated binaries, analysis objects, runtime
copies, logs, and build output are excluded from source control.

## Remaining risks and readiness

The confirmed failures have regressions and passed the final checks. The final
pass also challenged the new exception cleanup on multiple kernels, numerical
tails under stricter tolerance, boundary seeds, and related coercion paths.

Remaining limitations are real:

* Full process OOM kills, arbitrary kernel resource exhaustion, and every
  allocator-failure location cannot be made recoverable by an exception bridge.
  Callers still need budgets for untrusted sample counts and distribution sizes.
* A failed callback's already-executed user side effects are not rolled back.
  A cleanup-only stream is an error-recovery mechanism, never a successful
  random-number fallback.
* Static Mathlib caches serialize native execution; scaling across many threads
  is limited. Very large exact rank distributions remain expensive.
* The native borrowing API requires trusted descriptor-producing Perl/XS code,
  retained ownership, and coordinated mutation; it is not a security boundary
  for arbitrary untrusted methods or a bundled PDL adapter.
* Double-only storage, type-7 quantiles, Inversion/Rejection RNG states, and the
  documented large-offset variance difference remain intentional boundaries.
* Cross-platform and deeper allocator-failure/fuzzing campaigns remain unverified.

**Readiness assessment:** suitable for further integration and evaluation in the
tested Linux environment, materially safer than the baseline. Do not describe
this review as exhaustive or use it as a production/security certification.
