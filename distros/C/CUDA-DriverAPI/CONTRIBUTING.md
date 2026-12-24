# Contributing to CUDA::DriverAPI

## Setup

- Perl 5.40 or later (CI covers 5.40, 5.42 and 5.44).
- The CUDA Toolkit 12.0 or later with NVRTC. `builder/MyBuilder.pm` finds it
  in the usual places (see INSTALLATION in the POD; `xt/builder.t` tests the
  lookup); set `CUDA_HOME` only to pick a specific one. On WSL, install only
  the toolkit; `libcuda` comes from the Windows driver through
  `/usr/lib/wsl/lib`.
- Dependencies, including the author tools and the optional PDL (needed for
  `t/09_pdl.t`; `t/10_without_pdl.t` checks the module also works without it):

  ```sh
  cpanm --with-configure --with-develop --installdeps .
  ```

## Build and test

```sh
perl Build.PL && ./Build && ./Build test   # unit tests; GPU tests skip without a device
minil test --release                       # plus POD, spelling, Perl::Critic, examples
perl -Mblib author/bench-array.pl          # array transfer benchmark
```

Tests that need a GPU call `skip_all` only when there is no driver or no device
(`no_device_reason` in `t/lib/DriverAPITest.pm`; any other failure fails the test),
so CI (which has no GPU) only builds the module and runs the rest. Run the full
suite on a machine with an NVIDIA GPU before sending a change.

## Lint, formatting and secrets

```sh
author/lint.sh         # perltidy, perlcritic, driver ABI, test PTX version, English only, actionlint, gitleaks
author/lint.sh --fix   # reformat Perl files with .perltidyrc first
```

It needs `perltidy` and `perlcritic` (develop dependencies), plus
[gitleaks](https://github.com/gitleaks/gitleaks) and
[actionlint](https://github.com/rhysd/actionlint). CI runs the same script.

`.pre-commit-config.yaml` checks staged changes for secrets, Japanese text and
formatting on every commit; enable it with `prek install` (or `pre-commit install`). Never
commit tokens, passwords, keys or `.env` files; `.gitignore` excludes the
usual names, and gitleaks catches the rest. A false positive goes into
`.gitleaksignore`, not around the hook.

`author/check-english.pl` finds Japanese text in files and (with `--commits`)
commit messages; `author/lint.sh` runs both. `xt/release-content.t`, run by
`minil test --release` in the build directory (CI runs it on every pull
request, the release pull request included, before `release.yml` builds the
tarball with `minil dist --skip-prepare --no-test`), checks what
would be uploaded: only the usual files, no credentials or agent instructions,
no Japanese text, and no secrets (gitleaks, when installed).

C and XS are not auto-formatted (clang-format cannot parse XS); follow the
surrounding style and `.editorconfig`.

## Releasing

Releases run on GitHub Actions (Minilla with tagpr, as in
https://songmu.jp/riji/entry/2026-12-18-minilla-on-github-actions.html):

1. Every push to `master` updates a release pull request (`tagpr.yml`). It runs
   `minil prepare` with the next version: the patch version by default, or
   the minor or major version when the pull request has the label
   `tagpr:minor` or `tagpr:major`. Its `Changes` entry is what the pull
   requests wrote under `{{$NEXT}}`: check it is complete, and review the
   `META.json` and version diff like any other.
2. Merging it creates the tag and dispatches `release.yml`, which builds the
   tarball with `minil dist --skip-prepare --no-test` (`release-build.yml`),
   attests it, uploads it to PAUSE and publishes a GitHub release.
3. If the dispatch of `release.yml` ever fails, run it by hand on the tag
   (Actions > release > Run workflow, "Use workflow from" the tag).

One-time setup by the maintainer: a PAUSE API token in the repository secret
`PAUSE_TOKEN` (or as a secret of the `release` environment, which can also
require an approval before each upload; if it limits deployment branches,
allow the tags `v*`, as the release runs on the tag), and "Allow GitHub Actions
to create and approve pull requests" in the repository's Actions settings,
which tagpr needs to open its pull request. tagpr uses GITHUB_TOKEN, whose
pull requests trigger no workflow, so `tagpr.yml` dispatches `test.yml` on
the release branch itself.

## Layout

| Path | Contents |
| --- | --- |
| `lib/CUDA/DriverAPI.xs` | Driver API and NVRTC calls, array conversion |
| `lib/CUDA/DriverAPI.pm` | Class methods (`device`, versions) and the main POD |
| `lib/CUDA/DriverAPI/Device.pm` | Primary context, allocation and code loading, `destroy` |
| `lib/CUDA/DriverAPI/Memory.pm`, `Buffer.pm`, `HostBuffer.pm` | Shared byte and array access; device memory; page-locked host memory |
| `lib/CUDA/DriverAPI/Stream.pm`, `Event.pm`, `Graph.pm` | Streams (and `with_stream` in `Device.pm`), events, captured graphs |
| `lib/CUDA/DriverAPI/Program.pm`, `Kernel.pm` | Loaded code, kernel launches and argument packing |
| `lib/CUDA/DriverAPI/Error.pm` | Exception objects for driver and NVRTC errors |
| `lib/CUDA/DriverAPI/Constants.pm` | Attribute and limit names, generated from `cuda.h` by `author/gen-constants.pl` |
| `builder/MyBuilder.pm` | Finds the CUDA Toolkit and links `libnvrtc` (`libcuda` is loaded at run time) |
| `t/` | Tests; `t/ptx/*.ptx` are built from the `.cu` next to them |
| `xt/` | Author tests (Perl::Critic, examples, builder, release content) |
| `eg/` | Examples |
| `author/` | Lint and check scripts, constant generator, benchmarks |

## Generated files

Do not edit these by hand:

- `Build.PL`, `META.json` and `README.md` come from Minilla. Change `cpanfile`,
  `minil.toml` or the POD in `lib/CUDA/DriverAPI.pm`, then run `minil build`.
- `lib/CUDA/ppport.h` comes from `Devel::PPPort`.
- `lib/CUDA/DriverAPI/Constants.pm`: regenerate with `perl author/gen-constants.pl`
  when a new toolkit adds attributes.
- `t/ptx/*.ptx`: regenerate with the `nvcc` of CUDA 12.0,
  `nvcc -ptx -arch=compute_75 t/ptx/NAME.cu -o t/ptx/NAME.ptx`. CUDA 12.0
  drivers accept PTX ISA 8.0 at most, and newer toolkits write a newer
  `.version`, which `author/lint.sh` rejects.

## Style

- `use v5.40` with signatures; no experimental features.
- Every public method is documented in POD and has tests, including error
  cases.
- XS functions are private (`_name`) and wrapped by Perl methods that validate
  arguments; errors from the driver go through `CHECK_CU`/`CHECK_NVRTC`.
- Record user-visible changes in `Changes`.
