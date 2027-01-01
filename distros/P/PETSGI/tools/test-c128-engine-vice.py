#!/usr/bin/env python3
"""Exercise the packaged 8502 cache engine on stock VICE with a private REU.

VICE_ROM_PATH=/path/to/vice/data python3 tools/test-c128-engine-vice.py NEW_DIR
Never load this test PRG on hardware. It writes synthetic data without a prompt.
"""
import json
import os
from pathlib import Path
import re
import signal
import socket
import struct
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[1]
SESSION = b"ABCDEF123456"
GEN = b"0123456789ABCDEF"
ORIGIN = b"FEDCBA9876543210"
RESULTS = 0x2800


def page(number, total=7, published=True):
    """Independent PS07 reference slot. Twelve rows force use of the last row."""
    rows = b"".join(b"TEST".ljust(182) + b"%09d " % n for n in range(1, 13))
    header = struct.pack("<4sHHBB", b"PS07" if published else b"\0S07",
                         number, total, 12, 12) + SESSION + GEN + ORIGIN
    a = b = 0
    for byte in rows:
        a = (a + byte) & 65535
        b = (b + a) & 65535
    header += struct.pack("<HHH", sum(header) & 65535, a, b)
    return (header.ljust(192, b"\0") + rows).ljust(2560, b"\0")


def image_bytes():
    # Include guards in the gap after the handoff, before the lease and in
    # banks 1–3. The final byte of the sixth slot must change from FF to 00.
    image = bytearray(bytes(range(256)) * 1024)
    image[0xc400:0xce00] = page(1)
    image[0xce00:0xd800] = bytes(2560)              # missing
    image[0xd800:0xe200] = page(3, published=False) # unpublished but checksum OK
    image[0xe200:0xec00] = page(4)
    image[0xe200 + 192 * 12] ^= 1                  # last row still printable
    image[0xec00:0xf600] = page(5, total=4)         # impossible page number
    image[0xf600:0x10000] = page(6)
    image[0xf600 + 54] ^= 1                        # header checksum
    image[0xffff] = 255
    return image


def test_program(width):
    # Load symbols and code in a single Perl process. The test must use the
    # engine embedded in distribution PRGs, even on hosts without 64tass.
    info = subprocess.check_output(
        ["perl", "-Ilib", "-MJSON::PP", "-MPETSGI::Target::C128Engine", "-e",
         r'print encode_json([\%PETSGI::Target::C128Engine::addr,'
         'unpack("H*", PETSGI::Target::C128Engine::bytes())])'], cwd=ROOT)
    addr, hexcode = json.loads(info)
    engine = bytearray.fromhex(hexcode)
    for name, value in {"width": bytes([width]), "capacity": b"\x0c",
                        "origin": ORIGIN, "gen": GEN, "session": SESSION,
                        "tag": SESSION, "incoming": SESSION, "target": b"T"}.items():
        start = addr[name] - addr["start"]
        engine[start:start + len(value)] = value

    # Each GOSUB snapshots OK, ENABLED and the three uint16 counters in
    # low RAM. Inspect all observations only after the complete sequence.
    lines = [f"CLR:SLOW:BANK 15:P={RESULTS}:K=PEEK(53296)"]
    checks = []

    def check(description, commands, ok, enabled=1, hits=0, misses=0, repls=0):
        checks.append((description, (ok, enabled, hits, misses, repls)))
        lines.append(commands.format(**addr) + ":GOSUB 9000")

    check("no claim", "SYS {resume}", 0, 0)
    check("claim", "SYS {claim}", 1)
    check("claim is not a handoff", "POKE {enabled},0:SYS {resume}", 0, 0)
    check("issue handoff", "SYS {claim}:SYS {prep}:POKE {transfer}+60,84:SYS {handoff}", 1)
    check("wrong target", "POKE {enabled},0:POKE {target},85:SYS {resume}", 0, 0)
    check("wrong tag", "POKE {target},84:POKE {incoming},66:SYS {resume}", 0, 0)
    check("wrong origin", "POKE {incoming},65:POKE {origin},65:SYS {resume}", 0, 0)
    check("consume", "POKE {origin},70:SYS {resume}", 1)
    check("replayed handoff", "POKE {enabled},0:SYS {resume}", 0, 0)
    check("fresh claim", "SYS {claim}", 1)

    hits = misses = replacements = 0

    def read(description, number, expect, before=""):
        nonlocal hits, misses
        hits += int(expect)
        misses += int(not expect)
        check(description, before + "POKE {backpg}," + str(number) + ":SYS {step},66",
              int(expect), 1, hits, misses, replacements)

    read("known valid slot", 1, True)
    read("generation mismatch", 1, False, "POKE {gen},49:")
    read("session mismatch", 1, False, "POKE {gen},48:POKE {session},66:")
    read("zero page", 0, False, "POKE {session},65:")
    read("missing", 2, False)
    read("uncommitted", 3, False)
    read("corrupt payload", 4, False)
    read("page beyond total", 5, False, "POKE {total},0:")
    read("corrupt header", 6, False)
    read("valid after misses", 1, True)
    # Invalid row during publication must not produce a committed header.
    check("reject malformed row", "POKE {req},2:POKE {stage}+192,0:SYS {storepage}",
          0, 1, hits, misses)
    lines.append("POKE {stage}+192,84".format(**addr))
    check("store last slot", "POKE {req},6:SYS {storepage}", 1, 1, hits, misses)
    read("last slot", 6, True)
    replacements += 1
    check("seven replaces one", "POKE {req},7:SYS {storepage}", 1, 1, hits, misses, replacements)
    read("evicted page", 1, False)
    read("replacement page", 7, True)
    check("same page is not a replacement", "SYS {storepage}", 1, 1, hits, misses, replacements)
    read("last slot survives collision", 6, True)

    # R requests a new session even when the server generation is unchanged.
    check("refresh handoff", "SYS {prep}:POKE {transfer}+60,84:POKE {flag},1:SYS {handoff}",
          1, 1, hits, misses, replacements)
    check("resume refresh", "POKE {enabled},0:POKE {session},66:SYS {resume}",
          1, 1, hits, misses, replacements)
    read("refresh retires old slot", 7, False)

    if len(checks) * 8 >= 254 or addr["repls"] != addr["ok"] + 6:
        raise ValueError("review observation layout")
    listing = "".join(f"{n} {s}\n" for n, s in enumerate(lines, 1))
    listing += (f"8000 POKE {RESULTS + 255},173:GOTO 8000\n"
                f"9000 IF PEEK(53296)<>K THEN POKE {RESULTS + 254},1\n"
                f"9010 FOR J=0 TO 7:POKE P,PEEK({addr['ok']}+J):P=P+1:NEXT:RETURN\n")
    basic = subprocess.check_output(
        ["perl", "-Ilib", "-MPETSGI::BASIC::Program", "-e",
         'my $p=PETSGI::BASIC::Program->new(dialect=>"basic7");'
         '$p->lines(do {local $/;<STDIN>});binmode STDOUT;print $p->prg;'],
        input=listing.encode("ascii"), cwd=ROOT)
    start = struct.unpack_from("<H", basic)[0]
    if start + len(basic) - 2 > RESULTS or RESULTS + 256 > addr["start"]:
        raise ValueError("test driver overlaps observations or engine")
    return basic.ljust(2 + addr["start"] - start, b"\0") + engine, checks, listing


def observations(port):
    with socket.create_connection(("127.0.0.1", port), timeout=3) as conn:
        conn.sendall(f"m {RESULTS:04x} {RESULTS + 255:04x}\n".encode("ascii"))
        conn.settimeout(.2)
        data = bytearray()
        while True:
            try:
                chunk = conn.recv(16384)
            except socket.timeout:
                break
            if not chunk:
                break
            data.extend(chunk)
        conn.sendall(b"g\n")
    return bytes.fromhex(" ".join(re.findall(
        r">C:[0-9a-fA-F]{4} +((?:[0-9a-fA-F]{2} +){1,16})", data.decode(errors="replace"))))


def run(base, width):
    program, checks, listing = test_program(width)
    prefix = base / f"engine-{width}"
    prefix.with_suffix(".bas").write_text(listing)
    prg = prefix.with_suffix(".prg")
    prg.write_bytes(program)
    disk = prefix.with_suffix(".d71")
    subprocess.run(["c1541", "-format", "TEST,01", "d71", str(disk), "-write",
                    str(prg), "ENGINE"], check=True, stdout=subprocess.DEVNULL)
    image = prefix.with_suffix(".reu")
    expected = image_bytes()
    image.write_bytes(expected)
    with socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        port = listener.getsockname()[1]
    cmd = ["xvfb-run", "-a", "x128", "-default", f"-{width}col",
           "-directory", os.environ["VICE_ROM_PATH"], "-warp", "+sound",
           "-drive8type", "1571", "-drive8truedrive", "-8", str(disk),
           "-autostart", f"{disk}:ENGINE", "-remotemonitor",
           "-remotemonitoraddress", f"ip4://127.0.0.1:{port}",
           "-reu", "-reusize", "256", "-reuimage", str(image), "-reuimagerw"]
    log = prefix.with_suffix(".log")
    with log.open("w") as fd:
        proc = subprocess.Popen(cmd, stdout=fd, stderr=subprocess.STDOUT, start_new_session=True)
        try:
            for _ in range(300):
                if proc.poll() is not None:
                    raise RuntimeError(log)
                if "AUTOSTART: Done." in log.read_text(errors="replace"):
                    break
                time.sleep(.2)
            else:
                raise TimeoutError(log)
            for _ in range(50):
                time.sleep(.2)
                result = observations(port)
                if len(result) == 256 and result[-1] == 173:
                    break
            else:
                raise TimeoutError(f"driver did not finish: {log}, {result.hex()}")
            with socket.create_connection(("127.0.0.1", port), timeout=3) as conn:
                conn.sendall(b"quit\n")
            proc.wait(timeout=10)
        finally:
            if proc.poll() is None:
                os.killpg(proc.pid, signal.SIGTERM)

    with prefix.with_suffix(".txt").open("w") as out:
        print("ok enabled hits misses replacements", file=out)
        for index, (case, want) in enumerate(checks):
            actual = struct.unpack_from("<BBHHH", result, 8 * index)
            print(*actual, case, file=out)
            if actual != want:
                raise AssertionError(f"{width} {case}: {actual} expected {want}")
    if result[-2]:
        raise AssertionError(f"{width} CPU speed register $D030 changed")
    # Compare the entire image including the consumed handoff, gap, corrupt
    # slots, slot padding, final byte and the next bank's first byte.
    actual = image.read_bytes()
    expected[0xc400:0xce00] = page(7)
    expected[0xf600:0x10000] = page(6)
    inactive = (b"PX07" + ORIGIN + GEN + b"B" + SESSION[1:] + SESSION).ljust(190, b"\0")
    expected[0xc000:0xc0c0] = inactive + struct.pack("<H", sum(inactive) & 65535)
    if actual != expected:
        raise AssertionError(f"{width} image differs at " + str(next(
            (hex(i) for i, (a, b) in enumerate(zip(actual, expected)) if a != b), "EOF")))
    print(f"PASS {width} columns: {len(checks)} engine cases, speed restored and entire REU verified")


if __name__ == "__main__":
    output = Path(sys.argv[1]).resolve()
    output.mkdir(parents=True, exist_ok=False)
    for columns in (40, 80):
        run(output, columns)
