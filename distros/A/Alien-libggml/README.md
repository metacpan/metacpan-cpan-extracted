# Alien::libggml

Locate or provide GGML ndarray computation library for Perl.

## Prerequisites

- **Perl 5.16+**
- **GGML (`libggml-dev`)** (probed via `pkg-config libalien-build-perl`)

### OS Package Quick-Start

#### Debian / Ubuntu (`apt`)
```bash
sudo apt-get update
sudo apt-get install -y perl cpanminus pkg-config libalien-build-perl gcc g++ make cmake libcrypt-dev
```

#### RHEL / Rocky Linux / Fedora (`dnf`)
```bash
sudo dnf install -y dnf-plugins-core epel-release
sudo dnf config-manager --set-enabled crb 2>/dev/null || true
sudo dnf install --enablerepo=epel -y perl perl-core perl-App-cpanminus perl-LWP-Protocol-https pkgconfig gcc gcc-c++ make cmake
```

#### macOS (`brew`)
Install Xcode Command Line Tools (`xcode-select --install`), then:
```bash
brew install perl cpanm cmake pkg-config libalien-build-perl
```

#### Windows (`choco`)
```cmd
choco install strawberryperl
```

## Installation

### From CPAN
```bash
cpanm Alien::libggml
```

### From Source
From the `PDL/Alien-libggml/` directory:
```bash
cpanm --installdeps .
perl Makefile.PL
make
make test
sudo make install
```

## Usage

```perl
use Alien::libggml;
```

Run `perldoc Alien::libggml` for full API documentation and examples.

## Documentation & Support

- **Perldoc:** `perldoc Alien::libggml`
- **MetaCPAN:** <https://metacpan.org/release/Alien-libggml>
- **Issues:** <https://github.com/PDLPorters/Alien-libggml/issues>

## License

Copyright 2026 C.J. Collier and contributors.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself (the Artistic License 1.0 or the GNU General
Public License version 1 or later).
