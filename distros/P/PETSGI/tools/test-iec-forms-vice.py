#!/usr/bin/env python3
"""Test the generated BASIC on stock VICE with local disk fixtures.
A disk records the real command bytes and returns a prebuilt HTTP status.
This test does not emulate the network device.
Set VICE_ROM_PATH to your installed, licensed VICE ROM/data search path.
"""
import argparse
import os
from pathlib import Path
import re
import signal
import socket
import subprocess
import tempfile
import time

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--output", type=Path, help="write emulator logs and evidence here")
parser.add_argument("--probes", action="store_true", help="test 257 and 16384 byte diagnostic programs, too")
parser.add_argument("--target", choices=("c64","c128"), help="test only this machine")
parser.add_argument("--unit", type=int, choices=(8,10), default=8, help="IEC unit under test (10 leaves 8 for a separate disk)")
parser.add_argument("--errors", action="store_true", help="exercise rejected and uncertain writes")
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
rom = os.environ["VICE_ROM_PATH"]
base = args.output or Path(tempfile.mkdtemp(prefix="petsgi-vice-"))
base = base.resolve()
base.mkdir(parents=True, exist_ok=True)
subprocess.run(["perl", "-Ilib", "tools/make-iec-vice-fixture.pl", str(base)], cwd=root, check=True)

def call(sock, line):
    sock.sendall((line + "\n").encode())
    result = b""
    while True:
        try:
            chunk = sock.recv(65536)
            if not chunk:
                break
            result += chunk
        except TimeoutError:
            break
    return result.decode(errors="replace")

def connect(port):
    s = socket.create_connection(("127.0.0.1", port), 3)
    s.settimeout(.2)
    return s

def screen(sock, mode):
    call(sock, "bank " + ("vdc" if mode == 80 else "cpu"))
    raw = call(sock, "m 0000 07cf" if mode == 80 else "m 0400 07e7")
    values = []
    for line in raw.splitlines():
        m = re.search(r">C:[0-9a-fA-F]{4} +((?:[0-9a-fA-F]{2} +){1,16})", line)
        if m:
            values.extend(int(x, 16) & 127 for x in m.group(1).split())
    return "\n".join("".join(chr(v+64) if 1 <= v <= 26 else chr(v) if 32 <= v <= 126 else "?"
                    for v in values[i:i+mode]).rstrip() for i in range(0,len(values),mode))

forms = {
    "MENU": (("a","TEST\\nHELLO\\nWORLD\\n","y"), rb"SIGN,1,[A-F0-9]{24},TEST,HELLO,WORLD"),
    "ADD": (("VIXEN\\nTRAIN\\nBOOK\\n","y"), rb"SAVE,0,0,1,[A-F0-9]{24},VIXEN,TRAIN,BOOK"),
    "EDIT": (("\\n\\n\\n","y"), rb"SAVE,1,1,1,[A-F0-9]{24},ANNA,DOLL HOUSE,SKATES"),
    "CHECK": (("y",), rb"CHECK,2,1,1,[A-F0-9]{24}"),
}

def test(target, mode, program, status=b"200\r"):
    with socket.socket() as listener:
        listener.bind(("127.0.0.1",0))
        port = listener.getsockname()[1]
    d = base / target
    label = f"{target}-{mode}-{program}-u{args.unit}"
    if status != b"200\r":
        label += "-" + status.hex()
    (d/"REPLY").write_bytes(status)
    ext = "d64" if target == "c64" else "d71"
    image = base / f"{label}.{ext}"
    subprocess.run(["c1541", "-format", "FIXTURE,01", ext, str(image), "-write", str(d/program), program if args.unit==8 else program.lower(),
                    "-write", str(d/"FORM"), "form", "-write", str(d/"RECEIPT"), "receipt",
                    "-write", str(d/"REPLY"), "reply"],check=True)
    command = ["xvfb-run","-a","x64sc" if target=="c64" else "x128","-default"]
    if target == "c128":
        command += [f"-{mode}col"]
    dtype="1541" if target=="c64" else "1571"
    unit=args.unit
    command += ["-directory",rom,"-warp","+sound",f"-drive{unit}type",dtype,
                f"-drive{unit}truedrive",f"-{unit}",str(image),
                "-remotemonitor","-remotemonitoraddress",f"ip4://127.0.0.1:{port}"]
    if unit==8:
        command += ["-autostart",f"{image}:{program}"]
    else:
        local=base / f"{label}-local.{ext}"
        subprocess.run(["c1541","-format","LOCAL,08",ext,str(local)],check=True)
        local_bytes=local.read_bytes()
        command += ["-drive8type",dtype,"-drive8truedrive","-8",str(local)]
    log = base / f"{label}.log"
    with log.open("w") as fd:
        proc = subprocess.Popen(command,stdout=fd,stderr=subprocess.STDOUT,start_new_session=True)
        try:
            if unit==8:
                for _ in range(175):
                    if "AUTOSTART: Done." in log.read_text(errors="replace"):
                        break
                    if proc.poll() is not None:
                        raise RuntimeError(f"VICE exited: {log}")
                    time.sleep(.2)
                else:
                    raise TimeoutError(f"Autostart: {log}")
            else:
                # Real BASIC LOAD from device 10, not an emulator autostart on 8.
                time.sleep(3)
                with connect(port) as sock:
                    call(sock, f'keybuf load"{program.lower()}",10\\n')
                    sock.sendall(b"g\n")
                time.sleep(5)
                with connect(port) as sock:
                    call(sock,"keybuf run\\n")
                    sock.sendall(b"g\n")
            time.sleep(2)
            if program in forms:
                # Actual form editor and full-mode commands. The disk supplies the reply.
                for key in forms[program][0]:
                    with connect(port) as sock:
                        call(sock,"keybuf "+key)
                        sock.sendall(b"g\n")
                    time.sleep(2)
                expected = ("SAVE REJECTED" if status.startswith(b"409") else
                            "LOCAL FIXTURE RECEIPT" if status in (b"200",b"200\r") else "SAVE OUTCOME UNKNOWN")
            else:
                expected = f"PASS {program[1:]} BYTES"
            for attempt in range(35):
                with connect(port) as sock:
                    text = screen(sock,mode)
                    if "ERROR IN" in text or "PETSGI ERROR" in text:
                        raise AssertionError(f"{label}: {text}")
                    if expected in text:
                        (base/f"{label}.txt").write_text(text+"\n")
                        sock.sendall(b"quit\n")
                        break
                    sock.sendall(b"g\n")
                time.sleep(1)
            else:
                raise AssertionError(f"{label}: {text}")
            proc.wait(timeout=8)
            if program in forms:
                output=base/f"{label}.seq"
                subprocess.run(["c1541",str(image),"-read","write",str(output)],check=True)
                assert re.fullmatch(rb"M POST\rH CONTENT-TYPE: APPLICATION/OCTET-STREAM\rB "
                                    + forms[program][1] + rb"\rS\rSTATUS\r",
                                    output.read_bytes()),output.read_bytes()
            if unit==10:
                assert local.read_bytes()==local_bytes, "local unit 8 was modified"
            print("PASS:",label,flush=True)
        finally:
            if proc.poll() is None:
                os.killpg(proc.pid, signal.SIGTERM)
for target,mode in (("c64",40),("c128",40),("c128",80)):
    if args.target and args.target != target: continue
    test(target,mode,"MENU")
    if target == "c64" or args.unit==10:  # Native C128 Santa is covered by test-c128-native-vice.py.
        for program in ("ADD", "EDIT", "CHECK"):
            test(target, mode, program)
    if args.errors:
        for status in (b"409\r", b"500\r", b"2\r", b"200", b"2000\r"):
            test(target,mode,"MENU",status)
    if args.probes:
        for program in ("S257","S16384"):
            test(target,mode,program)
print("Evidence:",base)
