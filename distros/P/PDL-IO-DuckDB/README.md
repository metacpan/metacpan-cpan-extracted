# PDL::IO::DuckDB

In-process DuckDB analytical SQL & Parquet I/O for PDL.

## Prerequisites

- **Perl 5.16+**
- **`PDL`** (>= 2.080)
- **`Alien::DuckDB`**

### OS Package Quick-Start

#### Debian / Ubuntu (`apt`)
```bash
sudo apt-get update
sudo apt-get install -y perl cpanminus pdl pkg-config gcc g++ make libduckdb-dev libcrypt-dev libextutils-cppguess-perl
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
brew install perl cpanm duckdb pkg-config
```

#### Windows (`choco`)
```cmd
choco install strawberryperl
```

## Installation

### From CPAN
```bash
cpanm PDL::IO::DuckDB
```

### From Source
From the `PDL/PDL-IO-DuckDB/` directory:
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
use PDL::IO::DuckDB;
```

Run `perldoc PDL::IO::DuckDB` for full API documentation and examples.

## Documentation & Support

- **Perldoc:** `perldoc PDL::IO::DuckDB`
- **MetaCPAN:** <https://metacpan.org/release/PDL-IO-DuckDB>
- **Issues:** <https://github.com/PDLPorters/PDL-IO-DuckDB/issues>

## License

Copyright 2026 C.J. Collier and contributors.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself (the Artistic License 1.0 or the GNU General
Public License version 1 or later).
