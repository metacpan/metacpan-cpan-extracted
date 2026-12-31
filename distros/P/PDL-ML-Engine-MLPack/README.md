# PDL::ML::Engine::MLPack

mlpack machine learning algorithms for PDL::ML.

## Prerequisites

- **Perl 5.16+**
- **`PDL`** (>= 2.080)
- **`Alien::MLPack`**

### OS Package Quick-Start

#### Debian / Ubuntu (`apt`)
```bash
sudo apt-get update
sudo apt-get install -y perl cpanminus pdl pkg-config gcc g++ make libmlpack-dev libarmadillo-dev libensmallen-dev libcrypt-dev libextutils-cppguess-perl
```

#### RHEL / Rocky Linux / Fedora (`dnf`)
```bash
sudo dnf install -y dnf-plugins-core epel-release
sudo dnf config-manager --set-enabled crb 2>/dev/null || true
sudo dnf install --enablerepo=epel -y perl perl-core perl-App-cpanminus perl-LWP-Protocol-https perl-PDL pkgconfig gcc gcc-c++ make
```

#### macOS (`brew`)
Install Xcode Command Line Tools (`xcode-select --install`), then:
```bash
brew install perl cpanm mlpack pkg-config
```

#### Windows (Strawberry Perl + MSYS2 UCRT64)
1. Install Strawberry Perl (5.40+ PDL Edition) and MSYS2 (`UCRT64`):
```bash
pacman -S --noconfirm mingw-w64-ucrt-x86_64-mlpack mingw-w64-ucrt-x86_64-armadillo \
  mingw-w64-ucrt-x86_64-ensmallen mingw-w64-ucrt-x86_64-openblas mingw-w64-ucrt-x86_64-pkgconf
```
2. Set `PKG_CONFIG_PATH=C:/msys64/ucrt64/lib/pkgconfig`, `PKG_CONFIG_ALLOW_SYSTEM_CFLAGS=1`,
   `PKG_CONFIG_ALLOW_SYSTEM_LIBS=1`, and `CPLUS_INCLUDE_PATH=C:/msys64/ucrt64/include`
   (matching MSYS2's GCC runtime DLLs with Strawberry Perl's `perl/bin`).
3. Build and test (`Makefile.PL` automatically links `-lopenblas` on `MSWin32`):
```cmd
perl Makefile.PL
gmake
gmake test
gmake install
```

## Installation

### From CPAN
```bash
cpanm PDL::ML::Engine::MLPack
```

### From Source
From the `PDL/PDL-ML-Engine-MLPack/` directory:
```bash
cpanm --installdeps .
perl Makefile.PL
make
make test
sudo make install
```

## Usage

```perl
use PDL::ML::Engine::MLPack;
```

Run `perldoc PDL::ML::Engine::MLPack` for full API documentation and examples.

## Documentation & Support

- **Perldoc:** `perldoc PDL::ML::Engine::MLPack`
- **MetaCPAN:** <https://metacpan.org/release/PDL-ML-Engine-MLPack>
- **Issues:** <https://github.com/PDLPorters/PDL-ML-Engine-MLPack/issues>

## License

Copyright (c) 2026 Google LLC and contributors.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself (the Artistic License 1.0 or the GNU General
Public License version 1 or later).
