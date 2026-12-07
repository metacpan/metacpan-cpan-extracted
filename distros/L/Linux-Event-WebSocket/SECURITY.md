# Security Policy

## Supported versions

Please report security problems against the latest release of
Linux::Event::WebSocket on CPAN. Include any older versions known to
be affected.

## Reporting a vulnerability

Report security issues privately to Joshua S. Day at
[hax@cpan.org](mailto:hax@cpan.org). Please do not open a public issue
that reveals a security flaw before a fix is available.

Include the module version, Perl version, Linux distribution, and
versions of related modules. Describe the problem, its impact, and
the smallest example that reproduces it. Remove passwords, tokens,
private keys, and other sensitive data from your report.

Please allow time for investigation before sharing details publicly.

## Scope

This distribution handles WebSocket opening handshakes, framing,
message validation, and connection behavior. Linux::Event handles
the underlying sockets and TLS. Report issues in other modules to
their maintainers when the cause is known.

Applications must still check authentication, permissions, and
untrusted input. WebSocket protocol validation does not replace
those checks.

For ordinary bugs, use the
[issue tracker](https://github.com/haxmeister/perl-Linux-Event-WebSocket/issues).
