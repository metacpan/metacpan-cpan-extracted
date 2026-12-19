# Shared-hosting deployment

PETSGI's reference deployment is a normal CGI program under a cPanel account.
No privileged account or persistent process is required.

## Suggested layout

```text
/home/ACCOUNT/
├── perl5/
│   └── lib/perl5/
├── petsgi-files/
│   ├── HELLO.PRG
│   ├── NOTES.SEQ
│   └── DISKS/
└── public_html/
    └── cgi-bin/
        ├── petdisk-max.cgi
        └── meatloaf.cgi
```

Keep the actual file root outside `public_html` unless Apache must serve real
Meatloaf files directly.

## Install modules as an ordinary user

```sh
mkdir -p "$HOME/perl5"
cpanm --local-lib="$HOME/perl5" CGI::Tiny Dispatch::Fu Util::H2O::More PETSGI
```

If PETSGI is being tested from an unpacked source tree, upload the tree and use
`use lib` to point the CGI script at its `lib` directory.

## Minimal PETdisk MAX CGI

```perl
#!/usr/bin/env perl
use strict;
use warnings;
use lib "$ENV{HOME}/perl5/lib/perl5";

use PETSGI;
use PETSGI::App::Files;
use PETSGI::Binding::PETdiskMax;

PETSGI->run(
    binding => PETSGI::Binding::PETdiskMax->new,
    app => PETSGI::App::Files->new(
        root    => "$ENV{HOME}/petsgi-files",
        profile => 'petdisk-max',
    ),
);
```

Make it executable:

```sh
chmod 755 ~/public_html/cgi-bin/petdisk-max.cgi
```

Test before involving the PET:

```sh
curl 'https://example.com/cgi-bin/petdisk-max.cgi?d=1&p=0'
curl 'https://example.com/cgi-bin/petdisk-max.cgi?file=TIME&l=1'
curl 'https://example.com/cgi-bin/petdisk-max.cgi?file=TIME'
```

## Minimal Meatloaf CGI

```perl
#!/usr/bin/env perl
use strict;
use warnings;
use lib "$ENV{HOME}/perl5/lib/perl5";

use PETSGI;
use PETSGI::App::Files;
use PETSGI::Binding::Meatloaf;

PETSGI->run(
    binding => PETSGI::Binding::Meatloaf->new(
        header    => 'MY C64 ARCHIVE',
        base_path => '/ml',
    ),
    app => PETSGI::App::Files->new(
        root    => "$ENV{HOME}/public_html/ml",
        profile => 'meatloaf',
    ),
);
```

The published Meatloaf PHP setup uses Apache rewrite rules so existing files are
served directly and missing/directory paths are routed to the script. See
`examples/meatloaf.htaccess.example`.

## cPanel troubleshooting

Common causes of an HTTP 500 response are:

- CGI file is not executable (`chmod 755`)
- wrong Perl path in the shebang
- modules installed under `$HOME/perl5` but not added with `use lib`
- CGI or data directories not readable by the account's web-server process
- Windows CRLF line endings in the CGI shebang

Check the cPanel Errors page or the account's Apache error log. Run the script
from the shell with a minimal CGI environment when possible.

## Deploying the complete application directory

See [WEB-PORTAL.md](WEB-PORTAL.md) for the generated static directory,
per-platform guides and database views, and [PETDISK-FILE-SERVICE.md](PETDISK-FILE-SERVICE.md)
for the dedicated read-only file server and upstream comparison. Keep SQLite,
caches and the PETdisk file root outside publicly served directories.
The public browser views need the optional DBI/DBD::SQLite modules, but
the base install does not. A reusable shared-hosting deployment utility
is planned after 0.002; the current steps are manual. See the
[release handoff](RELEASE-HANDOFF.md) for the implementation scope.
