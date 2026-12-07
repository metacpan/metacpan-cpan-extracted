CallBackery
===========

[![CI](https://github.com/oetiker/callbackery/actions/workflows/ci.yml/badge.svg)](https://github.com/oetiker/callbackery/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/oetiker/callbackery)](https://github.com/oetiker/callbackery/releases/latest)

CallBackery is a Perl framework for CRUD style single page web applications
with a desktop-like look. The backend runs on Mojolicious, the browser side
is a qooxdoo application. An application describes its forms, tables, cards
and actions as Perl plugins; CallBackery provides the login, the user and
rights management, the configuration file, translations, configuration
backups and the browser interface that renders the plugins.

![The user manager of a CallBackery application](docs/screenshot.png)

Install
-------

```sh
cpanm CallBackery
```

The tests that cpanm runs during the install need Text::QRCode, which builds
against the libqrencode headers (`libqrencode-dev` on Debian and Ubuntu).

Start an application
--------------------

The generator for a new application is part of
[mojolicious-automake](https://github.com/oposs/mojolicious-automake):

```sh
cpanm Mojolicious::Command::Author::generate::automake_app
mojo generate callbackery_app CbDemo
cd cb-demo
```

The README in the new directory explains how to build and run it.

Development
-----------

```sh
perl Makefile.PL
make thirdparty
make test
```

`make thirdparty` installs the dependencies, also Text::QRCode, into
`thirdparty/`.

The browser tests in `e2e/` compile a small test application, start it and log
in with Playwright. They need Node.js and pnpm:

```sh
make e2e
```

Pull requests go to https://github.com/oetiker/callbackery. Each one adds an
entry under `## [Unreleased]` in CHANGES.md.

License
-------

GNU General Public License v3 or later. See LICENSE.
