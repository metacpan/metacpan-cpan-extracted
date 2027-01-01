# Shared-hosting deployment

## Start here — no shell or CPAN needed

Use a shared hosting account that supports **Perl CGI**, not just PHP or static
HTML. The first exercise is a single read-only CGI with all its non-core Perl
dependencies embedded. It requires a standard Perl 5.16 or later; it has been
tested on the reference VM's Perl 5.38.2. Your host's actual Perl and CGI
behavior still need testing.

1. Download [PETSGI-HELLO-CGI.zip](http://petsgi.org/downloads/PETSGI-HELLO-CGI.zip)
   and extract it on your computer. The file to upload is **hello.cgi**.
2. Sign into your hosting control panel (e.g. cPanel). Open File Manager.
   Find the CGI-enabled directory for your site, commonly `public_html/cgi-bin`.
   If it is missing, ask the host which directory supports executable Perl CGI.
3. Upload hello.cgi. Keep the name lowercase and the Unix LF line endings.
   Use File Manager's Permissions dialog to set **755**: owner read/write/execute,
   group and others read/execute only. Never use 777.
4. The script uses `#!/usr/bin/env perl`. If your host specifies a different
   Perl interpreter, change only the first line to its documented absolute path
   (for example `#!/usr/bin/perl`). Do not change the embedded dependency block.
5. Open `http://YOUR-DOMAIN/cgi-bin/hello.cgi?setup=1` in your browser
   (substitute your actual URL, including any subdirectory). You should see
   "Your PETSGI application is running". Click **Run connection check**.
   It checks native GET and HEAD responses, binary type, lengths, compression,
   and X16 BASIC line links. You can also download the generated HELLO.PRG.
6. On X16 For All Time enable native Meatloaf (device 10), and at READY type
   the LOAD and RUN displayed by your setup page. For example:

       LOAD"HTTP://YOUR-DOMAIN/CGI-BIN/HELLO.CGI",10
       RUN

   The greeting is HELLO FROM YOUR OWN WEB HOST! and POWERED BY PERL PETSGI.
   The serialcard loader can also use the CGI URL in its URL editor over HTTP.

[Try the reference setup page](http://petsgi.org/cgi-bin/starter/hello.cgi?setup=1)
before uploading. The setup page requires no database, private credentials,
JavaScript libraries, other uploads, or CPAN installation. The browser checker
is useful but does not replace actual LOAD/RUN testing.

### Edit your first application

Open the CGI in a plain text editor, search for `sub greeting` near the end,
and change the printable single-line text passed to `text`. Keep lines short
for the target screen. Upload again, check, and LOAD/RUN. The long generated
dependency section is not for editing. New dependencies, other target profiles,
and database applications may require a different packaging method.

### HTTP and HTTPS

HTTP carries data and executable BASIC without encryption or authenticated
server identity; use only public, non-sensitive demos and trusted networks and
endpoints. HTTPS encrypts the connection and authenticates the server when
certificate validation is enabled. A browser's padlock alone does not prove
that the legacy device can use HTTPS. The serialcard loader currently needs
plain HTTP; PETdisk MAX examples use HTTP; native Meatloaf TLS behavior
depends on device/firmware or emulator support and certificate validation.
Do not force HTTP-to-HTTPS redirection for legacy endpoints without testing
the actual client. The reference site at petsgi.org supports HTTPS with a public certificate, and retains plain HTTP for vintage clients.
No real credentials, personal data or sensitive submissions should be sent
over HTTP. Host TLS setup and testing is a separate administrative step. The author
independently verified an HTTPS native X16 Meatloaf LOAD/RUN at
https://x16files.com/cgi-bin/hello.cgi.

### Troubleshooting

- Raw Perl source displayed or downloaded instead of a setup page: remove
  the uploaded script immediately and ask the provider to enable CGI.
- 403: confirm CGI is allowed and its executable permission is 755.
- 500: check the provider's CGI error log (cPanel Errors), shebang, Perl
  version, LF line endings and permissions; missing core modules may indicate
  a nonstandard Perl build.
- 404: check the site's CGI directory and exact lowercase upload name.
- Browser page works but connection check fails: redirects, access challenges,
  compression, missing Content-Length or an HTML error page can break LOAD.
  Ask the provider to preserve binary CGI output and exact lengths.
- Check passed but LOAD fails: verify device number, actual URL, DNS, network,
  client scheme support, and emulator trace. Use the direct URLs, not ML
  shortcodes unless you registered those yourself.

## Advanced author or account with shell access

Choose any of the [single-file CGI examples](STANDALONE-EXAMPLES.md)
or download them from [the portal](http://petsgi.org/shared-hosting/index.html#examples).
To build all curated examples from the extracted CPAN source archive:

    cpanm CGI::Tiny@1.003 Dispatch::Fu@1.07 Util::H2O@0.24 Util::H2O::More@0.4.6 App::FatPacker@0.010008
    perl tools/pack-examples.pl --output ./standalone

Install these build-only modules on the build machine. No modules beyond
standard Perl are required at runtime by the curated CGIs. A generic
single-file application generator is planned but not yet released;
tools/pack-examples.pl accepts only the reviewed shipped examples.
The standalone file services require a dedicated data directory, and
the full SQLite apps require additional modules/configuration.
See STANDALONE-EXAMPLES.md for individual downloads and instructions.
Optional CLI server check (core HTTP::Tiny; HTTPS requires suitable TLS modules):

    perl tools/check-hosting.pl http://YOUR-DOMAIN/cgi-bin/hello.cgi

On a module-capable shared account, install into a user-owned directory:

    cpanm --local-lib="$HOME/perl5" PETSGI

For a source checkout, install its dependencies and use the checkout's lib
directory. Use the absolute include path supplied by your host, not assumptions
about HOME under CGI.

## Read-only network file services

Keep data outside the public document root, in a dedicated account-owned
directory, not the entire home directory. Example PETdisk MAX CGI:

```perl
#!/usr/bin/env perl
use strict;
use warnings;
use lib '/home/ACCOUNT/perl5/lib/perl5';
use PETSGI;
use PETSGI::App::Files;
use PETSGI::Binding::PETdiskMax;

PETSGI->run(
    binding => PETSGI::Binding::PETdiskMax->new,
    app => PETSGI::App::Files->new(
        root => '/home/ACCOUNT/petsgi-files',
        profile => 'petdisk-max',
        read_only => 1,
    ),
);
```

Example Meatloaf CGI (verify the actual path mapping and firmware):

```perl
#!/usr/bin/env perl
use strict;
use warnings;
use lib '/home/ACCOUNT/perl5/lib/perl5';
use PETSGI;
use PETSGI::App::Files;
use PETSGI::Binding::Meatloaf;

PETSGI->run(
    binding => PETSGI::Binding::Meatloaf->new(
        header => 'MY C64 ARCHIVE',
        base_path => '/cgi-bin/meatloaf.cgi',
    ),
    app => PETSGI::App::Files->new(
        root => '/home/ACCOUNT/petsgi-files',
        profile => 'meatloaf',
        read_only => 1,
    ),
);
```

If using a separate rewrite-based layout, see examples/meatloaf.htaccess.example;
do not expose private files or enable writes simply to make the directory work.

## Full application deployment (advanced)

See [WEB-PORTAL.md](WEB-PORTAL.md), [PETDISK-FILE-SERVICE.md](PETDISK-FILE-SERVICE.md)
and the Deployment POD. The full reference portal is not a one-click deployment.
Configure its downloads, application support files, and CGI environment
separately. For native Meatloaf Santa/Guestbook, set PETSGI_MEATLOAF_URL to
the exact public CGI URL for each script and PETSGI_SANTA_DB or
PETSGI_GUESTBOOK_DB to the absolute, existing private SQLite file. Initialization
requires optional DBI/DBD::SQLite; write-enabled demos need private writable
data directories and are not authenticated applications.
Use `perl tools/build-web.pl --origin http://YOUR-DOMAIN` to generate portal
commands for your own origin. Registered reference shortcodes are suppressed
unless explicitly enabled; on a private CGI installation leave
PETSGI_DEMO_SHORTCODES unset. Keep original PET and serialcard applications
as separate deployments.

VPS/LAMP administrators can use Apache ScriptAlias and the reference
configuration in the Deployment POD. TLS provisioning, generic application
packaging and an HTML-to-native renderer are separate follow-up phases.
