# jq-lite

jq-lite is a lightweight, jq-compatible alternative JSON processor written in pure Perl.

It is designed for **long-term CLI stability** and **minimal dependencies**,
making it suitable as an **OS-level JSON utility** in constrained or long-lived environments.

- No external binaries
- No native libraries
- No compilation step
- Stable, test-backed CLI contract
- Documented Library API compatibility contract

---

## Overview

jq-lite allows querying and transforming JSON using jq-like syntax,
while remaining fully portable across systems where Perl is available.

It is particularly suited for:

- minimal Linux distributions
- containers and CI environments
- legacy or restricted systems
- offline / air-gapped deployments
- environments where jq cannot be installed

jq-lite is available as an **official Alpine Linux package**:

```bash
apk add jq-lite # or perl-jq-lite
```

---

## Design Goals

* **Stable CLI contract**
  Exit codes, stderr prefixes, and error behavior are treated as
  long-term compatibility promises.

* **Stable Library API contract**
  Documented public Perl APIs are treated as compatibility promises within
  a major release series.

* **Minimal dependency footprint**
  Implemented in pure Perl without XS, C extensions, or external libraries.

* **Predictable behavior**
  Intended for use in shell scripts, CI pipelines, infrastructure automation,
  and downstream Perl modules.

jq-lite intentionally prioritizes **reliability over feature growth**.

---

## Stable CLI Contract

jq-lite defines a **fully implemented, test-backed CLI contract**
that serves as a strict backward-compatibility guarantee.

The contract specifies:

* Exit codes and their meanings
* Error categories and stderr prefixes
* stdout behavior on success and failure
* jq-compatible truthiness semantics (`-e/--exit-status`)
* Broken pipe (SIGPIPE/EPIPE) behavior suitable for pipelines and CI

**Contract specification**: [`docs/cli-contract.md`](docs/cli-contract.md)

Any change that would violate this contract **requires a major version bump**
and is intentionally avoided.

---

## Stable Library API Contract

`JQ::Lite` can be used as a dependency by applications and other CPAN
distributions. The documented public Library API has its own compatibility
contract covering public methods, documented arguments, return-value semantics,
and versioning expectations.

The stable 2.x entry points currently include:

```perl
my $jq = JQ::Lite->new(%options);
my @results = $jq->run_query($json_text, $query);
```

**Contract specification**: [`docs/library-contract.md`](docs/library-contract.md)

Intentional breaking changes to this documented Library API require a major
version bump.

---

## Environment Support

| Environment          | jq | jq-lite |
| -------------------- | -- | ------- |
| Legacy hosts         | ✗  | ✓       |
| Air-gapped systems   | ✗  | ✓       |
| No root privileges   | △  | ✓       |

Runs on **Perl ≥ 5.14**.

---

## Installation

### Package Manager

#### Alpine Linux

```bash
apk add perl-jq-lite
```

---

### CPAN

```bash
cpanm JQ::Lite
```

---

## From Source (Latest Stable CPAN Release)

This downloads a **stable CPAN release**, not an internal
`3.00_0x` developer artifact. Prefer `cpanm JQ::Lite` above when
available. This download requires network access, Bash and curl; Perl
5.14+ includes `JSON::PP` in core. Offline installation is possible
**after** separately obtaining and verifying a CPAN tarball.

### Download (HTTPS only, stable version checked)

Run in Bash. The `pipefail` option stops after a failed API fetch.
The release version is checked before constructing a URL. HTTPS
protects the transfer, not a complete PAUSE/history or archive audit.

```bash
set -euo pipefail

ver=$(
  curl -fsSL --proto '=https' --proto-redir '=https' \
    'https://fastapi.metacpan.org/v1/release/JQ-Lite' |
  perl -MJSON::PP -0777 -ne '
    my $release = decode_json($_);
    die "Unexpected release metadata\n" unless ref($release) eq "HASH";
    my $version = $release->{version};
    die "Expected a stable numeric CPAN version\n"
      unless defined($version) && !ref($version)
        && $version =~ /\A[0-9]+\.[0-9]+(?:\.[0-9]+)*\z/;
    print $version;
  '
)
curl -fsSL --proto '=https' --proto-redir '=https' \
  "https://cpan.metacpan.org/authors/id/S/SH/SHINGO/JQ-Lite-$ver.tar.gz" \
  -o "JQ-Lite-$ver.tar.gz"
```

### Install (user-local, no root, offline-friendly)

jq-lite can be installed without network access or system package managers.

Typical use cases:

* air-gapped environments
* restricted corporate networks
* systems without root privileges
* legacy hosts

```bash
tar xzf JQ-Lite-$ver.tar.gz
export PATH="$PWD/JQ-Lite-$ver/bin:$PATH"
```

Verify:

```bash
jq-lite -v
```

---

### Install (system-wide / root)

```bash
tar xzf JQ-Lite-$ver.tar.gz
cd JQ-Lite-$ver

perl Makefile.PL
make
make test
sudo make install
```

---

### Windows (PowerShell)

```powershell
.\install-jq-lite.ps1 JQ-Lite-<version>.tar.gz
```

Administrator privileges are not required.

---

## Containers

```dockerfile
FROM alpine
RUN apk add --no-cache jq-lite # or perl-jq-lite
```

jq-lite can be used as a **container-standard JSON processing tool**
without introducing native dependencies.

---

## Perl Integration

jq-lite can also be used directly from Perl code:

```perl
use JQ::Lite;

my $jq = JQ::Lite->new;
say for $jq->run_query($json, '.users[].name');
```

For dependency declarations, result handling, and error-handling guidance, see
[`docs/library-integration.md`](docs/library-integration.md).

Downstream users should rely on documented public entry points rather than
implementation submodules. See the [Library API contract](docs/library-contract.md)
for compatibility guarantees.

---

## Documentation

* [`docs/cli-contract.md`](docs/cli-contract.md) — **stable, test-backed CLI contract**
* [`docs/library-contract.md`](docs/library-contract.md) — **stable Library API compatibility contract**
* [`docs/library-integration.md`](docs/library-integration.md) — examples for downstream Perl/CPAN users
* [`docs/FUNCTIONS.md`](docs/FUNCTIONS.md) — supported jq functions
* [`docs/jq-differential-testing.md`](docs/jq-differential-testing.md) — jq 1.7 differential test harness for 3.0 development
* [`docs/jq-compatibility.md`](docs/jq-compatibility.md) — practical v3/jq 1.7 compatibility matrix, verified scope and documented differences
* [`docs/v3-migration.md`](docs/v3-migration.md) — v2-to-v3 filter migration checklist and behavior changes
* [`docs/jq-semantics-differences.md`](docs/jq-semantics-differences.md) — jq 1.7 semantic differences in the current 2.x series
* [`docs/v3-3.01-release-notes.md`](docs/v3-3.01-release-notes.md) — 3.01 release notes and upgrade guidance
* [`docs/v3-roadmap.md`](docs/v3-roadmap.md) — compatibility policy, migration plan, and release criteria for JQ::Lite 3.0
* [`docs/v3-release-readiness.md`](docs/v3-release-readiness.md) — release candidate gates, unresolved decisions, and sign-off record
* [`docs/v3-beta1-release-notes.md`](docs/v3-beta1-release-notes.md) — **draft, unpublished** 3.00_02 beta1 candidate notes and RC promotion gates
* [`docs/v3-rc1-release-notes.md`](docs/v3-rc1-release-notes.md) — **draft, unpublished** 3.00_03 internal RC1 validation notes and release blockers
* [`docs/v3-arithmetic.md`](docs/v3-arithmetic.md) — practical v3 arithmetic types, predicates, retained jq differences and v2 migration
* [`docs/v3-assignment.md`](docs/v3-assignment.md) — ordinary, update and compound assignment scope, unsupported targets and retained differences
* [`docs/DESIGN.md`](docs/DESIGN.md) — design principles and scope
* [CPAN documentation](https://metacpan.org/pod/JQ::Lite)

---

## License

Same terms as Perl itself.
