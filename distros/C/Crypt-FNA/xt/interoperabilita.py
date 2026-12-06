"""Controparte Python del test interlingua. Le chiavi identità sono di prova."""
import hashlib
import hmac
import math
import os
from pathlib import Path
import struct
import subprocess
import tempfile

from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import mldsa, mlkem
from cryptography.hazmat.primitives.kdf.hkdf import HKDF, HKDFExpand


ROOT = Path(__file__).resolve().parents[1]
DOMAIN = b"Crypt::FNA/ML-KEM-768+ML-DSA-65/HKDF-SHA256/v2\0"
PLAIN = b"round trip\x00\xff"


def check(got, expected, label):
    if got != expected:
        raise AssertionError(label)


def mac(key, data):
    return hmac.digest(key, data, "sha256")


def frame(data, kind, size):
    check((data[:5], len(data)), (kind, size), "type or frame size")
    return data


def schedule(prefix, offer, body, shared):
    t = hashlib.sha384(prefix + b"transcript\0" + offer + body).digest()
    salt = hashlib.sha256(offer[6:38] + body[5:37]).digest()

    def info(label):
        return DOMAIN + label + b"\0" + t

    def key(label):
        return HKDF(hashes.SHA256(), 32, salt, info(label)).derive(shared)

    return t, key


def directions(seed, context, count, fractional):
    angles = []
    for page in range(65536):
        info = DOMAIN + b"angles/" + struct.pack(">H", page) + b"\0" + context
        stream = HKDFExpand(hashes.SHA256(), 64, info).derive(seed)
        for word, in struct.iter_unpack(">H", stream):
            tick = word if fractional else word % 360
            if word < (36000 if fractional else 65520) and tick not in angles:
                angles.append(tick)
                if len(angles) == count:
                    return angles
    raise AssertionError("insufficient angle material")


def vertices(ticks, origin):
    """Reference recurrence. Keep only parents touched by this record."""
    pi = 3.14159
    tau = pi * 2
    rho = len(ticks)
    def trunc5(value):
        return math.trunc(value * 100000) / 100000
    def reduce_angle(value):
        q = value / tau
        return trunc5((q - math.trunc(q)) * tau)
    angles = [tick / 100 * pi / 180 for tick in ticks]
    for i in range(rho):
        angles[i] = reduce_angle(angles[0] + angles[i])
    cache = dict(enumerate(angles))
    def heading(i):
        if i not in cache:
            parent, child = divmod(i, rho)
            cache[i] = reduce_angle(heading(parent) + angles[child])
        return cache[i]
    step = math.trunc((4096 / rho**7) * 10000) / 5000
    step += 4 + int(step < 1)
    k, x, y = origin
    while True:
        parent, child = divmod(k, rho)
        theta = heading(parent) + angles[child]
        x, y = trunc5(x - step * math.cos(theta)), trunc5(y - step * math.sin(theta))
        k += 1
        yield k, x, y


def decode_path(ticks, origin, coords):
    points = list(map(float, coords[5:].splitlines()))
    check(len(points) % 2, 0, "coordinate pairs")
    walk = vertices(ticks, origin)
    decoded = bytearray()
    for x, y in zip(points[::2], points[1::2]):
        for hops in range(1, 261):
            end = next(walk)
            if hops >= 5 and end[1:] == (x, y):
                decoded.append(hops - 5)
                break
        else:
            raise ValueError("ambiguous or incompatible coordinate")
    return bytes(decoded), end


def encode_path(ticks, origin, header, octets):
    walk = vertices(ticks, origin)
    fields = []
    for byte in octets:
        for _ in range(byte + 5):
            _, x, y = next(walk)
        fields.extend((f"{x:.5f}", f"{y:.5f}"))
    return header + ("\n".join(fields) + "\n").encode("ascii")


def run_pair(perl_role, profile):
    marker = {"path": b"FNA5", "ratchet": b"FNA4", "fixed": b"FNA2"}[profile]
    bob = mldsa.MLDSA65PrivateKey.generate()
    alice = mldsa.MLDSA65PrivateKey.generate()
    prefix = DOMAIN + bob.public_key().public_bytes_raw() + alice.public_key().public_bytes_raw()
    local, peer = (bob, alice) if perl_role == "B" else (alice, bob)
    with tempfile.TemporaryDirectory() as directory:
        tmp = Path(directory)
        own_path, peer_path = tmp / "identity", tmp / "peer.pub"
        own_path.write_bytes(local.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                                                 serialization.NoEncryption()))
        peer_path.write_bytes(peer.public_key().public_bytes(serialization.Encoding.PEM,
                                                              serialization.PublicFormat.SubjectPublicKeyInfo))
        command = ["perl", "-I" + str(ROOT / "lib"), str(ROOT / "xt/peer.pl"), perl_role,
                   str(own_path), str(peer_path), profile]
        with subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as child:
            def receive():
                line = child.stdout.readline()
                if not line:
                    raise RuntimeError("premature EOF from Perl peer")
                return bytes.fromhex(line.strip())

            def send(data):
                child.stdin.write(data.hex() + "\n")
                child.stdin.flush()

            try:
                if perl_role == "B":
                    offer = frame(receive(), marker + b"B", 4531)
                    check(offer[5], 16, "direction count")
                    bob.public_key().verify(offer[1222:], prefix + b"offer\0" + offer[:1222])
                    ek = mlkem.MLKEM768PublicKey.from_public_bytes(offer[38:1222])
                    shared, capsule = ek.encapsulate()
                    body = marker + b"A" + os.urandom(32) + capsule
                    t, key = schedule(prefix, offer, body, shared)
                    a_tag = mac(key(b"confirm/A"), t)
                    signature = alice.sign(DOMAIN + b"answer\0" + t + a_tag)
                    send(body + signature + a_tag)
                    check(receive(), marker + b"F" + mac(key(b"confirm/B"), t), "Bob key confirmation")
                else:
                    dk = mlkem.MLKEM768PrivateKey.generate()
                    ob = marker + b"B\x10" + os.urandom(32) + dk.public_key().public_bytes_raw()
                    offer = ob + bob.sign(prefix + b"offer\0" + ob)
                    send(offer)
                    reply = frame(receive(), marker + b"A", 4466)
                    body, signature, a_tag = reply[:1125], reply[1125:-32], reply[-32:]
                    t = hashlib.sha384(prefix + b"transcript\0" + offer + body).digest()
                    alice.public_key().verify(signature, DOMAIN + b"answer\0" + t + a_tag)
                    t, key = schedule(prefix, offer, body, dk.decapsulate(body[37:]))
                    check(a_tag, mac(key(b"confirm/A"), t), "Alice key confirmation")
                    send(marker + b"F" + mac(key(b"confirm/B"), t))

                role = perl_role.encode("ascii")
                other = b"A" if role == b"B" else b"B"
                chain_label = b"chain/v" + marker[-1:] + b"/"
                if profile != "fixed":
                    chain = key(chain_label + role)
                origin = (0, 512.0, 512.0)
                cursor = origin
                for _ in range(1 if profile == "fixed" else 2):
                    wire = receive()
                    coords, proof, tag = wire[:-64], wire[-64:-32], wire[-32:]
                    if profile != "fixed":
                        check(coords[:4], b"FNM3" if profile == "path" else b"FNM2", "record type")
                        check(coords[4] < 8, True, "retry index")
                        read_key = mac(chain, marker + b"/auth\0")
                        seed = mac(chain, marker + b"/angles\0")
                        chain = mac(chain, marker + b"/next\0")
                        context = coords[:5]
                    else:
                        check(coords[:5], b"FNAM1", "fixed record type")
                        read_key = key(b"record/" + role)
                        seed, context = key(b"FNA-direzioni-v2"), t
                    check(tag, mac(read_key, b"wire\0" + coords + proof), "record outer tag")
                    ticks = directions(seed, context, 16, profile == "path")
                    check(receive(), hashlib.sha256(struct.pack(">16H", *ticks)).digest(), "16 FNA directions")
                    protected = PLAIN
                    if profile == "path":
                        protected, cursor = decode_path(ticks, cursor, coords)
                        size = protected[16]
                        check(16 <= size <= 64, True, "current magic length")
                        check(protected[17+size:-3], PLAIN, "binary path payload")
                        check(protected[-3:-2], b"|", "protected separator")
                        requested = int(protected[-2:])
                        check(16 <= requested <= 64, True, "requested reply length")
                    plain_input = b"plain\0" + hashlib.sha256(coords).digest() + protected
                    check(proof, mac(read_key, plain_input), "record plaintext tag")
                if profile == "path":
                    outgoing = key(chain_label + other)
                    write_key = mac(outgoing, marker + b"/auth\0")
                    seed = mac(outgoing, marker + b"/angles\0")
                    for attempt in range(8):
                        header = b"FNM3" + bytes([attempt])
                        ticks = directions(seed, header, 16, True)
                        next_width = next(n for n in range(16, 65) if n not in (requested, size))
                        protected = (os.urandom(16) + bytes([requested]) + os.urandom(requested)
                                     + PLAIN + f"|{next_width:02d}".encode("ascii"))
                        coords = encode_path(ticks, origin, header, protected)
                        try:
                            decoded, _ = decode_path(ticks, origin, coords)
                        except ValueError:
                            continue
                        if decoded == protected:
                            break
                    else:
                        raise AssertionError("no unambiguous return record")
                    proof = mac(write_key, b"plain\0" + hashlib.sha256(coords).digest() + protected)
                    send(coords + proof + mac(write_key, b"wire\0" + coords + proof))
                if profile == "fixed":
                    # Only the fixed profile shares geometry across directions.
                    write_key = key(b"record/" + other)
                    proof = mac(write_key, plain_input)
                    send(coords + proof + mac(write_key, b"wire\0" + coords + proof))
                child.stdin.close()
                check(child.wait(timeout=15), 0, "Perl exit status")
            finally:
                if child.poll() is None:
                    child.kill()


if __name__ == "__main__":
    for profile in ("path", "ratchet", "fixed"):
        for role in ("B", "A"):
            run_pair(role, profile)
            print(f"OK, {profile}, Perl nel ruolo {role}: ML-KEM, ML-DSA, conferme, direzioni e tag.")
