# PDL::IO::Arrow

Zero-copy Apache Arrow & Parquet I/O for PDL.

## Prerequisites

- **Perl 5.16+**
- **`PDL`** (>= 2.080)
- **`Alien::Arrow`**

### OS Package Quick-Start

#### Debian / Ubuntu (`apt`)
```bash
sudo apt-get update
sudo apt-get install -y perl cpanminus pdl pkg-config gcc g++ make libarrow-dev libparquet-dev libcrypt-dev libextutils-cppguess-perl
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
brew install perl cpanm apache-arrow pkg-config
```

#### Windows (Strawberry Perl + MSYS2 UCRT64)
1. Install Strawberry Perl (5.40+ PDL Edition) and MSYS2 (`UCRT64`):
```bash
pacman -S --noconfirm mingw-w64-ucrt-x86_64-arrow mingw-w64-ucrt-x86_64-pkgconf
```
2. Ensure MSYS2 `pkgconf` is used ahead of Strawberry's bundled `pkg-config`
   (`ALIEN_BUILD_PKG_CONFIG=PkgConfig::CommandLine`, `PKG_CONFIG_ALLOW_SYSTEM_CFLAGS=1`,
   `PKG_CONFIG_ALLOW_SYSTEM_LIBS=1`, `PKG_CONFIG_PATH=C:/msys64/ucrt64/lib/pkgconfig`),
   and match MSYS2's backwards-compatible GCC runtime DLLs (`libstdc++-6.dll`,
   `libgcc_s_seh-1.dll`, `libwinpthread-1.dll`) with Strawberry Perl's `perl/bin`.
3. Build and test (`Makefile.PL` automatically binds `libarrow.dll.a` / `libparquet.dll.a` on `MSWin32`):
```cmd
perl Makefile.PL
gmake
gmake test
gmake install
```

## Installation

### From CPAN
```bash
cpanm PDL::IO::Arrow
```

### From Source
From the `PDL/PDL-IO-Arrow/` directory:
```bash
cpanm --installdeps .
perl Makefile.PL
make
make test
sudo make install
```

## Usage

```perl
use PDL::IO::Arrow;
```

Run `perldoc PDL::IO::Arrow` for full API documentation and examples.

## Documentation & Support

- **Perldoc:** `perldoc PDL::IO::Arrow`
- **MetaCPAN:** <https://metacpan.org/release/PDL-IO-Arrow>
- **Issues:** <https://github.com/PDLPorters/PDL-IO-Arrow/issues>

## License

Copyright (c) 2026 Google LLC and contributors.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself (the Artistic License 1.0 or the GNU General
Public License version 1 or later).
