# Crypt::JSON::Sign

Signs and verifies JSON with SSH keys, via `ssh-keygen -Y`.

An object holds one document, a payload and the signatures over it. Any
number of people may sign it, and verifying reports every principal that
did. Keys can be in ssh-agent, including hardware keys, or a file on
disk. Verifying is against OpenSSH `allowed_signers` entries, so validity
times on them are honored.

```perl
use Crypt::JSON::Sign;

my $signer = Crypt::JSON::Sign->new( payload => { run => 'uptime', job => 42, note => "caf\x{e9}" } );
$signer->sign( $signer->agent_key );
# a second signer, if wanted
$signer->sign("$ENV{HOME}/.ssh/id_ed25519");

my $json = $signer->json;
# {"payload":"{\"job\":42,\"note\":\"caf\\u00e9\",\"run\":\"uptime\"}","signatures":["-----BEGIN SSH SIGNATURE-----\n...","-----BEGIN SSH SIGNATURE-----\n..."]}

# then on the other end...
my $received = Crypt::JSON::Sign->new( json => $json );
my $verified = $received->verify( [ 'jdoe ssh-ed25519 AAAAC3...', 'asmith ssh-ed25519 AAAAC3...' ] );
# { principals => [ 'asmith', 'jdoe' ], fingerprints => [ 'SHA256:...', 'SHA256:...' ], errors => [] }
my $data = $received->payload;
# { job => 42, note => "caf\x{e9}", run => 'uptime' }
```

Needs an OpenSSH whose `ssh-keygen` has `-Y`.

ssh-keygen signs and checks under a namespace, a label it mixes into the
signature, given via `-n`. A signature only checks under the namespace
it was made under, and an `allowed_signers` entry may limit a key to
some namespaces via its `namespaces` option. The namespace is set via
`new( namespace => ... )`, `crypt-json-sign` by default.

## The Document

The document is a JSON object with two keys.

- payload :: The data, encoded as ASCII only JSON with its keys sorted,
  as a string. The signatures cover these exact bytes.
- signatures :: Array of signatures, each an armored block as
  `ssh-keygen -Y sign` writes it.

The payload is kept as a string, not a nested object, as decoding and
encoding it again may change key order, spacing, escapes, or how numbers
are written, and the signatures would no longer match. A received
payload is verified as given and only decoded when fetched.

For signing other strings, or a payload and signatures kept apart, there
are also `sign_string`, `check`, `principals`, and `check_with_key`.

## Install

### FreeBSD

```
pkg install p5-File-Slurp p5-JSON p5-JSON-XS p5-App-cpanminus
cpanm Crypt::JSON::Sign
```

### Debian

```
apt-get install libfile-slurp-perl libjson-perl libjson-xs-perl cpanminus
cpanm Crypt::JSON::Sign
```

### From Source

```
perl Makefile.PL
make
make test
make install
```
