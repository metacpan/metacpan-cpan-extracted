# PETSGI on the Ultimate Command Interface

These notes describe PETSGI.PRG and its six direct launchers. The separate
PETSGI-UCI.PRG loader shares the TCP driver and checks a strict executable
page format. See README.md and PETSGI::Manual::Ultimate.

The C64 client opens a TCP connection to `petsgi.org` on port 80. It runs
locally. Downloads are bounded data for local screens or the diagnostic byte
pattern. There is no dependency on a PC, a mapped disk, remote-control
services, a RAM expansion, replacement ROM or custom firmware.

Enable **Command Interface** in the Ultimate configuration and connect the
machine or cartridge to your network. If a cartridge occupies the relevant
I/O addresses, retry with that cartridge emulation turned off. The client
uses only the standard UCI mapping. Keep normal KERNAL IRQs enabled.
For other software that uses a different UCI mapping, restore its settings
when finished.

## What the diagnostics establish

- The first read checks the signature at `$DF1D`, ignoring its IRQ bit.
  If the signature is absent the driver leaves the registers alone. The
  enable-interface message can also indicate an incompatible I/O mapping.
- After a successful probe, the driver clears abandoned command state,
  identifies the network target and checks each reported interface until
  it finds an IPv4 address. If the address is missing, check Ethernet or
  Wi-Fi, wait for DHCP and try reconnecting. The displayed IP is the first
  configured address. Firmware selects the route for the actual connection.
- Model text comes from optional command `$04 $28 $00`. The firmware may
  omit it. The relevant capability probes are `$03 $01` for the network
  target and `$06 $01` for the optional HTTP target.
- The TCP path tests DNS, port 80, HTTP framing and complete body delivery.
  The two test patterns contain exactly 257 or 4,096 bytes. Byte *i* equals
  *i* modulo 256, starting at zero. They exercise binary data including NUL.
- The opt-in HTTP comparison runs a single GET of the corresponding Hello
  resource. It creates a GET header, uses raw exchange `$06 $32`, then frees
  its own header. It accepts a single reply block, with a complete header
  in the status channel and at most 512 body bytes. Extra proxy headers can
  exceed the roughly 255 available status bytes even when TCP works.
  No writes go through this target. Do not use HEAD to test it.
  [Upstream report 1134](https://github.com/GideonZ/1541ultimate/issues/1134)
  describes a network hang on C64 Ultimate 1.2.1 and Ultimate-II+ 3.15a.

Use only fictional public data. This client uses unencrypted HTTP. It offers
no server authentication. Use a modern browser with HTTPS for private work.

## Implementation

`net.h` exposes `net_init()`, `net_request()`, the diagnostics and one
reusable body buffer. A successful exchange returns its HTTP status.
A transport or framing failure returns zero and clears the body length.
Use `net_len` rather than treating the bytes as a C string. The trailing
zero is an extra byte. Copy any required data before the next request.
Inputs must be caller-owned NUL-terminated ASCII strings. A null post
pointer selects GET. A POST accepts 1–160 printable ASCII bytes.

`net.c` sends a direct HTTP/1.0 origin request with a Host header, identity
encoding and connection close. It accepts a printable `/uci/` path of at
most 160 bytes. The response must have HTTP/1.0 or HTTP/1.1 status, CRLF
lines, a header no larger than 1,024 bytes, one numeric Content-Length and
at most 4,096 bytes of body. Content-Encoding and Transfer-Encoding are
unsupported. The client does not follow redirects or replay a request.
An uncertain POST needs a separate receipt lookup before any further action.

The main path uses target `$03` commands `$07` (open TCP with DNS), `$11`
(write), `$10` (read) and `$09` (close). Each write checks the acknowledged
count and sends only the remaining bytes. Each read requests 512 bytes.
A two-byte little-endian count prefixes each payload. The idle status
`02,NO DATA: 11` can carry `$FFFF`. It means poll again within the deadline.
A peer-close status of `01` invalidates the socket. Premature closure fails
the exchange. Other failures trigger cleanup and retain the original error.

`xfer.s` pushes commands through `$DF1D` and polls `$DF1C`. Indexed 6502
loops drain both `$DF1E` and `$DF1F` before acknowledging each reply. Queue
lengths are capped independently, even with a stuck availability flag.
A command can wait up to about 38 seconds for DNS and connection setup.
Abort and acknowledge waits use shorter budgets. A watchdog also handles a
stopped jiffy clock in the register loops. The socket read loop checks a
30-second budget between commands. The optional HTTP comparison, model,
and networking use no DMA, ROM patches, or REU registers.

## Offline regression test

Use cc65 with `cl65` in PATH and Python 3.9 or newer. From the checkout run

```sh
work=$(mktemp -d)
python3 -m venv "$work/venv"
"$work/venv/bin/python" -m pip install py65==1.2.0
"$work/venv/bin/python" client/ultimate/test-net.py
```

The test builds a temporary C64 PRG with `cl65 -t c64 -Oirs` and runs the
actual C and assembly transport on a simulated 6502. A scripted peer
implements the four registers. It checks command and FIFO boundaries,
timeouts, disabled UCI, missing optional targets, multiple interfaces,
short writes, idle reads, one-byte TCP fragments, 409 responses, malformed
and truncated replies, and cleanup. It makes no network requests and
writes no files to the source directory. VICE application tests and
physical acceptance cover different layers. This fixture provides no
evidence of electrical timing or compatibility with a specific board.

For the register protocol see the official
[UCI architecture](https://1541u-documentation.readthedocs.io/en/master/uci/core_uci_architecture.html),
[network target](https://1541u-documentation.readthedocs.io/en/master/uci/network_target.html)
and [HTTP target](https://1541u-documentation.readthedocs.io/en/master/uci/http_target.html).
The [socket idle report](https://github.com/GideonZ/1541ultimate/issues/847)
and [hardware observations](https://github.com/barryw/ultimate-uci-sdk/blob/main/docs/uci.md)
explain the conservative transfer size and bounded FIFO loops.
