# Alien::LibTorch

Locate or provide PyTorch LibTorch C++ libraries.

## Prerequisites

- **Perl 5.16+**
- **LibTorch (`libtorch-dev`)** (probed via `pkg-config libalien-build-perl`)

### OS Package Quick-Start

#### Debian / Ubuntu (`apt`)
```bash
sudo apt-get update
sudo apt-get install -y perl cpanminus pkg-config libalien-build-perl gcc g++ make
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
brew install perl cpanm pytorch pkg-config libalien-build-perl
```

#### Windows (Strawberry Perl)
Download an official Windows LibTorch archive (`libtorch-win-shared-with-deps-*.zip`,
CPU or CUDA) and unpack it to `C:\opt\libtorch`, then set `LIBTORCH_DIR`:
```cmd
set LIBTORCH_DIR=C:\opt\libtorch
perl Makefile.PL
gmake
gmake test
gmake install
```
`alienfile` automatically detects `CUDA UMD Version:` from `nvidia-smi` on
`MSWin32` when downloading via `share` install.

## Installation

### From CPAN
```bash
cpanm Alien::LibTorch
```

### From Source
From the `PDL/Alien-LibTorch/` directory:
```bash
cpanm --installdeps .
perl Makefile.PL
make
make test
sudo make install
```

## Usage

```perl
use Alien::LibTorch;
```

Run `perldoc Alien::LibTorch` for full API documentation and examples.

## Documentation & Support

- **Perldoc:** `perldoc Alien::LibTorch`
- **MetaCPAN:** <https://metacpan.org/release/Alien-LibTorch>
- **Issues:** <https://github.com/PDLPorters/Alien-LibTorch/issues>

## License

Copyright 2026 C.J. Collier and contributors.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself (the Artistic License 1.0 or the GNU General
Public License version 1 or later).
