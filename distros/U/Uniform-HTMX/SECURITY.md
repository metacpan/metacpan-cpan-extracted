# Security Policy

## Supported Versions

The most recently released version of `Uniform::HTMX` on CPAN is supported
with security fixes. Older versions are not maintained; please upgrade to
the latest release before reporting an issue.

## Reporting a Vulnerability

If you believe you've found a security vulnerability in `Uniform::HTMX`
(for example, a way to bypass the header-injection / CRLF validation in
`_response_header`, or a way to smuggle unexpected data through
`_normalize_headers`), please report it privately rather than opening a
public GitHub issue.

**Contact:** Joshua S. Day ([haxmeister@hotmail.com](mailto:haxmeister@hotmail.com))

Please include:

  * A description of the vulnerability and its potential impact.
  * Steps to reproduce, including a minimal code sample if possible.
  * The version of `Uniform::HTMX` (and any relevant driver subclass)
    affected.

You should expect an acknowledgement within a reasonable timeframe. Once a
fix is available, a new release will be pushed to CPAN and the issue will be
credited in the `Changes` file unless you request otherwise.

## Scope

`Uniform::HTMX` is a base layer only; it does not read from or write to a
network connection itself. Vulnerabilities specific to a particular driver
subclass or framework integration (e.g. `Uniform::HTMX::PSGI`) should be
reported to that distribution's own maintainers, unless the root cause is
in this base module.
