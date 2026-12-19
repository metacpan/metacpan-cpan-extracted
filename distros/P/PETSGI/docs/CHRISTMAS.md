# PETSGI Christmas Edition

A self-contained X16 application for the conference. The client is the
version-4 serialcard loader with the Christmas CGI as its default URL.
The server renders native tokenized BASIC using the existing Page DSL.
No PHP, browser, session, or new transport is involved.

## Run it

Download http://89.40.31.51/downloads/PETSGI-CHRISTMAS-R2.zip and extract its
contents into a new writable directory. In X16 For All Time select
PETSGI-CHRISTMAS.PRG with the R49 networking overlay, -serialcard, 65C02,
8 MHz, and 2048 KiB of banked RAM. Press Enter on the welcome screen.
Up/Down and Enter select; Left or B returns to the parent when present.
The default URL is http://89.40.31.51/cgi-bin/x16/serialcard/christmas.cgi.

* Jingle Bells: server-generated BASIC using timed R49 PSGNOTE commands;
  public-domain Pierpont melody with a triangle waveform. R replays; Left/B returns to the hub
  (between notes or after playback).
* Carol of the Bells: select the gentle, native triangle-wave BASIC
  melody (the default), or the clock-polled rock audition of the Shchedryk
  arrangement. The latter installs the reviewed five-file package. Q
  returns to BASIC after the standalone audition.
* Christmas Pinball: the existing complete Space CmdrX16 Christmas 1.0
  release; 39 downloaded files including notices. Space launches,
  Z and / flip, F2 starts a game, M toggles music, Q or Escape exits.
  A complete install takes a few minutes on the emulated serial link.
  Release R2 preserves the text display throughout asset transfers;
  the current file number and progress bar remain visible.
* Rail Gunner and X16 Files: reuse the existing direct-PRG catalog.
* The Nativity: a short Luke 2 paraphrase.

After a standalone game or audition, restart the loader from the original
run directory. Standalone execution may overwrite the resident loader.
The device-8 installation directory is retained.

## Architecture and boundaries

The Page DSL has optional theme, heading, rule and status roles. The
classic X16 menu and monochrome targets retain the underlying text.
The Christmas theme and PSG renderer are X16-specific prototypes.
The app uses CGI::Tiny and Dispatch::Fu through the existing CGI
adapter. All navigation uses the page query parameter.

PETSGI::App::X16Package reads a private, reviewed manifest with an allowlist
of flat filenames, sizes and SHA-256 hashes. Each GET rechecks the stored
bytes. An immutable manifest snapshot identifies asset and startup
requests. A generated BASIC installer creates a new directory on writable
device 8 and retrieves each exact file individually. It verifies transport
success and DOS status, supports retry and cancel, then requests the
entrypoint as a BASIC-stub response. The generic loader is released before
startup. It preserves the original X16 MEMTOP bank count and address.
Files are never concatenated into a single enormous executable.

The 512 KiB limit applies per asset, not per entire package. Interactive
BASIC is limited to 4096 bytes; the reviewed standalone stub limit is
38657 bytes including the load address. Installation has a maximum of
64 flat entries, additionally constrained by the generated BASIC size.
This is an allowlisted package workflow, not a general ZIP browser.
Nested archives, replacement of existing installations, resume across
restarts, and automatic return from arbitrary programs are not implemented.
Do not run programs from an untrusted endpoint; structural checks are
not a sandbox, and plain HTTP does not authenticate the server.

## Prepare on the server

Use the existing CGI-hosting setup. Install Archive::Zip only if preparing
packages. Root or the deployment owner prepares reviewed release ZIPs
outside the document root; the CGI user needs only read access.

    perl server/x16/apps/christmas/prepare-package.pl \
      RELEASE.zip /private/christmas/pinball \
      "SPACE CMDRX16 CHRISTMAS PINBALL" XMAS-PINBALL PINBALL.PRG \
      https://github.com/retrodores/x16-pinball-port/releases/tag/v1.0

The private directory must already exist. The preparation utility
selects flat runtime files and notices, validates the startup stub,
publishes content-addressed files, then atomically publishes manifest.json.
The CGI default directories are christmas/pinball and christmas/carol
under the application root; PETSGI_CHRISTMAS_ROOT overrides this.
PETSGI_X16FILES_ROOT points to the prepared X16 Files catalog.

Pinball source ZIP:
https://github.com/retrodores/x16-pinball-port/releases/download/v1.0/SpaceCmdrX16-2D-Pinball-Christmas-1.0-2MB.zip
SHA-256: 3298c60c9c8eac027fca01c81225c8944c0975095af17f4df1afcfa911f8f7c2.
The Carol audition uses a minimally rebuilt AUDITION.PRG and the unchanged ZSMKIT.BIN with
the release's CAROL.ZSM and accompanying credits/licenses. Original
release notices are retained; PETSGI does not relicense third-party assets.
The ZIP and its large binary assets are intentionally excluded from CPAN.

## Audio troubleshooting (R3 server update)

Pinball music was reported clean while the standalone players sounded
scratchy on the same R49 Windows profile. Both standalone paths previously
used WAI (the ROM PSGPLAY routine or the audition main loop). In the R49
overlay, an idle WAI advances emulation one cycle per host loop, which
can increase host CPU work and contribute to real-time audio underruns.
This is a plausible diagnosis, not a confirmed measurement on Windows.

The new generated BASIC uses explicit note data from
PETSGI::Target::X16::Music::score: note name, octave, optional accidentals
(+/-), optional eighth-note count after a colon. The renderer uses PSGNOTE
and polls TI. The waveform and volume are unchanged from R2. The previous
phrase renderer is retained as a separate compatibility path.

The rock audition retains the original ZSM score, ZSMKit library, licenses
and notices. Only the player wait loop changes to poll the KERNAL jiffy
clock (RDTIM). It is still a ZSMKit IRQ-driven player. Rebuild from
retrodores/p8inball source commit 8a0dcff, file
tools/music-auditions/carol-rock/audition.s, using cc65:

    patch -o audition-poll.s audition.s < audition-poll.patch
    ca65 audition-poll.s -o audition-poll.o
    ld65 -C audition-poll.cfg audition-poll.o -o AUDITION.PRG

Original AUDITION.PRG SHA-256:
5bf46340000f6af4227eed6e57ec88b72ea2eecdfe55ecd866407cafbfa55548.
Rebuilt AUDITION.PRG SHA-256:
cd32eb8bd2bbb8b372689365bc3e9171b4c1ea898ae5f5efa471953a5d399f95.
The base source must first rebuild to the original hash. No Pinball files,
loader, or existing game release are changed. No new client ZIP is required.
