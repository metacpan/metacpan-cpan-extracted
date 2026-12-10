# PDL::ML::Engine::TensorRT::EdgeLLM

NVIDIA TensorRT Edge-LLM inference engine for PDL::ML.

## Prerequisites

- **Perl 5.16+**
- **`PDL`** (>= 2.080)
- **NVIDIA CUDA + TensorRT Edge-LLM SDK + `Alien::TensorRT::EdgeLLM`** (installed separately from the vendor SDK)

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
cpanm PDL::ML::Engine::TensorRT::EdgeLLM
```

### From Source
From the `PDL/PDL-ML-Engine-TensorRT-EdgeLLM/` directory:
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
use PDL::ML::Engine::TensorRT::EdgeLLM;
```

Run `perldoc PDL::ML::Engine::TensorRT::EdgeLLM` for full API documentation and examples.

## Documentation & Support

- **Perldoc:** `perldoc PDL::ML::Engine::TensorRT::EdgeLLM`
- **MetaCPAN:** <https://metacpan.org/release/PDL-ML-Engine-TensorRT-EdgeLLM>
- **Issues:** <https://github.com/PDLPorters/PDL-ML-Engine-TensorRT-EdgeLLM/issues>

## License

Copyright 2026 C.J. Collier and contributors.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself (the Artistic License 1.0 or the GNU General
Public License version 1 or later).
