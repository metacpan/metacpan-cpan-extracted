# Alien::XGBoost

Locate or provide XGBoost C/C++ libraries for Perl.

## Prerequisites

- **Perl 5.16+**
- **XGBoost (`libxgboost-dev`)** (probed via `pkg-config libalien-build-perl`)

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
brew install perl cpanm xgboost pkg-config libalien-build-perl
```

#### Windows (`choco`)
```cmd
choco install strawberryperl
```

## Installation

### From CPAN
```bash
cpanm Alien::XGBoost
```

### From Source
From the `PDL/Alien-XGBoost/` directory:
```bash
cpanm --installdeps .
perl Makefile.PL
make
make test
sudo make install
```

## Usage

```perl
use Alien::XGBoost;
```

Run `perldoc Alien::XGBoost` for full API documentation and examples.

## Documentation & Support

- **Perldoc:** `perldoc Alien::XGBoost`
- **MetaCPAN:** <https://metacpan.org/release/Alien-XGBoost>
- **Issues:** <https://github.com/PDLPorters/Alien-XGBoost/issues>

## License

Copyright (c) 2017 Pablo Rodriguez.

Copyright (c) 2026 Google LLC and contributors.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself (the Artistic License 1.0 or the GNU General
Public License version 1 or later).
