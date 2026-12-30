# Contributing

Thank you for considering contributing to **QIB::OpenRouter**!

## Reporting Issues

- Check the existing [issues][] to see if your bug or feature request has
  already been reported.
- Include a clear description of the problem, the Perl version, your OS, and
  a minimal code example that reproduces the issue.
- If you get an error, include the full error output.

[issues]: https://github.com/telatina/perl-qib-openrouter/issues

## Contributing Code

1. **Fork** the repository and create a branch from `main`.
2. **Make your changes** — keep the code style consistent with the surrounding
   code:
   - Use `use strict; use warnings;` and `use 5.016` or later.
   - Follow [Perl Best Practices][] and [perlstyle][] where reasonable.
3. **Add tests** for any new functionality or bug fix. The test file is
   `t/openrouter.t`. Run the full suite with `make test` or directly with
   `prove -l t/`.
4. **Check with `perl -cw`** and consider running [Perl::Critic][] if you
   have it installed.
5. **Commit** your changes with a clear, descriptive commit message.
6. **Push** to your fork and open a pull request.

[Perl Best Practices]: https://oreilly.com/library/view/perl-best-practices/0596001738/
[perlstyle]: https://perldoc.perl.org/perlstyle
[Perl::Critic]: https://metacpan.org/pod/Perl::Critic

## Coding Guidelines

- **Minimum Perl version**: 5.16
- **No XS or compiler dependencies** — keep the distribution pure-Perl.
- **Dependencies**: Keep `PREREQ_PM` minimal. OpenRouter's API speaks JSON
  over HTTPS; `HTTP::Tiny` and `JSON::PP` are our chosen building blocks.
- **Error handling**: Throw `QIB::OpenRouter::Error` instances for API errors.
  Use `croak` from `Carp` for argument validation.
- **Tests**: The test suite uses `Test::More`. Tests should never require a
  live API key; use the FixtureTransport mechanism from `t/openrouter.t`.

## Running Tests

```sh
perl Makefile.PL
make test
```

Or without a generated `Makefile`:

```sh
prove -l t/
```

## Release Process

Maintainers will handle releasing to CPAN. No pull request needs to worry about
version bumps or MANIFEST updates — those are done as part of the release.