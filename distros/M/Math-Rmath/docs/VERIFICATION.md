# Documentation and release verification

**Author:** Dr Suman Khanal

<!-- BEGIN RMATH:release -->
The current distribution version is **0.80**; see [RELEASE-0.80](RELEASE-0.80.md).
Actual results below are historical evidence; regeneration does not update or certify them.
<!-- END RMATH:release -->

Historical note: the unpublished 0.8 preparation was reformatted to decimal 0.80;
this is not a numerically newer release.

## Verifying the merged normalization and contributor refresh

The merged runtime correction is the overflowing multinomial weight fallback.
The remainder/log-sum work adds boundary regressions, bounded R comparisons
and native floating-point format diagnostics rather than replacement kernels.
See [the worked contribution guide](CONTRIBUTOR_EXAMPLES.md) for the source
map, production-helper probes, seeded examples and numerical oracle policies.
The normal suite also runs examples/NUMERICAL_CONTRIBUTIONS.pl.

For this source refresh, configure with `perl Makefile.PL`, report the actual
format with `perl maint/fp-format.pl`, then use the pinned R runtime with
`perl maint/ci.pl --dist`. This verifies the actual archive's tests, examples,
metadata and isolated installation. Retain its output and final archive
checksum as the fresh evidence; earlier counts below remain historical.
Do not infer actual hosted Windows/macOS results from a configured matrix.
Queued or separate unmerged work is not included in these claims.

## Decimal 0.80 preparation and contributor guide

### Subsequent maintenance automation and bundled CI

The documentation/release automation expansion passed **2,134 top-level
checks/subtests in 22 files**, with R 4.6.2 and the 124-assertion walkthrough.
Seventy focused maintenance checks exercise isolated release fixtures,
no-write previews, stale outputs, rejected versions/dates, preserved historical
evidence, major releases, CRLF inputs and standalone/monorepo workflow layouts.
The actual updated source archive is independently extracted, built, tested
and installed before delivery; it includes the hidden GitHub Actions workflow.
The earlier counts below are prior snapshots, not overwritten results.

No hosted GitHub runner was triggered here. The six-job workflow configuration
does not establish actual Windows/macOS success, nor does this source-tooling
change imply a new native sanitizer/leak audit. The public module remains 0.80;
release-preparation mutation tests run in temporary fixtures, not this checkout.

A clean rebuild with the literal version string **0.80** passed **2,064
top-level checks/subtests in 21 files**, including the actual R 4.6.2 reference,
plus 124 example assertions. Release checks now enforce two-place decimal
formatting and the contributor guide/current release-checklist presence.
CONTRIBUTION.md documents the architecture, source-extension points, major
release file checklist and CPAN contribution/release workflow.

The 0.80 archive is separately rebuilt/tested/installed from extracted source.
This replaces the unpublished 0.8 preparation, not a published numeric version.
Native algorithms, vendor pin, RNG streams and native ABI are unchanged.

## Version 0.8 release preparation

A clean native rebuild at version 0.8 passed **2,059 top-level checks/subtests
in 21 files**, against R 4.6.2, plus 124 example assertions. This includes CPAN
metadata/prerequisite validation and module POD syntax checks. The exact 0.8
source archive is independently validated, extracted, rebuilt, tested and
installed into an isolated prefix. A separate SHA256 record accompanies the
delivered archive; no tag, public upload or PAUSE indexing has been performed.

## Portable extreme-value reductions

The later precision-documentation clarification is collected in
[NUMERICAL_PRECISION](NUMERICAL_PRECISION.md), including the unchanged double
API, selected upstream LDOUBLE internals and remaining binding-side long-double
paths. Its three Perl example blocks were extracted and executed successfully.
The standalone reduction probe was freshly run in both native extended-range
mode (LDBL_MAX_EXP=16384) and asserted narrow mode (LDBL_MAX_EXP=1024);
DBL_MAX_EXP was 1024 in both. These are reduction-only probes, not whole-module
narrow-mode tests or hosted Windows/macOS runs. No numerical algorithm was
changed by this documentation clarification.

The subsequent reduction correction removes the dependence on extended
long-double range for sum/mean, sample variance/SD and even medians:

* **2,024 top-level checks/subtests in 20 files passed**, with the independently
  built R 4.6.2 reference, plus the 124-assertion walkthrough.
* **1,557 sanitizer checks/subtests in 20 files passed** with ASan, UBSan and
  float-cast-overflow. The R reference was tested separately; the same three
  resource/RSS assertions skip in sanitizer mode. Leak detection remained
  disabled for the uninstrumented host Perl.
* GCC 12.4's native analyzer completed with no diagnostics.
* A standalone probe compiled with `-mlong-double-64` and a compile-time
  assertion confirmed DBL_MAX_EXP=LDBL_MAX_EXP=1024 and equal mantissa widths.
  It passed maximal finite means, true overflow, cancellation down to the
  smallest subnormal, midpoint rounding and huge/tiny SD.
* An independent exact-rational experiment compared 900 deterministic
  mixed-exponent/cancellation vectors: 1,800 sum/mean results matched
  nearest/ties-even rational-to-double conversions exactly.
* Another 400 vectors supplied 800 variance/SD comparisons against exact
  rational variance and a 90-digit decimal square root: none exceeded a
  128-ULP tolerance. This is bounded experimental coverage, not an error bound
  for every possible vector.

The native accumulator uses fixed-width integer limbs and scaled moments use
double throughout. Its range protection is therefore not inferred from this
host's wider floating-point type. No int128, extra runtime library, R source
change or public API change was introduced.

To reproduce the narrow-range probe on a supporting GCC target:

```sh
gcc -std=c11 -O2 -mlong-double-64 -DRMATH_EXPECT_NARROW_LONG_DOUBLE \
    -Iinclude maint/reduction-probe.c -lm -o reduction-probe
./reduction-probe
```

This standalone probe avoids the host C library's incompatible long-double
math ABI; do not apply that compiler flag indiscriminately to the Perl module.
It is not actual Windows/macOS/32-bit testing. Those platform checks remain
necessary for installation, ABI and other compiler-specific behavior.

## Earlier review and documentation baselines

The subsequent [Perl/XS adversarial review](XS_ADVERSARIAL_REVIEW.md) records
the six newer corrections and their verification: 1,830 ordinary checks/subtests
in 19 files with R 4.6.2, plus 1,363 sanitizer checks/subtests. Earlier counts
below describe the earlier documentation/normal-algorithm baselines.

The API/documentation expansion was verified locally on **Linux x86_64,
Perl 5.40.0, x86_64-linux-thread-multi**, using the configured C compiler and
make. The independently built reference interpreter reported **R 4.6.2**.
The subsequent normal-generation expansion retains this environment and extends
the reference suite to all seven built-in uniform/five built-in normal pairs,
including rnorm, interspersed uniforms, gamma/t kernels, reseeding,
normal-kind reselection, and integer-state headers. Its regression file also
checks per-object caches, complete checkpoints, callback failures/mutations,
and unchanged Inversion defaults.

For the normal-algorithm expansion, the actual source archive passed **1765
top-level checks/subtests in 17 files**, all 124 walkthrough assertions, and
the isolated installation check. (Adding tutorial blocks can increase the
documentation harness count without changing numerical coverage.)
An isolated ASan/UBSan/float-cast-overflow build also passed RNG, thread, and
normal-algorithm regressions: **88 top-level checks/subtests in three files**.
Leak detection was disabled because the host Perl was not sanitizer-built;
this is not a complete leak audit or a claim of macOS/Windows verification.

## Checks performed

From the distribution root, with an absolute reference-R path:

```sh
RMATH_RSCRIPT=/absolute/path/to/R-4.6.2/bin/Rscript perl maint/ci.pl
RMATH_RSCRIPT=/absolute/path/to/R-4.6.2/bin/Rscript perl maint/ci.pl --dist
```

Results:

* The earlier documentation-expansion suite passed **1446 top-level checks/subtests in 16 files**.
  Nested subtests contain additional assertions; the harness count is not a
  count of distinct functions.
* The 124-assertion `examples/EXAMPLES.pl` walkthrough passed.
* The actual `Math-Rmath-0.01.tar.gz` source archive was built, validated,
  extracted into a temporary directory, rebuilt, and tested against R 4.6.2.
* That extracted distribution installed into a temporary INSTALL_BASE. A
  separate interpreter outside the build directory loaded the installed
  module/XS extension and checked pnorm, random generation, and Native.h.
* The vendoring helper verified **174 unmodified selected files** against the
  SHA256-pinned R 4.6.2 archive. Its staging/checking behavior is covered by
  synthetic-archive regression tests.
* All fenced Perl blocks in USAGE and complete tutorial-table call examples
  executed successfully. Expected failures in examples are asserted explicitly.
* Public API drift checks covered all registered names/variants, explicit
  vector methods, RNG methods, and exported helpers.

The current source checksum and exact verification command are recorded in
[VENDORING](VENDORING.md). Local logs/builds are not distribution dependencies.
Re-run the commands on the revision being released; this record is not a
substitute for current test output.

## Limits and intentional differences

* macOS and Windows jobs are configured but **were not executed locally**.
  Their actual results must be checked before advertising verified support.
* Long-double range, C library implementations, compiler behavior, and Perl ABI
  can differ. Extreme SD tests deliberately expose unsupported numerical
  behavior rather than being skipped merely because another platform differs.
* Optional R comparisons skip when RMATH_RSCRIPT is not set to an executable.
  If it is supplied, the reported version must match the pinned runtime.
* Wilcoxon comparisons use separate scalar R calls because R 4.6.2 itself has a
  mixed-size vector cache defect. Extreme SD references are calculated after
  scaling to avoid R's overflowing/underflowing intermediate variance.
* Mathematical large-offset variance, zero-based indices, strict recycling,
  and composite random-call consumption follow the documented binding policy,
  not universal exact R equality.
* Tests do not establish every possible input, allocation-failure behavior,
  arbitrary callback quality, performance at unlimited rank sizes, or all
  compiler/platform combinations. The earlier documentation/test/tooling change
  did not require a new sanitizer or browser run.
* The module version remains 0.01 and upstream remains R 4.6.2. No source pin,
  CPAN namespace permission, remote CI result, or publishing status is implied.
  Nothing was uploaded to CPAN.
