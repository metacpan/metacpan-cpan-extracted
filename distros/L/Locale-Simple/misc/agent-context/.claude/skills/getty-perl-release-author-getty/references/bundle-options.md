# `[@Author::GETTY]` options

Read when setting, reading or debugging an `[@Author::GETTY]` option in `dist.ini`.
To see what the bundle actually loaded for a dist, build it and read
`x_Dist_Zilla.plugins` in the built `META.json` (the bundle loads `[MetaConfig]`).

## Feature Toggles (Boolean)
- `no_cpan` - Drops UploadToCPAN and `[Authority]`. Adds `[FakeRelease]` so `dzil release` still commits, tags, bumps and pushes — unless the dist brings a Releaser through the bundle (`docker_image`, or any `run_*_release` key). A Releaser written into `dist.ini` by hand is not seen, so the fake one comes too. Also defaults `version_finder` to `:MainModule` and `no_license` to 1, keeps `.karr` in the tarball, and dies when `author` is set to anything but `GETTY`
- `no_license` - No LICENSE generated, none demanded; a committed one still ships, unchecked. Default 1 with `no_cpan`, else 0. Dies together with `generate_license`
- `generate_license` - Go back to a generated LICENSE: `@Basic` keeps its License plugin, no LicenseFile check is added. Default 0 — the bundle expects a committed LICENSE
- `no_podweaver` - Skip PodWeaver
- `no_changes` - NextRelease writes a blank heading and `Test::ChangesHasContent` is dropped
- `no_installrelease` - Skip InstallRelease (`cpanm .` after the upload) and the `InstallCheck` before it
- `no_makemaker` - Skip MakeMaker. Implied by `xs`, `xs_alien` and `alien_repo`, not by `alien_build`
- `xs` - Use ModuleBuildTiny (for XS without Alien deps); implies `no_makemaker`
- `no_install` - Adds MakeMaker::SkipInstall: the dist can't be installed. Dies together with `no_makemaker` (so also with `xs`/`xs_alien`)
- `deprecated` - Add Deprecated plugin
- `adoptme` - Add x_adoptme metadata
- `include_readme` - Ship README.md (excluded from the tarball by default)
- `no_github` - Skip GithubMeta and the GitHub release. Auto-set to 1 when no remote URL (`git config remote.*.url`) points at github.com; set `no_github = 0` to force the GitHub plugins on anyway
- `no_github_release` - Skip only the GitHub release (`Author::GETTY::GitHubRelease`, a GitHub::CreateRelease subclass). Same auto-detection. When active, `dzil release` creates the release as a draft, attaches the tarball, then publishes it; it needs `~/.github-identity` (`login` + `token` with Contents write). A failed upload leaves the draft
- `gitea` - Treat the remote host as Gitea/Forgejo (repository/bugtracker/homepage via `Author::GETTY::GiteaMeta`). Only needed for self-hosted instances — `codeberg.org` and `src.ci` are auto-detected. No effect when a GitHub remote exists

Repository metadata reads `origin`, or the first remote without one: GitHub → GithubMeta, Gitea/Forgejo → GiteaMeta, any other remote → `[Repository]`, no remote → none.

## Gathering (`Git::GatherDir`)
- `gather_include_dotfiles` - Default 1: tracked dotfiles ship
- `gather_include_untracked` - Default 0
- `gather_exclude_filename`, `gather_exclude_match` - Multi-value; added to the built-in exclusions (`README.md` unless `include_readme`, `.karr` unless `no_cpan`)

## Identity & Metadata
- `author` - CPAN author for the authority (default `GETTY`)
- `authority` - Override the authority, e.g. `authority = ETHER` when uploading modules owned by another author; bare or `cpan:`-prefixed (default: the `author` value)

## XS with Alien
- `xs_alien = Alien::Foo` - Auto-configures MakeMaker::Awesome for XS+Alien (`LIBS`/`INC` from the Alien, `OBJECT`)
- `xs_object = Name` - Override XS object name (default: last component of the Alien name)

## Versioning
Three paths, by which of these is set:

- Default - `@Git::VersionManager`: the version comes from the main module's `$VERSION` (RewriteVersion::Transitional, falling back to Git::NextVersion on the last tag, its `version_regexp` derived from `tag_format`), bumped after the release.
- `task = 1` - Date versions: AutoVersion with format `yyyyMMdd.NNN` (`NNN` from env `N`, default 000); the documented `version = N` reaches AutoVersion's `major`, which that format never uses. TaskWeaver instead of PodWeaver (dies together with `weaver_config`), PkgVersion, `@Git` instead of `@Git::VersionManager`, NextRelease stamps Changes.
- `manual_version = 1` - A flag, not a version: `manual_version = 1.2` dies on its type check. The version is `version = ...` at the top of `dist.ini`, PkgVersion inserts it, `@Git` commits and tags, nothing bumps. No NextRelease: write the Changes heading of the version by hand (`Test::ChangesHasContent` still checks it).

- `version_finder` - Multi-value; forwarded as the `finder` of RewriteVersion::Transitional + BumpVersionAfterRelease (default path) and PkgVersion (task/manual_version path). Default `:InstallModules :PerlExecFiles` (non-Perl executables untouched); `:MainModule` with `no_cpan`. An explicit value wins.

## Build & Release
- `weaver_config` - PodWeaver `config_plugin` to use (default: the bundle's own, `@Author::GETTY`)
- `installrelease_command` - Command used to install after release (default `cpanm .`)
- `Author::GETTY::InstallCheck` - Always on (not an option): `cpanm --test-only` on the tarball before the upload, between TestRelease and ConfirmRelease. A failure stops the release with nothing uploaded and points at `~/.cpanm/build.log`. Off with `no_installrelease` or `alien_repo`

## Docker
- `docker_image` - Image repository. Auto-adds one Docker::API plugin, which is a working Releaser on its own (no UploadToCPAN needed for non-CPAN dists). Every `dzil build` then builds the image and needs a reachable container engine; `DZIL_DOCKER_API_SKIP=1` skips the image for a run
- `docker_tags` - Whitespace-separated tag list (default: `latest %V %v`); an explicit list replaces the default
- `docker_local` - Build and tag the image, but don't push
- `docker_default` - Set to 0 to suppress the auto-added plugin when you configure builds exclusively through `[@Author::GETTY::Docker / name]` subsections
- `[@Author::GETTY::Docker / name]` - One Docker::API plugin each; inherits `image`, `tags`, `local` from the `docker_*` keys; also `target`, `network_mode`, `dockerfile`, `build_arg`, `label`, `platform` (exactly one), `pull`, `no_cache`, `fail_if_tag_exists`, `skip_latest_on_trial`, …

## Binary
Standalone `pp` binaries of the dist's scripts as assets of the GitHub release, packed by the bundle's shared workflow. Only `binary` is needed. Skill `perl-par-binary-release` describes a hand-built per-dist pipeline; under the bundle the shared workflow replaces it, while its lessons on what `pp` misses and how to verify still apply.
- `binary` - Whitespace-separated names, repeatable; each is packed from `bin/NAME`. Turns the binary release on and forces the GitHub release: the bundle dies with `no_github`, `no_github_release` or no GitHub remote
- `binary_modules` - Extra modules packed into every binary (`-M`). `Foo::*` packs everything below `Foo/` but not `Foo.pm` itself; an empty namespace does not fail
- `binary_require` - Modules or `Namespace::*` globs that must be inside every finished binary, or the build fails
- `binary_pp_args` - Shell command whose output is added to the `pp` command line, one argument per line
- `binary_verify` - Shell command run after packing with the binary's path appended; runs without `PERL5LIB`, the packing perl's is in `DZIL_BINARY_PERL5LIB`
- `binary_smoke` - Like `binary_verify`, run by the workflow on every platform on a machine without Perl; neither `PERL5LIB` nor `DZIL_BINARY_PERL5LIB`
- `binary_platforms` - Out of `linux-x86_64 linux-arm64 macos-arm64 macos-x86_64 windows-x86_64` (default: all five). Dist-wide, refused in a subsection
- `binary_prepare` - Shell command run once per platform before the dependencies are installed; its first word must be a file of the dist. Dist-wide, refused in a subsection
- `binary_default` - Set to 0 to not add the binaries from `binary` and configure them through `[@Author::GETTY::Binary / name]` subsections
- `[@Author::GETTY::Binary / name]` - One binary configured on its own, e.g. `script` when it is not `bin/name`; inherits `binary_modules`, `binary_require`, `binary_pp_args`, `binary_verify`, `binary_smoke`
- Caller workflow - the dist's own `.github/workflows/binaries.yml` calls `Getty/p5-dist-zilla-pluginbundle-author-getty/.github/workflows/dzil-binary.yml@binary-v1` on `release: published`; `dzil release` is refused without that file. Full text in the bundle POD under "Binaries". The GitHub release of a dist with binaries is not marked latest; the workflow does that after attaching them
- `DZIL_BINARY_SKIP=1` - `dzil build` packs again as a local check and needs `pp` in the `PATH`; this skips it, including `binary_verify` and `binary_smoke`

## Support
- `irc = #channel` - IRC channel (`#` optional); written to META as `x_IRC` and shown in the SUPPORT section
- `irc_server` - Server (default: irc.perl.org)
- `irc_user` - Username for the SUPPORT section (default `Getty` when `author` is `GETTY`, else none)

## Git
- `release_branch` - Branch for releases (default: main); also the GitHub release's target
- `tag_format` - Release tag format. Default `%v`, the bare `$VERSION` (`0.317`) — *not* a v-prefixed SemVer tag. Use `v%v.0` when the tag must satisfy strict vMAJOR.MINOR.PATCH (Perl's decimal `$VERSION` has only two parts, the `.0` supplies the patch part)
- `commit_files_after_release` - Multi-value; extra files folded into the release commit (via Git::Commit's `allow_dirty`). For artefacts a `run_before_release` hook rewrites, e.g. a sibling Python/JS version file. Not needed for bumped Perl executables: the post-release commit takes `^lib/.*\.pm$`, `^bin/` and `^script/`

## Alien (prefix `alien_`)

- `alien_build = 1` - Alien::Build-based dist: adds AlienBuild (Makefile.PL driven by Alien::Build::MM), keeps MakeMaker, expects an `alienfile` in the dist root

For wrapping C libraries with Alien::Base (`[Alien]`, added when `alien_repo` is set). It replaces InstallRelease and InstallCheck with a `./Build install` during the release tests (not with `no_installrelease`):

**Required:**
- `alien_repo` - URL to download releases from

**Library identification:**
- `alien_name` - Name of the alien package
- `alien_bins` - Executables to install

**Archive pattern matching:**
- `alien_pattern` - Full regex pattern for archive matching
- `alien_pattern_prefix` - Prefix (e.g., `mylib-`)
- `alien_pattern_version` - Version regex (the Alien plugin's default: `([\d\.]+)`)
- `alien_pattern_suffix` - Suffix (e.g., `\.tar\.gz`)

**Build configuration:**
- `alien_msys` - Use MSYS on Windows
- `alien_autoconf_with_pic` - Pass --with-pic to autoconf (on by default in the Alien plugin)
- `alien_isolate_dynamic` - Isolate dynamic libraries
- `alien_version_check` - Command to check installed version

**Custom build commands (for non-autoconf projects):**
- `alien_build_command` - Custom build commands (multi-value, use `%s` for prefix)
- `alien_install_command` - Custom install commands (multi-value)
- `alien_test_command` - Custom test commands (multi-value)

**Dependencies:**
- `alien_bin_requires` - Build dependencies (multi-value)

## Run Hooks (prefix `run_`)
Phases: `before_build`, `after_build`, `before_release`, `release`, `after_release`, `test`. Each phase with a key gets one `[Run::<Phase>]`. Per phase, all repeatable:

- `run_<phase>` - always
- `run_if_trial_<phase>`, `run_no_trial_<phase>` - only on / never on a trial
- `run_if_release_<phase>`, `run_no_release_<phase>` - only during / outside `dzil release` (in the release phases the `if` form always runs, the `no` form never)

Placeholders from Dist::Zilla::Plugin::Run: `%n` name, `%v` version, `%d` build dir (not in `before_build`), `%a` archive (release phases). `%s` is positional per phase: `before_build` version; `after_build` build dir, then version; `before_release`/`release` archive; `after_release` archive, then version.

Use a run hook for the project-specific step that follows a release — a Docker
build and push, a deploy script — so it travels with `dzil release` instead of
living in someone's shell history. Never wire up a step the bundle already
performs; the hook is for what it does *not* know about. Set it as a bundle key, not
as a hand-written `[Run::Release]` section: only the key counts as the Releaser of a
`no_cpan` dist.

```ini
[@Author::GETTY]
run_release = docker build -t registry/app:%v %d && docker push registry/app:%v
```
