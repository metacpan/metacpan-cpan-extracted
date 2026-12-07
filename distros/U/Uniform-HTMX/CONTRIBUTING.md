# Contributing to Uniform::HTMX

Thanks for considering a contribution! This document covers the basics for
getting a change accepted.

## Reporting Bugs

Please open an issue at:
https://github.com/haxmeister/perl-Uniform-HTMX/issues

Include the version of `Uniform::HTMX` you're using, your Perl version
(`perl -v`), and a minimal reproduction if possible.

For security vulnerabilities, see `SECURITY.md` instead of opening a public
issue.

## Submitting Changes

1. Fork the repository and create a branch for your change.
2. Make your change, following the existing code style (4-space indent, no
   tabs, `strict`/`warnings` everywhere).
3. Add or update tests under `t/` covering your change. New public methods
   or behavior changes should come with test coverage.
4. Run the test suite:

   ```
   cpanm --installdeps .
   perl Makefile.PL
   make
   make test
   ```

5. Update `Changes` with a short description of your change under a new
   version heading (or an "unreleased" heading if you're not sure what the
   next version number will be).
6. If you're changing or adding public API, update the POD in
   `lib/Uniform/HTMX.pm` to match.
7. Open a pull request describing what changed and why.

## Design Principles

When contributing, please keep these in mind (see the "EXTENDING
UNIFORM::HTMX" section of the module's POD for the full rationale):

  * Public request/response methods should stay implemented in terms of the
    small set of overridable hooks (`_in`, `_out`, `_encode_json`,
    `_decode_json`, `_normalize_headers`) rather than reaching into
    `$self->{...}` directly, so subclasses only need to override a hook to
    change behavior everywhere.
  * `_response_header` and `_event_header` enforce the validation that
    prevents header-injection (CR/LF) issues. New response-setting methods
    should be built on top of these, not bypass them.
  * Changes should remain backward compatible with existing subclasses
    (e.g. `Uniform::HTMX::PSGI`, `Uniform::HTMX::Mojolicious`) unless
    explicitly discussed as a breaking change.

## Release archives

When adding files meant for CPAN, update `MANIFEST`. Run `make dist` and
check the archive includes the intended documentation, tests, and modules.

## Code of Conduct

Be respectful and constructive. Disagreements about design are fine and
expected; personal attacks are not.
