# Developing and releasing Math::Rmath with Dist::Zilla

**Author:** Dr Suman Khanal

Dist::Zilla is an optional maintainer tool for assembling distributions and
metadata. It does not replace the C/XS build or change numerical behavior.
The shipped Makefile.PL still works without Dist::Zilla. Nothing in dist.ini
uploads, creates tags, pushes commits, rewrites versions or downloads R sources.

All commands below run from the distribution root: perl/Math-Rmath in the
workspace, or Math-Rmath-VERSION after extracting a source archive.

## 1. What owns each responsibility?

| Responsibility | Authoritative source/tool |
| --- | --- |
| Decimal module version | lib/Math/Rmath.pm; maint/prepare-release.pl updates it |
| Release notes | Changes; write Unreleased notes before preparation |
| README/current-version blocks/workflow | maint/update-docs.pl and maint/templates |
| Compiler flags, generated native headers, object rules, installation | Makefile.PL and maint/configure.pl |
| Installation requirements | Literal prerequisite declarations in Makefile.PL, mirrored in dist.ini and checked by t/09-dist-zilla.t |
| Distribution metadata and assembly | Explicit plugins in dist.ini |
| Exact archive rebuild/test/install validation | maint/ci.pl --archive FILE |
| Upstream R upgrade | maint/vendor-r.pl and docs/VENDORING.md |
| Tags, PAUSE upload and external publication | Deliberate manual actions |

The configuration uses VersionFromModule and MakeMaker::Custom. Do not add
another version provider, standard MakeMaker, an unfiltered @Basic bundle,
README generation or automatic changelog rewriting alongside these owners.
COPYING and upstream notices are retained, not regenerated.

## 2. Install maintainer prerequisites

Use Perl 5.36+, its matching C11 compiler/make/headers, and the normal module
build requirements described in RELEASING.md. Then, on your own machine:

```sh
cpanm Dist::Zilla Dist::Zilla::Plugin::MakeMaker::Custom Dist::Zilla::Plugin::VersionFromModule
dzil --version
```

The two plugins are supplied by Dist-Zilla-Plugins-CJM. A CPAN client normally
installs their dependencies. Core cpan can be used instead of cpanm. These
tools are develop-phase prerequisites only: users installing the release
from CPAN do not need them. An installed R is also not an end-user dependency.

Use a local Perl library prefix if administrator installation is unsuitable;
activate that prefix in the same shell running dzil. In a Nix environment,
the dzil executable can have its own library search path: a module visible
to one Perl is not necessarily visible to another. Install/load the CJM
plugins for the interpreter used by dzil; do not mix Perl ABIs.

In this workspace the optional CJM tools were installed under the ignored
generated-artifacts/dzil-tools prefix. From perl/Math-Rmath, use:

```sh
PERL5LIB="$PWD/../../generated-artifacts/dzil-tools/lib/perl5${PERL5LIB:+:$PERL5LIB}" dzil build
```

Use the same prefix for dzil test/authordeps in this workspace. That local
tool directory is not shipped in the module: on a fresh machine install the
tools above or activate your own local-library prefix.

For direct reference tests, install R 4.6.2 and set RMATH_RSCRIPT to the
absolute Rscript path. Tests report/skip reference coverage if it is absent;
do not describe a skipped R comparison as having passed.

## 3. Everyday feature development

1. Add a regression test before fixing a bug or changing behavior.
2. Implement the change in the appropriate Perl, XS or native helper layer.
   Registry entries drive generated distribution wrappers; do not edit the
   generated dispatch headers.
3. Update API.md, DESIGN.md, USAGE.md and examples when the contract changes.
4. Write user-visible additions/fixes/migrations under Unreleased in Changes.
5. Add new distributable files to MANIFEST for the MakeMaker path. The dzil
   gather policy must also admit any new top-level source area.
6. Refresh generated documentation, configure, build and test:

```sh
perl maint/update-docs.pl
perl Makefile.PL
make
make test
perl -Mblib examples/EXAMPLES.pl
```

Use Perl's configured make on your platform (`perl -V:make`), not necessarily
the literal Unix make command. Use your ABI-matched Strawberry toolchain on
Windows. You do not need dzil build after every small XS edit.

## 4. What gets packaged?

GatherDir admits only lib, include, vendor, maint, t, docs, examples, the named
workflow, and explicitly named root files. Additional filters remove known
objects/libraries, build trees, caches, logs, local credential filenames and
old archives. New arbitrary root files are excluded until explicitly admitted.
This is a packaging guard, not secret scanning: inspect the final inventory.

The checked-in MANIFEST remains the MakeMaker inventory. Dist::Zilla does not
gather that file; its Manifest plugin generates a fresh MANIFEST in the build
tree, including its generated META files. It leaves the checkout's inventory
unchanged. There must be no duplicate metadata/manifest generators.

No built Rmath.c, generated build headers or binary libraries are shipped.
Native generated files are rebuilt by perl Makefile.PL. Source R files are
packaged verbatim; building never fetches a new R release.

## 5. Build and test without releasing

Refresh documentation first. Building does not automatically repair stale
documentation or promote release notes:

```sh
perl maint/update-docs.pl --check
dzil build
dzil test
```

The tarball is Math-Rmath-VERSION.tar.gz and the normal build tree is
Math-Rmath-VERSION. Never hand-edit the generated tree; modify the checkout
and rebuild. If an existing output directory prevents a build, remove only
that generated directory after confirming it contains no work you need.
With Dist::Zilla 6.030, `dzil build --in DIRECTORY` creates a directory only,
even with --tgz; use ordinary `dzil build` when you need the upload archive.

On a POSIX shell, include runtime comparisons with:

```sh
RMATH_RSCRIPT=/absolute/path/to/R-4.6.2/bin/Rscript dzil test
```

On PowerShell, set `$env:RMATH_RSCRIPT` before running dzil. Native compiler
and narrow-format probe constraints still apply; do not change the Perl/XS
long-double ABI to simulate another platform.

dzil test is useful but is not the final installed-source-archive gate:

```sh
RMATH_RSCRIPT=/absolute/path/to/R-4.6.2/bin/Rscript \
    perl maint/ci.pl --archive Math-Rmath-0.81.tar.gz
```

Substitute the actual current version. This reads the supplied tarball,
validates its paths and META, extracts it into a fresh temporary directory,
builds/tests/runs examples, installs into an isolated prefix, performs an
installed-module/header smoke check and checks metadata parity. It does not
call make dist or silently replace your supplied archive.
It executes the extracted distribution's build/test code: run this only on
trusted source archives. Path and metadata validation do not sandbox Perl.

The existing alternative remains available:

```sh
perl Makefile.PL
perl maint/ci.pl --dist
```

That builds and checks a MakeMaker archive. It is not evidence about an
earlier dzil archive with different bytes.

## 6. Prepare your next decimal version

For a later incremental release, for example 0.81:

```sh
perl maint/prepare-release.pl --version 0.81 --dry-run
perl maint/prepare-release.pl --version 0.81
perl maint/update-docs.pl --check
```

The preview writes nothing. The real command promotes your nonempty Unreleased
notes into a dated release entry, updates the sole module version and managed
documentation, and creates the versioned release checklist. It refuses equal
or lower versions and existing target checklists. Choose 1.00 for an intended
major release; document incompatible changes and migration instructions.

Do not add a version line to dist.ini. Do not manually edit XS_VERSION,
generated Makefiles, MYMETA or generated build directories. Reconfigure/rebuild
after a version change so Perl and the compiled XS version agree.

If the first 0.80 has never been uploaded and you retain it, finalize its
dated Changes entry manually: the preparation tool intentionally will not
prepare the same version again. Once a version has been uploaded, corrections
require a higher version. The pinned R version is independent of this number.

## 7. Release checklist and upload

1. Finish features/tests/docs and finalize the versioned Changes entry.
2. Review source changes and update MANIFEST. Refresh/check generated files.
3. Run focused tests, the full suite, and direct R comparisons as appropriate.
4. Check actual Linux/macOS/Windows CI results. Configured jobs are not proof
   that hosted builds have run or passed.
5. Run dzil build and validate that exact tarball with --archive.
6. Inspect its file list, META.json, author, license, prerequisites and notices.
   Confirm developer tools occur only in develop prerequisites.
7. Record the final tarball SHA256 outside the archive. Do not modify it after
   checking. Keep the source commit and verification results.
8. Deliberately commit/tag the reviewed source when ready; tagging/pushing and
   publishing remain separate actions. Verify PAUSE namespace permissions.
9. Upload the tested tar.gz manually at https://pause.perl.org/. Do not upload
   the build directory or a compiled library. Read the indexing report and
   perform a fresh CPAN-client install once indexing/mirroring finishes.

For example, on Linux:

```sh
sha256sum Math-Rmath-0.81.tar.gz > Math-Rmath-0.81.tar.gz.sha256
sha256sum -c Math-Rmath-0.81.tar.gz.sha256
```

Use an equivalent SHA256 tool elsewhere. Store PAUSE credentials outside the
repository. This configuration deliberately has no release/upload/tag/push
plugins: dzil release is not the supported workflow. Only add those plugins
after separately deciding their credentials, confirmation and CI policies.

## 8. Adding dependencies or changing the package layout

Update the correct phase in Makefile.PL and the corresponding dist.ini section.
Keep end-user runtime requirements minimal; test tools belong in test, release
tools in develop. t/09-dist-zilla.t compares declarations and tests metadata
failures. --archive also validates the generated archive's actual metadata.
Do not enable broad AutoPrereqs scans over vendor, examples and maint scripts.

For a new top-level directory, update GatherDir's explicit policy, MANIFEST,
and the gather-policy tests. Keep upstream directories excluded from PAUSE
indexing through MetaNoIndex and the existing Makefile metadata.

## 9. CI and troubleshooting

If an extracted archive fails with an unknown sigjmp_buf type, inspect XS
header order rather than blaming Dist::Zilla's metadata. Perl headers must
precede Rmath.h and system headers so Perl's config can expose libc features
before strict-C11 feature selection happens. The non-threaded packaging job
intentionally catches reliance on flags that threaded Perl happens to supply.
See t/88-xs-header-order.t for the compile regression and t/09-dist-zilla.t
for failure-path cleanup checks. The runner preserves the original child error
while leaving temporary directories before cleanup.

See [CI_PORTABILITY](CI_PORTABILITY.md) for CRLF preservation, Windows-safe
subprocess/archive fixtures and the exact diagnostics to provide for a failure.

The existing matrix retains normal builds on Linux, macOS and Windows.
An additional Linux packaging job installs dzil/CJM, builds a dzil archive,
validates the exact archive and retains it as a downloadable CI artifact.
Hosted results are not inferred from local verification.

* **Plugin not found:** install the CJM plugins for the Perl running dzil.
* **Missing Perl headers/compiler:** install the ABI-matched native toolchain.
* **Stale documentation:** edit maint/templates or source metadata as appropriate,
  then run update-docs.pl; do not patch generated README blocks alone.
* **Prerequisite mismatch:** update both explicit declarations and rerun tests;
  do not disable metadata validation.
* **Missing source:** check MANIFEST and the gather allowlist independently.
* **Bootstrap/version mismatch:** rebuild with one Perl after preparing a version.
* **R comparisons skipped:** set an absolute RMATH_RSCRIPT and inspect reported
  runtime version.
* **No upload from dzil release:** intentional; use the manual release checklist.
