# Native C128 BASIC 7 and optional 1764

For the 0.007 opt-in cross-LOAD cache, see [1764 cache](C128-REU-CACHE.md). Both ordinary applications work without a 1764.

[Live machine guide](https://petsgi.org/c128/meatloaf/) ·
[Wiki](https://github.com/oodler577/p5-PETSGI/wiki/C128-BASIC-7-and-1764) ·
[Commodore 128 Programmer's Reference Guide](https://retrocombs.com/images/c128/c128-programmers-reference-guide.pdf)

PETSGI generates executable BASIC programs on the server. It is neither a
C128 BASIC interpreter nor the Perl128 runtime. No changes to Meatloaf
firmware, HTTP range handling, IEC form wire format, or Perl128 binaries.
GO64 continues to use the C64 endpoints, not native C128 PRGs.

## Use it

Start in native C128 BASIC 7 (not GO64). The 40/80 key and reset select
the boot display; at READY, GRAPHIC 5 selects the 80-column display and
GRAPHIC 0 selects 40-column text. Save any current program before LOAD.
Use your actual Meatloaf IEC unit (8 below; change to 10 if appropriate).

    LOAD"HTTP://PETSGI.ORG/ML/C128/SANTA",8
    RUN
    LOAD"HTTP://PETSGI.ORG/ML/C128/GUESTBOOK",8
    RUN

Both native screens have a compact 40-column list and preview, or a
separate 80-column list and detail window. UP/DOWN changes selection
locally; Return opens the canonical record from the server. F searches
for a name/nickname substring in the currently cached records (not the
whole database); enter a term, Return, then inspect the preview.
N/P switches pages locally when they are cached; otherwise LOAD retrieves
the next bounded snapshot. R refreshes the selected page from the server.
A adds a fictional child or signs the guestbook; Santa E and C edit/check
the selected record and W shows the workshop. Q quits. The existing
Return, DEL, HOME, left-arrow, Y/N form controls remain. Each write is
explicitly confirmed and followed by a read-only receipt. If a write
errors, the save outcome is unknown: use the reported receipt resource
R_<nonce>.PRG under the original CGI URL, or inspect the browser's
read-only list. Do not blindly repeat the mutation.

A Santa snapshot contains at most 24 records (two 12-record pages); a
Guestbook snapshot at most 16 (two 8-record pages). Both pages are read
within one SQLite read transaction. A snapshot does not change until a
new LOAD; actual edit/check forms come from the server and use existing
revision/nonce protection. The selected record preview and local search
don't need an HTTP request. F does not search outside the current cache.
A new BASIC program replaces the previous program and its cache. There
is no shared disk, REU cache, or session state stored in hardware.

## Developer interfaces

    my $p = PETSGI::BASIC::Program->new(dialect => 'basic7');
    $p->lines(<<'BASIC');
    10 SLOW:WINDOW 0,0,39,24:SCNCLR
    20 PRINT "PROGRAM FREE";FRE(0)
    30 PRINT "VARIABLE FREE";FRE(1)
    40 GETKEY K$:END
    BASIC

The explicit basic7 dialect defaults to load address $1C01; the existing
common compiler and its default $0401 remain unchanged. This is a
tokenizer, not a compiler/syntax validator or a complete ROM parser.
Use uppercase PETSCII-oriented source; quoted DATA and REM are inert.
The extended table contains one-byte extensions and CE/FE prefixed tokens
(including BANK, WINDOW, INSTR, TRAP, GETKEY, GRAPHIC, FAST/SLOW, FETCH,
STASH, SWAP). Not all BASIC 7 statements have application-level runtime
tests; the token table is verified against VICE petcat. No automatic
conversion or new high-level Page DSL keywords. See Keywords POD.

Target::C128Forms owns C128 list rendering. Target::IECForms remains the
shared renderer for C64 and non-list forms, with explicit C128 BASIC 7
syntax on the latter. The canonical URL, IEC unit capture, validated
page selector, short-lived HTTP snapshot and nonce receipts are shared.
The C64 and C128 writers now issue an explicit POST to WRITE.SEQ and
read STATUS before closing the channel. See [IEC forms](IEC-FORMS.md).
Arrays and strings are ordinary BASIC-managed storage in bank 1; BASIC
program bytes live in bank 0. No arbitrary POKE into bank 1.
FRE(0) and FRE(1) measure separate free-memory pools, not total installed
RAM. BANK 0/15 is used only on controlled byte/DMA probes. Do not use
FAST while using the VIC 40-column display or IEC/DMA operations.
The public BASIC 7 screens leave the machine at SLOW.

## Benchmark and transfer tests

    LOAD"HTTP://PETSGI.ORG/ML/C128/DIAGNOSTICS/BENCH.PRG",8
    RUN

BENCH measures program space, the free variable pool before and after
allocating 24 strings, and local search loops (240 matching searches
with MID$ and INSTR at 1 MHz; INSTR at 2 MHz only when 80 columns are
active). Results are BASIC TI ticks, not HTTP latency or CPU clock
measurements. FAST is restricted to the in-memory loop and SLOW is
restored before any display output; general applications remain SLOW.
The delta is the cost of this synthetic string fixture, not a byte
measurement of all application state. Use repeat measurements and the
same mode and ROM; timing varies by PAL/NTSC and implementation.

    LOAD"HTTP://PETSGI.ORG/ML/C128/DIAGNOSTICS/S257.PRG",8
    RUN

Repeat S255, S256, S512, S1024, S4096, S8192 and S16384. Expect PASS and
the size. They verify the payload in RAM, exercising the existing
Meatloaf range compatibility fix. See [IEC forms](IEC-FORMS.md).

## 1764: optional read-only diagnostic

    LOAD"HTTP://PETSGI.ORG/ML/C128/DIAGNOSTICS/REU.PRG",8
    RUN

Confirm Y only if you want the read-only DMA test. Other keys quit.
This tests 16 bytes at offset 0 of each of four expected 64 KiB REU banks
(the 256 KiB 1764 configuration). It issues FETCH twice into distinct,
owned 16-byte REM payloads in the diagnostic's BASIC program. It
checks whether the two host copies agree, restores the host scratch
sentinels, and displays a checksum. It uses SLOW and refuses an
unexpected MMU DMA bank. It never writes to the REU, calls STASH or SWAP,
or uploads the contents; checksum only is displayed locally. Do not
connect/disconnect cartridges while powered on.

A repeatable read does not prove physically distinct banks, capacity,
or correct write capability. Missing or incompatible hardware may show
NO REPEATABLE DMA or a trapped error; repeated sums can simply reflect
identical RAM contents. An empty or fully zero-filled REU may report
four zero checksums. Do not infer the physical capacity from that.
This is a first qualified external-memory capability probe; no app
uses external RAM or assumes its contents are disposable. Any physical
write/restore or cache experiment needs an explicitly designated
scratch region and separate validation. The private disposable-image
write/restore fixture below establishes feasibility without risking a
real cartridge.

## Reproduce the evidence

    prove -lr t
    VICE_ROM_PATH=/path/to/vice/data python3 tools/test-iec-forms-vice.py --probes
    VICE_ROM_PATH=/path/to/vice/data python3 tools/test-c128-native-vice.py /tmp/c128-native-test

Use a fresh output directory. The second harness generates local private
SQLite data, D71 images and a known 256 KiB REU fixture with distinct
per-bank markers. VICE tests native 40/80 screen contents, local search,
N/P, the native microbenchmark, Santa edit/check receipt and absent/present
REU; its separate private REUWRITE case uses a fresh, disposable image. The first harness
tests captured IEC guestbook write bytes, receipt and size checks on
C64 and C128 40/80. No public database writes are used in these tests.
HTTP GET/HEAD and byte-range reassembly are verified independently of
stock VICE. This is not a physical S3 or 1764 acceptance claim.

## Physical acceptance checklist

1. In native C128 40-column mode with Meatloaf on the correct IEC unit,
   LOAD/RUN both CGI URLs above. Confirm the first list, preview,
   UP/DOWN and F search for BRETT (Santa). N goes to the next cached
   page, P returns; repeat N once more to cross the cache boundary.
   R refreshes. Return reads the authoritative record.
2. Repeat in native 80-column mode. Check separate list/detail areas,
   not just LOAD success. Use fictional data only: add/edit a Santa
   letter, confirm two checks and verify an edit clears both; sign one
   guestbook greeting and verify C128 / Meatloaf attribution on the site.
3. Run size probes, especially 257 and 16384, and BENCH in both displays.
   Report the screen including hits, memory pools and ticks.
4. Run REU.PRG without a REU, then with the physical 1764 attached
   (power off to attach/detach). Run with SLOW; record all four outcomes
   and sums. The application should work with or without the REU.
5. Test C128 GO64 using the C64 paths and existing C64 firmware.
   If a 1571 or 1581 is attached, ensure distinct IEC units and test the
   actual Meatloaf unit, not an assumed 8. No firmware changes.

If any failure occurs, provide machine mode, display, ROM/firmware version,
IEC unit, exact LOAD/RUN, error message/line, and photo or LIST if possible.
Physical acceptance and 1764 write/size verification are still pending.


### Stock VICE 3.7.1 results (2026-12-24)

Both 40 and 80 columns: 57,189 BASIC program bytes free at BENCH start;
64,242 variable bytes before allocation, 63,522 after (720-byte delta).
240 identical matching string searches: MID$ loop 3,590 TI ticks and
INSTR 274 ticks at 1 MHz, both 240 hits. At 80 columns, INSTR at 2 MHz
was 131 ticks (240 hits). These are local synthetic measurements,
not application end-to-end speed claims. No-REU case reported no
repeatable DMA for all banks. With an isolated VICE 256 KiB image, both
40/80-column tests read four distinct known sums (16, 32, 48, 64).
The source image was unchanged. The private fixture also tested STASH/FETCH
and verified all four distinct bank markers simultaneously, then restored
all 64 modified bytes and verified the complete 256 KiB image after
emulator exit in both displays. Run only with a fresh synthetic VICE REU
image via the test harness (pass REUWRITE after the output directory).
It refuses an unexpected initial marker and is not a public CGI resource.
This proves an isolated emulator round trip, not safe persistent caching
across LOAD, and must not be run against valuable physical REU data.
Physical 1764 capacity/write acceptance
is not established. Evidence on DC VM: /root/petsgi-checkpoints/c128-005-native-final/,
/root/petsgi-checkpoints/c128-005-santa-forms/ and
/root/petsgi-checkpoints/c128-005-reu-write/.

The public deployment was checked by reassembling 17 PRGs using the
existing Meatloaf HTTP-read host replay (including BENCH and REU) and
checking browser pages over both HTTP and HTTPS. The stock VICE editor
fixtures also captured the exact native Santa edit and check payloads
and reached a local receipt in both display modes. No public database
mutations, physical S3 runs, or physical REU writes were performed.

## Festive Santa edition

The native C128 Santa root now has a color ledger, Christmas trees,
letter stationery, check-status indicators and a workshop readiness bar.
40-column layouts use all 25 text rows; 80 columns add side-by-side
list, preview and totals. The optional cache keeps the 8502 hot path
and adds only lightweight decorations on full redraw. See [Santa](SANTA.md)
and the [live application preview](https://petsgi.org/applications/santa/).


## Christmas Guestbook

BASIC 7 WINDOW isolates the eight-row mailbox from the preview. In 40
columns the selected greeting appears below the list. In 80 columns the
right window holds the postcard. Moving the cursor repaints the old and
new highlights and the preview. Crossing a page boundary redraws the
mailbox. F searches the cached nicknames. A opens the signing form and
Return opens the full card. The optional 1764 edition retains the compact
assembly list and adds an envelope at full redraw.
See the [controls](GUESTBOOK.md) and [VICE screenshots](https://petsgi.org/applications/guestbook/).
