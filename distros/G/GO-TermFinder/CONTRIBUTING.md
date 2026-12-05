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
