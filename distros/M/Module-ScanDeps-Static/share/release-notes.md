# Module::ScanDeps::Static 1.9.6 Release Notes

## Overview

This release corrects dependency classification in
`Module::ScanDeps::Static`, particularly in how `require` and `use`
statements inside `eval` blocks are handled, along with the removal of
the `Getopt::Long` dependency and an update of the build
infrastructure managed by `CPAN::Maker::Bootstrapper`.

---

## Dependency Changes

### `Getopt::Long` removed

`Getopt::Long` is no longer a dependency of `Module::ScanDeps::Static`.
Option parsing was already delegated to `CLI::Simple`; the residual
`Getopt::Long` reference has been cleaned up.

---

## Scanner Behavior Changes

### `require` and `use` inside `eval {}` blocks handled separately

`parse_line` now distinguishes between `require` and `use` statements
found inside `eval` blocks. Previously the two were treated
identically when encountered in an eval context. The updated logic
applies the correct tier classification to each form independently,
which matters because `use` and `require` carry different semantics:
`use` is compile-time and more likely to be a real dependency even
when wrapped in `eval`, while `require` in `eval` is the classic
pattern for an optional dependency.

### Comments inside `eval` bodies are stripped before scanning

Lines that are full-line comments inside an `eval {}` body are now
removed before the body is scanned for `require`/`use` statements.
This prevents comment text that happens to contain the words `require`
or `use` from being misidentified as a dependency.

### `recommend_require` no longer overrides eval-detected `suggests`

When `--recommend-require` is enabled, the leading whitespace in a
rewritten single-line `eval` body was being misread as an indented
`require`, causing an eval-detected `suggests` dependency to be
silently reclassified as `recommends`. This interaction is fixed:
eval-detection now takes precedence over the indentation check.

---

## Test Suite

`t/03-suggests-recommends.t` has been substantially expanded. The
updated test file covers:

- Single-line and multi-line `eval {}` routing to `suggests`
- Nested braces inside multi-line `eval` blocks (brace-depth tracking
  regression)
- A regression for premature parse termination after a multi-line
  `eval` block, which was silently dropping everything that followed
  it in the same file
- Interaction between `recommend_require` and eval-detected `suggests`
- Computed `require` expressions (variable interpolation) correctly
  excluded from all tiers
- Comment lines inside `eval` bodies not generating false dependencies

---

## Build Infrastructure

All `.includes/*.mk` files (`bash-completion.mk`, `git.mk`,
`local.mk`, `perl.mk`, `test.mk`, `update.mk`, `version.mk`) and the
top-level `Makefile` have been refreshed by `CPAN::Maker::Bootstrapper`.

Notable structural changes in this refresh:

- **`config.mk`** is a new project-local configuration file, included
  before all other managed includes. It is created empty on first use
  and is the intended place for project-specific overrides such as
  `CMB_UPDATE_CHECK` and `CMB_VERSION_DRIFT` settings.

- **`.includes/release-notes.mk` and `.includes/publish.mk`** have
  been replaced by role-based equivalents (see below). The files are
  deleted from `.includes/`; their functionality moves into the new
  role mechanism.

- **`update.mk`** now exposes `CMB_VERSION_DRIFT`, a three-level
  guard (`FAIL` / `WARN` / `IGNORE`) that checks whether the local
  copies of managed `.mk` files have drifted from the installed
  `CPAN::Maker::Bootstrapper` version. The default is `FAIL`, which
  will cause builds to stop if managed files are out of sync. Projects
  upgrading to this release should be aware of this check and can set
  `CMB_VERSION_DRIFT=WARN` in `config.mk` to downgrade it.

- **`git.mk`** adds `config.mk` to the list of recommended artifacts
  committed during `make git`.

---

## New Role Files

Two new `CPAN::Maker::Bootstrapper` role extensions are introduced:

- **`.roles/CPAN-Maker-Bootstrapper-Role-LLM/`** (`role.mk`,
  `role.yml`) — provides Make targets for LLM-assisted workflow steps
  (e.g., release notes generation), replacing the former
  `release-notes.mk`.

- **`.roles/CPAN-Maker-Bootstrapper-Role-PAUSEUpload/`** (`role.mk`,
  `role.yml`) — provides targets for uploading releases to PAUSE,
  replacing the former `publish.mk`.

Role files are included unconditionally via the wildcard pattern
`-include $(wildcard .roles/*/role.mk)` in the `Makefile`, so adding
or removing a role requires no `Makefile` edits beyond placing or
removing the role directory.


