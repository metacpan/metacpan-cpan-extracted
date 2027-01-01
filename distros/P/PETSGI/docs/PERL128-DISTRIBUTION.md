# Perl128 0.03 software distribution

Public browser catalog: https://petsgi.org/perl128.cgi. The plain HTTP
endpoint stays available for native Meatloaf LOADs without redirection.
Native C128 BASIC loads a menu (40 columns normally; respects 80-column
selection). The endpoint is read-only. Perl128 is an independent native
interpreter and needs no PETSGI runtime. No general PETSGI binding or
Meatloaf firmware behavior is changed.

## Upstream provenance

* Perl128 [v0.03](https://github.com/oodler577/perl128/releases/tag/v0.03),
  [wiki](https://github.com/oodler577/perl128/wiki), Artistic-1.0-Perl OR
  GPL-1.0-or-later; cc65 notices retained.
* p8vi [v0.7.0](https://github.com/p8ug/p8vi/releases/tag/v0.7.0),
  [source](https://github.com/p8ug/p8vi), 0BSD. The two C128 PRGs, optional
  OSCII font and documentation come directly from its published ZIP.
  No separate configuration file is supplied for these two builds.
* The three canonical executables PERL128.PRG, PERLDOC128.PRG and
  PROVE128.PRG must all come from 0.03. The chainloader verifies startup
  ABI 3 and program kind. Do not rename 0.02 utilities or mix releases.
  The original images and archive are byte-exact. Kit images add both
  editors, the font and long.pl/bad.pl SEQ examples using c1541.
  No old utility aliases or ROMs are distributed.

## Reproduce on the DC VM

From the PETSGI source checkout, with existing PETSGI dependencies,
Python 3, c1541 and GitHub network access:

```sh
python3 tools/perl128/prepare.py /tmp/perl128-assets
perl tools/build-web.pl
prove -lr t
sudo tools/perl128/deploy.sh /tmp/perl128-assets
python3 tools/perl128/verify.py /tmp/perl128-assets
python3 tools/perl128/verify.py /tmp/perl128-assets --url https://petsgi.org/perl128.cgi
```

Choose a fresh output directory. Both release archives are verified
against pinned upstream digests before extraction. The build verifies each
official PRG and disk image against upstream SHA256SUMS and the individual
GitHub asset, validates the ABI/kind signature, checks every exact name,
file type and payload from both original and enhanced disks, and emits a
download manifest. Deployment creates a root-owned release directory
outside the document root, atomically changes the current symlink, installs
the CGI and updates the portal pages. A scoped case-insensitive
ScriptAliasMatch permits uppercase Commodore BASIC paths. Existing CGI
routes on port 80 are unchanged. The browser catalog and SHA256SUMS
provide full download hashes. Use sha256sum -c SHA256SUMS when all listed
files have been downloaded.

### Reference HTTPS setup

The DC VM uses a Let's Encrypt certificate for petsgi.org. A separate
Apache TLS vhost mirrors the existing PETSGI vhost; port 80 is not
redirected. For initial deployment on this reference host:

```sh
# After DNS resolves to the reference server and TCP 80/443 are available:
sudo certbot certonly --webroot -w /var/www/petsgi/html -d petsgi.org
sudo tools/perl128/enable-https.sh
```

The script requires a certificate, enables the TLS vhost and arranges an
Apache reload on renewal. Keep the TLS vhost in sync with future changes
to the HTTP vhost; it refuses to overwrite a differing existing TLS
configuration. Private keys and ACME account files remain on the server.
Do not force HTTPS redirects for old clients. Physical firmware TLS
behavior is device-specific and has not been verified here.

## C128 use

```basic
LOAD"HTTP://PETSGI.ORG/PERL128.CGI",8
RUN
```

Use device 8 or the actual Meatloaf unit. Individual programs use the
absolute address flag, followed by RUN:

```basic
LOAD"HTTP://PETSGI.ORG/PERL128.CGI/PERL128.PRG",8,1
LOAD"HTTP://PETSGI.ORG/PERL128.CGI/PERLDOC128.PRG",8,1
LOAD"HTTP://PETSGI.ORG/PERL128.CGI/PROVE128.PRG",8,1
LOAD"HTTP://PETSGI.ORG/PERL128.CGI/P8VI-C128.PRG",8,1
LOAD"HTTP://PETSGI.ORG/PERL128.CGI/P8VI-C128X.PRG",8,1
```

Choose one LOAD at a time; a remote PRG alone does not install the
companion programs, manuals, tests or font.

Use a writable local copy of kit.d71 (1571) or kit.d81 (1581) for the
complete environment. Mount it on a disk emulator or write it to a spare
physical disk. For example, with a compatible PC IEC adapter and
[OpenCBM imgcopy](https://opencbm.trikaliotis.net/opencbm-23.html),
run imgcopy kit.d71 8 for the 1571 or imgcopy kit.d81 8 for the 1581.
This overwrites the target disk; confirm the device number and use
blank/spare media. Alternatively, use your usual disk-image transfer tool.

For p8vi 0.7.0, keep a writable kit on device 8 and put Meatloaf on a
different unit (e.g. 10). In native BASIC:

```basic
LOAD"PERL128.PRG",8,1
RUN
```

At the Perl128 prompt:

```text
perl -v
perl -e 'print 42;'
perl demo.pl Brett
perldoc -f print
prove -v basic.t
screen 80
screen 40
quit
```

Perl128 starts in 40 columns. It requires a trailing semicolon for this
inline Perl example; say is not implemented. The boot drive must hold
all three matching programs; device 9 or 9:demo.pl selects another source
drive if needed. The boot drive remains the chainloader's program drive.

After quitting Perl128, LOAD"P8VI-C128.PRG",8,1 and RUN (or use the C128x
PRG, with oscii.fnt on the disk). The 40/80 DISPLAY key selects the
display. In p8vi, press physical ESC for normal mode, then the dedicated
unshifted colon key, and enter the commands in lowercase followed by RETURN:

```text
:e hello.pl
:set ascii
:set lf
```

Press i, type print 42;, press physical ESC and confirm the INSERT
indicator disappears. RUN/STOP is an alternate escape key in the editor,
not a requirement. Enter :w, wait for the filename/byte-count confirmation and then :q.
The smaller C128 build has :@$ for the disk directory; C128x omits it.
In BASIC, DIRECTORY should show hello.pl as SEQ. Keep room for p8vi.tmp and
allow disk writes to complete. Boot Perl128 again and enter perl hello.pl.
Source must be ASCII SEQ, no load address or BOM, at most 8191 bytes.
Save and quit p8vi before running Perl128 because both can use bank 1.

## Meatloaf shortcodes

Proposed mappings are managed by the upstream shortcode service. Use
python3 tools/perl128/check-shortcodes.py after registering them;
append --publish to list only verified shortcodes on the catalog.
Do not claim physical board compatibility from HTTP tests.

## Verification on the DC VM (2026-12-23)

* Passed 38 PETSGI test files (2,983 assertions); after the final menu and
  instruction edits, the portal and distribution tests passed again.
* Verified all 42 public downloads over HTTP and HTTPS (GET body hashes,
  HEAD lengths, range boundaries, browser/native negotiation, rejection
  of writes and old utility names). HTTP was not redirected.
* Host-side replay of the existing Meatloaf range-reading routine
  reconstructed the menu, three native programs, both editor PRGs and
  font byte-for-byte. Replayed all file/directory sectors of both original
  disks (211 each) and both kit disks (498 each) over HTTP. The menu and
  all three native programs also matched over HTTPS. This is not a
  physical ESP32/IEC bus test.
* Stock VICE x128 tested the final menu navigation and help in both
  columns, plus the 0.03 kit chainloader, standalone POD/TAP utilities,
  cross-drive source files, positive and negative TAP fixtures, display
  switching and return to BASIC.
* The shortcode service returned correct bytes and ranges for PERL128MENU,
  PERL128 and P8VI128. The remaining proposed aliases were not available
  at verification time. Only working aliases appear in the CGI catalog.
* The p8vi binaries and font are the unchanged verified upstream 0.7.0
  files; no editor changes or new physical-keyboard claims were made.
