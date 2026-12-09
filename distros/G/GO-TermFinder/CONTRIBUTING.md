# Contributing to GO-TermFinder

For ordinary bugs, open a GitHub issue with the GO-TermFinder version, the
expected and actual results, and the smallest input that reproduces the
problem. For vulnerabilities, follow [the security reporting instructions](SECURITY.md).

To build and test a change, install the prerequisites listed in [README](README),
then run:

```sh
perl Makefile.PL
make
make test
```

Include a regression test with a bug fix when possible. Use small fixtures
without private data. The source distribution includes the generated SWIG
bindings. If a change requires regenerating them, edit `native/Native.i` and
run `make regenerate-swig`.

## Author checks

After building, run `prove -b xt/*.t` to check POD syntax and coverage,
Perl::Critic, Perl syntax and pragmas, and POD spelling. The checks skip
if their optional dependencies are unavailable. Install them with:

```sh
cpanm Test::Pod Test::Pod::Coverage Test::Perl::Critic Test::Strict Test::Spelling Test::Kwalitee
```

Spelling also needs a spell checker such as Aspell on PATH.

The Kwalitee check needs the metadata in an unpacked source archive.
Run `make dist`, unpack the archive, then run
`prove /path/to/checkout/xt/kwalitee.t` from the unpacked directory.
The author tests live in the repository and outside the CPAN test suite.
