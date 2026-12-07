# Security policy

## Supported releases

Use the latest stable release of RmlUi from CPAN or GitHub, along with
current versions of its native dependencies. Older releases may not
receive fixes.

## Safe use

RmlUi is a library for application user interfaces. It is not a browser
or a sandbox for untrusted content. Use RML, RCSS, SVG, image and font
files from sources you trust. The native file interface can read files
that the application process can access. Do not assume that markup or
asset paths are restricted to a single folder.

Treat input from users or remote systems as text unless you have checked
it for safe use as markup. Use append_text for plain text instead of
building RML strings from unchecked input.

Keep Alien::RmlUi, Alien::LunaSVG, Alien::FreeType and Alien::SDL3::Native
up to date. RmlUi also includes a copy of stb_image for raster images.

## Reporting a problem

Use the repository's [Security page](https://github.com/haxmeister/perl-RmlUi/security)
to check whether private vulnerability reporting is available. If it is
not, contact the maintainer before sharing exploit details publicly.
For ordinary bugs, use the [issue tracker](https://github.com/haxmeister/perl-RmlUi/issues).

Include the RmlUi version, native dependency versions, operating system
and a small test case when possible. Do not include passwords, private
files or other sensitive data. Please allow time for investigation and
a fix before publishing details of a security problem.
