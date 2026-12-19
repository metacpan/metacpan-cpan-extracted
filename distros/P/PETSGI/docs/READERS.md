# X16 readers

Build with `make -C client/x16 readers PROG8C=/path/to/prog8c`. For each
application, copy its PRG from `client/x16/serialcard/.readers` and keep
`x16net.bin` beside it. Use a writable device 8. Run with the R49
serial-card emulator and press Enter on the welcome screen.

| CGI | PRG | Initial content |
| --- | --- | --- |
| wikipedia.cgi | PETSGI-WIKIPEDIA.PRG | Live English Wikipedia. Start at Commodore PET, MOS Technology 6502, or Perl. Open a section's links and use Left to return to the selected link. |
| pod.cgi | PERLDOC.PRG | Installed POD for PETSGI, Dispatch::Fu, and Util::H2O::More. |
| readings.cgi | PETSGI-READINGS.PRG | Attributed paraphrases and clearly labeled project commentary for Rerum Novarum and Magnifica Humanitas. |

Up and Down move the highlight. Enter opens the selected item. Left or B
goes back. On reading screens, N opens the next page, P the previous page,
and C the contents menu. Wikipedia also offers L for links in the section.
Use Q on the starting menu to exit.

Use the existing Apache CGI settings for binary responses. Install
`DBI`, `DBD::SQLite`, `HTML::TreeBuilder`, `URI`, and HTTPS support for
`HTTP::Tiny` for the Wikipedia example. Create a private directory writable
by the CGI account and set `PETSGI_WIKIPEDIA_CACHE` to its SQLite file.
By default, this is `wikipedia/cache.sqlite` alongside the cgi-bin directory.
The cache records article revisions and short navigation tokens. The reader
includes revision, history, and license references. It sends HTTPS requests
only to English Wikipedia's API.

## Composing a reader

Use `PETSGI::Reader` to describe a document with `reader`, `section`, and
`preformatted`. Pass ordinary paragraphs as strings and wrap examples in
`preformatted` to preserve case, indentation, and line breaks. The document
structure contains no BASIC, memory addresses, or transport details.

```perl
use PETSGI::Reader qw(reader section preformatted);

my $doc = reader('My manual',
    section('Introduction', 'First paragraph.'),
    section('Example', preformatted("  print qq(Hello\\n);")));
```

The protocol 4 reader enters 80×60 text mode. It wraps prose at 78 columns,
uses up to 54 body rows, and places the controls on row 59. Long menus show
up to 54 choices on a page. Earlier loaders get the smaller layout.
The executable PRG stays below 4 KiB. When text or menu labels and destinations
exceed the inline budget, the page requests a separate asset through the
resident loader and reads it from device 8 into X16 RAM beginning at $6000.
The reader uses this area for display data during the session. Supply a route callback that
turns page and section positions into valid page tokens, a Back destination,
and an optional link callback. The POD and Readings examples encode their
positions directly. Wikipedia stores revision and return location in the cache.

## Project guidance

The Readings app distinguishes each document's teaching, the project's
paraphrase, and the project's application of that teaching. The reader keeps
source attribution visible, allows the user to choose and revisit content,
and can be hosted independently from readable Perl source.

- [Rerum Novarum, Leo XIII](https://www.vatican.va/content/leo-xiii/en/encyclicals/documents/hf_l-xiii_enc_15051891_rerum-novarum.html)
- [Magnifica Humanitas, Leo XIV](https://www.vatican.va/content/leo-xiv/en/encyclicals/documents/20260515-magnifica-humanitas.html)

## Loader protocol 4

The loader advertises `X-PETSGI-Loader: 4`. Existing 4 KiB linked BASIC pages
still execute immediately. A v4 response can also stream a compatible
`basic-stub` PRG loaded at $0801 with at most 38,657 bytes including its load
address. That keeps the program below X16 I/O at $9F00.

An application can return `{ asset => \$bytes }`. The CGI marks it
`X-PETSGI-Launch: asset` and gives its exact length. The loader accepts
1 through 524,288 bytes, uses a 4 KiB buffer, and publishes the complete
file as `PETSGI-DATA.BIN` on device 8. The asset is never run as BASIC.
An application calling the loader through the existing SYS entry can check
$1DFB for asset success. Leave $1DFF for executable page or PRG status.
Temporary files and backup names are private to the loader's working directory.



### X16 Files executable catalog

Use `make x16files` in `client/x16/serialcard`. The resulting program
defaults to `x16files.cgi` and advertises loader 4. The catalog validates
each reviewed PRG before publishing, pins its SHA-256, and checks the
digest and launch profile again before serving. `PETSGI::Target::X16`
provides `prg_limit($launch, $loader)`, `validate_prg($bytes, $launch,
$loader)` and `prg_file($path, launch => $launch, loader => $loader)`.
The original no-option reader uses the resident BASIC page profile.

A standalone stub consists of one linked BASIC line containing a SYS
entry into its accompanying machine code, optionally followed by REM.
The loader checks the startup structure; a successful check is not
an execution test or a guarantee of safety. Loader 3 receives a BASIC
upgrade message for a reviewed large PRG. Loader 4 receives its exact
binary bytes, writes them in 4 KiB blocks to device 8, and restores the
normal BASIC memory limit before auto-loading and executing the file.
Small interactive pages remain limited to 4 KiB, and 512 KiB assets
remain data. Ordinary large multi-line BASIC programs need a distinct
standalone launch profile.
