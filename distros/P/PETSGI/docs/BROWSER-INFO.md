# Human-readable CGI entry points

The shipped CGI examples now opt in to PETSGI::BrowserInfo, a small
CGI::Tiny-powered helper. It explains the application's purpose, gives
the matching platform/transport, client download, setup directions and
PETSGI CPAN, GitHub and documentation links.

A GET or HEAD of the bare CGI URL with explicit Accept: text/html shows
the information page. Query strings, nonempty PATH_INFO, non-GET/HEAD
methods, X-PETSGI-Loader requests and non-HTML requests go to the same
existing protocol code unchanged. No user-agent detection is used.

Example (placed after the script's library path, before the app setup):

    use PETSGI::BrowserInfo qw(browser_info);
    exit if browser_info(
        title => 'My PET application',
        description => 'An example of server-generated BASIC.',
        platform => 'pet40',
        device => 10,
        program => 'HELLO',
    );

An X16 serialcard app instead supplies platform => 'x16', client =>
'MYAPP.PRG' and download => '/downloads/MYAPP.zip' (serve this bundle
from your web document root, or use your actual download URL).
The Meatloaf platform has its own experimental compatibility notice.
The helper derives the host and CGI path from a validated CGI environment
and escapes displayed metadata. Configure the application's actual
program/client and ensure that linked assets and plain HTTP are available
on your deployment. BrowserInfo is optional, not part of the disk wire
protocol, and is intended for the distributed example CGIs. Legacy
server-only root scripts and the plain text hello.cgi diagnostic are
unchanged.

Examples on the reference deployment:

- http://89.40.31.51/cgi-bin/pet40/petdisk-max/santa.cgi
- http://89.40.31.51/cgi-bin/pet40/petdisk-max/pilot.cgi
- http://89.40.31.51/cgi-bin/x16/serialcard/christmas.cgi

The browser helper and both PET Santa entry points are included in
PETSGI 0.002. See [PET setup](PET-APPS.md) for read-only and writable
configurations and [MetaCPAN](https://metacpan.org/dist/PETSGI) for
published releases.

## Application directory and live data

The [demo homepage](http://89.40.31.51/) groups the native CGI links by
platform and interface. The native Santa and guestbook information pages
link to separately implemented, read-only HTML database views; their
edit/sign links point back to the native connection information.
See [WEB-PORTAL.md](WEB-PORTAL.md).
