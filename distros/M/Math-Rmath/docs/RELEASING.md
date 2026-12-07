# Maintaining and releasing Math::Rmath

**Author:** Dr Suman Khanal

This guide covers the Perl distribution, not the unrelated JavaScript
workspace. Run commands from `perl/Math-Rmath` unless stated otherwise.
Current local verification is Linux; GitHub Actions must establish the actual
macOS/Windows results. A configured CI job is not evidence that it has passed.
<!-- BEGIN RMATH:release -->
The current distribution version is **0.80**; see [its release checklist](RELEASE-0.80.md).
<!-- END RMATH:release -->
See [CONTRIBUTION.md](../CONTRIBUTION.md) for the architecture and the
file-by-file checklist for feature, breaking API and major release changes.

## Installation prerequisites for end users

This is an XS extension: a source install compiles C. The user's machine needs:

| Requirement | Why / how to check |
| --- | --- |
| Perl **5.36 or newer**, including development headers and core ExtUtils tools | `perl -V`; XS generation and linking use that Perl's ABI |
| A **C11 compiler**, normally GCC or Clang | `perl -V:cc`; compiler and C runtime must match Perl |
| Perl's configured make program | `perl -V:make`; often `make`, `gmake`, or Strawberry's `gmake`/`dmake` |
| Standard C headers/libraries and the platform math library | Normally supplied by the development toolchain; Unix links `libm` |
| A CPAN client and network access when downloading | Core `cpan` is sufficient; `cpanm` is optional |

No installed R, external libRmath, Fortran compiler, Node.js, Python, PDL, or
non-core CPAN runtime package is required. Core Perl dependencies used by the
build/tests include ExtUtils::MakeMaker/ParseXS/CBuilder, Config, Exporter, Scalar::Util,
Test::More, CPAN::Meta, Pod::Simple, JSON::PP, File::Temp, Archive::Tar and its gzip support. Maintainer
vendoring also uses core Digest::SHA and Getopt::Long. A stripped-down Perl
installation may need its OS's matching core/development packages restored.
Creating a release with `make dist` additionally needs the `gzip` command.
Do not confuse maintainer tools such as CPAN::Uploader with runtime requirements.

Typical machine setup (instructions for users' own machines, not commands
to run inside the Replit workspace):

* **Debian/Ubuntu:** install `build-essential`, `perl`, and the matching
  `libperl-dev` package. Check `perl -V:version`; an older system Perl must be
  upgraded separately.
* **Fedora/RHEL-like:** install GCC, make, `perl-devel`, and
  `perl-ExtUtils-MakeMaker` matching the selected Perl.
* **macOS:** install Xcode Command Line Tools (`xcode-select --install`) and a
  separately maintained Perl 5.36+ if the OS Perl is older. Build against that
  Perl, not one Perl's headers and another Perl's binary. Clang is acceptable;
  GCC specifically is not mandatory.
* **Windows:** use Strawberry Perl 5.36+ and its own shell/PATH/toolchain.
  Confirm `where perl`, `perl -V:cc`, and `perl -V:make`. Avoid selecting Git
  Bash's Perl or mixing MSVC with a GCC-built Perl.

### Install a published release from CPAN

First ensure the release is actually published under this namespace. These
instructions do not assert that this checkout has already been uploaded.

```sh
cpan Math::Rmath
```

Alternatively, if App::cpanminus is installed:

```sh
cpanm Math::Rmath
```

Use the client belonging to the intended Perl. For example `perl -MCPAN -e
'CPAN::Shell->install("Math::Rmath")'` uses the running interpreter.
The client normally runs tests; R comparisons skip unless configured.
Do not use `--notest` to hide an installation failure.

### Install a downloaded source archive without administrator privileges

Verify the download checksum against a trusted release record, extract into a
fresh directory, and enter it. On Linux/macOS, for a user-local prefix:

```sh
perl Makefile.PL INSTALL_BASE="$HOME/perl5"
make
make test
make install
```

Expose the prefix's library directory, for example
`export PERL5LIB="$HOME/perl5/lib/perl5${PERL5LIB:+:$PERL5LIB}"`.
Perl also searches the appropriate architecture subdirectory beneath that
library root. On Windows use the configured make and an absolute writable
prefix, for example `perl Makefile.PL INSTALL_BASE=C:/Users/you/perl5`, then
set PERL5LIB to that prefix's `lib/perl5`. Do not copy only `.pm` files: the
compiled extension and installed native header must travel with them.

Verify after installation, outside the build directory:

```sh
perl -MMath::Rmath -e 'print "$Math::Rmath::VERSION\n"; print Math::Rmath::pnorm(0)->to_scalar,"\n"'
```

Expected second line: `0.5`. That shell quoting is POSIX; use appropriate quoting
in Windows Command Prompt. An ABI/bootstrap mismatch means the `.pm` and
extension do not match: cleanly rebuild/reinstall for that Perl.

## 1. Add or improve a feature

For the optional Dist::Zilla workflow, see [DIST_ZILLA](DIST_ZILLA.md).
It retains the existing XS build, decimal version preparation and README
generator. Use `maint/ci.pl --archive FILE.tar.gz` to verify a supplied archive
without replacing it; the original `--dist` path remains supported.

1. Add a regression test showing the new behavior or defect in `t/`.
2. For Mathlib wrappers, extend `lib/Math/Rmath/Registry.pm` and the applicable
   validation/dispatch code. `perl Makefile.PL` regenerates native dispatch.
   Additional vector/RNG features may also require XS and native header changes.
   Do not modify vendored R kernels casually; preserve provenance and licensing.
3. Update `docs/API.md` for precise arguments and results, `USAGE.md` for user
   examples, and `examples/EXAMPLES.pl` if the walkthrough should demonstrate it.
4. Explain user-visible additions, fixes, behavior changes, and migrations under
   `Unreleased` in `Changes`. Do not merely list implementation filenames.
5. Add new distributable files to `MANIFEST`. Generated binaries, build caches,
   logs, and compiled libraries do not belong in the source distribution.
6. Run the build, tests, examples, and CI below. For numerical changes, also run
   comparisons using the actual pinned R runtime.

See [COVERAGE](COVERAGE.md) for the public inventory. New registry entries are
automatically exercised by `t/91-public-api.t`; give them meaningful fixture
parameters and independent mathematical/R oracles too. New explicit vector/RNG
methods must be added to the inventory guard and behavior tests. Every new
USAGE fenced Perl block is executed by `t/93-usage-examples.t`.

Keep public examples on `Math::Rmath::RNG`, not a second RNG namespace.
Do not claim that separately seeded objects guarantee disjoint streams:
use the CMRG stream APIs when stream allocation is required.

## 2. Versions: one authoritative module version

<!-- BEGIN RMATH:versioning -->
The authoritative module version is in lib/Math/Rmath.pm:

```perl
our $VERSION = '0.80';
```

VERSION_FROM and XSLoader use that same value. Generated Makefiles,
MYMETA/META, Rmath.c and binaries must not be version-bumped by hand.
Keep two-place decimal versions: the next incremental release can be
0.81. An intentionally major release can use a higher integer part,
such as 1.00 after the 0.xx series, with explicit migration notes.
Decimal Perl versions are not an automatic semantic-versioning scheme;
0.8 and 0.80 are equal, and 0.10 is lower than 0.80.

Write real notes under Unreleased, then preview and apply:

```sh
perl maint/prepare-release.pl --version 0.81 --dry-run
perl maint/prepare-release.pl --version 0.81
```

Use --date YYYY-MM-DD if you need an explicit date; otherwise the local date
is used. Preparation requires a greater version than both the current module
and recorded release history, refuses an existing target checklist, promotes
Unreleased notes, creates a blank new release checklist, refreshes managed
documentation/workflows and adds the checklist to MANIFEST.
It does not build, run tests, create tags, push or upload.

For documentation without a version change:

```sh
perl maint/update-docs.pl
perl maint/update-docs.pl --check
```

README's source is maint/templates/README.md.in. Other documents only have
explicitly marked current-metadata blocks regenerated. Edit prose outside
those blocks normally. Do not remove/duplicate the markers. Historical test
results and earlier release checklists are never rewritten as new evidence.

The decimal policy and current release tests intentionally describe normal
public releases. Underscore developer releases require an explicit future
policy/tooling change; do not bypass the checks by renaming an archive.
<!-- END RMATH:versioning -->

### Module version versus upstream R version versus native ABI

These are separate:

* `$VERSION`: this Perl distribution; bump it for a new module release.
* `vendor/R/VERSION`: the vendored R source release. Leave it at `4.6.2` unless
  deliberately upgrading upstream, including source checksums, provenance,
  reference runtime, tests, and documentation.
* Native descriptor `abi_version`: the native borrowing contract in
  `include/Native.h`. Do not bump it for every module release. A breaking
  descriptor/ownership change requires an explicit ABI decision and migration.

After any XS version change, rebuild the extension. Mixing a new `.pm` with an
old shared library can cause a bootstrap version mismatch.

## 3. Build with the running Perl's toolchain

Portable CI commands:

```sh
perl maint/ci.pl
perl maint/ci.pl --dist
```

The first configures, builds, runs `make test` (using Perl's configured make),
runs the self-checking walkthrough, and validates author/version metadata.
The second builds the source archive, validates regular entries/no links or
traversal, extracts that actual archive into a
temporary directory, and runs the same build/tests/examples/metadata checks
there. It also installs into an isolated temporary INSTALL_BASE and verifies
the installed module, native extension, RNG, and Native.h outside the build
directory. It does not install into the system Perl. It replaces an existing
archive of the same local version.
The example count can grow as examples are added; a fixed count is not a
release requirement.

On Linux/macOS the manual equivalent is usually:

```sh
perl Makefile.PL
make
make test
perl -Mblib examples/EXAMPLES.pl
perl maint/ci.pl --dist
```

On Windows use Strawberry Perl and the make tool reported by:

```sh
perl -MConfig -e "print $Config{make}"
```

That command is intended for Windows Command Prompt; in PowerShell use single
quotes around the Perl expression to prevent `$Config` interpolation.
Use `gmake` or `dmake` as reported, not a random system make. MSVC is not the
configured CI target. `maint/ci.pl` avoids needing to choose make manually.

After changing Perl, compiler, or platform, start from a clean checkout.
For a local version bump, run the existing make tool's `realclean` target,
then configure and build again. Do not carry `.o`, `.obj`, `.so`, or `.dll`
files between Perls or operating systems.

For reference conformance on Linux/macOS:

```sh
RMATH_RSCRIPT=/absolute/path/to/R-4.6.2/bin/Rscript perl maint/ci.pl
```

The ordinary CI matrix does not install R: direct reference tests skip if the
reference executable is absent. If supplied, its reported version must match
the pinned reference version; a mismatch fails rather than silently skipping.
The remaining
native tests and seeded fixtures still run. Before publishing numerical/RNG
changes, run the reference suite against the actual required R runtime.

## 4. GitHub Actions matrix

The active repository-root workflow is `.github/workflows/perl-rmath.yml`.
The module's source archive now includes its own hidden `.github/workflows`
copy, so standalone repositories can use the same matrix. Its canonical source
is `maint/templates/github-actions.yml`; `update-docs.pl` generates the module
copy and this workspace's repository-root mirror. Check hidden files when
browsing an extracted archive.

For a standalone GitHub repository, put the distribution's **contents** at the
repository root, including `.github`. A workflow left beneath an enclosing
Math-Rmath-* folder or perl/Math-Rmath subtree does not run by itself.
The root workflow detects either supported layout. Ensure it is committed
and Actions is enabled for that repository. This task does not trigger hosted
jobs or prove their Windows/macOS results.
It runs on module/workflow changes in pushes and pull requests, on `v*` tag
pushes, and manually through GitHub's Actions tab.

It tests six combinations:

| OS | Perl versions | Toolchain |
| --- | --- | --- |
| Linux | 5.36 and latest available Perl 5 | Matching configured C compiler/make |
| macOS | 5.36 and latest available Perl 5 | Matching configured C compiler/make |
| Windows | 5.36 and latest available Perl 5 | Strawberry Perl's compiler/make |

The latest Perl 5 selection is intentionally rolling. Other versions can be
added to the matrix if more compatibility coverage is needed.
The setup action ignores `distribution: strawberry` outside Windows.
Thread support is enabled so the ithread regression checks run where available.
Fail-fast is disabled so one failing OS does not hide the other results.
Linux/latest also tests the source archive and retains it as a downloadable
GitHub Actions artifact for 14 days.

The workflow has read-only repository permissions and does **not** publish to
CPAN, create a GitHub Release, or upload an asset publicly. It needs no publishing
credentials. Tests gated specifically on Linux resource interfaces may skip on
other operating systems; that is different from skipping the native suite.

## 5. Prepare and publish a release deliberately

1. Finish the changes/version/docs steps above.
2. Run `perl maint/ci.pl` and `perl maint/ci.pl --dist` from a clean build.
3. Wait for all six GitHub jobs to pass. Investigate failures before claiming
   that platform is supported.
4. Inspect `Math-Rmath-<version>.tar.gz` (substitute the actual version). It should
   contain AUTHORS, Changes, current docs/examples/tests, native binding sources,
   and licensed vendored sources, not machine-specific build output.
5. Commit the source changes, then deliberately create and push a matching
   annotated tag from the repository root, for example:

<!-- BEGIN RMATH:release-commands -->
```sh
# Run only when you intend to tag/push/publish:
git tag -a v0.80 -m "Math::Rmath 0.80"
git push origin v0.80
# Optional maintainer uploader, after all release gates:
cpan-upload Math-Rmath-0.80.tar.gz
```
<!-- END RMATH:release-commands -->

6. If you want a GitHub Release, create it from that tag and attach the tested
   archive. If you want CPAN distribution, upload that archive through your
   authorized PAUSE account. Neither happens automatically.
7. Start the next development cycle under `Unreleased` in Changes.

Do not create a release tag until you intend to release that version. Publishing
and account registration are separate user-controlled actions.

### Uploading to CPAN through PAUSE

CPAN receives author uploads through **PAUSE**, not by committing to GitHub.
There is no automatic publishing workflow here.

1. Read current author/upload guidance at <https://pause.perl.org/> and
   <https://www.cpan.org/modules/04pause.html>. Register for a PAUSE author
   account if needed and wait for approval.
2. Check whether `Math::Rmath` and related packages are already indexed and
   whether your account has namespace/co-maintainer permissions. A familiar
   module name does not grant ownership; coordinate with existing maintainers.
3. Finish the release/version/Changes/license/MANIFEST checks above. Run
   `perl maint/ci.pl --dist` on the **exact archive you intend to upload**.
   Check each advertised OS's CI result. Retain its SHA256, for example:

```sh
perl -MDigest::SHA -e 'open my $f,"<:raw",$ARGV[0] or die $!; print Digest::SHA->new(256)->addfile($f)->hexdigest,"\n"' Math-Rmath-VERSION.tar.gz
```

4. Sign in to PAUSE in your browser and use **Upload a file to CPAN** to select
   the tested `.tar.gz`. Web upload avoids storing credentials in this repo.
   Optional CLI: install CPAN::Uploader separately and use
   `cpan-upload Math-Rmath-VERSION.tar.gz` (substitute the chosen version),
   following its current secure credential
   instructions. Never put passwords in command arguments, fixtures, or logs.
5. Review PAUSE's processing/indexing report. Successful transfer does not mean
   successful indexing. Resolve version, permission, metadata, and package
   warnings before announcing the release.
6. Once mirrors/indexes update, test a fresh client install with the intended
   Perl and confirm the version. Retain the upload report, archive checksum,
   and matching source tag.

Do **not** re-upload the same version with changed contents; use a higher version
for corrections. Consult PAUSE's current deletion/indexing policy rather than
assuming a published release can be immediately undone. This task does not
upload or register anything.

## 6. Authorship and licensing

The Perl binding author is **Dr Suman Khanal**, recorded in Makefile.PL,
generated package metadata, AUTHORS, and module documentation.
Vendored Mathlib/RNG sources remain credited to their original authors.
An AUTHOR change never transfers or removes upstream copyright or licenses.
Keep `COPYING` and upstream notices intact in every release.
