# Alien::TensorRT::EdgeLLM

Locate or provide NVIDIA TensorRT Edge-LLM C++ libraries.

## Prerequisites

- **Perl 5.16+**
- **NVIDIA CUDA + TensorRT Edge-LLM SDK** (installed separately from the vendor SDK)

### OS Package Quick-Start

#### Debian / Ubuntu (`apt`)
```bash
sudo apt-get update
sudo apt-get install -y perl cpanminus pkg-config gcc g++ make libalien-build-perl libcrypt-dev
```

#### RHEL / Rocky Linux / Fedora (`dnf`)
```bash
sudo dnf install -y dnf-plugins-core epel-release
sudo dnf config-manager --set-enabled crb 2>/dev/null || true
sudo dnf install --enablerepo=epel -y perl perl-core perl-App-cpanminus perl-LWP-Protocol-https pkgconfig gcc gcc-c++ make
```

#### macOS (`brew`)
Install Xcode Command Line Tools (`xcode-select --install`), then:
```bash
brew install perl cpanm pkg-config
```

## Installation

### From CPAN
```bash
cpanm Alien::TensorRT::EdgeLLM
```

### From Source
From the `PDL/Alien-TensorRT-EdgeLLM/` directory:
```bash
cpanm --installdeps .
perl Makefile.PL
make
make test
sudo make install
```
*(If the vendor SDK is not installed on the system, `Makefile.PL` exits cleanly with status 0 without generating a `Makefile` — standard CPAN Testers `NA` behavior.)*

## Usage

```perl
use Alien::TensorRT::EdgeLLM;
```

Run `perldoc Alien::TensorRT::EdgeLLM` for full API documentation and examples.

## Documentation & Support

- **Perldoc:** `perldoc Alien::TensorRT::EdgeLLM`
- **MetaCPAN:** <https://metacpan.org/release/Alien-TensorRT-EdgeLLM>
- **Issues:** <https://github.com/PDLPorters/Alien-TensorRT-EdgeLLM/issues>

## License

Copyright 2026 C.J. Collier and contributors.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself (the Artistic License 1.0 or the GNU General
Public License version 1 or later).
