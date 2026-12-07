# Google::Auth

Perl implementation of the Google Auth Library for Application Default
Credentials (ADC), Service Accounts, Compute Engine metadata, OAuth2 user
credentials, Impersonated Credentials, Workload Identity Federation (External
Account Credentials), and OIDC/IAP ID token verification.

## Prerequisites

- **Perl 5.6+**
- **C compiler** (`gcc` or `clang`), `make`, and **OpenSSL development headers** (`libcrypto` / `openssl/evp.h`) for the XS RSA-SHA256 signing extension.

### OS Package Quick-Start

#### Debian / Ubuntu (`apt`)
```bash
sudo apt-get update
sudo apt-get install -y perl perl-modules cpanminus gcc make libssl-dev
```

#### RHEL / Rocky Linux / Fedora (`dnf`)
```bash
sudo dnf install -y perl perl-core perl-App-cpanminus \
                    perl-LWP-Protocol-https gcc make openssl-devel
```

#### macOS (`brew`)
Install Xcode Command Line Tools (`xcode-select --install`), then:
```bash
brew install perl cpanm openssl@3
```

#### Windows (`choco`)
Strawberry Perl bundles MinGW `gcc`, `gmake`, `cpanm`, and OpenSSL:
```cmd
choco install strawberryperl
```

## Installation

### From CPAN
```bash
cpanm Google::Auth
```

### From Source
From the `Google-Auth/` directory:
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
use Google::Auth::DefaultCredentials;

my $creds = Google::Auth::DefaultCredentials->get_application_default(
  scope => 'https://www.googleapis.com/auth/cloud-platform',
);
my $token = $creds->fetch_access_token();
```

`Google::Auth` also installs the `gcloud-auth` CLI helper onto `PATH`.

## Documentation & Support

- **Perldoc:** `perldoc Google::Auth`
- **MetaCPAN:** <https://metacpan.org/release/Google-Auth>
- **Issues:** <https://github.com/GoogleCloudPlatform/google-auth-library-perl/issues>

## Contributing & Security

- **Contributing:** See [CONTRIBUTING.md](https://github.com/GoogleCloudPlatform/google-auth-library-perl/blob/main/CONTRIBUTING.md).
- **Security:** See [SECURITY.md](https://github.com/GoogleCloudPlatform/google-auth-library-perl/blob/main/Google-Auth/SECURITY.md) or report vulnerabilities via the [Google Vulnerability Reward Program](https://bughunters.google.com/).

## License

Copyright 2020-2026 Google LLC and contributors.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself (the Artistic License 1.0 or the GNU General
Public License version 1 or later). See [LICENSE](https://github.com/GoogleCloudPlatform/google-auth-library-perl/blob/main/Google-Auth/LICENSE).
