# PETSGI

PETSGI turns Perl views into executable Commodore BASIC programs. A PET
4032 can load a program by name from a virtual disk. A Commander X16 with
a serial network card or native Meatloaf IEC device can fetch executable
pages from a CGI. The server runs the Perl code; the client runs the BASIC
it receives. Additional experimental Meatloaf targets include VIC-20, C64,
C64 Ultimate and C128. See the wiki for tested configurations and limits.

- [About PETSGI for AI](http://petsgi.org/about-for-ai.md) — a self-contained Markdown overview, links, commands and source/API map.
- [Quick start and project wiki](https://github.com/oodler577/p5-PETSGI/wiki)
- [X16 loader and build](client/x16/serialcard/README.md)
- [CGI and example pages](cgi-bin/x16/serialcard/hello-world.cgi)

## Ultimate 0.008 hardware preview

[PETSGI-UCI.PRG](https://petsgi.org/downloads/ultimate/PETSGI-UCI.PRG)
runs CGI-generated BASIC V2 programs directly in RAM. Use the
[FTP instructions](client/ultimate/README.md) to install without USB.

[Get PETSGI.PRG and the disk image](https://petsgi.org/uci/) for the
Commodore 64 Ultimate and C64 with Ultimate-II+. Enable Command Interface,
connect to your network and run PETSGI.PRG from USB. Select U or C and
press 6 then T. The local program draws data received over native TCP.
All six applications work without optional caching. Only use fictional
public data. See the [client guide](client/ultimate/README.md),
[hardware checks](docs/ULTIMATE.md) and [POD](lib/PETSGI/Manual/Ultimate.pod).
Both physical configurations still need acceptance testing.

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
For experimental IEC/HTTP development, see the
[Meatloaf CGI manual](lib/PETSGI/Manual/Meatloaf.pod). The experimental R49 Meatloaf Santa and Guestbook CGIs use the same SQLite models as serialcard and a separate native IEC form transport.

## Write native BASIC

Use the Page DSL for portable text pages or the lower-level BASIC builder
when you need native machine-specific behavior:

```perl
$p->lines(<<'ENDBASIC');
10 PRINT "HELLO FROM PERL"
20 GET K$:IF K$="" THEN 20
30 END
ENDBASIC
```

Since 0.003, this accepts numbered source, preserves the
existing `line()` and `lines()` accessor APIs, and emits the same tokenized
BASIC. See the Keywords POD for validation and dynamic templates.

## Host your first CGI

[Shared-hosting quick start](http://petsgi.org/shared-hosting/) provides a
single-file X16 Hello World CGI with bundled pure-Perl dependencies and a
browser connection check. The [single-file example catalog](docs/STANDALONE-EXAMPLES.md)
includes the two PHP-protocol file services and other curated applications.
The generated single-file examples are also [available directly on GitHub](standalone/README.md).
Build them from the extracted distribution using tools/pack-examples.pl.
A general-purpose packager is planned, not released. No shell access or
CPAN installation is required on the hosting account for these examples.
Read [the deployment guide](docs/SHARED-HOSTING.md) for
permissions, HTTP limitations, advanced module installation, and file services.

## Live application directory

Visit [the demo server](http://petsgi.org/) for all available CGI URLs,
per-interface instructions, ZIP and PRG downloads, and read-only browser
views of Santa and the guestbook. Signing or editing is done on native clients.
The [network device directory](http://petsgi.org/devices/) provides
shareable PETdisk MAX, Meatloaf and X16 serialcard overviews, including
upstream links, protocol mapping and the detailed technical wiki.
The reference server also supports [short URLs](docs/SHORT-URLS.md) under
`/ml/`, `/x16/` and `/pet/`; the original CGI URLs remain supported.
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
SQLite data with a firmware-backed PETdisk MAX connection.
[C64/GO64 and C128](docs/IEC-FORMS.md) use Meatloaf. The native
[C128 mailbox](https://petsgi.org/applications/guestbook/) shows
Christmas postcards in 40 or 80 columns. You can also
[read the shared Guestbook in a browser](https://petsgi.org/cgi-bin/web/guestbook.cgi).

[PETSGI-GUESTBOOK.zip](http://89.40.31.51/downloads/PETSGI-GUESTBOOK.zip):
a native X16 greeting book with pagination, cursor highlighting and a
SQLite-backed POST form. See [deployment and limits](docs/GUESTBOOK.md).

### Licensing of CGI entry points

Every distributed .cgi script in cgi-bin/ and examples/ is separately
licensed under MIT (full notice in each file) for convenient application
reuse. The PETSGI Perl distribution retains its Perl_5 license; original
third-party programs, music, and assets retain their own licenses.

The experimental [Meatloaf IEC test bench](docs/IEC-LAB.md) provides
additional target profiles, shortcode and direct LOAD instructions, and
bounded non-persistent read/write tests. Browse the live [application
directory](http://89.40.31.51/).


For C64/GO64 and native C128 IEC forms, see [the native IEC forms guide](docs/IEC-FORMS.md).
The [application directory](https://petsgi.org/applications/) groups examples
by application; [developer resources](https://petsgi.org/develop/) cover deployment.

### Physical Meatloaf testing

Use [the serial console setup guide](docs/MEATLOAF-SERIAL-CONSOLE.md)
to reserve IEC device 8 for a local physical disk drive and configure
Meatloaf persistently on device 10. Native C64 and C128 Santa and
Guestbook capture the last IEC LOAD device at startup; RUN immediately.
See the [device 10 hardware test checklist](docs/HARDWARE-TESTING.md)
for registered shortcodes, actual CGI URLs and native C128 40/80,
GO64 and optional 1764 tests. The stock VICE device-routing tests are
not physical HTTP acceptance.

### Optional 1764 cache (C128 native mode)

The [0.007 cache guide](docs/C128-REU-CACHE.md) covers 8502 list retrieval,
40/80-column rendering and the read-only REUBENCH diagnostic. The
[hardware walkthrough](https://petsgi.org/c128/meatloaf/#reu-cache)
compares a return to a cached list with a fresh Meatloaf load. Use the
optional client only with a disposable 16 KiB region in REU bank 0.
Ordinary clients need no REU.
