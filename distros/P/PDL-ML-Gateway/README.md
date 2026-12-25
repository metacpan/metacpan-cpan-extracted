# PDL::ML::Gateway

OpenAI-compatible HTTP inference gateway for PDL::ML backends.

## Prerequisites

- **Perl 5.16+**

### OS Package Quick-Start

#### Debian / Ubuntu (`apt`)
```bash
sudo apt-get update
sudo apt-get install -y perl cpanminus make libmojolicious-perl
```

#### RHEL / Rocky Linux / Fedora (`dnf`)
```bash
sudo dnf install -y dnf-plugins-core epel-release
sudo dnf config-manager --set-enabled crb 2>/dev/null || true
sudo dnf install --enablerepo=epel -y perl perl-core perl-App-cpanminus perl-LWP-Protocol-https make
```

#### macOS (`brew`)
Install Xcode Command Line Tools (`xcode-select --install`), then:
```bash
brew install perl cpanm
```

#### Windows (`choco`)
```cmd
choco install strawberryperl
```

## Installation

### From CPAN
```bash
cpanm PDL::ML::Gateway
```

### From Source
From the `PDL/PDL-ML-Gateway/` directory:
```bash
cpanm --installdeps .
perl Makefile.PL
make
make test
sudo make install
```
*(On Windows with Strawberry Perl use `gmake`.)*

## Usage

```perl
use PDL::ML::Gateway;
```

Run `perldoc PDL::ML::Gateway` for full API documentation and examples.

## Documentation & Support

- **Perldoc:** `perldoc PDL::ML::Gateway`
- **MetaCPAN:** <https://metacpan.org/release/PDL-ML-Gateway>
- **Issues:** <https://github.com/PDLPorters/PDL-ML-Gateway/issues>

## License

Copyright (c) 2026 Google LLC and contributors.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself (the Artistic License 1.0 or the GNU General
Public License version 1 or later).
