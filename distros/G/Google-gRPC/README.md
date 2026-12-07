# Google::gRPC

Generic gRPC client and server transport over HTTP/2 for Perl.

`Google::gRPC` uses `AnyEvent` and `Protocol::HTTP2` for its pure-Perl HTTP/2
engine, and automatically compiles an optional C/XS `libnghttp2` engine
(`Google::gRPC::Engine::NGHTTP2`) when `libnghttp2` development headers are
detected at configure time.

## Prerequisites

- **Perl 5.6+**
- **Runtime:** `AnyEvent`, `Protocol::HTTP2` (>= 1.14, requires OpenSSL headers for `Net::SSLeay`), `Protobuf`, `Moo`, `Log::Any`
- **Optional (XS `libnghttp2` engine):** C compiler (`gcc` or `clang`), `make`, `pkg-config`, and `libnghttp2` development headers. Without `libnghttp2`, `Makefile.PL` automatically falls back to the pure-Perl HTTP/2 engine.

### OS Package Quick-Start

#### Debian / Ubuntu (`apt`)
```bash
sudo apt-get update
sudo apt-get install -y perl perl-modules cpanminus gcc make \
                        pkg-config libssl-dev libnet-ssleay-perl libnghttp2-dev
```

#### RHEL / Rocky Linux / Fedora (`dnf`)
```bash
sudo dnf install -y dnf-plugins-core epel-release
sudo dnf config-manager --set-enabled crb 2>/dev/null || true
sudo dnf install --enablerepo=epel -y perl perl-core perl-App-cpanminus \
                 perl-LWP-Protocol-https perl-Net-SSLeay gcc make pkgconfig \
                 openssl-devel libnghttp2-devel
```

#### macOS (`brew`)
Install Xcode Command Line Tools (`xcode-select --install`), then:
```bash
brew install perl cpanm pkg-config openssl@3 libnghttp2
```

#### Windows (`choco`)
```cmd
choco install strawberryperl
```

## Installation

### From CPAN
```bash
cpanm Google::gRPC
```

### From Source
From the `Google-gRPC/` directory:
```bash
cpanm --installdeps .
perl Makefile.PL
make
make test
sudo make install
```
*(On Windows with Strawberry Perl use `gmake`.)*

## Usage

```perl
use Google::gRPC::Client;

my $client = Google::gRPC::Client->new(
  target => 'pubsub.googleapis.com:443',
);
```

## Documentation & Support

- **Perldoc:** `perldoc Google::gRPC`
- **MetaCPAN:** <https://metacpan.org/release/Google-gRPC>
- **Issues:** <https://github.com/GoogleCloudPlatform/google-auth-library-perl/issues>

## Contributing & Security

- **Contributing:** See [CONTRIBUTING.md](https://github.com/GoogleCloudPlatform/google-auth-library-perl/blob/main/CONTRIBUTING.md).
- **Security:** See [SECURITY.md](https://github.com/GoogleCloudPlatform/google-auth-library-perl/blob/main/SECURITY.md) or report vulnerabilities via the [Google Vulnerability Reward Program](https://bughunters.google.com/).

## License

Copyright 2026 Google LLC and contributors.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself (the Artistic License 1.0 or the GNU General
Public License version 1 or later). See [LICENSE](https://github.com/GoogleCloudPlatform/google-auth-library-perl/blob/main/Google-gRPC/LICENSE).
