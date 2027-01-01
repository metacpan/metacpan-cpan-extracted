# Meatloaf application test bench

Powered by Perl PETSGI. The [live portal](https://petsgi.org/) lists the
machine/interface pair first, then the application. PETdisk MAX and X16
serialcard remain independent and supported by their existing tests.

## Registered Meatloaf shortcodes

| Application | C64 or GO64 | Native C128 | Commander X16 |
|---|---|---|---|
| Hello World | ML:C64HELLO | ML:C128HELLO | ML:X16HELLO |
| Conference | ML:C64CONF | ML:C128CONF | ML:X16PETSGI |
| Server status | ML:C64STATUS | ML:C128STATUS | ML:X16STATUS |
| IEC diagnostics | ML:C64PETSGIDIAG | ML:C128PETSGIDIAG | ML:X16PETSGIDIAG |
| Santa’s Good List | ML:C64SANTA | ML:C128SANTA | ML:X16SANTA |
| Christmas Guestbook | ML:C64GUESTBOOK | ML:C128GUESTBOOK | ML:X16GUESTBOOK |

For example, enter the following on a native C128 with Meatloaf at unit 8.

    LOAD"ML:C128GUESTBOOK",8
    RUN

Use your actual IEC unit. After GO64, use the C64 column. The ordinary
C128 apps need no REU. These shortcuts point to petsgi.org. For your own
server, use its direct URLs.

On December 29, 2026 all 18 codes appeared in the
[public directory](https://meatloaf.cc/sc/s/shortcodes.php).
The public resolver (for example, [C128SANTA](https://api.meatloaf.cc/?C128SANTA))
redirected to the expected PRGs. We checked load addresses, linked BASIC
lines and ranged downloads. These are HTTP checks. They do not establish
physical IEC compatibility. Use the [shortcode dashboard](https://meatloaf.cc/sc/)
to manage your own codes.

## Commander X16

At BASIC READY, with native Meatloaf on device 10 in X16 For All Time:

    LOAD"ML:X16HELLO",10
    RUN
    LOAD"ML:X16PETSGI",10
    RUN
    LOAD"ML:X16SANTA",10
    RUN
    LOAD"ML:X16GUESTBOOK",10
    RUN
    LOAD"ML:X16STATUS",10
    RUN
    LOAD"ML:X16PETSGIDIAG",10
    RUN

Return to READY before loading the next application. The first shortcode
points to conference.cgi/HELLO.PRG. X16PETSGI points to conference.cgi:
that root now returns the executable PCCDEMO.PRG, not a directory PRG
(which had caused SYNTAX ERROR IN 0). The prior directory is available
at conference.cgi/DISK/; named resources remain available at both
conference.cgi/HELLO.PRG and conference.cgi/DISK/HELLO.PRG. For the old
launcher "Conference disk" mount/list preset, set the explicit /DISK/
URL manually. The same bare HTTP GET cannot mean both executable and
directory; the former is chosen for the existing shortcode.

## Target profiles

Every new platform gets hello.cgi, conference.cgi, status.cgi and
diagnostics.cgi under cgi-bin/PLATFORM/meatloaf/. The X16 receives the
same lab hello, status and diagnostics (the existing conference app is
retained). Programs use the common BASIC 2 token subset and correct
linked PRG addresses, not a simulated serialcard loader. Initial
profiles are intentionally narrow:

| Target | BASIC | Columns | Start address | Device example |
| --- | --- | ---: | --- | ---: |
| vic20 (unexpanded) | 2 | 22 | $1001 | 8 |
| c64 | 2 | 40 | $0801 | 8 |
| c64u (C64 BASIC mode) | 2 | 40 | $0801 | 8 |
| c128 (native 40-column mode) | 7 | 40 | $1C01 | 8 |
| x16 R49 | common subset | 80 | $0801 | 10 |

Expanded VIC-20 configurations, C128 80-column layout, C128 GO64,
official ESP32 firmware and physical machine interoperability must be
tested separately. The new platform CGI tests verify HTTP and generated
bytes. See the platform guides for direct LOAD commands.

## Applications and architecture

- Hello: executable request/response.
- Conference: local interactive GET-key menu, no server mutation.
- Status: freshly generated UTC time, target and interface; reload to
  demonstrate a new GET, without a polling loop.
- Diagnostics: GET a fixed marker from PROBE.SEQ. POST or PUT only
  PETSGI-OK with optional CR to that path; valid requests receive 200,
  invalid requests 400, oversized (>64 bytes) 413. Append/update and
  writes to the program are refused. No state is stored, no database
  or public user filesystem exists, and submitted values are not
  reflected. The portal includes both native sequential I/O and curl
  instructions. The bounded HTTP echo CGI remains useful for private
  binary testing.

Thin CGI scripts call App::IECLab; Target::IEC provides the narrow
profiles and reuses existing C64 and X16 targets. Context::basic_program
uses the target's load address. Application::view and ::action register
the app; the binding controls wire representation. The opt-in
entrypoint selects an explicit named root program without affecting
legacy virtual disks. directory_prefix explicitly mounts a read-only
directory where needed; max_body rejects oversized writes before the application sees them;
only small rejected bodies are drained for CGI response delivery. There are no new DSL keywords. A genuinely useful new abstraction
should demonstrate reuse across multiple working applications first.

## Next experiments (not enabled here)

- A server-owned, read-only bulletin/status feed or bounded poll
  demonstrates repeated GET and intentional POST without a public disk.
- A small chat experiment, only Monday through Saturday 09:00 inclusive
  to 23:00 exclusive America/Chicago (DST-aware); closed all Sunday.
  Server enforces the gate on every read/interactive write as applicable
  and gives a clear closed screen with hours and next opening. No
  persistent BBS, arbitrary file uploads, accounts, or public chat
  service until retention, abuse controls and operating policy are
  explicitly agreed. Test with an injected clock, never by changing
  the host clock.
- IEC SRQ (not BASIC SQR): first prove polling, then test the optional
  X16 network device on unit 16 with SRQ enabled in X16 For All Time.
  The signal can hint that new data is available; it does not carry the
  data itself or replace GET/POST. Keep normal polling as the fallback.
  Do not add an interrupt DSL keyword or turn SRQ on by default before
  demonstrating a real client use and verifying coexistence.

Keep server operations bounded, transparent and easy to maintain in
plain Perl. Preserve the existing DBI/SQLite optional test behavior.

## Test checkpoint, December 20, 2026

The real public shortcode X16PETSGI loaded and RUN displayed the
conference menu in native R49 guest BASIC at 2 and 8 MHz. X16HELLO,
status, diagnostics and the sequential OPEN/INPUT#/PRINT#/CLOSE probe
also passed at both rates. The server observed native device GET and
POST with HTTP 200; the read returned PETSGI-OK and the drive status
was 0 OK. Source overlay commit 26dcefb was rebuilt on Linux with the
R49 ROM, using a diagnostic build with warnings not promoted to errors
because the host compiler reported a duplicate _DEFAULT_SOURCE define.
This was not an independent Windows launcher UI or physical firmware test.
All 20 lab/conference native CGI URLs passed HTTP GET/HEAD, load-address,
length and browser-information checks on the live server. Each of the
five non-persistent probes accepted correct marker POST/PUT and rejected
invalid/oversized payloads. Existing Santa and Guestbook were read only;
PET and serialcard connection pages remained reachable. DC VM evidence:
/root/petsgi-checkpoints/iec-meatloaf/lab-native-evidence/.

## 0.004 transfer compatibility and native application test bench

PETSGI sends correct inclusive single ranges on ordinary Meatloaf GETs.
The S3 firmware remains unmodified. Exact-size test PRGs are available at
diagnostics.cgi/S255.PRG, S256.PRG, S257.PRG, S512.PRG, S1024.PRG,
S4096.PRG, S8192.PRG, S16384.PRG for C64, C64 Ultimate, C128 and X16.
The program checks the padding and prints PASS. The VIC-20 unexpanded
memory budget precludes these larger probes. See [IEC forms](IEC-FORMS.md)
for the C64 and C128 Santa/Guestbook applications and physical test list.

## 0.005 native C128 diagnostic resources

BENCH.PRG and REU.PRG are registered under the native C128 diagnostics CGI
only. See [C128 BASIC 7 and 1764](C128-BASIC7.md) for exact commands, safety
boundaries and separate emulator/HTTP/physical acceptance.
