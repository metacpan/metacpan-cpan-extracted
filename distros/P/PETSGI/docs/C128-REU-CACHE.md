# PETSGI 0.007 • Native C128 list cache

[Live instructions](https://petsgi.org/c128/meatloaf/#reu-cache) ·
[BASIC 7 and ordinary clients](C128-BASIC7.md) ·
[Technical wiki](https://github.com/oodler577/p5-PETSGI/wiki/C128-REU-Cache)

The Santa and Guestbook roots work without expansion RAM. Their optional
CACHE.PRG clients add a 1764 cache that survives a BASIC LOAD. On a hit
the 8502 retrieves and validates one list page and draws it locally.
The server still supplies all detail views, forms, writes and receipts.

## On the physical machine

Power off before attaching hardware. Give each IEC device a unique number.
Use native C128 BASIC 7 and select GRAPHIC 0 for 40 columns or GRAPHIC 5
for 80 columns. Use your Meatloaf unit instead of 8 if different.

    LOAD"HTTP://PETSGI.ORG/ML/C128/SANTA/CACHE.PRG",8
    RUN

    LOAD"HTTP://PETSGI.ORG/ML/C128/GUESTBOOK/CACHE.PRG",8
    RUN

**Y authorizes destruction of 16 KiB in REU bank 0 at $C000–$FFFF.**
Only use disposable contents. Any other key declines. In a new session
try declining first and check REU OFF. With no REU, even Y should leave
the cache off. The client checks the DMA bank and requires a successful
header write and readback. If a transfer fails, use the ordinary URLs
by omitting /CACHE.PRG. LOAD a fresh original PRG for each run. Editing
or saving just the BASIC text can lose the appended code and rows.

1. Find a list with three pages. Time the ordinary version first. N
   moves inside its initial two-page snapshot. N again loads page three.
   Time P until page two accepts input. Keep startup out of the result.
2. Repeat with CACHE.PRG and Y. Expect H 0 M 1 after the page-three miss.
   P should be a hit for page two. Press V and record LAST HIT TICKS.
   Leave V with a key, then P again. Expect page one and H 2 M 1.
3. Use the cursor keys or F to select a different name, then RETURN
   to load its detail. Press B to restore the selection. With an
   unchanged generation, expect H 3 M 1. Short lists can use this
   detail/Back test on their own. F searches just the current snapshot.
4. Alternate N/P three more times. Look for H increasing on each REU
   hit. R fetches fresh data and starts a new session. Matching header
   counts should reflect the new snapshot. Local hits may show older data.
5. Repeat in both screen widths. Compare at least five measurements of
   the same transition on the same device and network. Divide the median
   ordinary time by the median hit time. Aim for under 0.5 seconds and
   at least 3× faster on hardware. A video helps measure from key to
   usable screen. Record mode, unit, firmware build, elapsed times,
   counters and exact error with BASIC line if present.
6. Quit with Q. Santa A/E/C/W and Guestbook A leave the cache session.
   Test writes against a private database. Reload CACHE.PRG to opt in
   after leaving. GO64 uses the ordinary C64 paths. See the BASIC 7
   guide for the separate C64 and exact-size transfer tests.

### Read-only diagnostics

    LOAD"HTTP://PETSGI.ORG/ML/C128/DIAGNOSTICS/REUBENCH.PRG",8
    RUN

    LOAD"HTTP://PETSGI.ORG/ML/C128/DIAGNOSTICS/REUCACHE.PRG",8
    RUN

Both ask before reading. REUCACHE checks the handoff and six raw headers
without dumping data. V within the application counts only matching slot
headers. Neither count establishes payload integrity. REUBENCH compares
32 passes of thirteen 192-byte reads and a 64-byte tail with 32 passes
of one 2,560-byte read. VICE measured 423 vs 28 ticks at 40 columns
and 424 vs 28 at 80 columns. This includes BASIC FETCH and loop overhead.
It excludes application validation, display and network time.

### VICE application results, 27 December 2026

| App | Columns | First P, page 3 to 2 | Six N/P hits, min / median / max | B from detail |
| --- | ---: | ---: | ---: | ---: |
| Santa | 40 | 19 | 18 / 18 / 18 | 23 |
| Santa | 80 | 19 | 18 / 19 / 19 | 23 |
| Guestbook | 40 | 15 | 15 / 16 / 16 | 19 |
| Guestbook | 80 | 16 | 16 / 17 / 18 | 22 |

All values are BASIC TI ticks from stock VICE x128 3.7.1, a private
D71 and a 256 KiB REU. The timer starts after GETKEY and ends after
validation, drawing and restoring BASIC's selection, just before the
next input loop. The median of six alternating N/P hits per case was
16–19 ticks (roughly 0.27–0.32 s at 60 ticks/s). B includes clearing
the detail screen. Disk startup, the original server request and the
wait to open a detail record are outside the interval.

For a closer comparison, a separate copy of 0.006 with an added
through-redraw timer took 1,776 ticks for Santa 40 and 1,280 for
Guestbook 80 on Back. The 0.007 runs took 23 and 22 respectively.
The revised fixture selected the second record to check focus recovery.
These are local emulator measurements. The real S3 reload comparison
still needs a C128 and 1764.

In V, LOOKUP TICKS is the assembly portion through validation of the
last hit, included in LAST HIT TICKS. STORE covers initial list setup
and storage in the current PRG, when shown. A newly loaded PRG starts
with fresh timers. Hit, miss and replacement counts follow the handoff.
The [original 0.006 timing](https://github.com/oodler577/p5-PETSGI/blob/13ef630/docs/C128-REU-CACHE.md)
stopped before redraw.

## Implementation

* The server builds a tokenized BASIC 7 prefix at $1C01 followed by
  the compiled 8502 engine at $2900. The compressed row stream begins
  at $3600. The unpacker expands up to 24 rows into host bank 0 at
  $5000–$61FF. Only CPU code with BANK 0 accesses this upper snapshot.
* A $3500 scratch header and $3600–$3FFF page buffer keep all REU
  transfers below the BASIC ROM overlay. DMA uses BANK 15 with host
  bank 0 selected for expansion access. VIC-IIe output goes to screen
  and color memory. VDC output uses indexed ports with ready polling.
  Moving inside the window updates highlights and the preview. In
  80 columns only, the RAM validation loop temporarily selects 2 MHz
  and restores $D030 even on invalid data. DMA, display and IEC remain
  at normal speed. No firmware or wire protocol changes are needed.
* REU bank 0 contains a one-use PH07 handoff at $C000. Six slots start
  at $C400, $CE00, $D800, $E200, $EC00 and $F600. Page p uses slot
  (p − 1) modulo six, so page seven displaces page one. The handoff
  binds the application and origin, expected selector and transfer tag.
  A changed database generation or R starts a new session.
* Each PS07 page has a 192-byte header, up to twelve 192-byte rows
  for Santa or eight for Guestbook, then zero padding. The client
  invalidates the old slot, writes the page and commits the header
  last. A read hit needs one 2,560-byte DMA. Header fields, identity,
  bounds, printable bytes, positive record IDs and payload checksums
  are checked before drawing. These checks detect accidental damage.
  The REU never supplies executable code or an arbitrary DMA address.
  Old sessions from 0.006 are incompatible. Restart from CACHE.PRG.

## Rebuild and reproduce

Hosting requires no assembler. Edit tools/c128-cache.asm or
tools/c128-cache-display.asm and rebuild the embedded Perl module
using 64tass. Use --check to verify an existing build.

    perl tools/build-c128-cache.pl --check
    prove -lr t

For integration tests install stock VICE with x128 and c1541, Xvfb,
Python 3, DBI and DBD::SQLite. Use fresh directories and disposable
images. Never run the synthetic engine test PRG on physical hardware.

    export VICE_ROM_PATH=/path/to/vice/data
    python3 tools/test-c128-reubench-vice.py /tmp/reubench-007
    python3 tools/test-c128-engine-vice.py /tmp/engine-007
    python3 tools/test-c128-cache-vice.py /tmp/apps-007

A 30-letter and 20-greeting fixture crosses two BASIC LOADs. There is
no page-two reload file and no ordinary Back file. The cached page-one
file exists for R. The tests verify selection, counters, six repeated
turns, refresh, REU absence, declined consent, the entire image outside
the reserved area and an independent read-only inspector. All twelve
application combinations and eight diagnostic runs passed. The private
engine harness passed 31 checks per display, including malformed pages,
wrong handoffs, reuse, eviction, the $FFFF boundary and speed restoration.
It compared all 256 KiB against the expected image.
