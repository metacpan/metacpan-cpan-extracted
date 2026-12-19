# PETSGI for Commander X16

Use a serial-card-enabled X16 emulator with the R49 ROM. Tested with
the serial-network v0.2.1 overlay from
https://github.com/oodler577/x16-emulator/releases/tag/serial-network-v0.2.1.
Put PETSGI-X16.PRG and x16net.bin together in a dedicated writable device 8 folder. Run:

    x16emu -rom rom.bin -serialcard -fsroot . -prg PETSGI-X16.PRG -run

Press Return on the application welcome screen to Enter:

    http://89.40.31.51/cgi-bin/x16/serialcard/hello-world.cgi

Press U to enter another HTTP URL; blank Return or Escape cancels the edit.
The next welcome screen shows the selected URL before you connect. At the greeting menu, press 1 to
fetch the server time, A for About, or Q to return to BASIC. The menu
requests the next page from the same host, port, and script path, replacing
the query with the next page. Each reading leads back to About.

Each successful GET stages the downloaded program as PETSGI-TMP.PRG on device
8. This name is reserved for the loader and overwritten on each successful
download. BASIC loads and runs that file automatically. Q or Escape on the welcome screen returns to BASIC without connecting. Use the emulator's Reset before launching another
program to restore the standard BASIC memory limit.

This build accepts plain HTTP URLs up to 190 characters, with an IPv4 address
or hostname and an optional port. The response must be an uncompressed HTTP
200 with Content-Type application/octet-stream, an exact Content-Length,
and a supported launch profile. Interactive BASIC pages start at $0801
and fit within 4,096 bytes. Loader 4 can stage a compatible single-SYS
standalone PRG up to 38,657 bytes including its load address. Data assets
up to 524,288 bytes are saved separately and never run. Only use endpoints whose
programs you intend to execute.

Build with Prog8 14.0-BETA3, 64tass, and an x16net checkout:

    make PROG8C=/path/to/prog8c X16NET=/path/to/x16net

The CGI source is cgi-bin/x16/serialcard/hello-world.cgi in the PETSGI source tree. Install
the CGI at that path under a common root. Keep its readings in
server/x16/apps/hello-world/readings under the same root and the Perl
modules in lib or the installed Perl library. The CGI uses CGI::Tiny,
Dispatch::Fu and Util::H2O::More.

## Catalog pilot

Press Enter in the catalog build to open http://89.40.31.51/cgi-bin/x16/serialcard/catalog.cgi.
With the hello-world build, use U to edit the URL. Build the catalog variant
with the same prerequisites by running `make catalog`. Its PRG is in
`.catalog/PETSGI-X16.PRG`. Choose the Systems category for Matrix Digital Rain or the SD card
example directory for the prebuilt BASIC greeting. Selecting a program launches
it. Relaunch PETSGI to browse again.

[Catalog scope and compatible programs](https://github.com/oodler577/p5-PETSGI/wiki/Catalog-Pilot)


## X16 Files

Run `make -B x16files` and package
`.x16files/PETSGI-X16FILES.PRG` together with the matching `x16net.bin`.
The default URL is http://89.40.31.51/cgi-bin/x16/serialcard/x16files.cgi.
Use a fresh writable directory, particularly when updating from loader 3.
The standalone PRG replaces the resident PETSGI loader after a successful
complete download. Reset or start a new emulator to browse again.

## Christmas Edition

Run make christmas and package .readers/christmas/PETSGI-CHRISTMAS.PRG
with the matching x16net.bin. Enter opens the Christmas CGI. Use R49,
65C02 at 8 MHz, 2 MB of banked RAM and -serialcard in a fresh writable
run directory. The themed hub includes generated music, reading pages,
the existing X16 Files catalog and reviewed multi-file downloads.
See [Christmas Edition](../../../docs/CHRISTMAS.md).

## Santa's Good List

Build with make santa. Package .readers/santa/PETSGI-SANTA.PRG with matching x16net.bin.
The form-enabled loader adds bounded POST bodies while retaining loader 4 GET and asset handling.
See [Santa Good List](../../../docs/SANTA.md).

## Anatomy of an application and its launcher

A runnable X16 application is the app-specific PRG and matching x16net.bin
in a ZIP, plus its corresponding CGI on the server. There is no universal
PETSGI client UI. The local launcher displays the app's own title, short
introduction, palette, destination and Enter/Quit choices; it is not the
application's page renderer. After Enter, tokenized BASIC and any assets
come from the CGI. Subsequent requests do not show the local welcome screen.

The shared implementation is loader.p8. The Perl build-time profile table
configure-loader.pl supplies a title, two description lines, a motif,
colors, the endpoint name and the existing optional build switches. The
profile text must fit the 40-column screen (38 ASCII characters maximum).
Add a new profile and explicit Makefile target for a new application; use
the existing CGI separation and test its actual target/access method.
Run make launchers to build all eleven profiles. Package the correct PRG,
driver and start instructions; do not substitute another app's PRG.
The welcome is local, so users must download a new ZIP to see changes to it.

## Christmas Guestbook

Build with make guestbook. Package .readers/guestbook/PETSGI-GUESTBOOK.PRG
and matching x16net.bin. The form-enabled launcher opens guestbook.cgi.
See [Guestbook](../../../docs/GUESTBOOK.md).
