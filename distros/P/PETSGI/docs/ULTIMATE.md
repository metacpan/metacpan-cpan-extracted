# PETSGI 0.008 · Ultimate hardware checkpoint

This branch contains a hardware preview for the stock Commodore 64 Ultimate
and an original C64 with Ultimate-II+. The same local binary works with both
profiles. The machine profile supplies the Guestbook origin. Detection is
best effort and you can override it at the menu with U or C.

- [Get the programs](https://petsgi.org/uci/) and [hardware worksheet](https://petsgi.org/downloads/ultimate/PETSGI-0.008-Ultimate-Hardware.pdf)
- [Setup and controls](../client/ultimate/README.md)
- [Protocol, build and testing](../lib/PETSGI/Manual/Ultimate.pod)
- [UCI register and socket implementation](../client/ultimate/README-net.md)
- [Wiki](https://github.com/oodler577/p5-PETSGI/wiki/Ultimate-Command-Interface)

## Resident BASIC launcher

[Install via FTP and run the physical checks](../client/ultimate/README.md).
PETSGI-UCI.PRG uses the two additional prg.cgi drivers. See the Ultimate
POD for the memory map and restricted BASIC grammar. In VICE, each generated
page was compared with RAM starting at $0801. The launcher returned to BASIC
and restored its original top of memory. Fault tests covered broken link
pointers, unexpected SYS, wrong load addresses and MIME type, and truncated
transfers. A passive FTP upload and readback matched the original bytes on
a loopback server. Physical FTP and UCI tests remain pending.

## Data client scope

Keep the existing C64U Meatloaf pilot and IEC commands separate. The two
new sets of six CGI drivers use PETSGI::Binding::Ultimate, a shared
PETSGI::App::Ultimate and the existing Santa and Guestbook models.
No new BASIC dialect, new database or firmware is needed. Forms use the
existing transaction and input checks. No ML shortcode is used here.

For PETSGI.PRG the network carries compact text records and binary diagnostics. Keep the
executable client local. The reference transport is unauthenticated HTTP.
Do not execute a downloaded network response, including a response which
happens to start with the BASIC load address. Obtain the program from the
HTTPS download links. Use fictional names and messages only.

## Evidence on 29 December 2026

| Layer | Checked | Limit |
| --- | --- | --- |
| Perl CGI | Both machines, 12 browser and native endpoints, private SQLite, receipt lookup, invalid inputs, conflicts, duplicate nonces | No writes made to public lists |
| Stock VICE x64sc | Release programs, menu, 3-page navigation, binary probes, form cancellation, saves, two checks, edit reset, both origin labels, dropped reply, REU hit and missing-REU fallback | The monitor substitutes UCI calls in RAM after the normal missing-interface screen |
| 6502 fixture | Compiled cc65 and ca65 code, simulated FIFO registers, short writes, fragmented responses, timeouts, lengths and errors | Scripted CPU peer |
| Public GET | Both profiles, 18 checks including 257 and 4096 byte patterns and the two small HTTP comparisons | Compiled driver through a host-side socket bridge, no physical Ultimate |

The reproducible single-request CPU fixture yielded the following results.
Run `python3 client/ultimate/bench.py` with py65 and cc65 available.
These figures include the client parser and data movement. They exclude
DNS, network latency, web server work, video contention and screen drawing.

| Path | Payload bytes | CPU cycles | Equivalent CPU time at 1 MHz |
| --- | ---: | ---: | ---: |
| TCP via $03 | 116 | 84,013 | 84.01 ms |
| Hello via $06 | 116 | 39,598 | 39.60 ms |
| TCP via $03 | 257 | 91,844 | 91.84 ms |
| TCP via $03 | 4,096 | 248,299 | 248.30 ms |

At normal C64 speed with a 256 KiB emulated REU, returning to page two
took 6 ticks in the VICE fixture with no request made to the peer.
The monitor injects latency into network requests, so its timings cannot
predict hardware speedups. Compare five fresh runs at 1 MHz and each
available turbo setting on the same real connection. Use the median of
each set. The optional firmware HTTP path is a small Hello GET only.

## How to resume

Keep 0.007 and the 0.008 preview separate until the maintainer decides
how to release them. Read AGENTS.md and the Ultimate POD, compare the
current branch with the tested snapshot, and check both machines before
claiming physical support. Record the model, firmware version, PAL/NTSC,
Ethernet or Wi-Fi, CPU speed, REU setting, timing and last visible message.

1. Verify the UCI signature, active IP, diagnostics and 40-column UX with
   REU off. Test the default launch and each direct application.
2. Use the public worksheet for a single fictional Guestbook entry and
   Santa letter. Check the model label, both checks and edit reset in
   the browser. Never automatically replay a write.
3. Only with disposable REU memory, test the opt-in Conference cache.
   Compare timings. Leave $06 for last and skip if unavailable. Do not
   send HEAD or deliberately truncate a reply on hardware.
4. Rebuild from a fresh directory and run the CGI, py65 and VICE tests.
   Use a separate scratch directory for each VICE run. Set REALTIME=1
   for normal speed. The fixture must never use the deployed databases.
5. Update evidence here, the portal and the wiki. Keep physical results
   distinct from VICE, py65 and HTTP-only evidence. No CPAN action is
   performed by the client builder.
