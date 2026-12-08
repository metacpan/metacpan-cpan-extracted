# Alien::DuckDB

Locate or provide DuckDB C/C++ libraries for Perl.

## Prerequisites

- **Perl 5.16+**
- **DuckDB (`libduckdb-dev`)** (probed via `pkg-config libalien-build-perl`)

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
brew install perl cpanm duckdb pkg-config libalien-build-perl
```

#### Windows (`choco`)
```cmd
choco install strawberryperl
```

## Installation

### From CPAN
```bash
cpanm Alien::DuckDB
```

### From Source
From the `PDL/Alien-DuckDB/` directory:
```bash
cpanm --installdeps .
perl Makefile.PL
make
make test
sudo make install
```
*(If the required native C/C++ library is not installed on the system, `Makefile.PL` exits cleanly with status 0 without generating a `Makefile` — standard CPAN Testers `NA` behavior.)*

## Usage

```perl
use Alien::DuckDB;
```

Run `perldoc Alien::DuckDB` for full API documentation and examples.

## Documentation & Support

- **Perldoc:** `perldoc Alien::DuckDB`
- **MetaCPAN:** <https://metacpan.org/release/Alien-DuckDB>
- **Issues:** <https://github.com/PDLPorters/Alien-DuckDB/issues>

## License

Copyright 2026 C.J. Collier and contributors.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself (the Artistic License 1.0 or the GNU General
Public License version 1 or later).
