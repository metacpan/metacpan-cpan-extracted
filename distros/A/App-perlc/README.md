# perlc

Compile check a whole Perl repository with a single perl -c.

## A tool for development

perlc is for a developer in the middle of a change. Run it from anywhere inside
any repository, without knowing which modules it holds or how its code starts
up. perlc finds the lib directory, generates one script that uses every module
in it, and runs `perl -wc` on that script. The output is `perl -wc`'s own, the
same you read when checking one file, and the check takes seconds, fast enough
to run after every edit.

When the check fails, perlc helps find where the error came from:

- `--verbose` prints each package as it loads, so an exception can be traced to
  the package that raised it
- `--warn-with-stack-trace` adds a stack trace to each warning, even one from
  within a CPAN module
- `--script-only` generates the script without running it, so it can be run by
  hand, such as with `perl -d`

## What perlc adds

Options that change how the check is done can be given on the command line, or
saved to the lib directory's `.perlcrc` with `perlc config`, as defaults for the
repository or behind a custom option of your own. Among them:

- `--ignore` leaves out a package or directory, such as QA code that does work
  in a BEGIN block.
- `--isolated-namespace` loads a namespace last, and fails if other code already
  loaded it.
- `--setup-do` and `--setup-eval-cmd` set up the process before any module
  loads, from a Perl file or from the Perl code a command prints, such as to
  check against a test database rather than a live one.
- `--plugin` filters and orders the modules loaded, and runs code around each
  one.

`perlc --man` lists them all.

## Install

```bash
cpanm App::perlc
```

Or from a checkout:

```bash
perl Makefile.PL && make && make test && make install
```

## Dependencies

- perl 5.8.3 or later.
- YAML::Tiny. The other modules perlc uses come with perl 5.14 and later.
- git, to find the lib directory. Without it, name one with `--lib`.
- No C compiler: every module is pure Perl or comes with perl.

[perl 5.6](https://github.com/tmhall/perlc/blob/main/docs/perl-5.6/README.md) is
possible, but not done until someone
[needs it](https://github.com/tmhall/perlc/issues/new).

## Usage

From anywhere inside a repository:

```bash
perlc
```

perlc finds the lib directory to check: the nearest directory with a saved
`.perlcrc`, or else the directory holding most of the modules in the git
repository. Use `--lib <dir>` to name it.

Some common options:

```bash
# Skip a directory, a package, or everything beneath a namespace
perlc --ignore QA/ --ignore Legacy::Report --ignore Legacy::

# Load a namespace last, and fail if other code already loaded it
perlc --isolated-namespace QA::

# Get past a newly added CPAN dependency you have not installed yet
perlc --fake-missing-cpan New::Cpan::Module

# Show each package as it loads, and add a stack trace to warnings
perlc --verbose --warn-with-stack-trace
```

Options can be saved to the lib directory's `.perlcrc`, either as defaults or
behind a custom option of your own. A custom option can skip code you aren't
changing, to keep each check quick, or point the configuration at a local test
database in any environment:

```bash
perlc config add --ignore QA/
perlc config add no-soap --description 'Skip the Soap modules' --ignore Soap::
perlc config add testdb --description 'Point to the test db' \
    --setup-eval-cmd '../bin/testdb_env --as-perl'
perlc --no-soap --testdb
perlc config list
```

See `perlc --man` for every option, including environment overrides and
plugins, and `perldoc App::perlc::Plugin` to write a plugin of your own.

## From a test suite

`Test::perlc` runs perlc as a test, so the compile check can be the first test
of a regression run, and stop it when the code doesn't compile:

```perl
# t/00-perlc.t: stop the run early if the repository doesn't compile cleanly
use Test::More tests => 1;
use Test::perlc;

perlc_ok() or BAIL_OUT('perlc compile check failed');
```

`perlc_ok` fails on any warning too, unless given `allow_warnings => 1`. See
`perldoc Test::perlc`.

## License

Copyright Miller Hall.

This program is free software; you can redistribute it and/or modify it under
the same terms as Perl itself. See [LICENSE](LICENSE) and
<https://dev.perl.org/licenses/>.
