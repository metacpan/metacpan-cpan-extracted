# Math::Rmath 0.80 — CPAN release preparation

**Author:** Dr Suman Khanal  
**Prepared:** 2026-12-05  
**Status:** prepared source release; not uploaded to PAUSE/CPAN.

## Release identity

* Module/distribution: Math::Rmath / Math-Rmath.
* Version and intended archive: `0.80`, `Math-Rmath-0.80.tar.gz`.
* Minimum Perl: 5.36; matching development headers, C11 compiler and make.
* Vendored upstream: R 4.6.2, unchanged.
* Read-only native borrowing ABI: version 1, unchanged.
* License: GPL-2-or-later, retaining original upstream notices.
* CPAN metadata's `stable` means a normal indexed release, not production
  certification or evidence of actual testing on every platform.

The authoritative version is in lib/Math/Rmath.pm. XSLoader, MakeMaker metadata
and archive naming derive from it. The earlier unpublished `0.8` archive has
been superseded by the `0.80` preparation. They are numerically equal: this
format change could not be used as an upgrade if `0.8` were already published.
Rebuild from source; never rename an old binary/archive to change its version.

## Features and compatibility

Native binary64 vectors preserve NA separately from NaN. Indices are zero-based;
order/argsort return positions, and sort returns values. The sole RNG class is
Math::Rmath::RNG. Inversion remains the normal default, five built-in normal
algorithms are supported, and sampling uses Rejection, not Rounding.
Explicit callbacks and complete Box-Muller checkpoints are documented.

Numerical corrections include mixed-size Wilcoxon cache invalidation,
overflow-safe finite uniform intervals and range-independent sum/mean,
variance/SD and even medians. Vector reductions use the documented analytical
policy where R's rounded intermediates disagree.

The version-format change does not change algorithms, seeded streams,
state/checkpoint formats, native ABI or defaults. CONTRIBUTION.md now explains
the architecture, contribution workflow and exact files to change for future
incremental or major releases. See Changes and USAGE/API for full details.

## Local verification and release tools

The subsequent merged-source refresh includes automatic overflowing multinomial
weight normalization and its production-helper probes, expanded remainder/
log-sum regressions, and actual native floating-point format reporting in CI.
It also includes docs/CONTRIBUTOR_EXAMPLES.md and the self-checking
examples/NUMERICAL_CONTRIBUTIONS.pl, which the normal suite runs.
The remainder/log-sum additions are tests/diagnostics, not replacement
algorithms. Previously recorded counts describe their earlier snapshots.

The unpublished 0.80 preparation now also includes maint/update-docs.pl,
maint/prepare-release.pl, their templates and the hidden
.github/workflows/perl-rmath.yml. See CONTRIBUTION/RELEASING for usage.
The added maintenance checks run in temporary fixtures; they do not bump this
checkout or upload a release.

Run from the distribution directory with the ABI-compatible compiler/make:

```sh
perl Makefile.PL
RMATH_RSCRIPT=/absolute/path/to/R-4.6.2/bin/Rscript perl maint/ci.pl
RMATH_RSCRIPT=/absolute/path/to/R-4.6.2/bin/Rscript perl maint/ci.pl --dist
```

The first command sequence builds/tests/examples and checks author/version
metadata. The archive check validates the actual META.json and safe entries,
extracts that archive, rebuilds/tests it, and installs into an isolated prefix.
Release tests validate decimal formatting, prerequisites, dated Changes,
current docs/checklist, CONTRIBUTION.md and module POD.

The clean 0.80 preparation passed 2,064 checks/subtests in 21 files and 124
example assertions on Linux x86_64/threaded Perl 5.40.0 with R 4.6.2.
See VERIFICATION.md for results and prior native sanitizer,
narrow-long-double probe and exact-rational evidence. Native numerical code is
unchanged by this preparation; no new full leak audit is implied.

End users need no installed R, external libRmath, Fortran, Node.js, Python or
non-core CPAN runtime dependency. Source installation requires a matching Perl
development toolchain. Maintainer R comparisons need the matching runtime.

## Namespace preflight and remaining upload gates

On 2026-12-05, public CPAN 02packages.details/06perms indexes contained no
matching entries for Math::Rmath, Math::Rmath::RNG, Math::Rmath::Registry,
MathVector, Rmath, X::Rmath and its InvalidArgument/Domain/Unsupported
subclasses. MetaCPAN lookups also returned no current module documents.
This snapshot is not a reservation or proof of your PAUSE account's rights.
Recheck every bundled namespace immediately before upload.

Before uploading:

1. Obtain actual results from the configured Linux/macOS/Windows GitHub matrix.
   Local verification covers Linux, not actual Windows/macOS/32-bit execution.
2. Review remaining leak-audit and workload-specific qualification limits.
3. Confirm the PAUSE author account and all bundled namespace permissions.
   No author email, PAUSE ID or repository URL was invented for this package.
4. Review the exact archive/checksum; do not modify it after choosing its hash.
5. Deliberately create the intended source commit/tag. No tag, remote push,
   GitHub Release, PAUSE upload or registration is performed automatically.

## Upload and next version

At https://pause.perl.org/, use **Upload a file to CPAN** to upload the tested
Math-Rmath-0.80.tar.gz. The optional CPAN::Uploader CLI is a maintainer tool,
not a runtime dependency. Never put PAUSE credentials in source or commands.
Review PAUSE's indexing report, then test a fresh CPAN install and confirm
$Math::Rmath::VERSION prints 0.80. Retain the checksum, upload report and tag.
An upload is not proof of indexing; published code must not be replaced under
the same version with different contents.

Next incremental version: 0.81. An intentionally major release can be 1.00;
do not use 0.8, 0.800 or 0.10 as successors to 0.80.

Official upload guidance: https://www.cpan.org/modules/04pause.html

See CONTRIBUTION.md for architecture and file-by-file major-change instructions,
and RELEASING.md for complete CPAN, toolchain, tagging and vendoring procedures.
