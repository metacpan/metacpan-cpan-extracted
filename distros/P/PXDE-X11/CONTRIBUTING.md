# Contributing to PXDE::X11

Bug reports and patches are welcome through the
[GitHub repository](https://github.com/haxmeister/perl-PXDE-X11).
For security problems, follow [SECURITY.md](SECURITY.md) instead.

Use Linux and Perl 5.36 or newer. Install the dependencies described in
[README.md](README.md). Create a branch from main and keep changes focused.
Include a test for any bug fix or new behavior.

Run the following before opening a pull request:

```sh
perl Makefile.PL
make
make test
```

Install Xvfb to run the full integration tests. Never point tests at your
live desktop; they change root-window properties. In a Git checkout, also
run `prove -b xt/worker-stress.t` and `sh maint/test-dist.sh` when relevant.

Explain what changed and which tests passed. By contributing, you agree
that your changes may be distributed under the project's MIT license.
