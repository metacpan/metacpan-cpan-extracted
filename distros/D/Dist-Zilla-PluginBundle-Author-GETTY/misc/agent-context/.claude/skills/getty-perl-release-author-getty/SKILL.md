---
name: getty-perl-release-author-getty
description: "Use when a dist.ini contains [@Author::GETTY] — bundle options, POD conventions (=attr/=method/=opt), next-version semantics, the dzil release workflow."
user-invocable: false
allowed-tools: Read, Grep
model: sonnet
---

# `[@Author::GETTY]`

What the bundle adds on top of plain Dist::Zilla; generic `dist.ini` mechanics are skill
`perl-release-dist-ini`. The bundle's own POD (`perldoc Dist::Zilla::PluginBundle::Author::GETTY`)
is the full reference; this skill holds what an agent gets wrong without it.

The bundle is for Getty's own CPAN work. A distribution that is not released to CPAN — a
proprietary application, a deploy artefact — lists its Dist::Zilla plugins explicitly
instead, because the bundle assumes a CPAN release. Non-CPAN dists that still use the
bundle set `no_cpan = 1` (what it changes: [references/bundle-options.md](references/bundle-options.md)).

## Versioning Convention — CRITICAL

**The version in the repository is always the NEXT release version, not the current one.**

Before a release, the files already contain the upcoming version:
- every module's `our $VERSION` = e.g. `'1.005'` (the main module's is the dist version)
- `Changes` has `{{$NEXT}}` as the placeholder for unreleased changes
- The currently released version on CPAN is `1.004`

After `dzil release` runs (default path, `@Git::VersionManager`):
1. `{{$NEXT}}` in Changes becomes `1.005` plus the UTC release time
   (`1.005     2026-12-01 00:49:32Z`), committed as `v1.005` with the section as body
2. Git tag `1.005` (default `tag_format = %v`, no `v` prefix)
3. Every `$VERSION` is bumped to `1.006`, a fresh `{{$NEXT}}` goes on top of Changes,
   committed as `increment $VERSION after 1.005 release`

`task = 1` (date versions) and `manual_version = 1` (version from `dist.ini`) work
differently — see the reference.

- **Do NOT treat the version in the repo as the released version.** If the user asks
  "what version is released?", check CPAN or git tags — not the current `$VERSION`.
- **Do NOT bump the version manually before a release** — `dzil release` does it.
- **Each file under `lib/` and `bin/` needs its own `our $VERSION = '...';`**, set to
  the NEXT version — one higher than what is on CPAN (or higher). A file without one
  ships versionless and breaks consumers that pin against it. Bash and other non-Perl
  files in `bin/` are left alone (`version_finder` default `:InstallModules
  :PerlExecFiles`; with `no_cpan` only the main module, `:MainModule`).
- **One package per file.** RewriteVersion::Transitional and BumpVersionAfterRelease
  rewrite only the FIRST `our $VERSION` in a file, so a second package stays frozen at
  the version it was written with — while META `provides` reports the real release
  version. META and code then disagree silently, release after release. Split
  multi-package files before releasing.
- **Executables live in `bin/`.** The bundle sets no `ExecDir`, so Dist::Zilla's
  default `bin` applies: files under `script/` are neither installed nor version-bumped.
  A dist that installs from `script/` adds `[ExecDir] dir = script` to its own
  `dist.ini`; the bundle commits bumped files under both `bin/` and `script/`.

## Release Workflow

**A human runs `dzil release`, never the agent.** It uploads to CPAN, tags and pushes —
irreversible, outward-facing, and the maintainer's call every time. Preparing a release
is in scope (tidy `Changes`, confirm the build and interop pass, stage the version);
running `dzil release` is not. Never run it on your own initiative, and never treat your
own offer to run it as a yes — only an explicit instruction from the maintainer to
release is authorization; absent that, you never assume it.

What it does, in order — each step can stop it, and nothing is uploaded before step 3:

1. Build, then `TestRelease`: `dzil test` with release tests. `Test::ChangesHasContent`
   fails on an empty `{{$NEXT}}` section; `PodSyntaxTests` on broken POD.
2. `Author::GETTY::InstallCheck`: `cpanm --test-only` on the tarball, outside the
   checkout, without `RELEASE_TESTING`/`AUTHOR_TESTING` — catches a test that passes
   only in the checkout or a requirement missing from `cpanfile`. Then
   `ConfirmRelease` asks; `Git::CheckFor::CorrectBranch` refuses any branch but
   `release_branch` (`main`).
3. Upload to CPAN (or the `no_cpan` releaser), `cpanm .` install (`InstallRelease`).
4. Release commit, tag, version bump commit, `git push origin` with the tag.
5. GitHub release (with a GitHub remote): created as draft, tarball attached, then
   published, with the `{{$NEXT}}` section as notes (`notes_from = ChangeLog`).

Read the `{{$NEXT}}` section of `Changes` once as a whole first. It was written bullet by
bullet over weeks: merge entries circling one topic into one, cut over-detailed ones back
(skill `getty-git-commit-style`). It is published verbatim as the GitHub release notes
and the release commit's body.

**Commit everything before `dzil release`.** With the default version manager nothing
checks for a dirty tree (`task` and `manual_version` load `@Git`, whose `Git::Check` does):
`Git::GatherDir` reads tracked files from the working tree, so an uncommitted edit ships
in the tarball but not in the commit the tag points at. An uncommitted `Changes` edit is
folded into the release commit, invisible as a change of its own. Fix `Changes` in its
own commit first.

## Required Metadata

```ini
name = Distribution-Name
author = Name <email>
license = Perl_5
copyright_holder = Copyright Owner
copyright_year   = 2026
```

## Conventions

1. `copyright_year` stays in every `dist.ini` — never remove it. Without it the year
   follows the clock, the committed LICENSE (which embeds it for Perl_5) goes out of
   date on 1 January and every build stops; `LicenseFile` warns about it. A range
   (`2012-2026`) is fine.
2. Dependencies in `cpanfile` (`Prereqs::FromCPANfile`), not dist.ini
3. Changes file with `{{$NEXT}}` for unreleased
4. `LICENSE` is generated once with `dzil genlicense` and **committed** (`git add` is not
   optional) — the build aborts without it. `no_cpan` turns the check off.
5. For XS+Alien modules: use `xs_alien = Alien::Foo` (auto-configures
   MakeMaker::Awesome)
6. `Git::GatherDir` ships every *tracked* file, dotfiles included
   (`gather_include_dotfiles` defaults to 1): `.claude/`, `CLAUDE.md` and `.github/`
   ship with the dist, and `[GatherAgentContext]` adds a snapshot of the agent context
   (git-ignored skilletor installs included) under `misc/agent-context/` (build
   provenance, not installed). We keep them in. Out by default: `README.md` (see
   `include_readme`) and, for CPAN dists, `.karr`.
7. POD: `# ABSTRACT:` under every `package`, `=attr`/`=method` inline directly after the
   code, no `=head1 SUPPORT/AUTHOR/COPYRIGHT` — skill `getty-perl-pod`

## Read on demand

- Any bundle option — feature toggles, `no_cpan`, `no_license`, `no_github`/`gitea`,
  gathering, authority, versioning (`task`, `manual_version`, `version_finder`), Git
  (`tag_format`, `release_branch`, `commit_files_after_release`), XS/Alien, Docker,
  `pp` binaries, IRC support, run hooks (`run_release`, `run_if_release_test`, …):
  [references/bundle-options.md](references/bundle-options.md)
- The build aborts with `no LICENSE in the distribution` or `LICENSE is out of date`,
  an older dist is picked up, `license`/`copyright_holder`/`copyright_year` changed, or
  a forge shows the dist as unlicensed: [references/license.md](references/license.md)
- POD shortcut commands (`=attr`, `=method`, `=opt`, …), `# ABSTRACT` and the sections
  Pod::Weaver generates: skill `getty-perl-pod`
