# CPAN::Maker::Bootstrapper 2.6.1 Release Notes

## Overview

This is a patch release containing targeted improvements to build
system robustness, the `provides` command, and configuration output
behavior. The changes fall into three areas: making several build
behaviors unconditional rather than conditionally guarded, reducing
unnecessary file rewrites, and strengthening the `provides` command
with deduplication and explicit `buildspec.yml` integration.

---

## Build System Changes

### `SYNTAX_CHECKING` now defaults to `on`

In `perl.mk`, `SYNTAX_CHECKING` previously had no default value,
leaving it unset unless explicitly configured. It now defaults to `on`
unconditionally via `?=`. Projects relying on syntax checking being
absent by default will now have it enabled unless they explicitly set
`SYNTAX_CHECKING=off` in `config.mk` or on the command line.

### `deps.mk` include and recipe are now always active

The `ifneq`/`endif` guard around the `deps.mk` include and its
regeneration recipe has been removed from `perl.mk`. Inter-module
dependency discovery now runs unconditionally rather than only under
certain build configurations. This prevents the `deps.mk` include
from silently being skipped in configurations where `SCAN` was
disabled or similar conditions held.

### Avoidance of unnecessary file rewrites

Both the `cpanfile.runtime` target in the `Makefile` and the
`test-requires.cpanfile` target in `test.mk` now write to a
temporary file and move it into place only when the content has
actually changed. This prevents downstream `make` targets from
seeing an updated timestamp on these files when nothing substantive
changed, avoiding spurious rebuilds.

### `provides` target gains `buildspec.yml` as a prerequisite

The `provides` target in the `Makefile` now lists `buildspec.yml` as
an explicit prerequisite. The `provides` file is rebuilt whenever
`buildspec.yml` changes, which matters now that the `provides`
command reads explicit module names from that file (see below).

### Dynamic `MANAGED_MK_FILES` derivation

Both `update.mk` and the `Makefile` now derive `MANAGED_MK_FILES`
dynamically via a `wildcard` over `BOOTSTRAPPER_DIST_DIR` rather than
maintaining a static list. `INCLUDES_FILES` is derived from
`MANAGED_MK_FILES`. Projects that add or remove managed `.mk` files
through bootstrapper upgrades no longer require manual list updates.

---

## `provides` Command

`cmd_provides` in `CPAN::Maker::Bootstrapper::Role::Provides` has
been revised in several ways:

- The internal storage switches from an array (`@provides`) to a
  hash (`%provides`), deduplplicating entries that appear in both
  `buildspec.yml` and the `lib/` tree.
- When `buildspec.yml` is present and contains a `provides` list,
  those module names are read and used to seed `%provides`. This
  allows distributions to declare provides for modules that are not
  discovered automatically from `lib/`.
- Each explicitly declared module name is validated against a Perl
  package name pattern. Invalid names cause the command to die with a
  diagnostic message.
- `Scalar::Util::reftype` is used to validate that the `provides`
  value in `buildspec.yml` is an array reference rather than some
  other structure.

---

## `CreateBuildConfig` Role

`_build_config` in `CPAN::Maker::Bootstrapper::Role::CreateBuildConfig`
no longer unconditionally emits a `SYNTAX_CHECKING` key in the
generated `build-config.mk`. The key is now only emitted when
`$defaults{syntax_checking}` is set. When no syntax-checking default
is configured, the key is omitted entirely, allowing the
`perl.mk`-level default of `on` to take effect without interference.

---

## `local.mk`: `CPM_CONFIG` default renamed

The default value of `CPM_CONFIG` has changed from `cpm-config.yaml`
to `cpm-config.json`. Projects using a `cpm` configuration file under
the old name will need to rename it or override `CPM_CONFIG` in
`config.mk`.

---

## `git.mk`: Expanded `RECOMMENDED_ARTIFACTS`

The `RECOMMENDED_ARTIFACTS` list used by `make git` to stage files for
the initial commit now includes `build-mirrors`, `builder`, `cpanfile`,
`builder.env`, `config.mk`, `project.mk`, `share/`, and `t/`. Items
that exist in the project are staged; items that do not exist are
silently skipped.

---

## `version.mk`: New `next-release` Target

A new `next-release` target automates the mechanics of starting a new
release cycle. It checks out `main`, bumps the patch version, creates
a branch named after the new version, prepends a ChangeLog stub
(including the new version header and a `VERSION: bump` entry), and
commits `VERSION` and `ChangeLog`. This replaces a manual sequence of
steps that was previously performed by hand at the start of each
release.

---

## Dependency Cleanup (`deps.mk`)

The `ConfigReader` dependency has been removed from
`Role/Init.pm`'s entry in `deps.mk`. All `tmp/Bedrock`
intra-project dependency entries that were added in 2.6.0 from an
imported project scan have been removed.

---

## Changes Requiring User Action

- **`SYNTAX_CHECKING` now defaults to `on`**: If your project
  previously relied on syntax checking being absent by default and
  lacks the dependencies required for hermetic checking (a local
  `cpm` or `carton` install), set `SYNTAX_CHECKING=off` in
  `config.mk` until the environment is configured.
- **`CPM_CONFIG` default is now `cpm-config.json`**: Rename any
  existing `cpm-config.yaml` file or add `CPM_CONFIG = cpm-config.yaml`
  to `config.mk` to preserve the previous behavior.

