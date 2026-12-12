# CPAN::Maker::Bootstrapper 2.6.4 Release Notes

## Overview

This release establishes a clearer testing architecture, improves the
isolation of containerized builds, makes source tidying selective and
idempotent, and simplifies README generation using Markdown::Render
2.1.2. It also introduces a migration utility and substantially expands
the project documentation.

The central change is a separation of responsibilities: distribution
testing, author dependency installation, author testing, smoke testing,
and release qualification are independently controlled operations.

---

## Testing Architecture

### Distribution tests

`make test` continues to build the source files as necessary, provision
required distribution dependencies, invoke `test-local`, and execute the
tests beneath `t/` in the development tree. Normal distribution construction
continues to exercise distribution tests through the distribution's own
build process.

The framework no longer uses `AUTHOR_TESTING`, `RELEASE_TESTING`, or
`AUTOMATED_TESTING` to dispatch additional test suites from `make test`.
The `test-all` target has been removed. Individual test scripts may still
use these environment variables for their own purposes.

`test-local::` remains available for project-specific development testing.
Packaged distribution tests should not depend on preparation that takes
place exclusively in this extension target.

### Author tests and their dependencies

Author testing now has two explicit targets:

```shell
make author-local
make test-author
```

`author-local` discovers and installs the dependencies required by the
selected author tests into the project-local dependency library. It does
not add those dependencies to the distribution's runtime or test
requirements.

The new `author-test-requires` target scans the selected test files,
filters core modules and modules provided by the project, and passes the
results through the bootstrapper's dependency filter. The corresponding
`author-test-requires.cpanfile` is regenerated only when its contents
change. Dependency installation supports the configured `cpm` or `carton`
installer and the applicable mirror configuration.

`test-author` executes the selected tests without building source files
or installing dependencies. Run `make check` first if generated sources
need to be refreshed, and run `make author-local` to provision dependencies.

Both targets use `AUTHOR_TESTS`, which defaults to the `.t` files directly
beneath `xt/author/`. Subdirectories are no longer searched recursively
by default. Projects may override the selection in `project.mk` or on the
command line:

```shell
make author-local AUTHOR_TESTS=xt/author/optional.t
make test-author AUTHOR_TESTS=xt/author/optional.t
```

To restore recursive selection, a project can define:

```makefile
AUTHOR_TESTS := $(shell find xt/author -type f -name '*.t' -print)
```

Both targets perform no default operation when the selection is empty.
This design allows projects to exercise optional features deliberately
without making those features mandatory distribution dependencies or
silently skipping their author tests.

### Smoke testing

`test-smoke::` is now an on-demand test runner controlled by `SMOKE_TESTS`,
rather than a recursive runner for `xt/smoke/`:

```shell
make test-smoke SMOKE_TESTS=t/01-basic.t
```

The default recipe does not build sources or install dependencies and
runs no tests if `SMOKE_TESTS` is empty. Projects can define a default
selection or extend the target in `project.mk`.

### Release qualification

`test-release::` is now an extension point with no default testing
procedure. Projects define their own release qualification workflow in
`project.mk`, including any tests, external services, or preparation
steps that their release process requires.

The framework no longer automatically runs the tests beneath
`xt/release/`. Their directory placement alone does not select them for
execution.

---

## Build System Changes

### Cleaner containerized builds

`make build-ci` now removes the copied `local/` directory from the
container's `/build` tree before invoking the builder. Dependencies
installed during development are therefore not carried into the
containerized build through that directory.

This improves the ability of the CI build to expose missing dependencies
and avoids reusing a local Perl library built for a different environment.
The source checkout mounted at `/src` remains read-only; its local library
is not deleted.

### Selective tidying with `TIDY_LIST`

`make tidy` now uses the overridable `TIDY_LIST` variable to determine
which source files to format. The default selection remains the `.pm.in`
and `.pl.in` files beneath `lib/` and `bin/`.

To format a single source file:

```shell
make tidy TIDY_LIST=lib/My/Module.pm.in
```

The existing syntax-checking prerequisite step remains in place.
Additionally, the recipe compares the tidied output with the original
source and replaces the source only when the contents differ. Unchanged
sources retain their timestamps, avoiding unnecessary downstream builds.

---

## README Generation

When a project does not supply `README.md.in`, the managed Makefile now
uses `markdown-render --pod` to convert the primary module's POD to
Markdown, then generates the table of contents and interpolates directives.
The separate `pod2markdown` executable is no longer invoked.

The POD-based recipe checks for Markdown::Render **2.1.2 or later** and
`Pod::Markdown` before attempting the conversion. If either is unavailable,
the recipe issues a warning. Conversion errors are no longer deliberately
suppressed, and pipeline failure detection is enabled.

Markdown::Render 2.1.2 uses a common anchor normalization mechanism for
POD cross-references, generated TOC links, backlinks, and generated HTML
anchors. This corrects inconsistencies involving headings such as
`project.mk` and names containing underscores.

The `MD_UTILS` configuration variable remains supported, including
project overrides. `create-build-config` no longer discovers or emits
`POD2MARKDOWN`; old configuration entries for that tool are harmless.

The `README.md.in` processing path is unchanged and does not impose the
new minimum version check.

---

## Migration Utility

The new `cmb-migration` utility assists with migrating existing projects
whose editable Perl sources already use `.in` templates into the managed
bootstrapper framework.

The utility stages the source templates, imports them into a temporary
project, preserves Git history and tracked files where applicable, retains
version and ChangeLog information, and saves the original Makefile as
`project.mk`. It preserves the original `buildspec.yml` separately and
produces a comparison for manual reconciliation. The result is a migration
tarball rather than an in-place replacement of the original project.

The tracked working tree and index must be clean before migration. The
result must be reviewed before adoption: reconcile distribution metadata,
remove obsolete build recipes from `project.mk`, retain project-specific
logic, and run a clean build and the full applicable test suite. This is
an assisted migration, not an automatic guarantee of build equivalence.

---

## Documentation

The new `README-TESTING.md` provides a dedicated guide to distribution,
author, smoke, and release testing, including dependency provisioning,
explicit test selection, and project-specific testing workflows.

The main README and module POD have been extensively revised to describe
the current testing architecture, managed build files, dependency
classification, extension registration, PAUSE publishing, CI operation,
and common development and troubleshooting workflows. Internal Markdown
cross-references benefit from the new README generation path.

---

## Changes Requiring User Action

- **`test-all` and environment-driven test dispatch have been removed.**
  Update local scripts and CI jobs to invoke the desired testing targets
  explicitly.
- **Author tests are no longer recursive by default.** Set `AUTHOR_TESTS`
  if your project organizes author tests in subdirectories. Use the same
  selection when installing dependencies and executing tests.
- **Author dependency installation is explicit.** Run `make author-local`
  before `make test-author` when provisioning a new environment or when
  author test dependencies change. Build generated sources separately
  when necessary.
- **Smoke and release tests are explicitly selected or project-defined.**
  Configure `SMOKE_TESTS` and extend `test-release::` in `project.mk` as
  appropriate. Merely placing files in `xt/smoke/` or `xt/release/` is no
  longer sufficient to run them through the corresponding targets.
- **POD-based README generation requires Markdown::Render 2.1.2 or later
  and Pod::Markdown.** Upgrade the documentation tools if you use this
  feature. Review any custom internal links that depended on previous
  anchor normalization behavior.
- **Refresh managed build files.** After upgrading the installed
  bootstrapper, run `make update` in existing projects and review any
  project-specific testing or documentation overrides.
