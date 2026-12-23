# CPAN::Maker::Bootstrapper 2.6.6 Release Notes

## Overview

This release delivers improvements across four areas: author test
dependency management, plugin manifest validation and help, release
artifact generation via `Git::ReleaseDiffs`, and bash completion
invalidation. Five new test files cover all of these areas. The
minimum required `CLI::Simple` version advances to 2.8.0, and
`Git::Raw` becomes a hard runtime dependency.

---

## Author Test Dependency Management

The `author-test-requires` and `author-local` targets have been
substantially reworked.

**Dependency discovery is now independent of test selection.**
`AUTHOR_TEST_SOURCES` recursively scans all Perl source files (`.t`,
`.pm`, `.pl`) under `xt/author/`, regardless of the value of
`AUTHOR_TESTS`. Previously, `AUTHOR_TESTS` controlled both which
tests were executed and which files were scanned for dependencies,
making it impossible to install dependencies for all author tests
while running only a subset.

**The `author-test-requires` file now supports explicit directives.**
Lines prefixed with `+` pin a manually specified dependency and
version across rescans. Lines prefixed with `-` exclude a module from
the generated cpanfile and are also preserved across rescans.
Exclusion takes precedence when both directives exist for the same
module. Automatically discovered entries are regenerated on each
successful scan; explicitly marked entries survive. When no Perl
source files exist under `xt/author/`, any existing dependency list
is retained unchanged.

**`author-local` installs dependencies regardless of `AUTHOR_TESTS`.**
An empty `AUTHOR_TESTS` no longer suppresses installation.

**`test-author` now lists `$(SOURCE_FILES)` as a prerequisite,**
so generated source files are rebuilt before author tests execute.
Previously this was not guaranteed.

**`author-local` skips installation when the effective dependency
list is empty,** avoiding spurious installer invocations.

The `README-TESTING.md` documentation has been updated to reflect
these behavioral changes.

---

## Plugin Manifest Validation and Help

`add-plugin` (`CPAN::Maker::Bootstrapper::Role::AddPlugin`) now
performs a more thorough validation of `role.yml` before registering
a plugin.

**Merged manifest validation.** `_check_roles` constructs the same
merged manifest that `cmb` will load on its next invocation—combining
the primary `cpan-maker-bootstrapper.yml`, all already-registered
plugin manifests, and the candidate manifest—and validates it via
`CLI::Simple->_load_manifest`. This catches duplicate command names,
unknown option references, and malformed declarations before the
plugin is accepted.

**Core option scoping is enforced.** Core Bootstrapper options must
remain globally available because the common initialization role
depends on their accessors. `_check_roles` now rejects any plugin
that attempts to scope a core option to its own commands.

**Rich role declarations are supported.** Plugin `role.yml` manifests
may now use the extended mapping form for role declarations, including
`description`, `options`, `required`, and nested `commands` groups,
in addition to the original scalar class-name form. The `add-plugin`
command verifies all roles contributed by the new plugin without
loading roles from other registered plugins.

**Command help is now available.** `cmb -h` lists registered commands
with their descriptions. `cmb COMMAND -h` (or `cmb help COMMAND`)
displays the command description, its available options, and which
options are required. Help does not load the command's role.

The bundled LLM and PAUSEUpload role manifests have been updated to
the extended format, adding `description` fields to each command and
structured `options` entries with `spec` and `description` keys. The
`release-notes` and `change-log` commands now declare `from-tag` and
`to-tag` as command-specific options in `role.yml`.

---

## Release Artifact Generation (`Git::ReleaseDiffs`)

`Git::ReleaseDiffs` has been substantially rewritten.

**`from_tag` and `to_tag` constructor parameters.** The comparison
range can now be specified explicitly. Without `to_tag`, the target
is a snapshot of the staged index captured at construction time.
With `to_tag`, the target is the tree of that tag; the repository
does not need to be checked out at that commit.

**Immutable snapshot.** The index or tagged tree is captured once
during `new`. Subsequent changes to the working tree or index cannot
affect the release artifacts produced by that object.

**Automatic baseline selection uses reachability.** When `from_tag`
is not specified, `_last_tag` now uses `Git::Raw::Graph` ancestry
checks to select the highest reachable numeric release tag that
precedes the target. Tags on unrelated branches and tags that do not
refer to commits are ignored.

**Tag validation is strict and early.** Both `from_tag` and `to_tag`
are validated before any release artifacts are written. A missing tag
or a tag that does not refer to a commit produces a clear error and
leaves any existing artifacts untouched.

**All four artifacts derive from the same diff object.** Status,
patch, file listing, and tarball are all computed from the same pair
of trees, ensuring consistency.

**Status output includes deletions and rename similarity scores.**
Deleted files appear in the status artifact with a `D` prefix. Renames
are reported with their similarity percentage (`R100`, etc.).

**`write_tarball` reads blobs and file modes directly from tree
entries.** File mode bits are preserved in the archive. Symlinks are
stored as `Archive::Tar` symlink entries rather than regular files.
Binary content is preserved exactly. Git submodules, which have no
file blob, are skipped with a warning.

**`snapshot_file($path)`** is a new public method that reads a blob
from the captured target tree, or returns `undef` when no such blob
exists.

**`Git::Raw` is now a hard runtime dependency** (0.90), listed in
both `cpanfile` and `requires`. It was previously a recommended
dependency loaded lazily.

The module now includes POD documentation.

---

## Bash Completion Invalidation

The `bash-completion` Make target now tracks additional prerequisites.
The completion script is regenerated when:

- the project's primary YAML manifest (e.g. `my-project.yml`) changes;
- any registered `.roles/*/role.yml` manifest changes;
- the `.roles/` directory timestamp changes (detecting plugin
  registration and removal).

Previously, only the modulino binary itself was tracked as a
prerequisite. The manifest name follows the distribution name
(`PROJECT_NAME`), not the modulino alias.

---

## Build System Changes

**`make install`** is now defined in the main `Makefile` rather than
`project.mk`. It installs the built tarball to `$(HOME)/lib/perl5`
using `cpm` (preferred) or `carton`/`cpanm`.

**`make archive`** is a new target that creates a git archive of the
currently staged and tracked files as
`$(PROJECT_NAME)-$(VERSION)-archive.tar.gz`.

**`make clean`** now removes all `.pm` files under `lib/` that are
not associated with a `.pm.in` source, in addition to the files
previously listed in `CLEANFILES`.

**First-build scanning.** `PERL_MODULES`, `SOURCE_FILES`, and `TESTS`
are now seeded with the primary module path and unit test name before
the `find-files` macro runs. This allows dependency scanning to
include newly scaffolded files on the very first build.

**`cpan-maker-bootstrapper.yml`** gains a `--syntax`/`--no-syntax`
option and sets `syntax: 1` as a default. The `Installer` role now
respects the `--no-syntax` flag when preparing the import build
environment, rather than always reading `SYNTAX_CHECKING` from the
environment.

**`CPANM`** is now discovered and exposed as a build configuration
variable by `create-build-config`.

**`share/cli-module.pm.tmpl`** explicitly declares `CLI::Simple`
and `Log::Log4perl`, and uses `use parent -norequire` to avoid a
dependency on `CLI::Simple` being available at stub-generation time.

**`git.mk`** fixes a typo: the initial `BigBang` commit now correctly
invokes `git commit` rather than a bare `commit`.

---

## Dependency Changes

| Dependency | Change |
|---|---|
| `CLI::Simple` | Minimum version raised to 2.8.0 |
| `Git::Raw` | Moved from `recommends`/`suggests` to hard `requires` (≥ 0.90) |

Test dependencies `CLI::Simple 2.8.0` and `Git::Raw 0.90` are added
to `test-requires`.

---

## New Test Files

Five test files are added in this release, all under `t/`:

- **`t/author-testing.t`** — exercises `author-test-requires`,
  `author-local`, `test-author`, and `test-smoke` make targets,
  including directive preservation and scan failure handling.
- **`t/bash-completion.t`** — verifies that bash completion is
  regenerated when manifests, plugin registrations, or the `.roles/`
  directory change.
- **`t/cli-scaffolding.t`** — verifies that the primary module stub
  and unit test are generated and scanned correctly on the first build
  of a new project.
- **`t/plugin-help.t`** — tests `_check_roles` validation, the
  extended role declaration format, core option scoping enforcement,
  failed-replacement rollback, and `cmb -h` / `cmb COMMAND -h`
  output.
- **`t/release-diffs.t`** — tests `Git::ReleaseDiffs` including
  staged releases, historical tag comparisons, automatic baseline
  selection, invalid tag rejection, artifact preservation, symlink
  handling, binary content, and file mode preservation.

---

## ChangeLog Notes

The following observations concern the ChangeLog rather than the
release notes above.

- The entry for 2.6.6-5 refers to `cpanfileL generated` (a typo for
  `cpanfile: generated`) and to `tests-requires: Git::Raw` (should be
  `test-requires`).
- The entry for 2.6.6-5 lists `_git`, `_snapshot_files`, and `_diff`
  as removed methods. The diff shows `_status` was also removed but
  it is not mentioned in that entry (it appears only in the 2.6.5
  entry as newly added, with no removal noted).
- The entry for 2.6.6-4 lists `_git`, `_tag_commit`, `_snapshot_files`,
  and `snapshot_file` as new, but several of these names were revised
  or consolidated in 2.6.6-5. The intermediate state is partially
  inconsistent with the final implementation.
- The 2.6.5 entry notes `(install): new` and `(archive): new` for
  `Makefile`, but both targets appear in this release (2.6.6) rather
  than 2.6.5 based on the diff and final tarball.
- The `--syntax`/`--no-syntax` option added to
  `cpan-maker-bootstrapper.yml` is listed only in the 2.6.5 entry and
  is not mentioned in any 2.6.6 sub-entry, though the `syntax!`
  option and `syntax: 1` default are present in the final tarball.

---

**Commit message:** Overhaul author test dependency management,
plugin manifest validation, `Git::ReleaseDiffs` release artifact
generation, and bash completion invalidation, adding five new test
files and promoting `Git::Raw` to a hard dependency.