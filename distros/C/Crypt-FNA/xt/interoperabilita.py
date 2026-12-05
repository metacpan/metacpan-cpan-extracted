"""Controparte Python del test interlingua. Le chiavi identità sono di prova."""
import hashlib
import hmac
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

    return t, key, info


def direction_hash(seed, info, count):
    angles = []
    for page in range(65536):
        stream = HKDFExpand(hashes.SHA256(), 64, info(b"angles/" + struct.pack(">H", page))).derive(seed)
        for word, in struct.iter_unpack(">H", stream):
            degree = word % 360
            if word < 65520 and degree not in angles:
                angles.append(degree)
                if len(angles) == count:
                    return hashlib.sha256(struct.pack(f">{count}H", *angles)).digest()
    raise AssertionError("insufficient angle material")


def run_pair(perl_role):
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
                   str(own_path), str(peer_path)]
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
                    offer = frame(receive(), b"FNA2B", 4531)
                    check(offer[5], 16, "direction count")
                    bob.public_key().verify(offer[1222:], prefix + b"offer\0" + offer[:1222])
                    ek = mlkem.MLKEM768PublicKey.from_public_bytes(offer[38:1222])
                    shared, capsule = ek.encapsulate()
                    body = b"FNA2A" + os.urandom(32) + capsule
                    t, key, info = schedule(prefix, offer, body, shared)
                    a_tag = mac(key(b"confirm/A"), t)
                    signature = alice.sign(DOMAIN + b"answer\0" + t + a_tag)
                    send(body + signature + a_tag)
                    check(receive(), b"FNA2F" + mac(key(b"confirm/B"), t), "Bob key confirmation")
                else:
                    dk = mlkem.MLKEM768PrivateKey.generate()
                    ob = b"FNA2B\x10" + os.urandom(32) + dk.public_key().public_bytes_raw()
                    offer = ob + bob.sign(prefix + b"offer\0" + ob)
                    send(offer)
                    reply = frame(receive(), b"FNA2A", 4466)
                    body, signature, a_tag = reply[:1125], reply[1125:-32], reply[-32:]
                    t = hashlib.sha384(prefix + b"transcript\0" + offer + body).digest()
                    alice.public_key().verify(signature, DOMAIN + b"answer\0" + t + a_tag)
                    t, key, info = schedule(prefix, offer, body, dk.decapsulate(body[37:]))
                    check(a_tag, mac(key(b"confirm/A"), t), "Alice key confirmation")
                    send(b"FNA2F" + mac(key(b"confirm/B"), t))

                check(receive(), direction_hash(key(b"FNA-direzioni-v2"), info, 16), "16 FNA directions")
                wire = receive()
                coords, proof, tag = wire[:-64], wire[-64:-32], wire[-32:]
                check(coords[:5], b"FNAM1", "record type")
                role = perl_role.encode("ascii")
                other = b"A" if role == b"B" else b"B"
                plain_input = b"plain\0" + hashlib.sha256(coords).digest() + PLAIN
                read_key, write_key = key(b"record/" + role), key(b"record/" + other)
                check(proof, mac(read_key, plain_input), "record plaintext tag")
                check(tag, mac(read_key, b"wire\0" + coords + proof), "record outer tag")
                # Reuse Perl's coordinates; the independent check concerns PQC, KDF and authentication.
                proof = mac(write_key, plain_input)
                send(coords + proof + mac(write_key, b"wire\0" + coords + proof))
                child.stdin.close()
                check(child.wait(timeout=15), 0, "Perl exit status")
            finally:
                if child.poll() is None:
                    child.kill()


if __name__ == "__main__":
    for role in ("B", "A"):
        run_pair(role)
        print(f"OK, Perl nel ruolo {role}: ML-KEM, firme ML-DSA, conferme, 16 direzioni e tag nei due versi.")
