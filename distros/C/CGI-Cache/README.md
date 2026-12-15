# CGI::Cache

[![CI](https://github.com/coppit/cgi-cache/actions/workflows/ci.yml/badge.svg)](https://github.com/coppit/cgi-cache/actions/workflows/ci.yml)

Cache the output of time-intensive CGI scripts.

CGI::Cache is an easy-to-use module for automatically caching CGI output so
that later visits to such scripts don't take as much time. It captures what
the script prints, stores it with Cache::Cache under a key you choose (such
as the CGI parameters), and serves the stored copy on the next visit.

Cache::Cache is the default because it loads quickly. Serving a cached page
from a plain CGI script took about 50 ms with Cache::Cache and about 130 ms
with CHI. Under FastCGI or mod_perl, where modules load only once, CHI is
faster: about 0.2 ms per cached page, compared with about 1 ms for
Cache::Cache. To use CHI, pass a CHI object to setup():
`CGI::Cache::setup({ cache => CHI->new(driver => 'File') })`.

```perl
use CGI;
use CGI::Cache;

CGI::Cache::setup();

my $cgi = CGI->new;
CGI::Cache::set_key($cgi->Vars);

# Prints the cached output and returns false if there is one
CGI::Cache::start() or exit;

print $cgi->header, "<html><body>Expensive output</body></html>\n";
```

## Dependencies

To use this module, you need perl 5.8.1 or newer and these modules:

- Cache::Cache
- Tie::Restore

## Installation

The easiest way to install is with a CPAN client:

    cpanm CGI::Cache

To install by hand, change to the directory where you unpacked this
distribution and run:

    perl Makefile.PL
    make
    make test
    make install

To install without root access, use local::lib or `cpanm -l <directory>`, or
pass `INSTALL_BASE` to Makefile.PL:

    perl Makefile.PL INSTALL_BASE=$HOME/perl5

Then add `$HOME/perl5/lib/perl5` to the `PERL5LIB` environment variable so
that perl can find the module.

## Documentation

Run `perldoc CGI::Cache`, or read it on
[MetaCPAN](https://metacpan.org/pod/CGI::Cache). After installation on Unix
systems, you can also run `man CGI::Cache`.

## Reporting bugs

Please report bugs and feature requests at
<https://github.com/coppit/cgi-cache/issues>.

## Copyright

Copyright (c) 1998-Sep 1 2000 Broc Seib. Copyright (c) Sep 1 2000-2026 David
Coppit. All rights reserved, save those granted by the license. See the file
LICENSE for licensing terms.

## Authors

- David Coppit <david@coppit.org> (current maintainer)
- Broc Seib (original author)
