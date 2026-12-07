# Contributing to Linux::Event::WebSocket

Bug reports, tests, documentation fixes, and code improvements are welcome.

## Reporting problems

Open an issue in the
[issue tracker](https://github.com/haxmeister/perl-Linux-Event-WebSocket/issues).
Include your Perl version, module versions, Linux distribution, and a
small example showing the problem. For security issues, see
[SECURITY.md](SECURITY.md) instead.

## Building and testing

Fork the repository, clone your fork, and create a branch from main.
Use Linux with Perl 5.36 or newer, a C compiler, make, and the build
dependencies required by Linux::Event.

```sh
cpanm --installdeps .
perl Makefile.PL
make
make test
```

## Making changes

Keep changes focused. Preserve the public client, server, and connection
APIs unless a breaking change has been discussed. Keep socket, TLS, and
event loop ownership in Linux::Event. Add tests for changes to protocol
validation, framing, close behavior, and connection handling. Update the
POD and README when public behavior changes.

Changes to vendored code should preserve its original license notices
and be documented in vendor/bq_websocket/README.md.

## Checking the release archive

```sh
make manifest
make dist
make disttest
```

Keep the root license, security and contribution guides, and the vendored
license in the archive. Repository-only tools and generated build files
should remain excluded.

## Submitting changes

Open a pull request against main. Explain what changed, why it was needed,
and which tests you ran. Keep unrelated changes separate. Be respectful
and constructive in discussions.
