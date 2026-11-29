# Security Policy

## Reporting a Vulnerability

If you find a vulnerability in Acme::PrettyCure, do not open a public issue. Report it through GitHub's [Private vulnerability reporting](https://github.com/kan/p5-acme-prettycure/security/advisories/new) instead. Only the maintainer can see the report until a fix is published.

Please include:

- What the vulnerability is
- Steps to reproduce it
- The expected impact

Reports are checked and answered as soon as possible.

## Scope

In scope are the code in this repository and the [Acme-PrettyCure](https://metacpan.org/dist/Acme-PrettyCure) distribution on CPAN. Fixes are released only for the latest version.

The parts that touch the outside are the most likely to matter:

- `image` fetches the images of the girls over HTTPS (HTTP::Tiny and IO::Socket::SSL) from the URLs in `Acme::PrettyCure::Data`
- it keeps them in the cache directory (`$XDG_CACHE_HOME/acme-prettycure`, `~/.cache/acme-prettycure` by default) and reads them with Imager
- it writes escape sequences to the terminal (the Kitty graphics protocol, iTerm2 inline images, Sixel), and may ask the terminal its attributes (DA1)

Please report these elsewhere:

- Vulnerabilities in other dependencies (Imager, IO::Socket::SSL and so on): the project that publishes the dependency
- Vulnerabilities in perl itself: [the perl security policy](https://perldoc.perl.org/perlsecpolicy)
