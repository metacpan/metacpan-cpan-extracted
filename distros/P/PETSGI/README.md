# PETSGI

PETSGI turns Perl views into executable Commodore BASIC programs. A PET
4032 can load a program by name from a virtual disk. A Commander X16 with
a serial network card can fetch the next page from a CGI. The server runs
the Perl code. The client runs the BASIC it receives.

- [Quick start and project wiki](https://github.com/oodler577/p5-PETSGI/wiki)
- [X16 loader and build](client/x16/serialcard/README.md)
- [CGI and example pages](cgi-bin/x16/serialcard/hello-world.cgi)

## Install and try it

Use Perl 5.16 or newer. Install the published release with `cpanm PETSGI`.
To test an unpacked CPAN distribution, run `cpanm .` in its top directory,
or install its prerequisites and run `perl Makefile.PL`, `make`,
`make test` and `make install`. In a Git checkout install dependencies
with `cpanm --installdeps .` and run `make test`.

Run `perldoc PETSGI::Manual::QuickStart` or open the
[offline example](lib/PETSGI/Manual/QuickStart.pod). It generates HELLO.PRG
in memory and prints its PET load address, `$0401`. You can try it without
a web server, emulator or SQLite. See the installed Keywords, Cookbook and
Deployment manuals for the DSL, recipes and hosting instructions.
The CGI scripts, supporting data and client sources are in the source
archive. Installing the modules does not deploy those files to a server.

## Live application directory

Visit [the demo server](http://89.40.31.51/) for all available CGI URLs,
per-interface instructions, ZIP and PRG downloads, and read-only browser
views of Santa and the guestbook. Signing or editing is done on native clients.
See [portal sources and deployment](docs/WEB-PORTAL.md), the
[PETdisk MAX file service](docs/PETDISK-FILE-SERVICE.md) and the
[release handoff](docs/RELEASE-HANDOFF.md).

## Post-conference examples

- [PET 4032](docs/PET-APPS.md) includes the pilot, read-only Santa and
  opt-in writable Santa on modified VICE. Both Santa configurations use
  unit 9. The writable configuration uses a separate CGI and sequential
  writes. Physical PETdisk MAX writes are unverified.
- [X16 Santa](docs/SANTA.md) uses a native form and HTTP POST. The two
  platforms can share one private SQLite database of fictional records.
  These demos have no authentication. Keep the database outside the web root.
- [Browser information pages](docs/BROWSER-INFO.md) explain how to run
  each example when opening a plain CGI URL with an HTML browser.

## Building from source

Release maintainers can run `make prepare` after installing Dist::Zilla and
the author dependencies reported by `dzil authordeps --missing`. The target
tests, builds and stages the archive under `releases/`.

The X16 loader has its own Makefile. The Perl suite also exercises the inherited
PETdisk MAX and Meatloaf bindings with protocol fixtures.

Inline Perl and text files produce the same page description. The X16 renderer
owns the BASIC load address, text encoding, and navigation calls. The CGI adapter
uses CGI::Tiny and Dispatch::Fu to select a page and send the bytes.

The [original PETSGI prototype](https://github.com/retrodores/PETSGI) provided
the BASIC writer, PETdisk MAX protocol work, and semantic page design. The redux
snapshot supplied request and resource classes, CGI adapters, the Meatloaf
binding, and tests. The project wiki describes the supported profiles.
The X16 loader uses [x16net](https://github.com/retrodores/x16net).

### Conference presentation on the X16

The [text-only conference talk](docs/TALK.md) demonstrates a reusable
reader deck, with previous/next, highlighted contents and quit. Launch
[PETSGI-TALK.zip](http://89.40.31.51/downloads/PETSGI-TALK.zip) with the
R49 serialcard emulator overlay. The editable JSON contains all 39
slides, including code examples. See [AGENTS.md](AGENTS.md) and
PETSGI::Manual::AgenticDevelopment for the human-directed, agent-assisted
workflow, example selection, verification and shared-hosting deployment.


### Christmas guestbook

The [PET 4032 Guestbook](docs/PET-GUESTBOOK.md) signs and reads the same
SQLite data with a firmware-backed PETdisk MAX connection. The
[read-only browser view](http://89.40.31.51/cgi-bin/web/guestbook.cgi)
links to both native clients.

[PETSGI-GUESTBOOK.zip](http://89.40.31.51/downloads/PETSGI-GUESTBOOK.zip):
a native X16 greeting book with pagination, cursor highlighting and a
SQLite-backed POST form. See [deployment and limits](docs/GUESTBOOK.md).

### Licensing of CGI entry points

Every distributed .cgi script in cgi-bin/ and examples/ is separately
licensed under MIT (full notice in each file) for convenient application
reuse. The PETSGI Perl distribution retains its Perl_5 license; original
third-party programs, music, and assets retain their own licenses.
