# Updating the vendored R Mathlib sources

**Author:** Dr Suman Khanal

The current pin is **R 4.6.2**, revision **90784**. This procedure is for a
deliberate future upstream upgrade, not an automatic download during module
installation. A Perl module release does not require an R upgrade. Keep the
current pin until the new sources, extraction logic, numerical behavior,
licenses, and supported-platform builds have all been reviewed.

## 1. Establish the upstream identity and license

Use a numbered official release archive, not R-devel, a branch snapshot, or a
moving Git mirror. Current archive:

* <https://cloud.r-project.org/src/base/R-4/R-4.6.2.tar.gz>
* SHA256: `c297040f6392b1dac6e5c0eb398422cfdaedf540ae2205edb9ad0d10cb10ee00`

For a new release, obtain its official URL and confirm its version/revision.
Verify any upstream-published checksums/signatures using their documented
trusted channel. If SHA256 is not independently published, computing one from
your download establishes a reproducibility pin, **not independent proof of
authenticity**. Retain how the archive was obtained and authenticated in the
provenance record. Never download arbitrary URLs from a build hook.

R Mathlib includes GPL-2-or-later code and individual files with retained
notices (including RNG algorithms). Inspect the new archive's COPYING/license
files and all changed source headers. Preserve upstream author/copyright and
license notices, the distribution's COPYING, and the AUTHORS distinction
between the binding author Dr Suman Khanal and upstream contributors.
An author field for the binding does not relicense upstream code.

## 2. Reproduce today's vendor tree before changing it

Run from `perl/Math-Rmath`. Download/build outputs belong outside Git. The
following is a **rehearsal with the existing pin**, not a version bump:

```sh
mkdir -p ../../generated-artifacts
curl --fail --location --proto '=https' \
  https://cloud.r-project.org/src/base/R-4/R-4.6.2.tar.gz \
  -o ../../generated-artifacts/R-4.6.2.tar.gz
perl maint/vendor-r.pl \
  --archive ../../generated-artifacts/R-4.6.2.tar.gz \
  --sha256 c297040f6392b1dac6e5c0eb398422cfdaedf540ae2205edb9ad0d10cb10ee00 \
  --version 4.6.2 --check vendor/R
```

Expected current result: **144 unmodified files**. The helper hashes the archive
first, streams selected regular entries without extracting/following links,
checks VERSION, rejects duplicate/linked selected files, and compares both
contents and the complete selected-file set. Missing, modified, and obsolete
extra files fail. No network access occurs inside the helper.
The two standalone reference C files are retained at the user's request.
The R version, archive checksum and upstream file bytes have not changed.
Earlier reports counted 174 files before removing 30 unused R_ext headers;
historical verification counts are not rewritten.

The helper needs only core Perl modules, including Digest::SHA, Archive::Tar
and gzip support. `curl` is only one way to download the archive; a browser or
another trusted HTTPS client is fine. The upstream R tarball itself is not
included in the Perl distribution.

## 3. Source selection is deliberate

`maint/vendor-r.pl` is the executable selection specification:

| Upstream-relative files | Purpose |
| --- | --- |
| `VERSION`, `SVN-REVISION` | Exact release identity |
| Top-level `src/nmath/*.c`, `*.h`, `Makefile.in`, `Makefile.win` | Original Mathlib kernels, dependencies and build manifests |
| `src/nmath/standalone/{README,test.c,sunif.c,Makefile.in,Makefile.win,libRmath.pc.in}` | Original source manifest and provenance/build reference; test/RNG reference files retained as requested |
| `src/include/Rmath.h0.in` | Public Mathlib header template |
| `src/include/R_ext/{Boolean.h,Print.h,Random.h,RS.h}` | Exact standalone header dependency set |
| `src/include/R_ext/Makefile.in` | Retained upstream build reference; not invoked |
| `src/main/RNG.c` | Original uniform RNG kernels and seed logic |
| `src/library/base/R/TAOCP.R` | Original Knuth initialization reference |
| `src/library/parallel/src/rngstream.c` | CMRG stream/substream jump matrices |

Selection is not an instruction to compile every retained file. The build
reads `SOURCES_NMATH` from upstream's standalone Makefile and uses this binding's
owned RNG implementation rather than standalone's example uniform generator.
The standalone test.c demonstration and sunif.c alternative RNG are retained
for upstream reference, not compiled into the binding. Do not remove snorm.c:
include/rng.h includes it directly.
All 120 top-level Mathlib C files match the standalone kernel list; 119 become
separate objects. RNG.c and rngstream.c supply generated kernels/matrices.
The ordinary uniform adapters call upstream dunif/punif/qunif/runif, so those
four files are not redundant either.

The retained upstream Makefiles are unmodified references, not an independently
buildable full R source tree. Before changing source selection, compare the
standalone kernel manifest, direct C includes and configure-time extraction
inputs. Vendoring fixtures assert retention of test.c/sunif.c;
t/01-vendored-release.t checks the retained kernel set and generation inputs.

### Header dependency audit

The standalone binding's current active R_ext dependencies are Boolean.h,
Random.h, RS.h and Print.h. The compiler's dependency output across the binding
translation unit and all separately compiled kernel objects confirms this on
the tested Linux build. Random.h includes Boolean.h; nmath.h includes RS.h and
Print.h. The 30 other R_ext headers were removed from the selected vendor tree;
no R interpreter, graphics or BLAS/LAPACK implementation was removed or linked.

VERSION identifies the pin and generates R_VERSION_STRING; SVN-REVISION is
provenance; Rmath.h0.in generates the required public Mathlib header. R_ext's
Makefile.in is an upstream reference, not a build script invoked by this module.
Interpreter/graphics headers such as Altrep.h, GraphicsDevice.h, GraphicsEngine.h,
QuartzDevice.h and GetX11Image.h are not needed by this standalone build.
Some headers appear only in inactive non-standalone preprocessor branches, so
textual include searches alone overestimate the active dependency set.

maint/vendor-r.pl explicitly allowlists these four headers and requires each
before staging. Its fixtures include all 30 removed headers to prove they
are not restored, and reject archives missing any required header before
creating output. Lexically unsafe paths are rejected before selection.
test.c and sunif.c remain retained, as do VERSION, SVN-REVISION and Rmath.h0.in.

For future upgrades, regenerate compiler dependency output across the binding
and all standalone kernel objects (using their normal build flags and -M/-MM
or the compiler's equivalent). Update the allowlist and its tests together
if upstream adds a dependency. Do not edit upstream includes or restore the
entire header tree just to hide a missing-dependency failure.

The local clean build verifies this selection on Linux. Hosted Windows/macOS
CI results are still necessary before claiming cross-platform verification.

For a future R release, inspect new includes, renamed/deleted files, standalone
manifest changes, new RNG kinds, and dependencies outside these patterns.
Update selection/extraction logic **only after reviewing the new dependency
graph**. Existing patterns cannot prove a future release needs no extra files.

Do not copy a new tree over an old one: removed headers must not survive.
Do not hand-edit upstream kernels to hide incompatibilities. Keep necessary
binding adaptations in bridge/dispatch code; if an upstream patch is genuinely
unavoidable, record its exact diff, rationale, base checksum and tests, and
adjust the unmodified-source verification policy explicitly.

## 4. Stage a candidate without changing the active pin

Use the chosen release/version/checksum in place of the rehearsal values:

```sh
perl maint/vendor-r.pl \
  --archive ../../generated-artifacts/R-4.6.2.tar.gz \
  --sha256 c297040f6392b1dac6e5c0eb398422cfdaedf540ae2205edb9ad0d10cb10ee00 \
  --version 4.6.2 --output ../../generated-artifacts/vendor-R-candidate
```

The output directory must **not already exist**. Choose a fresh directory for
each attempt. The helper will not replace `vendor/R` for you. Run `--check`
against the staged directory with the same arguments, review additions/removals
and source diffs against the active tree, and review upstream licensing from the
full archive. The staging helper deliberately does not infer license approval.

After the candidate is approved, replace the active tree with the complete
staged tree in a clean version-controlled branch. Keep the old tree available
through version control, not by leaving obsolete files in the new vendor tree.
Run the checker against the active tree again. Update:

* `vendor/PROVENANCE.md`: official URL, archive hash, release/revision/date,
  selection changes, license review, and any explicitly maintained patch.
* Pinned identity assertions in `t/01-vendored-release.t` and reference version
  expectations in `t/60-r-reference.t`.
* New/removed vendor files in MANIFEST, without dropping binding/docs/tests.
* Relevant API/DESIGN/USAGE compatibility statements and Changes.
* The module version for the eventual Perl release, independently of R VERSION.

## 5. Regenerate, do not edit generated files

Start with a clean checkout or run the current make program's `realclean`
target before replacing/rebuilding the sources. `perl Makefile.PL` then
regenerates:

* `build/Rmath.h` from the upstream template and VERSION.
* `build/config.h`, `build/Rconfig.h` for the standalone binding.
* `build/rng-kernels.h` by extracting the original RNG kernels.
* `build/jump-matrices.h` from parallel's original stream source.
* `build/dispatch.h` from the binding API registry.

MakeMaker/xsubpp also generates Makefile, MYMETA files, `Rmath.c`, objects and
the native extension. These are machine/build outputs, not hand-maintained
vendored sources. Never "fix" an upstream extraction failure by editing the
generated header: revise the source extractor and its tests. It deliberately
fails if expected upstream markers disappear. Build the candidate with the
actual intended Perl/compiler; passing header generation alone is not enough.

## 6. Compare old and new R runtimes explicitly

For an upstream upgrade, keep independent installations of the previous R
release and the candidate R release, including stats/parallel and Rscript.
Building a full R runtime has **additional upstream build requirements** beyond
those needed to install this Perl binding; consult that release's R Installation
and Administration manual. It is not an end-user module dependency.

Before the upgrade, retain the old binding/old-R test results and seeded fixtures.
After the upgrade:

1. Run `perl maint/ci.pl` with `RMATH_RSCRIPT` pointing to the candidate release's
   **absolute** Rscript path. The test checks its reported version.
2. Use a separate clean checkout of the previous binding to reproduce its tests
   against the old R runtime. Do not point one checkout's pinned suite at the
   wrong R and treat a version failure as numerical evidence.
3. Compare per-case results, seed state encodings and seeded sequences for all
   seven built-in kinds, kind switches, CMRG jumps, distribution tails and
   noncentral paths, special functions, and additional vector algorithms.
4. Investigate differences using upstream NEWS/source and analytical identities.
   Do not rewrite golden values solely to make the new suite pass.
5. Preserve intentional exceptions: mathematical large-offset variance,
   mixed-size Wilcoxon cache invalidation, zero-based order/argsort, strict
   recycling, and composite random-stream consumption. Re-evaluate whether
   upstream fixed a known defect; do not assume every old R defect persists.

For the current release:

```sh
RMATH_RSCRIPT=/absolute/path/to/R-4.6.2/bin/Rscript perl maint/ci.pl
RMATH_RSCRIPT=/absolute/path/to/R-4.6.2/bin/Rscript perl maint/ci.pl --dist
```

The latter verifies the actual source archive and an isolated installation,
not merely the working tree. Run the Linux/macOS/Windows CI matrix and review
actual results; OS-specific C precision/library differences matter. Keep
reference R builds, original tarballs, compiler outputs and test logs outside
Git. Commit the small selected source files, provenance, code/docs/tests, and
MANIFEST changes together. Never commit generated libraries or a full R build.

No source upgrade or CPAN upload is performed merely by following the
documentation links. Publishing remains a separate deliberate action.
