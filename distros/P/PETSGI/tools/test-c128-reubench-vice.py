#!/usr/bin/env python3
"""Stock VICE read-only REUBENCH and REUCACHE acceptance on a private D71.

VICE_ROM_PATH=/path/to/vice/data python3 tools/test-c128-reubench-vice.py NEW_DIR
Optional further arguments select case names, for example REUBENCH-40-reu.
"""
import os
from pathlib import Path
import re
import signal
import socket
import struct
import subprocess
import sys
import time


def image_bytes():
    """Two valid slots and four invalid ones. Include binary 00/ff values."""
    image = bytearray(bytes(range(256)) * 1024)
    def header(value):
        return value + struct.pack("<H", sum(value) & 65535)
    image[0xc000:0xc0c0] = header(b"PH07" + bytes(range(186)))
    for slot in range(6):
        page = slot + 1
        if slot == 4:
            page = 3                  # maps to a different slot
        data = struct.pack("<4sHHBB", b"PS07", page, 9, 8 if slot != 3 else 10, 8)
        digits = b"ABCDEF012345" + b"0123456789abcdef" * 2
        if slot == 5:
            digits = b"?" + digits[1:]
        start = 0xc400 + slot * 2560
        image[start:start+56] = header(data + digits)
        if slot == 2:
            image[start+54] ^= 1      # wrong header checksum
    return bytes(image)


def monitor(connection, command):
    connection.sendall((command + "\n").encode("ascii"))
    response = bytearray()
    while True:
        try:
            data = connection.recv(65536)
        except socket.timeout:
            break
        if not data:
            break
        response.extend(data)
    return response.decode(errors="replace")


def screen(connection, width):
    monitor(connection, "bank vdc" if width == 80 else "bank cpu")
    response = monitor(connection, "m 0000 07cf" if width == 80 else "m 0400 07e7")
    values = []
    for line in response.splitlines():
        match = re.search(r">C:[0-9a-fA-F]{4} +((?:[0-9a-fA-F]{2} +){1,16})", line)
        if match:
            values.extend(int(x, 16) & 127 for x in match[1].split())
    text = "".join(chr(v + 64) if 1 <= v <= 26 else chr(v) if 32 <= v <= 126 else "?"
                   for v in values)
    return "\n".join(text[i:i+width].rstrip() for i in range(0, len(text), width))


def test_case(base, name, mode, setup):
    label = f"{name}-{mode}-{setup}"
    disk = base / (label + ".d71")
    subprocess.run(["c1541", "-format", "DIAGNOSTIC,01", "d71", str(disk),
                    "-write", str(base / name), name], check=True, stdout=subprocess.DEVNULL)
    with socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        port = listener.getsockname()[1]
    cmd = ["xvfb-run", "-a", "x128", "-default", f"-{mode}col",
           "-directory", os.environ["VICE_ROM_PATH"], "-warp", "+sound",
           "-drive8type", "1571", "-drive8truedrive", "-8", str(disk),
           "-autostart", f"{disk}:{name}", "-remotemonitor",
           "-remotemonitoraddress", f"ip4://127.0.0.1:{port}"]
    if setup == "absent":
        cmd += ["+reu"]
    else:
        image = base / (label + ".reu")
        original = image_bytes()
        image.write_bytes(original)
        cmd += ["-reu", "-reusize", "256", "-reuimage", str(image), "-reuimagerw"]
    log = base / (label + ".log")

    def connect():
        conn = socket.create_connection(("127.0.0.1", port), timeout=3)
        conn.settimeout(.16)
        return conn

    def expect(pattern, suffix):
        for _ in range(80):
            with connect() as conn:
                text = screen(conn, mode)
                conn.sendall(b"g\n")
            if re.search(pattern, text):
                (base / f"{label}-{suffix}.txt").write_text(text + "\n")
                return text
            if "ERROR" in text or "READY." in text:
                break
            time.sleep(.4)
        raise AssertionError(f"{label} missing {pattern}:\n{text}")

    with log.open("w") as fd:
        proc = subprocess.Popen(cmd, stdout=fd, stderr=subprocess.STDOUT, start_new_session=True)
        try:
            for _ in range(300):
                if "AUTOSTART: Done." in log.read_text(errors="replace"):
                    break
                if proc.poll() is not None:
                    raise RuntimeError(log)
                time.sleep(.2)
            else:
                raise TimeoutError(log)
            time.sleep(.3)
            expect("ANY OTHER KEY QUIT", "prompt")
            with connect() as conn:
                monitor(conn, "keybuf " + ("n" if setup == "decline" else "y"))
                conn.sendall(b"g\n")
            text = expect(r"READY\.", "result")
            assert "SYNTAX ERROR" not in text, text
            timing = ""
            if setup == "decline":
                assert "CANCELLED" in text and "TICKS" not in text, text
            elif setup == "absent":
                assert "NO REPEATABLE DMA" in text or "DMA ERROR" in text, text
                assert "TICKS" not in text, text
            elif name == "REUBENCH":
                ticks = [int(x) for x in re.findall(r"TICKS +(\d+)", text)]
                assert len(ticks) == 2 and min(ticks) > 0 and "POWERED BY PERL" in text, text
                timing = f" grouped={ticks[0]} bulk={ticks[1]} ticks per 32 passes"
            else:
                assert "HANDOFF FORMAT OK" in text and "VALID SLOT HEADERS 2 OF 6" in text, text
                assert text.count("EMPTY/INVALID") == 4, text
            with connect() as conn:
                conn.sendall(b"quit\n")
            proc.wait(timeout=10)
            if setup != "absent":
                assert image.read_bytes() == original, f"{label} changed the REU"
            print(f"PASS {label}{timing}", flush=True)
        finally:
            if proc.poll() is None:
                os.killpg(proc.pid, signal.SIGTERM)


def main():
    base = Path(sys.argv[1]).resolve()
    base.mkdir(parents=True, exist_ok=False)
    root = Path(__file__).resolve().parents[1]
    cases = [(n, m, s) for n in ("REUBENCH", "REUCACHE") for m in (40, 80)
             for s in (("reu", "absent", "decline") if n == "REUBENCH" else ("reu",))]
    names = {"-".join(map(str, case)) for case in cases}
    selected = set(sys.argv[2:]) or names
    if not selected <= names:
        raise ValueError(sorted(selected - names))
    for name in ("REUBENCH", "REUCACHE"):
        with (base / name).open("wb") as out:
            subprocess.run(["perl", "-Ilib", "-MPETSGI::App::IECLab", "-MPETSGI::Request",
                            "-e", """
my $app=PETSGI::App::IECLab->new(target=>PETSGI::Target::IEC->new(id=>'c128'),kind=>'diagnostics');
my $r=$app->call(PETSGI::Request->new(operation=>'READ',resource=>$ARGV[0]));
die $r->status unless $r->status==200;
binmode STDOUT; print $r->body;
""", name + ".PRG"], cwd=root, stdout=out, check=True)
    for case in cases:
        if "-".join(map(str, case)) in selected:
            test_case(base, *case)


if __name__ == "__main__":
    main()
