# Security Policy

## Supported releases

Security fixes are made against the latest stable Alien::RmlUi release.
Upgrade to the latest release before reporting an issue that may already
have been fixed. If using a system library, also check for updates from
your operating system or native library provider.

## Reporting a vulnerability

Please report suspected vulnerabilities privately to Joshua S. Day at
<hax@cpan.org>. Include the Alien::RmlUi version, native RmlUi
version, installation type (system or share), operating system, a short
description, and a small reproducer when possible.

Please do not open a public issue or post sensitive details until the
report has been assessed and coordinated disclosure is appropriate.

## Native dependencies

Alien::RmlUi supplies native libraries; it is not an SVG sandbox.
Report security issues in the upstream SVG renderer or PlutoVG to the
appropriate upstream maintainers as well, using a private channel where
available. Applications should treat SVG files from unknown sources as
untrusted input.

Source builds download a pinned RmlUi release from GitHub and verify its
SHA-256 checksum before building. Alien::FreeType and Alien::LunaSVG supply the native dependencies.
The bundled build includes verified source patches for SVG resource ownership. System
installations use the native libraries supplied by the user's environment
instead, so their security updates are managed separately.

Security fixes to this distribution will be made available through new
releases on GitHub and CPAN. When a bundled native dependency needs a fix,
a new Alien::RmlUi release can update the pinned source and checksum.
