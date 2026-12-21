# Application directory and live views

Reference server: <http://petsgi.org/> (HTTP only). The portal is a static directory generated from `web/applications.json` and `web/devices.json` with `tools/build-web.pl`. It lists the actual shipped native demos, grouped by machine and interface; experimental Meatloaf entries are explicitly labeled. VIC-20, C64, C64 Ultimate and C128 test endpoints are listed separately from verified device support.

| Page | Purpose |
| --- | --- |
| / | Application directory, live views and legacy CGI links |
| /devices/ | Device directory and shareable upstream/maintainer overviews |
| /devices/petdisk-max/, /devices/meatloaf/, /devices/x16-serialcard/ | Device-specific I/O mapping, evidence, upstream and technical wiki links |
| /shared-hosting/ | Upload-only first CGI, download and connection checker |
| /x16/serialcard/ | X16 card, emulator, bootstrap PRG, per-app ZIP/PRG and CGI URLs |
| /pet40/petdisk-max/ | Physical PETdisk MAX and modified VICE, download configurations, BASIC commands, and upstream PHP link |
| /x16/meatloaf/ | Four registered shortcodes, native applications, direct URLs and IEC probes |
| /vic20/meatloaf/, /c64/meatloaf/, /c64u/meatloaf/, /c128/meatloaf/ | Initial hello, conference, status and diagnostics test endpoints; no hardware claim |
| /cgi-bin/web/santa.cgi | Read-only shared Santa ledger |
| /cgi-bin/web/guestbook.cgi | Read-only X16 guestbook |

The native CGI URLs still negotiate HTML information pages using an explicit HTML Accept header; the native transport is unchanged. The Santa and Guestbook pages query the existing private databases through SQLite read-only connections. They escape all record content, paginate, and accept only GET and HEAD. Their edit/sign links land on the native CGI's connection instructions. There is deliberately no HTML mutation form or browser authentication mechanism. The databases are public **demo** data, not a place for personal information. Only fictional child records and public guestbook messages belong in them.

To regenerate and stage the static files:

    perl tools/build-web.pl --origin http://your-host.example --output /tmp/petsgi-public

Use a root-level web deployment with /cgi-bin and /downloads, or adapt the paths for your host. The static site's CSS, image and template are included. Keep the CGI and matching libraries at the same relative layout as the source. Existing ZIP and PRG bundles must be placed in the web document root's downloads directory separately; the Perl distribution contains client build sources, not all externally distributed emulator binaries or demo archives. Copy the staged files into the document root without deleting the downloads directory. BrowserInfo derives the CGI's base URL from the actual request. See [Shared hosting](SHARED-HOSTING.md).

The homepage and read-only guestbook now link to both native signing clients.
The PET guide additionally provides a Guestbook CFG and Windows launcher,
the generated PRG and a separate downloadable complete Windows emulator ZIP. The ZIP includes the unmodified VICE beta 2 runtime, launcher, CFG, bootstrap PRG and instructions. See
[PET-GUESTBOOK.md](PET-GUESTBOOK.md) and the client README for its packaging.
The existing generic unit 8 file service is still available using the
original configuration.

The device catalog is maintained separately from the machine/application inventory. Each platform declares its device ID. Device pages link back to every associated machine guide and to the deeper [Network Devices wiki](https://github.com/oodler577/p5-PETSGI/wiki/Network-Devices). Keep device capabilities and emulator/physical evidence aligned in both places.
