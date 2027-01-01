# PETSGI 0.008: physical Meatloaf test checklist

December 31, 2026. Use a real C128 in native 40-column, native
80-column and GO64 modes, or a real C64. Keep the 1571/1581 at
IEC device 8 and Meatloaf ESP32-S3 at device 10. Start with the REU
cache off. Record firmware build, ROM, video mode, card and observed
results. [Device 10 setup](MEATLOAF-SERIAL-CONSOLE.md).

## 1. Ordinary applications (no REU needed)

Save current work. At native BASIC READY use DIRECTORY U8 and
DIRECTORY U10 to check the two drives (Meatloaf directory depends on
its mount). In native C128 BASIC use GRAPHIC 0 for 40-column text,
GRAPHIC 5 for 80-column text. Repeat all native tests in both modes.
Enter GO64 and confirm to test C64-compatible mode (or use a C64).
Reset back to native C128 before the REU tests.

Type each LOAD individually, then RUN immediately. This is important:
Santa and Guestbook capture the last KERNAL device via PEEK(186),
then use that number for subsequent LOADs and POSTs. Do not perform
intervening IEC I/O. No firmware change is needed.

| App | C128 LOAD filename (unit 10) | C64 / GO64 LOAD filename (unit 10) |
| --- | --- | --- |
| Hello | ML:C128HELLO | ML:C64HELLO |
| Status | ML:C128STATUS | ML:C64STATUS |
| Conference | ML:C128CONF | ML:C64CONF |
| Diagnostics | ML:C128PETSGIDIAG | ML:C64PETSGIDIAG |
| Santa | ML:C128SANTA | ML:C64SANTA |
| Guestbook | ML:C128GUESTBOOK | ML:C64GUESTBOOK |

For example:

    LOAD"ML:C128SANTA",10
    RUN

Resolver targets verified December 31, 2026 (direct HTTP URL fallback):

| Native C128 | C64 / GO64 |
| --- | --- |
| http://petsgi.org/ml/c128/hello | http://petsgi.org/cgi-bin/c64/meatloaf/hello.cgi |
| http://petsgi.org/ml/c128/status | http://petsgi.org/cgi-bin/c64/meatloaf/status.cgi |
| http://petsgi.org/ml/c128/conference | http://petsgi.org/cgi-bin/c64/meatloaf/conference.cgi |
| http://petsgi.org/ml/c128/diagnostics | http://petsgi.org/cgi-bin/c64/meatloaf/diagnostics.cgi |
| http://petsgi.org/ml/c128/santa | http://petsgi.org/ml/c64/santa |
| http://petsgi.org/ml/c128/guestbook | http://petsgi.org/ml/c64/guestbook |

Check Hello, Status, Conference and Diagnostics for valid screens.
Santa: UP/DOWN highlight, RETURN opens, A add fictional child, E edit
(on C64 open the letter first), C check twice separately, W workshop,
N/P page, R refresh, Q quit. Editing clears checks. C128: F locally
finds a name (try BRETT); preview changes without a full redraw.
C64: only the old/new selected rows repaint. Guestbook: navigate,
read, A sign with fictional nickname and up to two 24-character lines.
Y confirms once. Wait for SAVED SUCCESSFULLY. If unsure of an outcome,
RETURN checks only the receipt; inspect the browser before retrying.
Verify the origin C128 / Meatloaf or C64 / GO64 / Meatloaf via the public list.
Do not use personally identifying or sensitive information.
[Santa list](https://petsgi.org/cgi-bin/web/santa.cgi) and
[Guestbook](https://petsgi.org/cgi-bin/web/guestbook.cgi).

Diagnostic exact-size PRGs (no separate registered shortcodes):
LOAD"HTTP://PETSGI.ORG/ML/C128/DIAGNOSTICS/S257.PRG",10 then RUN;
repeat with S16384.PRG. Expect PASS plus size. Substitute C64 in the
URL in GO64. Check device 8 after writing: native DIRECTORY U8;
C64 LOAD"$",8 then LIST (this replaces the loaded application).

## 2. Native C128 and optional 1764

Power off before attaching or removing the REU. The ordinary apps
do not use it. The following separate resources have no registered
shortcodes as of this check. Use direct URLs, RUN after each.

    LOAD"HTTP://PETSGI.ORG/ML/C128/DIAGNOSTICS/BENCH.PRG",10
    LOAD"HTTP://PETSGI.ORG/ML/C128/DIAGNOSTICS/REU.PRG",10
    LOAD"HTTP://PETSGI.ORG/ML/C128/DIAGNOSTICS/REUBENCH.PRG",10
    LOAD"HTTP://PETSGI.ORG/ML/C128/DIAGNOSTICS/REUCACHE.PRG",10

BENCH: record BASIC memory pools, MID$/INSTR hits and TI ticks in both
modes; FAST benchmark only in 80 columns. REU: first test without
expansion, then with the 1764; Y authorizes read-only FETCH, compare
four repeatable checksums. NO REPEATABLE DMA or a guarded error is the
expected absence outcome; a repeatable read alone does not establish
capacity or write safety. REUBENCH: Y reads and compares 192-byte chunks
versus 2560-byte DMA; record both tick counts. REUCACHE: read-only
inspection of handoff/slot headers, not proof of payload integrity.

    LOAD"HTTP://PETSGI.ORG/ML/C128/SANTA/CACHE.PRG",10
    LOAD"HTTP://PETSGI.ORG/ML/C128/GUESTBOOK/CACHE.PRG",10

**Y enables the cache and overwrites 16 KiB in bank 0 at
$C000-$FFFF. Use only a disposable region.** Decline first; expect
REU OFF. Run a fresh CACHE.PRG and only then opt in if safe.
No valuable REU contents should be used for testing.

For a list with at least three pages (Santa is the best starting
point): compare ordinary N, N (load page 3), P (reload page 2)
against CACHE.PRG. After N, N expect H 0 M 1; P should hit page 2;
V reports LAST HIT TICKS, LOOKUP TICKS and other stats. Leave V,
P to page 1; expect H 2 M 1. Select a different record, RETURN opens
its detail, B returns and restores selection on unchanged generation.
A short list can use the open/Back test; don't expect any page-three
counts if fewer than three pages exist. R refreshes (new session);
A/E/C/W or Guestbook A leave the cache. Repeat with both widths.
Use medians of five same-transition trials, not startup time. Target
under 0.5 s and >=3x compared to ordinary reload, not a guarantee.
Test REUCACHE.PRG read-only after exiting cache. If any error,
reload the ordinary shortcode. Don't use private REUWRITE fixtures
on hardware. For details: [REU cache](C128-REU-CACHE.md).

Stock VICE verified dual device routing (form writes and receipts,
unit 8 image unchanged), 40/80 and C64 cursor navigation. These are
local fixture results, not physical network/REU performance claims.
Report machine/display, actual IEC unit, firmware build, exact
LOAD, BASIC error and line, photo/receipt, timings and counters.
