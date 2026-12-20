# CLI::Simple 2.8.0

## Release Notes

This release adds hierarchical (multi-level) commands and
command-scoped options to manifest-driven applications, along with
generated Bash completion for manifests that use either feature. These
capabilities address a common limitation in role-based CLI manifests:
the inability to express sub-command trees or restrict specific options
to specific commands.

---

### Hierarchical Commands

A `roles:` entry in the YAML manifest may now declare a `commands`
mapping, making it a command group. Invoking a group without a
subcommand displays contextual help for its immediate children without
composing any roles or enforcing required-option constraints.

```yaml
roles:
  commenter:
    role: MyApp::Role::Commenter
    description: Manage commenters
    options:
      - site-id
    required:
      - site-id
    commands:
      list:
        description: List commenters
      ban:
        description: Ban a commenter
        options:
          - commenter-id
        required:
          - commenter-id
```

`myapp commenter ban` dispatches to `cmd_commenter_ban`. Command
path segments are joined with underscores in the Perl method name.
The `command` accessor returns the full canonical path (e.g.
`commenter ban`), and `get_args` returns only positional arguments
following the leaf command.

Options, roles, and required constraints are inherited down the
path. A child may omit `role` to inherit the parent's role, or
declare additional roles. Only roles along the selected path are
composed. Existing command aliases may target a group or a complete
path. Command abbreviations are resolved independently at each level
when enabled. The root name `help` is reserved in hierarchical
manifests.

Flat role declarations and legacy `commands:` manifests continue to
work without change.

---

### Command-Scoped Options and Generated Manifest Help

Options listed under a command's `options` key are scoped to that
command. Scoped options are excluded from other commands' Getopt
parses, so passing an option that belongs exclusively to another
command is rejected before any role is loaded. Global options are
those not referenced by any command's `options` list.

A preliminary parse of a copy of `@ARGV` identifies the command
before the actual parse is applied, allowing `main()` to supply
only the relevant options to Getopt::Long.

Manifest applications now generate contextual help from declared
commands, descriptions, and options. `myapp -h` lists root commands
and global options. `myapp commenter -h` lists immediate children
and the group's options. `myapp commenter ban -h` lists the leaf's
applicable options with required markers and descriptions. Set
`help: pod` in the primary manifest to retain the existing
POD-based help path. Programmatic (non-manifest) applications are
unaffected.

Option descriptions and per-command option scoping are declared in
the manifest's `options` list using hash-style entries:

```yaml
options:
  - help|h
  - spec: name=s
    description: Resource name
```

---

### Manifest-Driven Bash Completion

`-generate-completion` now delegates to the new
`CLI::Simple::Completion` module when the manifest uses hierarchical
commands or scoped options. The generated Bash function encodes the
full command tree and per-scope option lists as a static lookup
table, so completion works without invoking Perl or composing roles.
Inline option values, optional numeric arguments, `--` end-of-options
markers, command abbreviations, and option aliases are all handled
correctly.

---

### Bug Fixes and Compatibility

- Fixed a regex in the option-alias spec extraction that failed
  to match aliases containing hyphens. This corrects alias
  injection for options like `--log-level`.
- The method name derived from a hierarchical command path now
  normalises both spaces and hyphens to underscores (e.g.
  `commenter ban` → `cmd_commenter_ban`).
- `options` declarations in the manifest may now be hash-style
  mappings (with `spec` and optional metadata keys) in addition
  to plain strings. The `extra_options` section continues to
  require plain strings.
- `manifest_tree`, `manifest_selection`, and `manifest_help` are
  registered as valid constructor options in
  `CLI::Simple::Constants`.
- The `tidy` build target no longer overwrites files that were
  already tidy, reducing spurious rebuilds.
- A missing `git` in the `git.mk` bootstrap recipe is corrected.
- The `build-ci` Docker target now removes a local `local/`
  directory before building to avoid stale dependency artifacts.
- Suppressed a "used only once" warning in `log-level-precedence.t`.

---

### New Test Dependency

`File::Which` (≥ 1.27) is added to `test-requires` for the new
Bash-completion test.
