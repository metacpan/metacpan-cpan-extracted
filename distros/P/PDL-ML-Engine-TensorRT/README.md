# PDL::ML::Engine::TensorRT

NVIDIA TensorRT GPU inference engine for PDL::ML.

## Prerequisites

- **Perl 5.16+**
- **`PDL`** (>= 2.080)
- **NVIDIA CUDA + TensorRT SDK + `Alien::TensorRT`** (installed separately from the vendor SDK)

### OS Package Quick-Start

#### Debian / Ubuntu (`apt`)
```bash
sudo apt-get update
sudo apt-get install -y perl cpanminus pkg-config gcc g++ make pdl libcrypt-dev libextutils-cppguess-perl
```

#### RHEL / Rocky Linux / Fedora (`dnf`)
```bash
sudo dnf install -y dnf-plugins-core epel-release
sudo dnf config-manager --set-enabled crb 2>/dev/null || true
sudo dnf install --enablerepo=epel -y perl perl-core perl-App-cpanminus perl-LWP-Protocol-https pkgconfig gcc gcc-c++ make perl-PDL
```

#### macOS (`brew`)
Install Xcode Command Line Tools (`xcode-select --install`), then:
```bash
brew install perl cpanm pkg-config
```

## Installation

### From CPAN
```bash
cpanm PDL::ML::Engine::TensorRT
```

### From Source
From the `PDL/PDL-ML-Engine-TensorRT/` directory:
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
use PDL::ML::Engine::TensorRT;
```

Run `perldoc PDL::ML::Engine::TensorRT` for full API documentation and examples.

## Documentation & Support

- **Perldoc:** `perldoc PDL::ML::Engine::TensorRT`
- **MetaCPAN:** <https://metacpan.org/release/PDL-ML-Engine-TensorRT>
- **Issues:** <https://github.com/PDLPorters/PDL-ML-Engine-TensorRT/issues>

## License

Copyright 2026 C.J. Collier and contributors.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself (the Artistic License 1.0 or the GNU General
Public License version 1 or later).
