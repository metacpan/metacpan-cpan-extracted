# PXDE

[![CI](https://github.com/haxmeister/perl-PXDE/actions/workflows/ci.yml/badge.svg)](https://github.com/haxmeister/perl-PXDE/actions/workflows/ci.yml)

PXDE is a modular Linux desktop environment for X11, written mainly in Perl.
Its goal is to provide a simple, fast desktop with small, independent parts.

## Status

PXDE is under active development. This distribution provides the project
version and documentation. It does not install or start a desktop session.

## Design

- Linux and Perl 5.36 or newer.
- Native XCB bindings for X11.
- Linux::Event for event-driven code.
- RmlUi with SDL3 and OpenGL for user interfaces.
- Small, reusable libraries with few dependencies.

## Components

| Project | Purpose |
| --- | --- |
| [PXDE::XCB](https://github.com/haxmeister/perl-PXDE-XCB) | Native XCB bindings |
| [PXDE::X11](https://github.com/haxmeister/perl-PXDE-X11) | X11 desktop integration |
| [PXDE::DesktopEntry](https://github.com/haxmeister/perl-PXDE-DesktopEntry) | Desktop entry parsing and discovery |
| [PXDE::IconTheme](https://github.com/haxmeister/perl-PXDE-IconTheme) | Icon theme discovery and lookup |
| [PXDE Panel](https://github.com/haxmeister/PXDE-Panel) | Desktop panel and taskbar |

An application launcher is planned. Components are released separately and
may not yet be available on CPAN.

## Install and test

This distribution needs only core Perl modules.

```sh
perl Makefile.PL
make
make test
make install
```

Run `perldoc PXDE` after installation to read the module documentation.

## Namespace policy

The PXDE and PXDE::* names are intended for official PXDE components.
Please open an issue in this repository to discuss new modules under the
PXDE namespace before publishing them to CPAN. This is a project convention,
not a claim of PAUSE permissions for every package name.

## License

MIT. See [LICENSE](LICENSE).
