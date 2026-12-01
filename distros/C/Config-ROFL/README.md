# Config::ROFL

[![CPAN](https://img.shields.io/cpan/v/Config-ROFL)](https://metacpan.org/dist/Config-ROFL)
[![Kwalitee](https://cpants.cpanauthors.org/dist/Config-ROFL.svg)](https://cpants.cpanauthors.org/dist/Config-ROFL)
[![CPAN Testers](https://img.shields.io/badge/CPAN%20Testers-matrix-blue)](https://matrix.cpantesters.org/?dist=Config-ROFL)

Yet another config module. Subclassable and auto-magic config module
utilizing [Config::ZOMG](https://metacpan.org/pod/Config::ZOMG). It looks up
which config path to use based on current mode, share dir and class name.
Falls back to a relative share dir when run as part of tests.

```perl
use Config::ROFL;
my $config = Config::ROFL->new;
$config->get("frobs");
$config->get(qw/mail server host/);

$config->share_file("system.yml");
```

## Installation

    cpanm Config::ROFL
