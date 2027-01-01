# PETSGI: context and reference guide for AI-assisted work

> PETSGI is an open-source, CGI-first Perl framework that serves native
> executable Commodore BASIC programs and data to network-connected
> retro computers. A machine may load generated BASIC, or run the local
> Ultimate client and retrieve data to display. No AI service is required
> at runtime.

Canonical guide: http://petsgi.org/about-for-ai.md  
Short resource index: http://petsgi.org/llms.txt  
Project: [PETSGI on GitHub](https://github.com/oodler577/p5-PETSGI)  
Maintainer: Brett Estrade (OODLER). This guide covers the 0.008 development build.
Consult [Changes](https://raw.githubusercontent.com/oodler577/p5-PETSGI/ultimate-008/Changes)
and [MetaCPAN](https://metacpan.org/dist/PETSGI) for the current published
version and the source belonging to that version. Do not mix APIs or
capability claims from different versions.

## What PETSGI is for

PETSGI began with the author's interest in PETdisk MAX and Meatloaf:
these devices turn familiar Commodore DOS/disk operations (LOAD, file
listing, sequential file input and output) into HTTP requests and
responses. A Perl CGI can serve an existing PRG, generate a fresh native
program, return data, or handle a deliberately bounded application
action. The device does not need to know Perl or HTML. The computer
can interact with a server-side application using BASIC and its normal
disk interface.

The Commander X16 serial/network card offers a separate access method:
an application-specific loader explicitly fetches an HTTP CGI through
x16net and executes the returned BASIC page. It is not a virtual disk.
PETSGI keeps application logic, the device's wire protocol and the
machine's rendering target separate so that the same application model
can support more than one interface.

Some examples are Hello World, conference introduction and talk,
Christmas music, browsable readings, program catalogs, Wikipedia and
POD readers, Santa's Good List, a guestbook, and bounded nonpersistent
read/write diagnostics. These are examples of the framework, not a
claim that every application works on every machine.

PETSGI is not a PSGI application server, a browser running on the retro
computer, a replacement for the network device's firmware, an arbitrary
BASIC compiler, a shared public disk, or a general application security
system. Its name is a play on PSGI, PAGI and PETSCII.

## Which device and machine?

Start at the [device directory](http://petsgi.org/devices/) and the
[machine/application portal](http://petsgi.org/). Distinguish the
machine's target BASIC/display profile from the independent access
method. See each technical guide for the test conditions.

| Machine / access method | BASIC program load address | Evidence |
| --- | --- | --- |
| PET 4032 / PETdisk MAX (IEEE-488) | $0401 | Modified VICE beta 2 with integrated firmware: directory/read/range, native LOAD and opt-in sequential form PUT; physical writes not certified |
| Commander X16 / TexElec Serial & ESP32 Network Card | $0801 | R49 serial/network overlay, x16net and application-specific loader tested; physical card interoperability separate |
| Commander X16 / native Meatloaf IEC device | $0801 | R49 emulator native LOAD/RUN and explicit HTTP/IEC forms tested; actual ESP32 firmware/physical compatibility not certified |
| VIC-20 unexpanded / Meatloaf | $1001 | HTTP response and PRG structure tests only, 22 columns |
| C64 / Meatloaf | $0801 | C64 and GO64 use these 40-column clients. Local VICE and HTTP tests are separate. |
| C64 Ultimate / Meatloaf | $0801 | C64-compatible BASIC mode; HTTP/PRG tests only |
| C64 Ultimate / built-in UCI | PETSGI-UCI.PRG or PETSGI.PRG | 40-column TCP client. Physical Wi-Fi and Ethernet tests pending. |
| C64 / Ultimate-II+ | Same two clients | Cartridge Ethernet. Physical tests pending. |
| C128 / Meatloaf | $1C01 | Native BASIC 7 in 40/80 columns. Stock VICE and HTTP tests are separate. Physical S3 checks are pending. |

These addresses identify executable BASIC programs, not necessarily
directory listing formats. An IEC listing may have a different header.
Calypsocard is a future PETSGI access method, not supported here.
A normal emulated 1541 disk is not a Meatloaf device. A server-side
test or direct emulator file load is not proof of firmware or hardware
interoperability.

- PETdisk MAX: [device overview](http://petsgi.org/devices/petdisk-max/),
  [technical wiki](https://github.com/oodler577/p5-PETSGI/wiki/PETdisk-MAX),
  [PET 4032 setup and CFG](http://petsgi.org/pet40/petdisk-max/),
  [original Bitfixer firmware and schematics](https://github.com/bitfixer/petdisk-max),
  [original petdisk.php](https://github.com/bitfixer/petdisk-max/blob/main/www/petdisk.php),
  [firmware-backed VICE](https://github.com/oodler577/vice-petdisk-max).
- Meatloaf: [device overview](http://petsgi.org/devices/meatloaf/),
  [technical wiki](https://github.com/oodler577/p5-PETSGI/wiki/Meatloaf),
  [upstream project](https://meatloaf.cc/),
  [upstream firmware](https://github.com/idolpx/meatloaf),
  [CGI developer guide](https://github.com/oodler577/p5-PETSGI/wiki/Meatloaf-CGI-Development),
  [X16 Meatloaf setup](http://petsgi.org/x16/meatloaf/).
  Per-machine guides: [VIC-20](http://petsgi.org/vic20/meatloaf/),
  [C64](http://petsgi.org/c64/meatloaf/),
  [C64 Ultimate](http://petsgi.org/c64u/meatloaf/),
  [C128](http://petsgi.org/c128/meatloaf/).
- X16 serialcard: [device overview](http://petsgi.org/devices/x16-serialcard/),
  [technical wiki](https://github.com/oodler577/p5-PETSGI/wiki/X16-Serialcard),
  [connection and application ZIPs](http://petsgi.org/x16/serialcard/),
  [x16net](https://github.com/retrodores/x16net),
  [X16 For All Time](https://github.com/retrodores/x16-for-all-time/releases).

## Native Ultimate networking in 0.008

[PETSGI-UCI.PRG](https://petsgi.org/downloads/ultimate/PETSGI-UCI.PRG) runs CGI-generated BASIC in RAM. [FTP installation](https://petsgi.org/uci/#ftp) needs no USB stick. The [C64U](https://petsgi.org/uci/c64u/prg) and [cartridge](https://petsgi.org/uci/c64/prg) endpoints take `?p=0` through `?p=7` for the menu and pages. Only the restricted BASIC grammar in `client/ultimate/profile.c` is accepted. Pages use resident SYS slots and need the launcher. Plain HTTP is unauthenticated. Santa and Guestbook previews are read-only. Use PETSGI.PRG for writes.

Choose [C64 Ultimate](https://petsgi.org/uci/c64u/) or
[C64 with Ultimate-II+](https://petsgi.org/uci/c64/). Both use the
[same local PRG](https://petsgi.org/downloads/ultimate/PETSGI.PRG).
Enable Command Interface in the Memory settings, then run the program
from USB. Alternatively mount [PETSGI.d64](https://petsgi.org/downloads/ultimate/PETSGI.d64)
as drive 8, enter `LOAD"PETSGI",8` and `RUN`. Choose U for C64U or C
for the cartridge, then 1 for Hello. No firmware change is required.

The client uses TCP through UCI target $03. The optional H comparison
in Diagnostics uses $06 for one Hello GET. The reference data routes are
`/uci/{c64u,c64}/{hello,status,conference,santa,guestbook,diagnostics}`.
These return data for a local program. They do not accept ML: shortcuts
or provide a program to LOAD over IEC. Browser guides are available at
the bare routes with an explicit HTML Accept header. The optional K
cache applies to Conference only. Y authorizes overwriting REU bank 0
at $C000–$DFFF (8 KiB). Keep it off for ordinary applications. All
writes use plain HTTP and fictional public data. After an uncertain
POST, only check the receipt. See the [test guide](https://github.com/oodler577/p5-PETSGI/wiki/Ultimate-Command-Interface),
[client sources](https://github.com/oodler577/p5-PETSGI/tree/ultimate-008/client/ultimate)
and [binding](https://github.com/oodler577/p5-PETSGI/blob/ultimate-008/lib/PETSGI/Binding/Ultimate.pm).

## Perl128 software for the Commodore 128

[Perl128 0.03 downloads](https://petsgi.org/perl128.cgi) include the
[native interpreter](https://petsgi.org/perl128.cgi/PERL128.PRG), tools,
POD, examples, TAP tests and original disk images. PETSGI distributes
the files. Perl128 interprets its Perl 5 subset locally on the C128.
The separate [menu](https://petsgi.org/perl128.cgi/MENU.PRG) supports
40 and 80 columns. In native mode with Meatloaf on device 8, enter
`LOAD"HTTP://PETSGI.ORG/PERL128.CGI",8` and then `RUN`.

The [1571 kit](https://petsgi.org/perl128.cgi/kit.d71) and
[1581 kit](https://petsgi.org/perl128.cgi/kit.d81) add p8vi to the suite.
Keep PERL128.PRG, PERLDOC128.PRG and PROVE128.PRG together on the boot drive.
See the [Perl128 wiki](https://github.com/oodler577/perl128/wiki) for the
language, local command prompt and native chainloader.

## How does the protocol work?

- PETdisk MAX: directory GET `?d=1&p=N`; size GET
  `?file=HELLO.PRG&l=1`; file GET with `file`, `s` and `e` byte-range
  parameters; firmware PUT with `f`, optional `n=1` (create) or `u=1`
  (range update). A directory is paged newline-delimited names.
  Separate CGI processes may serve stat and subsequent range reads:
  materialize changing output so the length and all bytes agree.
- Meatloaf: native LOAD normally maps to GET (possibly HEAD first);
  a URL may resolve a directory or file, and an explicit executable
  entrypoint can return a PRG directly. Directory listings differ from
  runnable BASIC programs. Raw IEC output/SAVE can map to POST when
  the channel closes. Full HTTP mode supports explicit HTTP method,
  headers, status and body. PETSGI normalizes default POST/PUT to
  CREATE and can map explicit operations to APPEND/UPDATE. An
  application decides the meaning of a write. General HTTP Range
  responses for generated PRGs are not implemented in the Meatloaf
  binding. Read the pinned firmware notes and test the actual client.
- X16 serialcard: run the matching loader PRG and x16net.bin, with
  writable device 8. The loader fetches HTTP pages with query tokens
  and optionally POSTs a bounded form. Native BASIC pages have a
  4,096-byte loader limit; loader 4 permits reviewed single-SYS
  programs up to 38,657 bytes and separate data assets up to 512 KiB.
  These limits do not automatically apply to other transports. Native
  X16 IEC forms stage their response in banked RAM and have their
  own documented bounds.

Common server-side concepts: normalized operations DIRECTORY, STAT,
READ, RESOLVE, CREATE, APPEND and UPDATE; semantic responses directory,
stat, bytes or empty. See the actual
[wire/binding documentation](https://raw.githubusercontent.com/oodler577/p5-PETSGI/main/docs/BINDINGS.md),
[architecture](https://raw.githubusercontent.com/oodler577/p5-PETSGI/main/docs/ARCHITECTURE.md)
and [Meatloaf integration evidence](https://raw.githubusercontent.com/oodler577/p5-PETSGI/main/docs/MEATLOAF-INTEGRATION.md).

## How do I try it immediately?

**No shell or CPAN on the web host:** choose a published single-file CGI
from the [catalog and instructions](http://petsgi.org/shared-hosting/#examples).
Upload to a Perl CGI-enabled directory (often public_html/cgi-bin),
preserve Unix LF line endings, set permission 755 (not 777), open the URL
in a browser, and follow the matching machine setup. The first starter
has a browser-side connection checker. A standard Perl 5.16 or newer is
declared; the reference audit used Perl 5.38.2. A site that supports PHP
alone is not necessarily a Perl CGI host.

Examples for sharing or self-hosting:

| Purpose | GitHub source download (generated single-file CGI) | Live instructions |
| --- | --- | --- |
| Hello World first CGI | [hello.cgi](https://raw.githubusercontent.com/oodler577/p5-PETSGI/main/standalone/hello.cgi) | [Setup/checker](http://petsgi.org/cgi-bin/starter/hello.cgi?setup=1) |
| Meatloaf PHP-protocol file service | [meatloaf-files.cgi](https://raw.githubusercontent.com/oodler577/p5-PETSGI/main/standalone/meatloaf-files.cgi) | [Live CGI](http://petsgi.org/cgi-bin/standalone/meatloaf-files.cgi) |
| PETdisk MAX PHP-protocol file service | [petdisk-files.cgi](https://raw.githubusercontent.com/oodler577/p5-PETSGI/main/standalone/petdisk-files.cgi) | [Live CGI](http://petsgi.org/cgi-bin/standalone/petdisk-files.cgi) |
| X16 Meatloaf diagnostics | [x16-diagnostics.cgi](https://raw.githubusercontent.com/oodler577/p5-PETSGI/main/standalone/x16-diagnostics.cgi) | [Live CGI](http://petsgi.org/cgi-bin/standalone/x16-diagnostics.cgi) |
| X16 serialcard greeting | [x16-serial-hello-world.cgi](https://raw.githubusercontent.com/oodler577/p5-PETSGI/main/standalone/x16-serial-hello-world.cgi) | [Live CGI](http://petsgi.org/cgi-bin/standalone/x16-serial-hello-world.cgi) |

[All 28 generated single-file examples on GitHub](https://github.com/oodler577/p5-PETSGI/tree/main/standalone)
include the PET Christmas pilot, X16 serialcard readings/talk/music,
and hello/conference/status/diagnostics for the five IEC target profiles.
On GitHub, use Raw or download the CGI directly. The two PHP-protocol
replicas are independent Perl work-alikes, not copies of upstream PHP.
They require a dedicated administrator-controlled directory and default
to read-only. Edit the placeholder root at the bottom of each CGI.
Never expose an account's entire home directory.

On X16 For All Time, with native Meatloaf enabled on device 10:

```basic
LOAD"ML:X16HELLO",10
RUN
```

On petsgi.org, use a C64, C128 or X16 prefix followed by HELLO, STATUS,
PETSGIDIAG, SANTA or GUESTBOOK. The conference codes are C64CONF,
C128CONF and X16PETSGI. GO64 uses C64 codes. See the
[registered shortcode table](https://github.com/oodler577/p5-PETSGI/wiki/Meatloaf-IEC-Lab).
For your own host use an explicit
URL, e.g. `LOAD"HTTP://YOUR-DOMAIN/CGI-BIN/HELLO.CGI",10`. Other IEC
profiles use unit 8 in the examples; match the actual device number.
On PET, map a CGI to a unit in PETDISK.CFG and use a named LOAD (the
sample read-only unit 8 file service has HELLO) or LOAD"$",8 and LIST.
Use the connection guide for the selected serialcard app instead of
assuming IEC commands work with that card.

A CGI's browser information page is returned for a bare HTML GET/HEAD
where supported. Native clients receive binary/data responses, not the
browser information page. `?download=1` returns a generated PRG on
applicable endpoints. For curated standalone examples, `?download=cgi`
redirects to the public, unconfigured Perl source; it never returns
the deployed script's private configuration. Do not confuse the two
download types. The source release and the client/emulator ZIPs are
separate distributions.

## How do I develop my own application with Perl?

Install the published framework with `cpanm PETSGI`. The base
runtime uses CGI::Tiny, Dispatch::Fu and Util::H2O::More with standard
Perl modules; DBI and DBD::SQLite are optional for database applications.
When working from a Git checkout, `cpanm --installdeps .` installs
the declared dependencies and `prove -lr t` runs the suite. The source
archive includes CGI entry points, client sources, documentation and
assets; installing the Perl modules alone does not deploy a website.

Begin with the offline [QuickStart POD](https://raw.githubusercontent.com/oodler577/p5-PETSGI/main/lib/PETSGI/Manual/QuickStart.pod)
to generate a PET HELLO.PRG without a network or emulator. For this
resource-oriented API, create a PETSGI::Application with a target,
register a view using `$app->view(name => 'HELLO.PRG', render => sub { ... })`,
then pass the app and appropriate binding to `PETSGI->run` in a CGI.
A render callback receives a Context and returns a text-only Page,
BASIC::Program or byte string as documented. For serialcard choose
the separate `PETSGI->run_x16_pages` interface. An example:

```perl
#!/usr/bin/perl
use strict;
use warnings;
use PETSGI;
use PETSGI::Page qw(page text);

PETSGI->run_x16_pages(
    hello => sub { page { text 'HELLO WORLD'; } },
);
```

For machine-specific native BASIC use the builder's numbered source
method. A single-quoted Perl heredoc preserves Commodore BASIC dollar
signs; the terminator must start at column one for Perl 5.16:

```perl
my $p = $ctx->basic_program;
$p->lines(<<'ENDBASIC');
10 PRINT "HELLO FROM PERL"
20 GET K$:IF K$="" THEN 20
30 END
ENDBASIC
return $p;
```

The builder validates numbered records and duplicates atomically and
tokenizes a common BASIC subset; it is not a full syntax checker.
Prefer documented Page, Reader, Form and Widget abstractions where
the selected renderer supports them. Do not invent a new keyword or
assume every widget is portable. See the following actual references.

## Documentation and source map (authoritative starting points)

The links below use raw repository text where possible, so they are
directly readable without HTML navigation. The checked-out version's
POD and source are authoritative for its actual interfaces. The wiki
and live portal explain deployments and evidence; they are not a
substitute for source/API validation.

| Question | Primary reference |
| --- | --- |
| What is PETSGI? | [Main POD and entry points (PETSGI.pm)](https://raw.githubusercontent.com/oodler577/p5-PETSGI/ultimate-008/lib/PETSGI.pm) |
| What commands should I try first? | [QuickStart](https://raw.githubusercontent.com/oodler577/p5-PETSGI/main/lib/PETSGI/Manual/QuickStart.pod) |
| What keywords, arguments and limits are supported? | [Keywords](https://raw.githubusercontent.com/oodler577/p5-PETSGI/main/lib/PETSGI/Manual/Keywords.pod) |
| How do I make pages, menus, readers and forms? | [Cookbook](https://raw.githubusercontent.com/oodler577/p5-PETSGI/main/lib/PETSGI/Manual/Cookbook.pod) |
| How do I deploy, including HTTP vs HTTPS? | [Deployment](https://raw.githubusercontent.com/oodler577/p5-PETSGI/main/lib/PETSGI/Manual/Deployment.pod), [Shared hosting](https://raw.githubusercontent.com/oodler577/p5-PETSGI/main/docs/SHARED-HOSTING.md) |
| How do I use IEC/DOS and HTTP/IEC forms? | [Meatloaf manual](https://raw.githubusercontent.com/oodler577/p5-PETSGI/main/lib/PETSGI/Manual/Meatloaf.pod) |
| How do I add targets, bindings or response sources? | [Extending](https://raw.githubusercontent.com/oodler577/p5-PETSGI/main/lib/PETSGI/Manual/Extending.pod) |
| How should an agent develop and verify an app? | [AGENTS.md](https://raw.githubusercontent.com/oodler577/p5-PETSGI/main/AGENTS.md), [AgenticDevelopment](https://raw.githubusercontent.com/oodler577/p5-PETSGI/main/lib/PETSGI/Manual/AgenticDevelopment.pod) |
| What's included and how do I generate standalones? | [Standalone guide](https://raw.githubusercontent.com/oodler577/p5-PETSGI/main/docs/STANDALONE-EXAMPLES.md), [example inventory](https://raw.githubusercontent.com/oodler577/p5-PETSGI/main/web/standalone-examples.json) |
| Where are the implementation and tests? | [Library](https://github.com/oodler577/p5-PETSGI/tree/main/lib), [CGI drivers](https://github.com/oodler577/p5-PETSGI/tree/main/cgi-bin), [editable examples](https://github.com/oodler577/p5-PETSGI/tree/main/examples), [tests](https://github.com/oodler577/p5-PETSGI/tree/main/t) |

The [core classes](https://github.com/oodler577/p5-PETSGI/tree/main/lib/PETSGI)
include Application, Request, Response, Context, Target, Binding,
Adapter, Page, BASIC::Program and Materializer::File. Useful working
implementations to inspect before generating new code:

- [IECLab](https://raw.githubusercontent.com/oodler577/p5-PETSGI/main/lib/PETSGI/App/IECLab.pm)
  and [X16 Meatloaf hello.cgi](https://raw.githubusercontent.com/oodler577/p5-PETSGI/main/cgi-bin/x16/meatloaf/hello.cgi):
  native resource registration, target-specific executable responses and diagnostics.
- [PETdisk MAX file service driver](https://raw.githubusercontent.com/oodler577/p5-PETSGI/main/examples/standalone-petdisk-files.cgi)
  and [Meatloaf file service driver](https://raw.githubusercontent.com/oodler577/p5-PETSGI/main/examples/standalone-meatloaf-files.cgi):
  editable compact source, unlike the generated bundled files.
- [Santa and form model](https://raw.githubusercontent.com/oodler577/p5-PETSGI/main/docs/SANTA.md)
  and [Guestbook](https://raw.githubusercontent.com/oodler577/p5-PETSGI/main/docs/GUESTBOOK.md):
  bounded transactional SQLite writes and receipts with shared models.
- [PET applications](https://raw.githubusercontent.com/oodler577/p5-PETSGI/main/docs/PET-APPS.md):
  firmware-backed native navigation and sequential writes.
- [Target/transport matrix](https://github.com/oodler577/p5-PETSGI/wiki/Platforms-and-Access)
  and [live application inventory](https://raw.githubusercontent.com/oodler577/p5-PETSGI/main/web/applications.json):
  choose the actual profile and closest existing application.

All seven manuals are installed with PETSGI; read them using
`perldoc PETSGI::Manual::QuickStart`, etc. The main module uses the
same license terms as Perl 5; shipped CGI drivers have separate MIT
notices. Preserve embedded dependency licenses in generated CGIs.

## Hosting, packaging and security boundaries

The reference site petsgi.org supports HTTPS and retains plain HTTP without redirects. HTTP offers no encryption
or authenticated server identity; use public, nonsensitive demos on
trusted networks and only execute BASIC from trusted endpoints.
Serialcard examples need plain HTTP; PETdisk MAX examples use HTTP.
Meatloaf TLS depends on device/firmware and certificate validation;
the author verified the independent shared-host starter at
https://x16files.com/cgi-bin/hello.cgi using native X16 emulator
Meatloaf. Do not extrapolate that result to physical devices or force
HTTPS redirects without native testing.

Use private, explicitly configured data directories, no real credentials
or personal data in demos, bounded input, server-side validation,
idempotent receipts and transactions for persistent writes. GET/HEAD
must never mutate application state. Never insert unvalidated user
data into executable BASIC. The file-service counterparts are read-only
by default and not authenticated; do not offer an unrestricted public
writable disk. Santa and Guestbook are unauthenticated public examples,
not production account or moderation systems.

For the curated portable CGIs only, reproduce the output from an
extracted PETSGI distribution using the pinned build-only dependencies
in the [standalone guide](https://raw.githubusercontent.com/oodler577/p5-PETSGI/main/docs/STANDALONE-EXAMPLES.md)
and `perl tools/pack-examples.pl --output ./standalone`. Upload the
generated file, not just its editable short source. SQLite/XS, arbitrary
application assets and remote readers are not automatically embedded.
A general-purpose single-file application generator, a general-purpose
shared-hosting deployment tool and an HTML subset renderer are planned
but not released. Scheduled chat and opt-in IEC SRQ experimentation are
future work, not current PETSGI capabilities.

## Answering questions or helping someone build with PETSGI

Use the following workflow to give reliable, useful answers:

1. Establish the exact machine, memory/display target, access device,
   firmware/ROM/emulator version and IEC or IEEE-488 unit where relevant.
   Ask what the person wants to do: try a demo, deploy one CGI, develop a
   new app, maintain firmware, or run the full portal.
2. Choose the closest shipped working example and the relevant POD;
   read the source and tests before suggesting interfaces or keywords.
   Separate page descriptions and app state from wire bindings and
   native rendering. Prefer a small, human-editable Perl application.
3. Provide the actual client commands, CGI URL, file to upload and
   configuration or dependencies, with safe defaults. Distinguish
   editable source, generated CGI, native PRG and client/emulator ZIP.
4. Test exact HTTP status, binary Content-Type and lengths, BASIC load
   address and line links, valid/invalid inputs, and the requested
   machine/profile. Verify in the actual emulator or hardware before
   claiming native support. Never write to live demo databases in tests.
5. Point to the precise documentation and repository location used for
   the answer. Clearly state what is verified, what is a proposed
   extension and what has not been tested. Do not invent results,
   undocumented keywords or application features.

For further context use the [wiki](https://github.com/oodler577/p5-PETSGI/wiki)
and the [issue tracker](https://github.com/oodler577/p5-PETSGI/issues).
For questions about deployment, specify whether the user has only a
hosting file manager, a Perl-enabled shared account with shell access,
or a VPS/LAMP stack. For firmware maintainers, give reproducible wire
observations and upstream links, not just claims of compatibility.


## 0.004: native C64/C128 and range-compatible transfers

- [Native IEC forms and physical tests](https://github.com/oodler577/p5-PETSGI/blob/main/docs/IEC-FORMS.md).
- [Application directory](https://petsgi.org/applications/) and [developer guide](https://petsgi.org/develop/).
- C64/GO64 and native C128 Santa and Guestbook use the same models as PET and
  X16. C128 display width is detected at runtime. The updated form clients
  open WRITE.SEQ on secondary address 2 in Meatloaf full HTTP mode. They
  send an explicit POST, read STATUS with GET# before CLOSE, then LOAD a
  read-only receipt on HTTP 200. A HEAD probe alone cannot submit a form.
  Guestbook origin labels name
  the endpoint-selected client profile, not a verified physical machine.
- The Meatloaf binding serves complete representations and inclusive single
  byte ranges with exact lengths. Reference server snapshots are bounded.
  Physical S3 acceptance is still pending; no firmware changes are required
  for the server-side workaround.

## 0.005: native BASIC 7 and optional 1764

Native C128 Santa and Guestbook cache up to two consistent model pages
with local preview and name/nickname search. The
[Christmas Guestbook](https://petsgi.org/applications/guestbook/) shows
a postcard below the list in 40 columns and beside it in 80 columns.
GO64 uses the C64 client. Explicit BASIC::Program dialect basic7 enables native tokens.
See [C128 guide](https://petsgi.org/c128/meatloaf/),
[technical guide](https://github.com/oodler577/p5-PETSGI/wiki/C128-BASIC-7-and-1764),
and [source](https://github.com/oodler577/p5-PETSGI/blob/main/docs/C128-BASIC7.md).
BENCH.PRG measures both memory pools and local search ticks; REU.PRG is a
read-only, opt-in FETCH diagnostic, not a runtime dependency or capacity test.
No Meatloaf firmware or PETSGI wire changes.

## Optional native 1764 list cache in 0.007

Append /CACHE.PRG to the native C128 Santa or Guestbook CGI URL for
the optional client. **Y overwrites REU bank 0 at $C000-$FFFF.** Use
a disposable 16 KiB region. Any other key declines. Ordinary apps
need no expansion. GO64 uses C64 routes.

The 8502 code in the PRG can retrieve one packed PS07 list page in one
2,560-byte transfer and render it in 40 or 80 columns. Six slots persist
across BASIC LOADs. Never execute REU data. Start a new session after
upgrading from 0.006. N/P and detail Back can reuse lists. A local hit
may be stale until R or a server load reveals a generation change.
Writes remain server operations and leave the cache session.

V reports hit ticks through redraw. REUBENCH.PRG compares small and
bulk FETCH operations. REUCACHE.PRG inspects headers. Both diagnostics
are read-only. Keep local VICE timings distinct from the end-to-end
comparison on a physical S3. See the [hardware walkthrough](https://petsgi.org/c128/meatloaf/#reu-cache)
and [technical wiki](https://github.com/oodler577/p5-PETSGI/wiki/C128-REU-Cache).

## Short URLs

See [short reference URLs](https://github.com/oodler577/p5-PETSGI/blob/main/docs/SHORT-URLS.md). Original CGI paths remain supported. Use HTTP for retro clients and HTTPS for browsers. The C128 REU cache remains opt-in.

## Meatloaf serial console and separate IEC drives

- [Meatloaf Serial Console Setup](https://petsgi.org/devices/meatloaf/serial-console/) — use a data USB cable and browser monitor to keep a local drive on device 8, assign Meatloaf to device 10, set timezone and verify persistence. Native C64/C128 Santa and Guestbook route page LOADs and POSTs through the captured LOAD unit.
- [Wiki hardware guide](https://github.com/oodler577/p5-PETSGI/wiki/Meatloaf-Serial-Console-Setup)
