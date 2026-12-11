# PETSGI for Commander X16

Use a serial-card-enabled X16 emulator with the R49 ROM. Put PETSGI-X16.PRG
Tested with the serial-network v0.2.1 overlay from
https://github.com/oodler577/x16-emulator/releases/tag/serial-network-v0.2.1.
and x16net.bin together in a dedicated writable device 8 folder. Run:

    x16emu -rom rom.bin -serialcard -fsroot . -prg PETSGI-X16.PRG -run

Press Enter at the URL prompt to open:

    http://89.40.31.51/cgi-bin/hello-world.cgi

Type another URL to use it for this run. At the greeting menu, press 1 to
fetch the server time, A for About, or Q to return to BASIC. The menu
requests the next page from the same host, port, and script path, replacing
the query with the next page. Each reading leads back to About.

Each successful GET stages the downloaded program as PETSGI-TMP.PRG on device
8. This name is reserved for the loader and overwritten on each successful
download. BASIC loads and runs that file automatically. Escape at the URL
prompt returns to BASIC. Use the emulator's Reset before launching another
program to restore the standard BASIC memory limit.

This build accepts plain HTTP URLs up to 190 characters, with an IPv4 address
or hostname and an optional port. The response must be an uncompressed HTTP
200 with Content-Type application/octet-stream, Content-Length of at most 4096,
and a complete X16 BASIC PRG starting at $0801. Only use endpoints whose
programs you intend to execute.

Build with Prog8 14.0-BETA3, 64tass, and an x16net checkout:

    make PROG8C=/path/to/prog8c X16NET=/path/to/x16net

The CGI source is cgi-bin/x16/serialcard/hello-world.cgi in the PETSGI source tree. Install
the CGI in cgi-bin, its readings directory beside it, and the Perl modules
in the sibling lib directory. Perl
dependencies are CGI::Tiny, Dispatch::Fu, and Util::H2O::More.

## Catalog pilot

Press Enter in the catalog build to open http://89.40.31.51/cgi-bin/catalog.cgi.
With the standard build, type that URL at the prompt. Build the catalog variant
with the same prerequisites by running `make catalog`. Its PRG is in
`.catalog/PETSGI-X16.PRG`. Choose the Systems category for Matrix Digital Rain or the SD card
example directory for the prebuilt BASIC greeting. Selecting a program launches
it. Relaunch PETSGI to browse again.

[Catalog scope and compatible programs](https://github.com/oodler577/p5-PETSGI/wiki/Catalog-Pilot)
