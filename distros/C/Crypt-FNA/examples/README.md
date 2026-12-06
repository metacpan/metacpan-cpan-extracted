# Alice and Bob over TCP

Use the same 0.80 distribution on both computers. The scripts load `../lib/` from the distribution, or the installed 0.80 modules when copied elsewhere. Change into `examples/` before running the commands below. Use a different terminal on each machine. For the walkthrough in Italian, including a source installation on Ubuntu 24.04, see [Guida_FNA_0.80_TOFU.md](../Guida_FNA_0.80_TOFU.md).

## Select OpenSSL

Use the **OpenSSL 3.5.10 CLI**, or a later compatible release, with **ML-DSA-65** and **ML-KEM-768**. Run the following in each terminal if you installed the CLI under the prefix in the Italian guide:

```sh
export PATH="$HOME/.local/opt/openssl-3.5.10/bin:$PATH"
openssl version
openssl list -signature-algorithms | grep -i ML-DSA-65
openssl list -kem-algorithms | grep -i ML-KEM-768
```

## Create an identity once on each machine

On Alice's machine set `role=alice`. On Bob's machine set `role=bob`. Then run this Bash block on each machine. Its last step publishes the complete key without overwriting an existing identity. For a single-computer test, repeat the block once per role.

```bash
(
  set -eu
  case "${role:-}" in alice|bob) ;; *) echo 'Set role=alice or role=bob'; exit 1 ;; esac
  umask 077
  mkdir -p chiavi
  key="chiavi/$role.pem"
  if [ -e "$key" ] || [ -L "$key" ]; then
    echo "Existing identity: $key"
    exit 0
  fi
  temp=$(mktemp "chiavi/.fna-key.XXXXXXXX")
  trap 'rm -f -- "$temp"' EXIT
  openssl genpkey -algorithm ML-DSA-65 -out "$temp"
  ln -T -- "$temp" "$key"
)
```

The `ln -T` in this setup example is a GNU/Linux command. Each host retains its local private key. Each program exports the corresponding public key for transmission. If a local 0.72 ML-DSA-65 private key already exists, supply its path with `--private-key FILE`. An encrypted PEM can be created with `-aes-256-cbc`. To run with one, read the passphrase on an already open file descriptor of 3 or higher. For example, on Bob in Bash:

```bash
IFS= read -r -s -p 'Bob PEM passphrase: ' fna_pass
printf '\n'
perl bob.pl --host 192.168.1.20 --passphrase-fd 3 3<<<"$fna_pass"
unset fna_pass
```

## Connect and recognize the peer

From Alice's terminal, bind to Alice's LAN IP:

```sh
perl alice.pl --listen 192.168.1.20 --port 4072
```

From Bob's terminal, connect to that same IP and port:

```sh
perl bob.pl --host 192.168.1.20 --port 4072 --directions 16
```

Replace the example IP with the address actually reachable from Bob. For two terminals on the same machine run `perl alice.pl` and then `perl bob.pl --directions 16` using the default loopback address. Bob may omit `--directions` to choose the direction count randomly.

1. Both programs show their own SHA-256 fingerprint. Alice is asked to approve Bob's public key, then Bob is asked to approve Alice's. Compare the peer fingerprint to the local fingerprint shown by the owner over an authenticated channel to establish identity on first use. Accept an expected key by typing `yes`. Enter, EOF, any other answer or absence of a controlling terminal refuses an unknown key. The TOFU handshake timeout is five minutes.
2. Each peer remembers an approved identity after verifying its peer's key confirmation. A known key is checked automatically, even with redirected input. A changed key terminates the handshake with the saved and received fingerprints. The original pin is retained. First use without independent verification is vulnerable to an active intermediary.
3. Either peer can type first or send consecutive UTF-8 lines (up to 4,096 bytes each). The receiver sees a single logical line of authenticated FNA coordinates, separated by spaces, then the decrypted message. Terminals can wrap long lines visually. Type `/quit` to close both ends. Ctrl-D stops local sending while still allowing replies.

The Italian aliases are `--ascolta` (Alice's `--listen`), `--direzioni` (Bob's `--directions`), `--porta` (`--port`), `--privata` (`--private-key`), `--pubblica-peer` (`--peer-public-key`), `--contatto` (`--contact`), `--archivio` (`--trust-dir`) and `--direzioni-fisse` (`--fixed-directions`). The first-contact prompt also accepts `si`, and `/fine` also closes the chat.

## Pins and migration

`--trust-dir DIR` selects the trust directory. By default it is `~/.fna-known-peers/`, private to the local user. Each `.pin` contains the local contact ID and the SHA-256 fingerprint of the canonical DER SubjectPublicKeyInfo. The default contact on Bob is `out:[host]:port`. The demo listener expects one Bob; its default contact is `in:bob` across calls and source addresses. Use `--contact NAME` consistently from the first run to use a stable local alias, or to select a different expected caller before starting another listener.

For an intentional rotation, verify the new fingerprint out of band, stop active sessions and move the one affected pin shown in the error to a backup location before re-enrolling. Update any separately provisioned peer PEM too. A new alias or empty trust directory is a new first contact.

In TOFU mode an existing, previously verified `chiavi/bob.pub.pem` at Alice or `chiavi/alice.pub.pem` at Bob must also match. Confirm enrollment for each new contact ID even when the advertised key matches this PEM.

With 0.80 at both ends, reuse your existing identities, pins and chat commands. Each sender continues from its own last vertex with a new base in hundredths of a degree. Every message retains its 16-byte salt. A protected trailer such as `|32` asks the peer to use 32 random magic bytes before its next outgoing message. The receiver displays the application text, including any literal pipes that the sender typed. This applies with TOFU and with `--peer-public-key FILE`.

To reach a 0.75 peer, use `--record-profile ratchet` (Italian alias `--profilo ratchet`) on the 0.80 side. To reach a 0.74 peer, add `--fixed-directions` on the 0.80 side and select the same trust policy on both sides. To reach a 0.72 peer, use `--fixed-directions --peer-public-key FILE` on the 0.80 side and provision the public PEMs as in 0.72. A profile mismatch stops the handshake.
