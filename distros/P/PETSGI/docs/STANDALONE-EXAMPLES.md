# Single-file PETSGI examples (0.003)

These are curated example CGI applications, not a general purpose fatpacker.
Download any example from the [shared-hosting directory](http://petsgi.org/shared-hosting/index.html#examples).
The owner independently uploaded the first starter to
[https://x16files.com/cgi-bin/hello.cgi](https://x16files.com/cgi-bin/hello.cgi)
and verified native Meatloaf LOAD/RUN over HTTPS on the X16 emulator.
This is evidence for that emulator/endpoint, not for all hardware or hosts.

## Deploy without shell access or CPAN

1. Download a CGI below. Keep the filename lowercase and LF line endings.
   Do not upload a PRG or ZIP as a CGI.
2. In your host's File Manager, upload to the CGI-enabled directory,
   usually public_html/cgi-bin. Set permission 755, not 777.
3. Open the actual URL using a browser. Follow the displayed machine-specific
   instructions. A plain CGI URL returns human-readable HTML for browsers;
   machine requests retain binary protocol responses.
4. Meatloaf: enable the device, type LOAD with the actual URL and device,
   then RUN. X16 default unit 10, other IEC examples unit 8. VIC-20 is
   unexpanded and C128 is native 40-column; hardware support is unverified.
   Serialcard: download the matching client ZIP and use U to set the new
   plain HTTP CGI URL; talk/music need loader 4. PETdisk MAX: use the
   host/path mapping in PETDISK.CFG and LOAD the named PRG on the unit.
   The Christmas Pilot is unit 11 (START or JINGLE).
5. For file services only, configure the directory as described below.
   All other examples contain their application, static assets (where
   needed) and reviewed non-core pure-Perl dependencies in the one file.

The source-download link and ?download=cgi redirect to the release copy
on the reference site. They **never return the installed CGI source**.
Private configuration stays private. Existing ?download=1 requests on
executable IEC endpoints return the generated native PRG, not Perl.
The reference server supports HTTPS and retains HTTP without redirects; use HTTP only for public data on
trusted networks. Use HTTPS where the actual device supports it. Hardware,
certificate validation and hosting support vary.

## Downloads

| Platform | Application | Single-file CGI |
| --- | --- | --- |
| x16/meatloaf | First X16 CGI | [hello.cgi](http://petsgi.org/downloads/standalone/hello.cgi) |
| x16/meatloaf | Hello World | [x16-hello.cgi](http://petsgi.org/downloads/standalone/x16-hello.cgi) |
| x16/meatloaf | Conference introduction | [x16-conference.cgi](http://petsgi.org/downloads/standalone/x16-conference.cgi) |
| x16/meatloaf | Server status | [x16-status.cgi](http://petsgi.org/downloads/standalone/x16-status.cgi) |
| x16/meatloaf | IEC read/write probe | [x16-diagnostics.cgi](http://petsgi.org/downloads/standalone/x16-diagnostics.cgi) |
| vic20/meatloaf | Hello World | [vic20-hello.cgi](http://petsgi.org/downloads/standalone/vic20-hello.cgi) |
| vic20/meatloaf | Conference introduction | [vic20-conference.cgi](http://petsgi.org/downloads/standalone/vic20-conference.cgi) |
| vic20/meatloaf | Server status | [vic20-status.cgi](http://petsgi.org/downloads/standalone/vic20-status.cgi) |
| vic20/meatloaf | IEC read/write probe | [vic20-diagnostics.cgi](http://petsgi.org/downloads/standalone/vic20-diagnostics.cgi) |
| c64/meatloaf | Hello World | [c64-hello.cgi](http://petsgi.org/downloads/standalone/c64-hello.cgi) |
| c64/meatloaf | Conference introduction | [c64-conference.cgi](http://petsgi.org/downloads/standalone/c64-conference.cgi) |
| c64/meatloaf | Server status | [c64-status.cgi](http://petsgi.org/downloads/standalone/c64-status.cgi) |
| c64/meatloaf | IEC read/write probe | [c64-diagnostics.cgi](http://petsgi.org/downloads/standalone/c64-diagnostics.cgi) |
| c64u/meatloaf | Hello World | [c64u-hello.cgi](http://petsgi.org/downloads/standalone/c64u-hello.cgi) |
| c64u/meatloaf | Conference introduction | [c64u-conference.cgi](http://petsgi.org/downloads/standalone/c64u-conference.cgi) |
| c64u/meatloaf | Server status | [c64u-status.cgi](http://petsgi.org/downloads/standalone/c64u-status.cgi) |
| c64u/meatloaf | IEC read/write probe | [c64u-diagnostics.cgi](http://petsgi.org/downloads/standalone/c64u-diagnostics.cgi) |
| c128/meatloaf | Hello World | [c128-hello.cgi](http://petsgi.org/downloads/standalone/c128-hello.cgi) |
| c128/meatloaf | Conference introduction | [c128-conference.cgi](http://petsgi.org/downloads/standalone/c128-conference.cgi) |
| c128/meatloaf | Server status | [c128-status.cgi](http://petsgi.org/downloads/standalone/c128-status.cgi) |
| c128/meatloaf | IEC read/write probe | [c128-diagnostics.cgi](http://petsgi.org/downloads/standalone/c128-diagnostics.cgi) |
| pet40/petdisk-max | Christmas Pilot and Jingle Bells | [pet-pilot.cgi](http://petsgi.org/downloads/standalone/pet-pilot.cgi) |
| x16/serialcard | Serialcard Hello World and readings | [x16-serial-hello-world.cgi](http://petsgi.org/downloads/standalone/x16-serial-hello-world.cgi) |
| x16/serialcard | Readings | [x16-serial-readings.cgi](http://petsgi.org/downloads/standalone/x16-serial-readings.cgi) |
| x16/serialcard | Conference Talk | [x16-serial-talk.cgi](http://petsgi.org/downloads/standalone/x16-serial-talk.cgi) |
| pet40/petdisk-max | PETdisk MAX PHP-protocol file service | [petdisk-files.cgi](http://petsgi.org/downloads/standalone/petdisk-files.cgi) |
| meatloaf | Meatloaf PHP-protocol file service | [meatloaf-files.cgi](http://petsgi.org/downloads/standalone/meatloaf-files.cgi) |
| x16/serialcard | Christmas music (Jingle Bells and Carol of the Bells) | [x16-serial-music.cgi](http://petsgi.org/downloads/standalone/x16-serial-music.cgi) |

## File services: the PHP protocol counterparts

The standalone CGI is the entire application code; files being served are
intentionally not embedded. These work-alikes use the existing PETSGI
Meatloaf and PETdisk MAX protocol bindings, not the original PHP code.
Upstream: [Meatloaf](https://meatloaf.cc/) and
[Bitfixer's petdisk.php](https://github.com/bitfixer/petdisk-max/blob/main/www/petdisk.php).
For the PET-specific implementation see PETDISK-FILE-SERVICE.md.

- Create a directory outside public_html, such as /home/ACCOUNT/petsgi-files.
  Put only approved files in it; never expose home directories, secrets or
  existing applications. Do not allow untrusted users to modify its contents.
- Edit the two configuration lines near the bottom of the downloaded CGI:
  replace /home/ACCOUNT/petsgi-files with the actual absolute path, or set the
  server-side PETSGI_ROOT environment variable. A missing directory returns
  HTTP 503 rather than serving the current working directory. Leave
  $allow_write = 0 (public service is read-only). If enabling writes explicitly,
  do so only on an access-controlled private server; neither file service
  provides authentication. Keep backups; do not set 777 permissions.
- PETdisk: upload petdisk-files.cgi, map unit 8 using
  8,YOUR-DOMAIN/cgi-bin/petdisk-files.cgi in PETDISK.CFG, then LOAD "$",8 /
  LIST and LOAD "HELLO",8 / RUN if you supplied a PET-compatible HELLO.PRG.
  HTTP tests: ?d=1&p=0 directory, ?file=HELLO.PRG&l=1 stat,
  ?file=HELLO.PRG&s=0&e=64 range. TIME remains a virtual resource.
- Meatloaf: upload meatloaf-files.cgi. Mount the directory URL ending in /
  using your firmware. For a compatible target PRG use
  LOAD"HTTP://YOUR-DOMAIN/CGI-BIN/MEATLOAF-FILES.CGI/HELLO.PRG",8 then RUN
  (unit 10 for the X16 test bench). Hosting must support CGI PATH_INFO.
  Direct GET of /HELLO.PRG preserves its bytes. No rewrite rules required
  for that CGI path; alternate pretty-URL rewrites are optional.
- These file services do not convert existing arbitrary PRGs between targets.
  The standalone x16-conference is the introductory menu only, without
  the full live conference disk. Christmas music is the melody-only subset
  of the full Christmas Edition. The PET pilot includes Jingle Bells.
  SQLite Santa/Guestbook, external catalogs/games, installed POD and online
  readers are normal multi-file/module deployments, not claimed portable.

## Advanced: generate from the CPAN source distribution

Extract PETSGI-0.003.tar.gz and change to its top directory.
The build script uses the explicitly reviewed dependency versions. Install
these on the **build machine**, not the upload-only account:

    cpanm CGI::Tiny@1.003 Dispatch::Fu@1.07 Util::H2O@0.24 Util::H2O::More@0.4.6 App::FatPacker@0.010008
    perl tools/pack-examples.pl --output ./standalone

This creates each named executable CGI in standalone/. Select one example
with --only x16-status. An existing output file is refused. The legacy
tools/pack-hello.pl still builds the first starter separately. The manifest
web/standalone-examples.json lists exact shipped sources and embedded static
assets. The build enforces reviewed versions and embeds original license
notices. It does not scan arbitrary projects or copy host configuration.
The source archive includes all necessary source and content; no DC VM
checkout, local databases, or runtime CPAN installation is necessary.
Use t/118 with PETSGI_TEST_PACKED_DIR pointing to the absolute output
directory to exercise all of the compiled CGI examples with only core
Perl libraries and isolated file fixtures. The ordinary CPAN tests do not
require App::FatPacker; the build tool is optional.

**A general-purpose tool for converting arbitrary PETSGI applications into
single-file CGI programs is planned, but has not yet been released.**
Pure-Perl closure, static content, configurable directories, and optional
XS (including SQLite) are different packaging cases.

If hosting your own public downloads, serve the unconfigured build outputs
as static attachments outside the executable CGI directory. Never enable
a download of an installed CGI with private settings. Published downloads
are tested on Perl 5.38.2; declared compatibility is Perl 5.16+, not a
guarantee on all old or minimal hosting Perl installations.
