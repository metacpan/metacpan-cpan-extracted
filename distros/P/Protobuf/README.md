# Protobuf - Perl Protocol Buffers using upb

[Protocol Buffers](https://protobuf.dev/) is a language-neutral,
platform-neutral binary serialization format for structured data. `Protobuf` is
a Perl implementation backed by the `upb` C library, with a pure-Perl fallback
(`Protobuf::Engine::PurePerl`).

## Features

- **`upb` XS Backend:** Uses `upb` (system `libupb-dev` >= 29.0 when present,
  or vendored `upb` otherwise) with a pure-Perl fallback.
- **Arena Allocation:** Arena-backed message allocation with canary guards.
- **Thread Isolation:** Interpreter-local state via a per-interpreter registry.
- **Containers:** Repeated fields and map wrappers backed by `upb` descriptors.
- **Well-Known Types:** Bundled under `Google::Protobuf::*` (including `Any`,
  `Duration`, `Timestamp`, `Struct`, `FieldMask`, `Empty`, and wrapper types).
- **Serialization:** Binary wire format and JSON serialization/parsing, plus
  TextFormat serialization (`to_text`).

## Compatibility & Roadmap

We are working toward API compatibility with two existing Perl Protocol Buffers
distributions:

- **`Google::ProtocolBuffers::Dynamic`** — partial compatibility layer in
  `Google::ProtocolBuffers::Dynamic` (currently `no_index` on CPAN to avoid
  conflicting with the existing distribution).
- **`Google::ProtocolBuffers`** — planned.

## Prerequisites

Minimum supported Perl version: **Perl 5.12** (`5.012`).

Dependencies depend on how you use `Protobuf`:

- **Runtime only** (loading `Protobuf` and pre-generated `.pm` classes): **no**
  compiler, `make`, `protoc`, or `-dev` headers required — only Perl and
  `libc`/`libperl` (plus `libupb` if dynamically linked).
- **Codegen time** (generating Perl classes from `.proto` files with
  `protoc-gen-perl-pb`): `protoc` (`protobuf-compiler`). **No** C/C++ compiler,
  `make`, or `-dev` headers required.
- **Build time only** (compiling from source / CPAN): a C compiler (`gcc`), a
  **C++20**-capable compiler (`g++` for `protoc-gen-perl-pb`), `make`, and
  `libpcre2-dev` (Unix only, for `make test` C unit tests). `pkg-config` is
  used if present to probe for system `libupb-dev` (>= 29.0).

### System Package Installation (Build from Source)

#### Debian / Ubuntu (`apt-get`)
```bash
sudo apt-get update
sudo apt-get install -y perl perl-modules cpanminus liblocal-lib-perl \
                        libtemplate-perl gcc g++ make libpcre2-dev \
                        pkg-config protobuf-compiler
```

#### RHEL / Rocky Linux / Fedora (`dnf`)
```bash
sudo dnf install -y dnf-plugins-core epel-release
sudo dnf config-manager --set-enabled crb 2>/dev/null || true
sudo dnf install --enablerepo=epel -y perl perl-core perl-App-cpanminus \
                 perl-LWP-Protocol-https perl-local-lib perl-Template-Toolkit \
                 gcc gcc-c++ make pcre2-devel pkgconfig protobuf-compiler
```

#### macOS (`brew`)
Install Xcode Command Line Tools (`xcode-select --install`) for the C/C++20
compiler and `make`, then:
```bash
brew install perl cpanm pcre2 pkg-config protobuf
```

#### Windows (`choco`)
Strawberry Perl bundles MinGW `gcc`, `g++`, `gmake`, and `cpanm`:
```cmd
choco install strawberryperl protoc
```

## Installation

### From CPAN
```bash
cpanm Protobuf
```

### From Source
From the `Protobuf/` directory:
```bash
cpanm --installdeps .
perl Makefile.PL
make
make test
sudo make install
```
*(On Linux you can pass `-j"$(nproc)"` to `make`; on Windows with Strawberry Perl use `gmake`.)*

Standard `make` builds both the `Protobuf` XS extension and the
`bin/protoc-gen-perl-pb` C++ codegen plugin, and `make install` installs
`protoc-gen-perl-pb` onto `PATH`.

By default, `Makefile.PL` uses system `libupb-dev` (>= 29.0) via `pkg-config`
if found, and otherwise builds the vendored `upb` sources. To override:

- `PROTOBUF_USE_SYSTEM_UPB=1` — require system `libupb-dev` (>= 29.0); aborts
  configure if missing.
- `PROTOBUF_USE_VENDORED_UPB=1` — force vendored `upb` sources.

## Code Generation

To compile a `.proto` schema into Perl classes, run `protoc` with
`protoc-gen-perl-pb`.

### 1. Generate Perl Classes

If `Protobuf` is installed (`protoc-gen-perl-pb` is on `PATH`):
```bash
protoc --perl-pb_out=./lib \
       --proto_path=./proto \
       ./proto/my_service.proto
```

Or when running directly from a source build in `Protobuf/`:
```bash
make build_protoc_plugin
protoc --plugin=protoc-gen-perl-pb=./bin/protoc-gen-perl-pb \
       --perl-pb_out=./lib \
       --proto_path=./proto \
       ./proto/my_service.proto
```

Descriptors are embedded automatically in each generated module's `BEGIN` block
so generated `.pm` files load at runtime without `.proto` files on disk.

### 2. Generated Module Layout

The plugin maps the `.proto` package and CamelCased filename to a Perl module
path. For example, `my_service.proto` with `package google.cloud.test.v1;`
generates `Google/Cloud/Test/V1/MyService.pm` (and
`Google/Cloud/Test/V1/MyService/Types.pm`) under `./lib`.

## Usage

### Generated Message Classes
```perl
use lib 'lib';
use Google::Cloud::Test::V1::MyService;

my $req = Google::Cloud::Test::V1::MyService::HelloRequest->new(
    name => 'World',
);
my $wire = $req->serialize();
my $copy = Google::Cloud::Test::V1::MyService::HelloRequest->parse($wire);

my $json = $copy->to_json();
```

### Well-Known Types
Well-Known Types are bundled under `Google::Protobuf::*`:
```perl
use Google::Protobuf::Timestamp;

my $ts = Google::Protobuf::Timestamp::Timestamp->new(
    seconds => time,
    nanos   => 0,
);
```

### Pure-Perl Engine Fallback
To inspect or force the pure-Perl engine (for example, in environments without
XS):
```bash
PROTOBUF_NO_XS=1 perl -MProtobuf -e 'print ref(Protobuf->engine), "\n"'
# or: PROTOBUF_ENGINE=pure_perl
```

### Dynamic Descriptor Loading
For schemas loaded at runtime from a serialized `FileDescriptorSet` (`.pb`
produced by `protoc --descriptor_set_out=schema.pb --include_imports ...`):
```perl
use Protobuf::DescriptorPool;

open my $fh, '<:raw', 'schema.pb' or die "Cannot open schema.pb: $!";
local $/;
my $descriptor_bytes = <$fh>;
close $fh;

my $pool = Protobuf::DescriptorPool->generated_pool();
$pool->add_serialized_file_descriptor_set($descriptor_bytes);

# Message classes defined in schema.pb are now registered and usable:
my $msg = My::Package::MyMessage->new(name => 'World');
```

## Contributing & Support

- **Issues:** [GitHub Issues](https://github.com/GoogleCloudPlatform/google-auth-library-perl/issues)
  or [CPAN RT](https://rt.cpan.org/Dist/Display.html?Queue=Protobuf)
- **Contributing:** [CONTRIBUTING.md](https://github.com/GoogleCloudPlatform/google-auth-library-perl/blob/main/CONTRIBUTING.md)
- **Security:** [SECURITY.md](https://github.com/GoogleCloudPlatform/google-auth-library-perl/blob/main/SECURITY.md)

Eligibility for the
[Google Open Source Software Vulnerability Rewards Program](https://bughunters.google.com/open-source-security)
is determined by the
[Google Open Source Software Vulnerability Reward Program Rules](https://bughunters.google.com/about/rules/open-source/google-open-source-software-vulnerability-reward-program-rules).

## License

This software is free software; you can redistribute it and/or modify it under
the same terms as Perl itself (Artistic License 1.0 or GNU General Public
License v1 or later).
