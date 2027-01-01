# C64 and C128 native Meatloaf applications

PETSGI is a Perl CGI distribution and application framework, not a firmware,
BASIC interpreter, or Perl128 runtime. No Meatloaf firmware changes are
needed for the range-compatible server response. Physical S3 acceptance is
still pending. See [the portal](https://petsgi.org/applications/) and the
[Meatloaf device guide](https://petsgi.org/devices/meatloaf/).

## Load and run

At the BASIC READY prompt with Meatloaf on device 8 (use 10 if that is your
actual IEC unit):

    LOAD"HTTP://PETSGI.ORG/ML/C64/SANTA",8
    RUN
    LOAD"HTTP://PETSGI.ORG/ML/C64/GUESTBOOK",8
    RUN

Use the C64 endpoints in C128 GO64 mode. In native C128 mode:

    LOAD"HTTP://PETSGI.ORG/ML/C128/SANTA",8
    RUN
    LOAD"HTTP://PETSGI.ORG/ML/C128/GUESTBOOK",8
    RUN

Use 40 columns initially. In native C128 mode, select 80 columns with
the 40/80 display selector and reset, or use GRAPHIC 5 at BASIC READY (GRAPHIC 0 returns to 40 columns);
the program adapts to the active display. No REU required. All subsequent
LOADs and form writes use the unit reported by the KERNAL after
the initial LOAD (8-15; fall back to 8). The registered shortcuts are
ML:C64SANTA and ML:C64GUESTBOOK for C64 or GO64, and ML:C128SANTA and
ML:C128GUESTBOOK for native C128. See the [shortcode table](IEC-LAB.md).

For a real floppy drive on 8 and Meatloaf on 10, see the
[serial console setup guide](MEATLOAF-SERIAL-CONSOLE.md). RUN immediately
after LOAD so unrelated IEC I/O cannot replace the saved unit. The native
forms use that captured unit for explicit HTTP POST and receipt LOAD.

Use UP/DOWN and Return to open, N/P to page, R to reload, Q to quit.
C64 Santa has native festive stationery and tree art in BASIC V2.
Within a list, C64 repaints only the old and new selected rows. Native
C128 BASIC 7 also updates the selected preview; cached page changes
update only the relevant list, page counter and preview, leaving headers,
artwork and footer intact. Opening a remote page, writing, refreshing,
and a search prompt may still require a different screen or LOAD. The
optional 1764 assembly path remains separate and optional.
For Santa: A adds a fictional child, W gives workshop stats, E edits
the open letter, and C confirms each check separately. Editing resets
both checks. For Guestbook: A signs; enter a nickname and up to two
24-character greetings. Forms accept Return, DEL, HOME to clear an
entire field, cursor-left to cancel, Y to confirm, N to cancel. Form
input is bounded ASCII-compatible letters, digits, spaces, apostrophe,
period and dash. Existing values can be edited. Receipt pages report
successful writes; a missing receipt directs the user to reopen the form.
Never enter private or sensitive information.

Guestbook origin is stamped by the writer entrypoint (platform and
interface); it is not a verified identity or emulator/hardware detector.
C64 / GO64 is deliberately a single client profile. Older greetings
show Unknown. The browser view is read-only; signing remains native.

## Deploy

Install PETSGI and optional DBI/DBD::SQLite. Use private, initialized
Santa and Guestbook databases, writable by the CGI account. Back up the
database before upgrade. The guestbook additive migration is idempotent:

    perl -Ilib -MPETSGI::App::Guestbook -e 'PETSGI::App::Guestbook->new(db=>$ARGV[0])->initialize' /private/guestbook.sqlite

Run under the CGI account; legacy records are not relabelled. Each
CGI requires its absolute database path (PETSGI_SANTA_DB or
PETSGI_GUESTBOOK_DB), explicitly configured PETSGI_MEATLOAF_URL (the
canonical lower-case CGI URL without a query string or trailing slash),
and PETSGI_IEC_CACHE (absolute private writable directory, mode 0700).
Use a dedicated cache shared only by the bounded IEC snapshot users.
No database or cache belongs under DocumentRoot. The reference Apache
rollout script tools/deploy-iec-004.sh defaults to dry run; --apply is
specific to the petsgi.org VPS, backs up both databases and web files,
adds vhost settings, runs Apache configtest and reloads it. Hosts
should adapt the paths, not blindly execute it elsewhere.

The application renders via Target::IECForms from the existing model
descriptors. Each native page contains a validated selector and a random
navigation tag. GET/HEAD generate or retrieve the complete page;
inclusive single HTTP ranges slice it. The generated BASIC uses Meatloaf's
existing full HTTP mode. It opens WRITE.SEQ on secondary address 2, sends
M POST, H CONTENT-TYPE: APPLICATION/OCTET-STREAM, B followed by the
bounded comma-delimited form, S and STATUS. GET# dispatches the request
and reads the HTTP status before CLOSE. HTTP 200 triggers a separate
read-only LOAD of R_<nonce-prefix>.PRG. The model checks nonce,
revision, fields and transaction rules. Writes cannot occur on GET/HEAD.
No public shared disk or BBS. The cache serializes creation and limits
entries; snapshots can expire after 120 seconds (30 seconds in the X16
form adapter). The native client uses a distinct page URL at each
navigation step. Reopening the same URL in the same IP group can share
a short-lived snapshot; nonce/revision checking protects the mutation.
A failed write does not create a successful receipt. A CPAN installation
alone does not publish public CGIs, configure Apache or install firmware.

## Confirm a save

Press Y once and wait for SAVED SUCCESSFULLY. on the returned letter
or postcard. A 4xx response means the server rejected the form. On 409
refresh before editing again. If the response is incomplete or uncertain,
Return checks only the receipt. If BASIC stops, check the browser list
before submitting again. A missing receipt is not proof of a successful
write. The receipt cache includes the saved record ID so a lookup made
before the transaction committed cannot hide a subsequent success.

Previously the C64 and C128 forms sent bare SIGN, SAVE or CHECK on
secondary address 1. Real requests from Meatloaf 20261223.05 showed a
HEAD on WRITE.SEQ (405) and then a receipt read with no intervening
POST or PUT. HEAD is only an existence check on this write-only resource.
The [HTTP stream parser](https://github.com/idolpx/meatloaf/blob/c40d435aa8eeb1e976b99f06328dca7944b940c4/lib/meatloaf/network/http.cpp#L1211-L1244)
can interpret initial S or C as a command. Closing that stream does not
send the queued form. The client now sends an explicit
request with the original form payload.

## Save verification on December 29, 2026

- In an isolated Apache instance, the deployed CGI files for both apps
  on both platforms saved to disposable databases. All four returned a
  success receipt through HEAD and ranged GET. Public verification used
  read-only requests, including both short and legacy paths.
- The X16 IEC test bridge ran unmodified Meatloaf S3 Pro firmware
  20261223.05 (1.4.c40d435a) against private databases. A C64 Guestbook
  SIGN produced one POST and a 645-byte receipt loaded in three ranges.
  The guest displayed SAVED SUCCESSFULLY. C128 Santa SAVE and CHECK each
  produced one POST, HTTP 200 and a matching receipt. The same letter
  advanced from zero checks to one. The C128 receipts were checked
  independently. Native BASIC execution was tested in stock VICE.
- An older simulated S3 build (20261219.00 package) reproduced the
  original missing POST and could reboot while loading a receipt after
  a successful explicit POST. Check the browser view before retrying.
  That reboot did not occur with the 20261223.05 Guestbook test.
  Physical C128 and GO64 write confirmation remains pending.

## Physical S3 acceptance checklist

1. In GO64 test existing C64HELLO, C64STATUS, C64CONF, C64PETSGIDIAG
   if registered. Use direct URLs if a shortcode fails. RUN after each LOAD.
2. On C64 and native C128 check the transfer boundaries:
   LOAD"HTTP://PETSGI.ORG/ML/C64/DIAGNOSTICS/S257.PRG",8
   (change c64 to c128 for native C128). Repeat S255, S256, S512, S1024,
   S4096, S8192 and S16384; end in .PRG. Expected: PASS followed by size.
   The program checks the padding bytes in RAM in addition to executing.
   Use a fresh READY prompt for each test.
3. Load Santa; navigate next/previous, open and add a fictional letter,
   check once and twice, edit it and verify checks reset, open workshop.
4. Load Guestbook; read a greeting, sign one test greeting, then read the
   receipt and inspect https://petsgi.org/cgi-bin/web/guestbook.cgi .
   Repeat in native C128, then select 80 columns and repeat navigation.
5. If you have both 1571/1581 and Meatloaf attached, verify their actual
   distinct IEC device numbers before changing any drive settings. Repeat
   the loading tests with Meatloaf at unit 10. Do not change firmware.
6. Use the ordinary programs for these tests. The 1764 is optional.
   See the [cache guide](C128-REU-CACHE.md) for the separate opt-in
   session and its memory reservation.

On any error report machine mode, columns, actual unit, exact LOAD/RUN
and error/line, then LIST if possible. If 255/256 pass but 257 fails, report
that specifically.

## Evidence and upstream issue

Previous host replay of the Meatloaf HTTP read routine found that the
server responded 200/full entity to later range requests. The initial
256-byte buffer then caused data at offset 256 to restart at byte zero.
A compliant 206 with inclusive Content-Range and exact length reassembled
the entire PRG. An HTTP server may ignore Range and return 200, so the
upstream improvement is to handle that response without treating it as
the requested partial segment. PETSGI now responds with proper ranges,
without firmware changes. Report upstream only if useful; no blockers
require flashing the S3. Test against the exact official firmware build.

Stock VICE C64 and native C128 40/80 menu rendering and local IEC chainload
tests are independent of the Meatloaf network stack. Stock VICE tests
use a disposable image or local fixture; they do not prove physical
Meatloaf POST/PUT delivery. See the release handoff for public replay and
physical acceptance status.


## Verification tools

    prove -lr t
    VICE_ROM_PATH=/path/to/vice/data python3 tools/test-iec-forms-vice.py --probes --errors

The stock VICE harness generates private local disk fixtures and verifies
keyboard-driven Guestbook entry, HTTP command bytes, status parsing, receipt navigation
and the 257/16384-byte checksums in C64, C128 40-column and C128 80-column
modes. It also exercises C64 Santa add, edit and check. A disposable disk
captures the commands and supplies canned status bytes. The CGI
transport and firmware-read replay are tested separately. The C128 checksum
uses BASIC 7 BANK 0 to access RAM under the ROM, and restores BANK 15.

## 0.005 native C128 upgrade

See [Native BASIC 7 and 1764](C128-BASIC7.md) for the two-page local
snapshot, preview, local find, memory benchmark and optional read-only
REU probe. Other targets retain their existing behavior and wire format.

## December 30, 2026 — cursor repaint and dual-drive verification

Native list navigation was exercised in stock VICE (C64/40, C128/40 and
C128/80) with isolated, fictional data. C64 reverse-video selection moves
between the two rows without overwriting an unselected third row.
C128 cursor moves update the selected record and preserve the title;
local N/P cached-page changes preserve it as well. Search, letter,
workshop and forms were tested in both native C128 display modes.

To repeat the device 10 routing regression with a distinct device 8 disk:

    VICE_ROM_PATH=/path/to/vice/data python3 tools/test-iec-forms-vice.py --unit 10

The test actually LOADs from the emulated unit 10, captures the exact
HTTP-mode commands in a local file, reads a canned HTTP status and checks
the receipt and that the separate unit 8 image remains byte-for-byte
unchanged. Both device 8 and 10 routes passed. This does not test the
physical HTTP transport or firmware. Test physical S3 with a real 1571
on 8 before claiming that dual-device arrangement verified.
