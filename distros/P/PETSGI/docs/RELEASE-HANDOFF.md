# PETSGI release and development handoff

The 0.003 post-conference release built on 0.002. It preserved the
X16 serialcard and PET 4032 PETdisk MAX demonstrations, added native
Meatloaf IEC application experiments and curated single-file hosting
examples, and supported numbered BASIC heredocs. The maintainer decides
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

The 0.003 pre-release audit on Perl 5.38.2 passed 2,893 tests across 37 files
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

The reference site offers https://petsgi.org/ and http://petsgi.org/ (IP access and plain HTTP retained for legacy clients).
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

## 0.004 follow-up (December 23, 2026)

See [native IEC forms](IEC-FORMS.md) for new C64 and C128 apps and the
physical acceptance sequence. The new portal is app-first and
machine-first; the C64/C128 screenshots are actual stock VICE captures.
The DB migration adds nullable platform/interface columns to Guestbook.
No prior greeting content changes. All existing native writers now set
the origin from their CGI profile. The 28 curated pure-Perl standalones
remain regenerable with the reviewed build dependencies; database
applications are not advertised as single-file deployments.

Deployment is explicit and backup-first using tools/deploy-iec-004.sh
(reference host only). Physical S3 testing, optional SRQ/fast serial
experiments, general-purpose fatpacking and HTML parsing remain distinct
follow-ups. No firmware changes were made. Perl128 remains independent.


## 0.005 development checkpoint (December 24, 2026)

The native C128 BASIC 7 dialect is opt-in. Santa and Guestbook have
two-page BASIC-managed snapshots, local find and preview in 40/80
columns, and preserve the existing form/receipt/transaction contract.
BENCH.PRG compares local search loops and memory pools; REU.PRG is an
opt-in read-only FETCH test. No Meatloaf firmware, Perl128 ABI or
public data changes. See [C128 BASIC 7](C128-BASIC7.md) for measured
stock VICE results and the user hardware checklist. Physical S3 and
1764 acceptance remains pending; no REU writes or capacity claim.

Build and deploy with the existing reference rollout script
tools/deploy-iec-004.sh, retaining original downloads and private
databases. The script is named for the original Apache routing layout;
0.005 needs no vhost changes. The single-file pure-Perl examples remain
reproducible using tools/pack-examples.pl. No CPAN upload is performed
by the developer agent.

Verification: 43-file distribution test run passed with 3,391 tests,
including the 28 generated standalone examples; optional DBI-skip tests
also passed. Eight deterministic C64 form-rendering descriptors were
byte-identical against 06f121d. The nine stock VICE regression cases,
40/80 populated native lists/search, Santa edit/check writes and receipt,
BENCH and REU cases passed. The private disposable four-bank write/restore
fixture passed in both displays. Public firmware-read host replay
reassembled 17 PRGs byte-for-byte (including native C128 Santa, Guestbook,
BENCH, REU and 257/16384-byte probes). HTTP and HTTPS browser views,
Perl128 catalog and published standalone C128 diagnostic source matched.
No public database mutations performed by verification. Public endpoint
and emulator evidence are not physical hardware acceptance.

Deployment backup: /root/petsgi-checkpoints/iec-004-deploy.jbB8s9.
Logs and candidate archive on DC VM: /root/petsgi-checkpoints/iec-005-release/.

## 0.007 development checkpoint (December 27, 2026)

[Optional 1764 cache, measurements and hardware procedure](C128-REU-CACHE.md).
On the build host use `perl tools/build-c128-cache.pl --check` with
64tass before testing the distribution. The embedded C128Engine.pm ships
with PETSGI. The CGI host needs no assembler. The C128 diagnostics
standalone includes the read-only REUBENCH and REUCACHE programs.
Use a fresh CACHE.PRG after upgrading. The old 0.006 handoff and pages
are incompatible. The physical 1764 and S3 timing comparison is open.

## 0.008 release candidate (December 31, 2026)

0.008 includes the intermediate 0.004 through 0.007 development
checkpoints since published CPAN 0.003. Keep the version at 0.008.
See Changes, the Ultimate client guide and the native hardware test
checklist in HARDWARE-TESTING.md. The dedicated
MEATLOAF-SERIAL-CONSOLE.md guide covers browser and PuTTY serial
console setup, timezone, IEC unit persistence and the unit-8 local
disk/unit-10 Meatloaf arrangement. The hardware configuration was
confirmed on the author's S3; stock VICE tests cover actual LOAD
from 10 and writes to 10 with a separate disk on 8 unchanged.
Firmware transport and physical dual-device acceptance remain separate.

C64 Santa uses festive BASIC V2 graphics/text and local two-row
selection repaint. C128 native 40/80 lists repaint selection and
preview, and cached local page changes preserve static screen
content. The optional 1764 cache remains independent and explicitly
destructive only within its consented disposable 16 KiB region.
PETSGI-UCI.PRG and PETSGI.PRG are experimental native Ultimate
clients; their physical C64U and Ultimate-II+ checks remain open.
No firmware changes.

The maintainer owns deployment and CPAN publication. Use the
existing backup-first reference deployment tools and preserve private
data, downloads, and legacy HTTP paths. Prepare with make prepare;
review releases/PETSGI-0.008.tar.gz and verify the source archive's
prerequisites, manifest and fresh extracted tests before tagging/upload.

Release audit on Perl 5.38.2: Dist::Zilla passed 47 test files (4,032
assertions); the fresh extracted candidate passed 47 test files
(4,060 assertions), including all 28 generated single-file CGI examples
and the separate starter. Two separate extracted-source runs
deliberately blocked both DBI/SQLite and SQLite alone; both passed all
47 files (3,483 assertions with applicable optional tests skipped).
The embedded C128 8502 engine reproduced byte-for-byte. The archive
manifest includes all 65 CGI entry points, 10 example CGIs, manuals,
client source and portal source/build tools, without private SQLite
data or downloaded disk/PRG bundles. The build dependencies for the
curated standalones were used only in an isolated build directory.

The declared Perl minimum remains 5.16; this release audit used 5.38.2.
No CPAN upload, release tag or reference-site deployment was performed
during release preparation. The physical C128/GO64/1764 checklist and
native Ultimate hardware acceptance remain with the maintainer.
