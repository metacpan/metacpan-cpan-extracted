# PETSGI 0.003 release and development handoff

This beta builds on the 0.002 post-conference release. It preserves the
X16 serialcard and PET 4032 PETdisk MAX demonstrations, adds native
Meatloaf IEC application experiments and curated single-file hosting
examples, and supports numbered BASIC heredocs. The maintainer decides
when to tag and upload a CPAN release. See Changes for release dates and
MetaCPAN for published versions.

## Source and release checklist

- Read AGENTS.md, ARCHITECTURE.md, BINDINGS.md and the installed
  PETSGI::Manual::* POD before editing framework code.
- Run `prove -lr t` with optional SQLite modules installed and also
  without DBI and/or DBD::SQLite, so the base installation stays usable.
- `perl tools/build-web.pl` regenerates the reference portal; edit the
  catalog/template, not just the generated pages. The device inventory
  in web/devices.json and each platform's device ID generate shareable
  overviews at /devices/; keep them aligned with the technical wiki.
- `make prepare` runs Dist::Zilla tests, builds and stages the archive
  under releases/. Inspect MANIFEST and the archive before a PAUSE
  upload. Test a fresh extraction with `perl Makefile.PL && make test`.
- Include all shipped CGI entry points, MIT notices, source assets, the
  curated docs, dist.ini, cpanfile, MANIFEST.SKIP, client sources, portal
  HTML/templates/assets and relevant tests.
- Do not ship live SQLite data, secrets, caches, virtual SD cards,
  proprietary third-party binaries or user-specific Wi-Fi settings.

The pre-release audit on Perl 5.38.2 passed 2,893 tests across 37 files
from a fresh extracted distribution, including all packed examples.
Tests with DBI and SQLite unavailable, and separately with DBI present
but SQLite unavailable, each passed 2,587 tests with the applicable
optional tests skipped. The declared Perl minimum is 5.16; this audit
does not establish compatibility independently on that version.

## Native targets and evidence

- PET 4032: the firmware-backed modified VICE pilot, read-only and
  writable Santa and Guestbook use separate CGI endpoints. The guestbook
  uses the shared X16 model, native input editor, sequential PUT and a
  receipt PRG. Its complete Windows runtime ZIP is separate from the
  CPAN kit; build it using tools/make-pet-guestbook-zip.py and the pinned
  upstream release archive. Physical PETdisk MAX writes are unverified.
- Commander X16: the serialcard loader remains compatible with its
  existing ABI. The native Meatloaf device in the R49 serial-network
  overlay 0.5.0 supports the tested HTTP/IEC subset of the pinned
  firmware; it is not an ESP32 firmware runtime. Both writable form
  CGIs use the existing Santa and Guestbook SQLite models. Unit 10 at
  8 MHz and unit 8 at 2 MHz were tested with private database copies.
  The portable form client stages a bounded, validated next-screen PRG
  in RAM bank 1 without needing the serialcard or SD.
- Additional experimental Meatloaf profiles: unexpanded VIC-20,
  C64, C64 Ultimate (C64-compatible mode), and native 40-column C128.
  Tests verify HTTP and PRG structure, not physical hardware.
- Never infer official firmware compatibility from emulator tests.
  Reliable ROM-backed 1541 writeback above 2 MHz remains a future test
  item. See PETSGI::Manual::Meatloaf, MEATLOAF-INTEGRATION.md and
  IEC-LAB.md for exact supported operations, versions and commands.

## Reference hosting

The reference site is http://petsgi.org/ (IP access retained), HTTP only.
The document root is /var/www/petsgi/html and the CGI directory is
/var/www/petsgi/cgi-bin; sibling lib and server contain code and assets.
Existing santa/good-list.sqlite, guestbook/guestbook.sqlite and the
dedicated petdisk-files root are server-side data paths, not
public filesystem downloads. Never initialize or reseed production data
to test a release. Set optional DB/root environment variables for
private copies. Preserve the existing downloadable bundles and legacy
flat CGI endpoints. The hierarchical native CGIs are maintained entry
points.

The Apache site sets PETSGI_DEMO_SHORTCODES=1 and each native Meatloaf
form endpoint's exact URL and existing private database path. Do not
copy the reference settings to another host. Keep the wiki and
application catalog aligned with tested profiles.

## Upload-only shared hosting and curated standalone examples

- Guide: http://petsgi.org/shared-hosting/; starter:
  http://petsgi.org/cgi-bin/starter/hello.cgi?setup=1; ZIP:
  http://petsgi.org/downloads/PETSGI-HELLO-CGI.zip.
- The browser checker was exercised with its actual JavaScript and
  live GET/HEAD requests. R49 native Meatloaf device 10 ran the live
  CGI and displayed the expected greeting. The author independently
  verified HTTPS native X16 LOAD/RUN on an upload-only shared account
  at https://x16files.com/cgi-bin/hello.cgi. Do not generalize that
  result to other firmware or devices.
- The source kit includes web/standalone-examples.json, both curated
  builders (tools/pack-examples.pl and tools/pack-hello.pl), application
  sources, embedded text inputs, licensing notices and t/115 and t/118.
  Use the reviewed dependency versions from STANDALONE-EXAMPLES.md.
  Do not bundle arbitrary installed modules or XS indiscriminately.
- `perl tools/pack-examples.pl --output ./standalone` generates the
  28 reviewed standalones from an extracted distribution. The actual
  live downloads were checked against the generated bytes.
- Test packed output with PETSGI_TEST_PACKED_DIR and PETSGI_TEST_PACKED
  set to absolute paths to the output directory and hello.cgi,
  respectively, using `prove -l t/115-standalone-hello.t
  t/118-standalone-examples.t`. Test the reference starter using
  tools/check-hosting.pl against its HTTP URL.
- Publish only unconfigured build outputs as static attachments at
  /downloads/standalone. The /cgi-bin/standalone runtime copies are
  executable; never expose their installed source. The two standalone
  file services require dedicated approved roots and are read-only
  by default. No SQLite databases are bundled.

## Numbered BASIC source

Use BASIC::Program->lines with a single-quoted heredoc (since 0.003).
It accepts LF/CRLF and validates records atomically; ordinary line
insertion and dialect limitations are unchanged. Dynamic templates use
sprintf with trusted arguments. The refactor converted consecutive
calls and captured 33 pre-refactor PRG fingerprints across PET, IEC,
X16 serial/Meatloaf and the countdown generator. See t/116 and t/117.

## Deferred follow-up work

The general-purpose single-file application generator is planned but
has not been released. A broader shared-hosting deployment tool should
offer dry-run planning, configurable roots, interpreter detection,
dependency checks, non-overwrite defaults for data, generated per-host
guides and smoke checks. Do not force HTTPS redirects until the actual
legacy clients are tested. The HTML subset renderer and pagination,
scheduled chat and optional IEC SRQ experiments are separately scoped
follow-up work (see IEC-LAB.md). Do not add support claims for untested
machine/network configurations.
