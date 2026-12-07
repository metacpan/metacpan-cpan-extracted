# Contributing to Math::Rmath

**Author:** Dr Suman Khanal  
<!-- BEGIN RMATH:release -->
**Current release preparation:** 0.80
<!-- END RMATH:release -->
**Version policy:** decimal strings with two digits after the point.

This guide describes how the module works, where to implement changes, and
what to update before a CPAN upload. Paths below are relative to this
distribution, `perl/Math-Rmath`, unless explicitly marked repository-root.
The surrounding TypeScript workspace is not required to build this library.

For an end-to-end worked contribution—from reproducer and native helper to
seeded/R-reference tests, ABI-safe probes and release verification—see
[Contributor examples](docs/CONTRIBUTOR_EXAMPLES.md). Its executable companion
is examples/NUMERICAL_CONTRIBUTIONS.pl and runs in the normal test suite.
For the conversion/ownership fixes, see
[XS boundary remediation](docs/XS_BOUNDARY_REMEDIATION.md). Treat magical
FETCH as executable Perl code: retain its source objects, fetch before checking
missingness, avoid duplicate reads and validate native container shape/arity
before dereferencing. The shallow snapshots retain owners, not copied payloads.

## Maintenance automation

Use the release tools rather than manually synchronizing every version string:

```sh
perl maint/update-docs.pl
perl maint/update-docs.pl --check
perl maint/prepare-release.pl --version 0.81 --dry-run
# After recording real Unreleased notes and reviewing the preview:
perl maint/prepare-release.pl --version 0.81
```

Choose a numerically higher two-place decimal version; 0.81 is only an example.
`--dry-run` writes nothing. The optional `--date YYYY-MM-DD` overrides the local
release date. Equal/lower versions, existing target checklists, empty notes,
invalid dates, broken markers and unresolved tokens fail before source updates.
Preparation does not build, tag, push or publish. Run the verification below.

Edit `maint/templates/README.md.in`, not generated README.md. Metadata comes
from the module VERSION, Makefile.PL author/minimum Perl and pinned R VERSION.
Other guides only regenerate explicit `BEGIN/END RMATH` blocks. Their prose,
historical results, earlier checklists and algorithm examples remain manual.
Commit generated outputs; CI uses `--check` to catch drift. Templates and
maintenance scripts use only core Perl modules.

The bundled `.github/workflows/perl-rmath.yml` must be at the Git repository
root to run. It is now included in the source tarball. In a standalone module
repository, move/extract all distribution contents, including hidden `.github`,
to the repository root. In this monorepo the active copy is two directories
above the module. Both are generated from `maint/templates/github-actions.yml`
and select the module path automatically. The matrix covers Linux/macOS/Windows
on Perl 5.36/latest 5. No publishing secret or auto-upload is configured.

## 1. Architecture: how a call works

```text
Perl function / MathVector method / overloaded vector operation
    |
    v
Perl argument normalization, option checking and RNG selection
    |
    v
XS boundary: native object lookup, conversion and lifecycle guards
    |
    +--> vector arithmetic / summaries / ordering / filtering
    |
    +--> generated registry dispatch --> vendored standalone Mathlib
    |
    +--> RNG context + native kernels / explicit callbacks
    |
    v
MathVector result --> explicit scalar/list/array conversion
```

### Public Perl layer

* `lib/Math/Rmath.pm` is the entry point. It loads the version-matched XS
  extension, installs distribution wrappers, normalizes scalar/array/vector
  inputs and checks options and recycling. It also implements composite
  noncentral random formulas and chooses explicit, scoped or default RNGs.
* `lib/MathVector.pm` supplies vector methods and operator overloads; numerical
  work is delegated to native code rather than ordinary Perl arrays.
* `lib/Math/Rmath/RNG.pm` exposes generator objects, seeding, normal-kind
  selection, state/checkpoints and CMRG stream/substream operations.
* `lib/Math/Rmath/Registry.pm` describes Mathlib signatures, defaults, variants
  and dispatch metadata. A new registry name alone is not sufficient if it
  also needs new validation, composite behavior or special native handling.
* `lib/X/Rmath.pm` defines typed errors. `lib/Rmath.pm` is a function-import
  compatibility namespace, not a second RNG implementation.

Numerical results are MathVectors, including length-one results. Call
`to_scalar`, `to_list` or `to_arrayref` explicitly. See [API](docs/API.md)
for exact arguments and return behavior.

### XS and C layer

* `Rmath.xs` is the Perl/native boundary and exposes the native entry points.
* `include/vector.h` owns contiguous binary64 storage, reference-counted
  buffers and the separate NA validity bitmap. Ordinary NaN remains distinct.
  Forward contiguous slices share storage; gathers/strides/reversals copy.
* `include/engine.h` implements vector arithmetic, reduction orchestration,
  quickselect, quantiles, ordering and distribution dispatch integration.
* `include/reductions.h` supplies integer sum/mean/midpoint accumulation and
  scaled sample moments. Their range safety does not require wider long double.
* `include/uniform.h` adapts overflowing finite uniform widths without changing
  the vendored kernels for ordinary intervals.
* `include/multinomial.h` normalizes multinomial weights while preserving the
  ordinary finite-total path; only overflowing totals use max scaling.
* `include/rng.h` manages per-object RNG state, normal caches, callback
  boundaries and serialized access to Mathlib/RNG globals.
* `include/mathlib-bridge.h` supplies standalone compatibility shims.
* `include/Native.h` is the public, versioned, read-only borrowing header.
  The other private headers are not a public ABI.

Perl callbacks can mutate caller-visible objects and throw exceptions. Keep
validated parameter snapshots stable where callbacks can run, defer callback
failure through native cleanup as appropriate, and release locks/resources on
every exit. Composite calls need one snapshot for the entire public call, not
a new snapshot after the first callback has already run.

### Build and upstream sources

`Makefile.PL` calls `maint/configure.pl`, which reads the registry and pinned R
sources to generate `build/dispatch.h`, Mathlib configuration headers, RNG
kernels and jump matrices. MakeMaker converts XS to generated `Rmath.c` and
links the binding with the selected vendored Mathlib objects.

The original normal kernel is included through the owning RNG translation
unit so its Box-Muller spare can be saved/restored per object; it must not also
be independently linked. Preserve this special source-selection rule.

`vendor/R` holds the selected upstream files. `vendor/PROVENANCE.md` records
the archive fingerprint and extraction provenance. Build outputs are derived,
not the place to implement fixes.

## 2. Set up a development build

Use Perl 5.36+, matching Perl development headers, a C11 compiler and that
Perl's configured make. GCC is not mandatory; the compiler/ABI must match Perl.
Windows contributors should use Strawberry Perl's own tools. End users do not
need R, external libRmath, Fortran, Node.js, Python or PDL.

From the repository root:

```sh
cd perl/Math-Rmath
perl Makefile.PL
make
make test
perl -Mblib examples/EXAMPLES.pl
```

Those make commands are the usual POSIX form; on Windows use the make program
reported by `perl -V:make`. `perl maint/ci.pl` selects the configured make tool,
builds/tests, runs the examples and validates author/version metadata.

After changing compiler, Perl, version or platform, rebuild cleanly. If a
MakeMaker command regenerates its own Makefile and asks for a rerun, rerun the
command; that regeneration message is not a passing build.

R is optional for users but required for maintainer conformance checks:

```sh
RMATH_RSCRIPT=/absolute/path/to/R-4.6.2/bin/Rscript perl maint/ci.pl
```

This environment-variable syntax is POSIX. Set RMATH_RSCRIPT appropriately in
Windows Command Prompt/PowerShell. A mismatching reference R must not be
silently substituted for the pinned version.

## 3. Contribution workflow

1. Start a focused branch from current source. Describe the behavior change
   and compatibility implications before undertaking a broad refactor.
2. Add a minimal failing regression for a bug, or tests for a new API's intended
   behavior. Record the seed/state, exact inputs and expected oracle.
3. Change source files, not generated output. Keep unrelated refactoring out
   of the patch, and keep helpers in the appropriate layer.
4. Cover valid, empty, singleton, recycling, invalid and extreme inputs.
   Where relevant include NA/NaN/Inf, boundaries, views/aliasing, out/inplace,
   callbacks and unchanged RNG state after rejected arguments.
5. Update API/DESIGN/USAGE and executable examples alongside the behavior.
   Run the documentation examples; plausible-looking snippets are not enough.
6. Describe user-visible additions/fixes/migrations under `Unreleased` in
   `Changes`. Contributors normally leave the distribution version bump to
   the release maintainer rather than choosing competing versions.
7. Update `MANIFEST` for new/removed/renamed distributable files and
   `Makefile.PL` for prerequisites or native-header dependencies.
8. Run relevant focused tests, then the complete release checks. Include actual
   results, toolchain and platform limitations in the proposed change.
9. Submit the focused diff and reproduction/verification details through the
   project's normal review process. Do not push a release tag or upload to
   PAUSE merely because a patch is ready.

### Contracts to preserve

* Sorting is `$v->sort(...)` or `Math::Rmath::sort(...)`; do not introduce Perl's
  built-in sort for vector algorithms or export an ambiguous bare sort.
* All public indices, including order/argsort, are zero-based. Sort returns
  values; order/argsort return stable positions.
* Keep only Math::Rmath::RNG as the RNG class. `use Math::Rmath` already loads it.
* Retain Inversion as the default normal algorithm and Rejection sampling.
  Rounding sampling is deliberately outside scope.
* Preserve NA versus NaN, exact recycling and explicit output/inplace guards.
* Integer R-style states omit the Box-Muller spare; complete checkpoints/copies
  preserve it. Do not describe the upstream cache itself as a defect.
* New random wrappers must use the existing RNG selection/context machinery.
  Test seeded values, state transitions, cache behavior and callback cleanup,
  not just the marginal output distribution.
* Use mathematical/scaled fixtures when R has a documented numerical defect.
  The large-offset variance `[1e16,1e16+2,1e16+2]` is analytically 4/3 even
  though the documented R reference gives 2.
* Keep Dr Suman Khanal as binding author and retain all upstream copyright and
  license notices. Do not fabricate contact addresses or repository URLs.

## 4. Which implementation files should I change?

| Type of change | Primary source files | Tests and supporting updates |
| --- | --- | --- |
| Mathlib function or parameter variant | `lib/Math/Rmath/Registry.pm`; `lib/Math/Rmath.pm` validation/wrappers; native special handling if needed | Public API/edge tests, R comparisons, API/USAGE; regenerate through Makefile.PL |
| New vector method/operator | `lib/MathVector.pm`, `Rmath.xs`, appropriate `include/*.h` | Method/free-function/overload behavior, recycling, NA/NaN, ownership and aliasing |
| Summary/numerical correction | `include/engine.h`, `include/reductions.h` or a focused adapter | Analytical/extreme/cancellation tests; R/scaled reference and precision-policy docs |
| Multinomial normalization | `Rmath.xs`, `include/multinomial.h` | t/30-distributions.t, its native/double-total probe, R values and final seed states; preserve ordinary-input rounding |
| RNG kind, normal algorithm or seeding | `lib/Math/Rmath/RNG.pm`, `lib/Math/Rmath.pm`, `include/rng.h`, relevant XS/configuration | R 4.6.2 seeded/state comparisons, callbacks, Box-Muller interleaving, streams, threads |
| Native memory/lifecycle or shared slices | `include/vector.h`, relevant XS and Perl methods | Lifetime, views, mutation/out rejection, allocation/error cleanup and native consumer |
| Public native descriptor contract | `include/Native.h` and corresponding descriptor producer | Versioned ABI/migration decision, `t/98-native-consumer.t`, NATIVE docs |
| Prerequisites or compilation | `Makefile.PL`, `maint/configure.pl`; repository-root `.github/workflows/perl-rmath.yml` if needed | Fresh toolchain builds, metadata, actual platform jobs, isolated install |
| Pinned upstream R upgrade | Vendoring tool/subset/provenance, extraction assumptions and fixtures as needed | Follow VENDORING; rebuild and compare against that exact new R runtime |

For platform-sensitive arithmetic, run `perl maint/fp-format.pl` and include
its actual format report with results. Edit maint/templates/github-actions.yml
for CI changes and regenerate workflow mirrors rather than independently
hand-editing them. Add user-visible corrections under Unreleased in Changes;
test/diagnostic additions must not be described as new numerical algorithms.

Public native borrowing is read-only and owner-retaining. A future PDL adapter
must explicitly handle ownership, mutation and missing values; do not claim PDL
integration just because raw pointer borrowing exists.

## 5. Exact files to update for a major release

Use this checklist for an intentionally major version such as **1.00**.
Prefer `prepare-release.pl --version 1.00 --dry-run`, then its non-dry run:
the table identifies affected files, not a requirement to hand-edit generated
metadata. Review behavioral prose and migration instructions yourself.
Do not change every internal file just to change the number: implementation
changes belong only where the new behavior requires them.

### Always check/update for the release

| File | Required action |
| --- | --- |
| `lib/Math/Rmath.pm` | Change the sole authoritative `$VERSION`, for example `'0.80'` to `'1.00'`. |
| `dist.ini` | Keep prerequisite phases and source gathering consistent when dependencies/layout change; do not add a duplicate version or upload plugin. |
| `Changes` | Promote Unreleased into a dated `1.00` entry, list additions/fixes/breaking changes and migrations, then add a fresh Unreleased section. |
| `README.md` | Generated: edit maint/templates/README.md.in and run update-docs; current metadata/checklist links are filled automatically. |
| `docs/API.md` | Update current module version and every changed signature/default/result/error contract. |
| `docs/DESIGN.md` | Update current version and any architecture/numerical/ownership/RNG policy changes. |
| `docs/RELEASING.md` | Update the current version, archive/tag examples and future-version instructions. |
| `docs/RELEASE-<version>.md` | Preparation creates a new unverified checklist, e.g. docs/RELEASE-1.00.md; fill actual results yourself. Older checklists remain historical. |
| `docs/VERIFICATION.md` | Add actual results and limitations for the new release. Keep historical test evidence labeled, not rewritten as new results. |
| `CONTRIBUTION.md` | Update its current release preparation and any changed workflow/extension points. |
| `MANIFEST` | Include the new checklist and every new/renamed file; remove obsolete paths. |

For any behavior change also update **USAGE.md**, applicable
**examples/EXAMPLES.pl**, **docs/COVERAGE.md**, **docs/NATIVE.md**, tests and
implementation files from the table above. Add explicit migration examples for
removed names, indexing changes, default changes or altered random sequences.

### Update only when the corresponding contract changes

* `Makefile.PL`: new/changed dependencies, minimum Perl, compiler requirements
  or native-header dependencies. Do **not** add a second hard-coded module
  version: VERSION_FROM already reads lib/Math/Rmath.pm.
* `include/Native.h` and descriptor producer: deliberately version an
  incompatible native ABI; a major Perl version alone does not change ABI 1.
* RNG serializers/validators and docs/tests: define backward compatibility or
  rejection/migration for changed state/checkpoint formats. A module major
  version does not automatically change those formats.
* `vendor/R`, `vendor/PROVENANCE.md` and vendoring/reference machinery: update
  only when deliberately upgrading R. A Perl release of 1.00 can still vendor
  R 4.6.2. Follow [VENDORING](docs/VENDORING.md), never just edit R's VERSION.
* `AUTHORS`/license notices: only for real attribution/license changes, retaining
  upstream credits rather than replacing them with the binding author.

### Files not to edit by hand

Do not version-bump generated `Makefile`, `MYMETA.json/yml`, `META.json/yml`,
`Rmath.c`, `build/*`, `blib/*`, bootstrap files or compiled objects/libraries.
Regenerate them by configuring/building. Never rename an old `.so`, `.dll` or
tarball as a substitute for compiling the new version.

### Decimal version examples

```perl
# Incremental release:
our $VERSION = '0.81';

# Alternatively, an intentionally major release:
our $VERSION = '1.00';
```

Choose one version, not both lines. Use 0.80 -> 0.81 -> 0.82 ... -> 0.99 -> 1.00,
and later 1.01 or an intentional 2.00. These are decimal Perl versions, not an
automatic semantic-versioning scheme. Document what a major version breaks.
Versions 0.8, 0.80 and 0.800 are numerically equal; 0.10 is lower than 0.80.
Never publish changed contents under an already published numeric version.

## 6. Validate the exact CPAN release

Optional Dist::Zilla packaging preserves the custom Makefile.PL and existing
version/documentation tools. See [DIST_ZILLA](docs/DIST_ZILLA.md) for setup,
daily development, metadata maintenance and the complete release workflow.
After `dzil build`, validate its exact output using
`perl maint/ci.pl --archive Math-Rmath-VERSION.tar.gz`; `--dist` instead builds
a new MakeMaker archive. End users do not need Dist::Zilla.

1. Finish the source, tests, Changes, documentation and MANIFEST updates above.
2. Reconfigure and use the configured make's `realclean` target, then run a
   fresh build. Do not reuse objects from a different Perl, platform or version.
3. Run the complete checks with the matching R runtime:

```sh
RMATH_RSCRIPT=/absolute/path/to/R-4.6.2/bin/Rscript perl maint/ci.pl
RMATH_RSCRIPT=/absolute/path/to/R-4.6.2/bin/Rscript perl maint/ci.pl --dist
```

4. The `--dist` run checks the actual archive's META.json and safe members,
   extracts it, rebuilds/tests/examples and installs into an isolated prefix.
   Do not silently skip failing tests or use `--notest`.
5. Obtain the actual configured Linux/macOS/Windows CI results. Configuration
   alone is not evidence of platform success. Apply native sanitizer/probe
   checks when the changed code warrants them; see VERIFICATION.
6. Inspect the archive for source, licenses, tests and current docs. No
   credentials, logs, unrelated workspace or compiled binaries belong in it.
7. Hash the final archive, then leave those exact bytes unchanged. Example for
   a major release (POSIX shell):

```sh
sha256sum Math-Rmath-1.00.tar.gz > Math-Rmath-1.00.tar.gz.sha256
sha256sum -c Math-Rmath-1.00.tar.gz.sha256
```

Use an equivalent SHA-256 tool or Digest::SHA on other platforms. Do not add
the archive's own checksum inside that archive: changing it changes the hash.
8. Deliberately commit/tag the intended source only when ready. Tag creation,
   remote pushes and publishing are separate decisions, not automatic effects
   of changing `$VERSION`.

## 7. Upload to CPAN

Confirm your PAUSE account's permissions for **all** bundled package names,
not only Math::Rmath. Public index lookups are not namespace reservations.
Review current guidance at https://www.cpan.org/modules/04pause.html.

Sign in at https://pause.perl.org/ and upload the exact tested source `.tar.gz`.
Optional CPAN::Uploader is a maintainer convenience, not an end-user dependency.
Do not put credentials into this repository or command arguments.

Read the PAUSE indexing report; a successful upload can still fail indexing.
After indexing/mirroring, perform a fresh CPAN-client install for the intended
Perl and check `$Math::Rmath::VERSION`, a distribution call and an RNG call.
Keep the checksum, indexing report and source tag. If a released version needs
a correction, publish a higher version; do not overwrite the old one.

### XS header order and packaging configurations

Keep EXTERN.h, perl.h and XSUB.h before Rmath.h and other system headers in
the XS entry point. Perl's config must establish libc feature visibility
before the first system header, particularly under strict C11. Threaded
Perl's incidental compiler flags can hide a broken include order; the
Dist::Zilla job deliberately also uses non-threaded Perl.

The t/88-xs-header-order.t regression compiles actual generated XS on GNU libc
without incidental command-line feature macros. CBuilder appends configured
ccflags after extra_compiler_flags, so the test cancels feature exposure in
that later position; putting -U_GNU_SOURCE only in extra flags is insufficient.
This is compile-only coverage and does not change Perl's configured ABI.

When adding a temporary-directory build/install step, restore the original
working directory on both success and failure. Use the runner's directory
wrapper rather than allowing File::Temp to attempt cleanup inside its own
temporary directory. The deliberate child-failure case in t/09-dist-zilla.t
checks error preservation and actual directory removal.

## 8. Reporting a problem

Include the module version, OS/architecture, Perl version/thread support,
configured compiler/make, a minimal runnable case and actual/expected results.
For RNG issues include kind, normal kind, seed/checkpoint and interleaved calls.
For numerical issues include exact observations, the reference R version and
whether the oracle is analytical, scaled or a direct runtime result.
For lifecycle issues include views, mutation/out use and callbacks.

Remove secrets and personal data. Distinguish reproduced defects from
unverified platform risks, and do not claim a complete leak audit from a passing
RSS check or disabled-leak-detection sanitizer run.

Further references: [DESIGN](docs/DESIGN.md), [API](docs/API.md),
[USAGE](USAGE.md), [NATIVE](docs/NATIVE.md), [COVERAGE](docs/COVERAGE.md),
[RELEASING](docs/RELEASING.md), [VENDORING](docs/VENDORING.md),
[VERIFICATION](docs/VERIFICATION.md).
