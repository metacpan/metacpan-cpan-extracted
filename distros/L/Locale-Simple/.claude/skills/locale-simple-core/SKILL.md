---
name: locale-simple-core
description: Load on any change to locale-simple — its six runtimes (Perl, Python, JS, PHP, Go, Rust), the scraper, the six test suites and the release path.
---

# locale-simple — project-specific architecture

The conventions in `CLAUDE.md` are the source of truth. This skill encodes what this
repository is: one codebase that ships six packages with one API. Apply silently, do
not restate.

## One source, six packages

The msgids and the `.po`/`.mo` files are shared; only the runtime differs.

| Package | Path | Runtime |
|---|---|---|
| `Locale-Simple` (CPAN) | `lib/Locale/Simple.pm` | Perl, `Locale::TextDomain` (libintl-perl) |
| `locale-simple` (PyPI) | `python/locale_simple.py` | Python 3, stdlib `gettext` |
| `locale-simple` (npm) | `js/src/index.js` | JavaScript/TypeScript, reads po2json JSON |
| `raudssus/locale-simple` (Packagist) | `php/src/Simple.php`, `composer.json` | PHP ≥ 8.0, own `.mo` reader |
| `github.com/Getty/locale-simple` (Go) | `go/`, root `go.mod` | Go ≥ 1.21, own `.mo` reader, package `simple` |
| `locale-simple` (crates.io) | `rust/` | Rust ≥ 1.67, own `.mo` reader, macros |

The helpers: `l`, `ln`, `lp`, `lnp`, `ld`, `ldn`, `ldp`, `ldnp` (the `ld*` family takes
the text domain first), the configuration `l_dir`, `l_lang`, `l_dry`, `l_nolocales`,
`ltd`, and the deferred markers `N_`, `Nn_`, `Np_`, `Nnp_`, `Nd_`, `Ndn_`, `Ndp_`,
`Ndnp_` — identity stubs that exist so the scraper finds msgids declared before the
locale is known. Go capitalises (`L`, `LDir`, …), Rust uses macros (`l!`, `n_!`, …);
the full parity table and the accepted asymmetries are `.claude/rules/language-parity.md`.

**A change to one runtime is a change to all six**, bar those asymmetries.

## Layout

| Path | Purpose |
|---|---|
| `lib/Locale/Simple.pm` | Perl implementation and the exported helpers |
| `lib/Locale/Simple/Scraper.pm`, `Scraper/Parser.pm`, `Scraper/ParserShortcuts.pm` | the source scraper on `Parser::MGC` |
| `bin/locale-simple` | the `locale-simple` command (`Locale::Simple::CLI`), holds the POD of every subcommand |
| `bin/locale_simple_scraper`, `bin/po2json` | the deprecated older commands: one notice line on STDERR, otherwise unchanged. Use `locale-simple scrape` (same options) and `locale-simple po2json` (`--pretty` = `po2json -p`; plain `po2json`, without domain wrapper, has no equivalent) |
| `lib/Locale/Simple/CLI.pm` | `run(@argv)` of the `locale-simple` command: `scrape`, `po2json`, `help` |
| `lib/Locale/Simple/PO2JSON.pm` | `po2data` / `data2json`: the `.po` → JSON conversion, on `JSON::MaybeXS` |
| `python/` | `locale_simple.py`, `test.py`, `pyproject.toml`, `LICENSE` |
| `js/` | `src/index.js`, `src/index.d.ts`, `test/` (`node:test`), `rollup.config.js`, `LICENSE` |
| `php/`, `composer.json` | PHP package, PHPUnit suite |
| `go/`, `go.mod` | Go package and its tests |
| `rust/` | crate, tests, `LICENSE` |
| `t/`, `t/data/` | Perl suite and the fixtures every suite shares (`locale/de_DE/LC_MESSAGES/*.mo`, `plural-forms.json`) |
| `xbin/release.pl` | Python version bump, build and upload, called from `dist.ini` |
| `xbin/run-sibling-tests.pl` | runs the PHP, Go and Rust suites, skips a missing toolchain visibly |
| `.github/workflows/` | `test.yml` (all six suites), `publish-js.yml`, `publish-rust.yml`, `release-binaries.yml` |
| `scripts/` | `build-binary.sh`, `verify-binary.sh`, `check-binary-libs.sh`, `loaded-modules.pl`, `smoke-binary.sh`: build, verify and smoke-test the binary |
| `dist.ini`, `cpanfile`, `Changes` | the `[@Author::GETTY]` release config and the changelog |

## Build and test

```bash
prove -lr t/                                 # Perl (-l is mandatory)
python python/test.py                        # Python
cd js && npm install && npm test             # JavaScript
cd js && npm run build                       # JS bundles into js/dist/ (@rollup/wasm-node, any CPU)
composer install && composer test            # PHP
go test ./go/...                             # Go
cargo test --manifest-path rust/Cargo.toml   # Rust
```

`dzil test` runs all six: Python and JS through `run_test`, PHP, Go and Rust through
`xbin/run-sibling-tests.pl`. A skipped suite is not a passed one; CI runs all six.

## The release path

All six packages share one version series, the Perl `$VERSION`. The tag is `v%v.0`
(`tag_format`), so Perl `0.200` is tag `v0.200.0` — valid SemVer for npm, Go and
crates.io.

A release publishes only the ports that changed since their last published version;
what it publishes carries this release's version. A port without a change keeps its
old number and jumps to the then-current one at the next release with a change (PyPI
0.200 → 0.203, never 0.201 or 0.202 in between). "Changed" means
`git diff --quiet v<published>.0 <release ref> -- <port dir>/` reports a difference;
`Changes` and files outside the port directory do not count. The publish steps of
Python (`xbin/release.pl`), JS (`publish-js.yml`) and Rust (`publish-rust.yml`) ask
their registry for the published version and compare; an unreachable registry or an
unreadable answer fails the step loudly, a package never published (404) or a missing
tag of the published version publishes and says so in the log. A skipped port says
"<port>: unchanged since <version>, no upload" in the log. Go and Packagist read their
versions from the git tag, so every tag is a version there, change or not.

Perl carries the tag (`dzil release`). When only a non-Perl port changed, Getty sets the
tag by hand (`v0.NNN.0`, NNN = `$VERSION` in `lib/Locale/Simple.pm`); the upload paths
on the tag check for themselves. Afterwards `$VERSION` moves one number on before the
next `dzil release`, because the tag is taken. Python is published only through
`dzil release` (local, twine): a hand-set tag does not publish Python.

1. **`run_before_release`** — the five sibling suites, `xbin/release.pl python-prep %v`
   asks PyPI for the published version. With a change in `python/` it checks the PyPI
   credentials, bumps `python/locale_simple.py`, runs `python -m build` and `twine check`;
   without one it prints "python: unchanged since <version>, no upload", leaves the file
   as it is and writes the marker `python/.release-unchanged` (gitignored). Then
   `npm run build && npm pack --dry-run`.
2. **CPAN upload, release commit, tag, push** — the bundle; the GitHub release follows
   from `[GitHub::CreateRelease]`.
3. **`run_after_release`** — `xbin/release.pl python-upload` (twine). It consumes the
   marker `python-prep` left for an unchanged Python and then does nothing. A failed upload
   prints the by-hand retry command (`cd <repo root> && twine upload python/dist/…`)
   on STDERR and exits 0, so the tag, the push and the GitHub release still follow;
   the credentials are checked earlier, in `python-prep` (for a changed Python).
4. **On the tag push** — `publish-js.yml` (npm) and `publish-rust.yml` (crates.io)
   take the version from the tag and publish with Trusted Publishing (OIDC).
   Packagist follows through its GitHub hook, the Go module proxy on the first fetch.
5. **On the published GitHub release** — `release-binaries.yml` builds the binary for
   linux-x86_64 (container `perl:5.40-bullseye`), linux-aarch64 (same image) and
   macos-arm64 (`macos-15`), verifies it where it was built, smoke-tests each on clean
   machines (almalinux:9, ubuntu:22.04, debian:bullseye-slim, macOS 15 and 26) and
   attaches binaries, tarballs and one checksums file. `workflow_dispatch` with `tag`
   rebuilds a release's assets; without `tag` it is a probe run that keeps the results
   as Actions artifacts. A dispatch with a tag runs the workflow file from the
   dispatched ref and the scripts and code from the tag: a fix in `scripts/` or
   `lib/` ships with the next release, a fix in the workflow file applies to a
   rebuild of an existing tag.

When `python/` changed, the Python bump runs before the release commit on purpose:
`commit_files_after_release = python/locale_simple.py` folds it into that commit.
npm and crates.io publish from CI so that a failing upload never leaves a half-done
dzil release.

The releasing box needs `python -m build`, `twine` and PyPI credentials: `~/.pypirc`
with a `[pypi]` token, or `TWINE_USERNAME` and `TWINE_PASSWORD`. For a
changed Python, `python-prep` stops the release before anything is published when neither
is there; an unchanged Python needs no credentials.
The registries need the npm Trusted Publisher (`publish-js.yml`), the crates.io
Trusted Publisher (`publish-rust.yml`) and the Packagist package with its GitHub hook.

`.gitattributes` shapes the Packagist download (GitHub zip = `git archive`): it keeps
`lib/`, `t/`, `python/`, `js/`, `bin/`, `xbin/` out and `composer.json`, `php/` in.
Check with `git archive --format=zip HEAD | zipinfo -1 -`. The Go module zip ignores
`export-ignore` and always holds the whole repository.

## The command line

`locale-simple` has the subcommands `scrape` (options pass through to
`Locale::Simple::Scraper`; `scrape --help` prints them, the text lives in the module), `po2json FILE [--domain NAME] [--pretty]`, `help`
(`-h`, `--help`) and `--version`. `Locale::Simple::CLI::run(@argv)` returns the
exit code and `bin/locale-simple` passes it to `exit`:

| Code | Case |
|---|---|
| `0` | success, `help`, `--version`; `scrape` also when it reports parse errors |
| `1` | a command failed: `scrape` died; `po2json` cannot read or parse the file (message on STDERR) |
| `2` | a bad call: missing or unknown command, bad options or arguments (`scrape --bogus`, `scrape --output xml`, `po2json` without file); usage on STDERR, nothing on STDOUT |

`po2json` output follows `msgfmt`: no fuzzy, obsolete or untranslated entries.
`locale-simple-binary-worker` owns the PAR-packed `locale-simple` binary and its
release workflow.

## The scraper

`Locale::Simple::Scraper` walks the current directory and extracts the calls of all
six languages plus Text::Xslate templates (`.pl .pm .t .py .js .php .go .rs .tx`).
The quirks that carry weight:

- **`t/50-scrape.t` uses `Test::Regression`.** When the output changes on purpose,
  regenerate with `TEST_REGRESSION_GEN=1 prove -l t/50-scrape.t` and read the
  `t/out/` diff. The test scrapes `lib/` too, so POD edits in `Locale::Simple` move
  `t/out/scrape_00_err`.
- **The `@default` list in `t/50-scrape.t` keeps out** `python`, `js`,
  `node_modules`, `xt/`, the generated `t/author-*`/`t/release-*` tests and every
  fixture directory (`n-`, `arg-`, `escape-`, `literal-fixtures`). A new fixture
  directory gets its `--ignore` there, or it moves the references.
- **Only constant literals become msgids.** The msgid, plural, context and domain
  must be literals in the language's own forms and escapes; interpolating literals
  (Perl `$`/`@`, PHP `$name`) and Python f-/b-strings are skipped and reported.
  The count and later arguments may be any code. `t/52`–`t/55` pin this per
  language; their fixtures were checked against the real interpreters.
- **`with_ws` sets both `$patterns{ws}` and `$patterns{_skip}`.** `Parser::MGC` skips
  `_skip` (whitespace and comments).
- **Go fixtures under `t/data/` start with `//go:build ignore`** — the root `go.mod`
  would compile them.

## Perl-version traps

- **Test a `Parser::MGC::Failure` with `ref $e and UNIVERSAL::isa( $e, 'Parser::MGC::Failure' )`.**
  On perl 5.32.x, once Parser::MGC 0.23's infix `isa` has run on a class, the `->isa`
  method no longer resolves for it; the function form works on every perl, and `ref`
  keeps a plain-string error out. `t/50`, `t/52`, `t/54` and `t/55` catch it on a 5.32 perl.

## House rules for this repository

- **Use `use Module;`** — `require` only for runtime plugin loading.
- **`->instance` for singletons**, `->new` otherwise.
- **Pin Getty-authored dependencies to their latest CPAN release** in `cpanfile`
  (`cpanm --info ModuleName`).
- **The release branch comes from the bundle** (`main`), not from `dist.ini`.

## The usage skills are canonical copies

`.claude/skills/{perl,python,js,php,go,rust}-localization-with-locale-simple` are
skills for *consumers* of locale-simple; other projects install them from here with
skilletor. A change to the public API updates the implementation and these six skills
together; `locale-simple-doc-writer` owns them.

## Lanes

One owner per file; the lane table is in `.claude/rules/locale-simple-rules.md`.

## References

- `.claude/rules/language-parity.md` — what stays in sync, the accepted asymmetries.
- `references/mo-reader.md` — the `.mo` reader, locale chain, Plural-Forms and
  sprintf specification for the runtimes with an own reader (PHP, Go, Rust, and
  JavaScript for the chain and the plural evaluator).
