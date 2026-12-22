---
name: perl-release-dist-ini
description: "Use when reading, editing or debugging any dist.ini — plugins, bundles such as Author::GETTY, version config, prereqs."
user-invocable: false
allowed-tools: Read, Grep
model: sonnet
---

Generic Dist::Zilla dist.ini reference — applies to any distribution regardless of author bundle.
For `[@Author::GETTY]`-specific conventions (next-version semantics, POD commands, bundle options), the getty-perl-release-author-getty skill applies additionally.

## Section Detection

```ini
[@Author::PLUGIN_BUNDLE]   # Plugin bundle
[Some::Plugin]             # Individual plugin
[Run::Release / deploy]    # Plugin with its own name: needed for a second instance
```

## Common dist.ini Sections

| Section | Purpose |
|---------|---------|
| `name` | Distribution name |
| `author` | CPAN author |
| `license` | License type |
| `copyright_holder` | Copyright owner |
| `copyright_year` | Override year (default: the current one) |
| `version` | The version, when no VersionProvider plugin supplies it |
| `[@Bundle]` | Plugin bundle |
| `[Plugin]` | Individual plugin |

## Plugin order

A bundle expands in place into its plugins. Dist::Zilla runs them by phase (gather,
munge, build, test, before_release, release, after_release, …), each plugin in the
phases of its roles, and within one phase in the expanded order of `dist.ini`. Where a
plugin stands in the file decides only its turn within a phase.

To see what a bundle expanded to: build, then read `x_Dist_Zilla.plugins` in the built
`META.json` (when `[MetaConfig]` is loaded) — every plugin with its name, class and
config. A plugin's log lines carry the same name (`[@Author::GETTY/@Filter/ExtraTests]`).

A bundle's inner plugin is configured through the bundle's own options, not by adding
the plugin again: a second `[Plugin]` section adds a second instance.

## Key Questions

1. Which plugin bundle is used?
2. Are there custom plugins configured?
3. Are prereqs in dist.ini or cpanfile?
4. What release mechanism is configured?
5. What is the version in dist.ini — and does the bundle auto-bump it post-release or is it manual?
