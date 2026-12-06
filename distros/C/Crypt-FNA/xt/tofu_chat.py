"""Exercise both distribution examples over TCP with separate POSIX identities.
Run from any directory with python3 xt/tofu_chat.py on the target VM.
"""
import contextlib
import fcntl
import hashlib
import os
from pathlib import Path
import pty
import re
import select
import shutil
import subprocess
import tempfile
import termios
import time

ROOT = Path(__file__).resolve().parents[1]
HOST = "127.0.0.2"
NUMBER = rb"-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?"
PROMPT = b"[yes/NO] "


def run(*args, **kwargs):
    return subprocess.run(args, check=True, capture_output=True, **kwargs).stdout


def install_peer(home, role):
    home.mkdir()
    shutil.copytree(ROOT / "lib", home / "lib")
    shutil.copy2(ROOT / "examples" / (role + ".pl"), home)
    keys = home / "chiavi"
    keys.mkdir(mode=0o700)
    private = keys / (role + ".pem")
    run("openssl", "genpkey", "-algorithm", "ML-DSA-65", "-out", private)
    assert list(keys.iterdir()) == [private]
    return private


def fingerprint(private):
    der = run("openssl", "pkey", "-in", private, "-pubout", "-outform", "DER")
    return ("SHA256:" + hashlib.sha256(der).hexdigest()).encode()


def controlling_terminal():
    os.setsid()
    fcntl.ioctl(0, termios.TIOCSCTTY, 0)


class Peer:
    def __init__(self, home, role, args, tty):
        self.master = None
        self.buffer = {}
        profile = "fixed" if {"--fixed-directions", "--direzioni-fisse"}.intersection(args) else "path"
        for flag in ("--record-profile", "--profilo"):
            if flag in args:
                profile = args[args.index(flag) + 1]
        self.path_profile = profile == "path"
        slave = None
        if tty:
            self.master, slave = pty.openpty()
            attrs = termios.tcgetattr(slave)
            attrs[3] &= ~termios.ECHO
            termios.tcsetattr(slave, termios.TCSANOW, attrs)
        try:
            self.p = subprocess.Popen(
                ["perl", role + ".pl", *args], cwd=home, env={**os.environ, "HOME": str(home)},
                stdin=slave if tty else subprocess.PIPE,
                stdout=subprocess.PIPE, stderr=subprocess.PIPE, bufsize=0,
                preexec_fn=controlling_terminal if tty else None, start_new_session=not tty)
        finally:
            if slave is not None:
                os.close(slave)

    def read_to(self, fd, marker, timeout=15):
        limit = time.monotonic() + timeout
        data = self.buffer.pop(fd, b"")
        while marker not in data:
            ready, _, _ = select.select([fd], [], [], max(0, limit - time.monotonic()))
            if not ready:
                raise TimeoutError((marker, data))
            block = os.read(fd, 8192)
            if not block:
                raise EOFError((marker, data))
            data += block
        prefix, _, self.buffer[fd] = data.partition(marker)
        return prefix + marker

    def send(self, line):
        fd = self.master if self.master is not None else self.p.stdin.fileno()
        os.write(fd, line + b"\n")

    def trust(self, expected, answer):
        assert expected in self.read_to(self.master, PROMPT)
        self.send(answer)

    def receive(self, sender, message):
        fd = self.p.stdout.fileno()
        line = self.read_to(fd, b"\n")
        prefix = b"FNA ciphertext from " + sender + b"> "
        assert line.startswith(prefix), line
        values = line[len(prefix):-1].split(b" ")
        base = 16 + 5 + len(message)
        if self.path_profile:
            assert len(values) % 2 == 0 and 16 <= len(values) // 2 - base - 4 <= 64
        else:
            assert len(values) == 2 * base
        assert all(re.fullmatch(NUMBER, value) for value in values)
        assert self.read_to(fd, b"\n") == sender + b"> " + message + b"\n"
        return values

    def finished(self, success):
        code = self.p.wait(timeout=12)
        assert (code == 0) == success, (success, code, self.p.stderr.read())
        return self.buffer.pop(self.p.stderr.fileno(), b"") + self.p.stderr.read()

    def close(self):
        if self.p.poll() is None:
            self.p.kill()
        self.p.wait(timeout=5)
        if self.master is not None:
            os.close(self.master)
        for stream in (self.p.stdin, self.p.stdout, self.p.stderr):
            if stream is not None:
                stream.close()


@contextlib.contextmanager
def connection(alice, bob, *, port=0, tty=False, alice_opts=(), bob_opts=()):
    with contextlib.ExitStack() as stack:
        a = Peer(alice, "alice", ["--ascolta", HOST, "--porta", str(port), *alice_opts], tty)
        stack.callback(a.close)
        listening = a.read_to(a.p.stderr.fileno(), b"Waiting for Bob.")
        port = int(re.search(rb"port (\d+)", listening)[1])
        b = Peer(bob, "bob", ["--host", HOST, "--porta", str(port), "--direzioni", "21", *bob_opts], tty)
        stack.callback(b.close)
        yield a, b, port


def chat(a, b):
    for peer in (a, b):
        assert b"21 directions" in peer.read_to(peer.p.stderr.fileno(), b"Type a line")
    a.send(b"ciao")
    first = b.receive(b"Alice", b"ciao")
    a.send(b"ciao")
    second = b.receive(b"Alice", b"ciao")
    assert second != first
    if b.path_profile:
        assert len(second) != len(first)
    text = "Caffè per due?".encode()
    b.send(text)
    a.send(b"in volo")
    b.send(b"secondo")
    a.receive(b"Bob", text)
    b.receive(b"Alice", b"in volo")
    a.receive(b"Bob", b"secondo")
    a.send(b"/fine")
    assert b"Chat closed." in b.finished(True)
    assert b"Chat closed." in a.finished(True)


def pins(home):
    return {p.name: p.read_bytes() for p in (home / ".fna-known-peers").glob("*.pin")}


def main():
    print(run("openssl", "version").decode().strip())
    with tempfile.TemporaryDirectory() as tmp:
        alice, bob = (Path(tmp) / role for role in ("alice", "bob"))
        ka = install_peer(alice, "alice")
        kb = install_peer(bob, "bob")
        fa, fb = fingerprint(ka), fingerprint(kb)
        with connection(alice, bob) as (a, b, _):
            assert b"requires a terminal" in a.finished(False)
            b.finished(False)
        assert not pins(alice) and not pins(bob)
        print("OK: unknown contact without a controlling terminal refused")
        with connection(alice, bob, tty=True) as (a, b, _):
            a.trust(fb, b"si")
            b.trust(fa, b"no")
            b.finished(False)
            a.finished(False)
        assert not pins(alice) and not pins(bob)
        print("OK: explicit refusal leaves both pin stores empty")
        with connection(alice, bob, tty=True) as (a, b, port):
            a.trust(fb, b"si")
            b.trust(fa, b"si")
            chat(a, b)
        original = (pins(alice), pins(bob))
        assert len(original[0]) == len(original[1]) == 1
        assert fb in next(iter(original[0].values())) and fa in next(iter(original[1].values()))
        print("OK: first contact, two explicit approvals, duplex, coordinates and /fine")
        with connection(alice, bob, port=port) as (a, b, _):
            chat(a, b)
        assert (pins(alice), pins(bob)) == original
        print("OK: same contacts reconnect without a terminal or another prompt")
        replacement = Path(tmp) / "replacement.pem"
        run("openssl", "genpkey", "-algorithm", "ML-DSA-65", "-out", replacement)
        for changed in ("alice", "bob"):
            args = {changed + "_opts": ("--privata", str(replacement))}
            with connection(alice, bob, port=port, **args) as (a, b, _):
                rejecting = b if changed == "alice" else a
                other = a if changed == "alice" else b
                assert b"TOFU key changed" in rejecting.finished(False)
                other.finished(False)
            assert (pins(alice), pins(bob)) == original
            print("OK: replaced " + changed + " identity rejected; pins preserved")
        # Existing verified v2 public PEMs at the original default locations.
        pa = bob / "chiavi/alice.pub.pem"
        pb = alice / "chiavi/bob.pub.pem"
        run("openssl", "pkey", "-in", ka, "-pubout", "-out", pa)
        run("openssl", "pkey", "-in", kb, "-pubout", "-out", pb)
        with connection(alice, bob, tty=True, alice_opts=("--contatto", "bob-vm"), bob_opts=("--contatto", "alice-vm")) as (a, b, _):
            a.trust(fb, b"si")
            b.trust(fa, b"si")
            chat(a, b)
        assert len(pins(alice)) == len(pins(bob)) == 2
        print("OK: locally selected aliases and existing trusted PEMs")
        with connection(alice, bob, alice_opts=("--pubblica-peer", str(pb)), bob_opts=("--pubblica-peer", str(pa))) as (a, b, _):
            chat(a, b)
        print("OK: per-message directions with verified public PEMs")
        with connection(alice, bob, port=port, alice_opts=("--fixed-directions",), bob_opts=("--direzioni-fisse",)) as (a, b, _):
            chat(a, b)
        print("OK: explicit fixed-direction TOFU conversation")


if __name__ == "__main__":
    main()
