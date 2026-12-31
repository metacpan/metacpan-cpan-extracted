# LibPerlRs::Cover

[日本語](README.ja.md)

[![Test](https://github.com/hkoba/perl-LibPerlRs-Cover/actions/workflows/test.yml/badge.svg)](https://github.com/hkoba/perl-LibPerlRs-Cover/actions/workflows/test.yml)

Fast code coverage for Perl that writes a [Devel::Cover](https://metacpan.org/pod/Devel::Cover)
database.

LibPerlRs::Cover collects statement, subroutine, branch and condition coverage (and, when asked,
pod and time) and writes it in the database format of Devel::Cover 1.52. Reports come from
Devel::Cover's own `cover` command. The collector is written in Rust on top of
[libperl-rs](https://github.com/hkoba/libperl-rs).

```sh
HARNESS_PERL_SWITCHES=-MLibPerlRs::Cover prove -l -r t
cover
```

## Why

Under Devel::Cover, most of the time of a test suite goes to work that each test process does once:
loading Devel::Cover, and walking the symbol table and the op trees through `B`. A test suite
starts hundreds of processes, so that fixed cost is what you wait for. Here the walk is native
code, and the parts that need Perl code (`B::Deparse` for the text of branches and conditions,
`Pod::Coverage` for pod) run only in a process that meets a subroutine the database does not
describe yet.

The test suite of Plack (154 test files, 199 processes), statement, subroutine, branch and
condition coverage, perl 5.42.3, Linux x86_64:

| | time |
|---|---|
| no coverage | 20.7–20.9 s |
| Devel::Cover 1.52 | 92.2 s |
| LibPerlRs::Cover, empty database | 28.0 s |
| LibPerlRs::Cover, later runs | 23.3–25.7 s |
| LibPerlRs::Cover, `prove -j8`, empty database / later runs | 5.5 s / 4.2 s |

On the same suite the two databases agree on all but a few dozen of the 8623 lines they
report, and each of those is explained. See [docs/results.md](docs/results.md) for the
measurements and the comparison.

## Install

You need:

- perl 5.32 or later, on Linux. CI builds the module and runs its tests on 5.32 to 5.42 with
  threads and on 5.42 without threads, and on each of 5.32 to 5.42 it compares the results with
  those of Devel::Cover 1.52 on Devel::Cover's own test scripts. The Plack measurements above
  were made on 5.42 with threads only. Other platforms have not been tested.
  The libperl may be shared, as in the perls of Linux distributions, or static, as in the perls
  that perl-build, perlbrew and plenv build by default. With a static libperl CI builds and tests
  5.42 only, with and without threads, and does not compare with Devel::Cover.
- A Rust toolchain (`cargo` 1.85 or later) and LLVM with libclang, which libperl-rs needs for
  `bindgen`.
- Devel::Cover, for the `cover` command. Collecting does not load it.
- Optionally Pod::Coverage, for pod coverage.

```sh
perl Makefile.PL
make
make test
make install
```

`make` runs `cargo build --release` and puts the shared library where perl looks for it.
`make install` only copies what `make` built, so `sudo make install` does not run cargo as root.

`perl Makefile.PL` checks these requirements and writes no Makefile when one is missing. The
checks for the operating system and libclang are guesses:
`LIBPERLRS_COVER_FORCE=1 perl Makefile.PL` skips them.

## Usage

```sh
# one program
perl -MLibPerlRs::Cover script.pl

# a test suite
HARNESS_PERL_SWITCHES=-MLibPerlRs::Cover prove -l -r t

# report
cover
```

Options follow `=`, separated by commas, as with Devel::Cover:

```sh
perl -MLibPerlRs::Cover=-db,my_db ...
perl -MLibPerlRs::Cover=-coverage,statement,subroutine ...   # no hooks on the logical operators
perl -MLibPerlRs::Cover=-coverage,all ...                    # time and pod too
perl -MLibPerlRs::Cover=-coverage,statement,subroutine,pod-also_private-xx ...
```

The supported options are `-db`, `-coverage`, `-silent`, `-blib`, `-inc`, `+inc`, `-ignore` and
`+ignore`. Others (`-select`, `-dir`, ...) are ignored with a warning. `perldoc LibPerlRs::Cover`
describes them, and the environment variables.

## Differences from Devel::Cover

The results are meant to be those of Devel::Cover 1.52. The documentation of the module lists the
known differences; the ones to know before you start:

- **Do not mix databases.** A database written by Devel::Cover and one written by LibPerlRs::Cover
  number the parts of a file differently. Use a database with one of them only.
- One database is for one set of criteria: runs with and without branch and condition coverage (or
  pod) cannot share it. Delete the database to change criteria.
- An overloaded `bool` is called as often as without coverage. Devel::Cover 1.52 calls it more
  often, to learn the value of a condition.
- `-select` and `-dir` are not supported: every file outside `@INC` is reported, minus the test
  files when there is a `blib` directory and minus what `-ignore` / `+ignore` name.

## Documentation

- `perldoc LibPerlRs::Cover` — options, environment, differences from Devel::Cover, limitations.
- [docs/results.md](docs/results.md) — speed and agreement with Devel::Cover 1.52, and how to
  repeat the comparison.
- [docs/internals.md](docs/internals.md) — how it works.

`tools/` has the scripts that compare a database with Devel::Cover's, and `bench/` a benchmark.
They are for development and are not installed.

## License

Copyright (C) 2026 Kobayasi, Hiroaki.

This library is free software; you can redistribute it and/or modify it under the same terms as
Perl itself. See [LICENSE](LICENSE).

`LibPerlRs::Cover::Deparse` and `LibPerlRs::Cover::Pod` follow code of Devel::Cover, copyright
Paul Johnson, which is under the same terms.
