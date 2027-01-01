# Short URLs on petsgi.org

All existing CGI paths and Meatloaf ML: registrations continue to work.
The reference Apache host maps explicit application names internally, with
optional .cgi extensions and case-insensitive application paths. The CGI
receives its existing query, HTTP method, range and path information.

| Interface | Preferred HTTP URL | Original path |
| --- | --- | --- |
| X16 serial card | http://petsgi.org/x16/santa | /cgi-bin/x16/serialcard/santa.cgi |
| Meatloaf | http://petsgi.org/ml/c128/santa | /cgi-bin/c128/meatloaf/santa.cgi |
| PETdisk MAX | http://petsgi.org/pet/santa | /cgi-bin/pet40/petdisk-max/santa.cgi |

Meatloaf machine names are vic20, c64, c64u, c128 and x16. Use the applications
listed by their platform in the portal. The X16 serialcard short names are
hello, catalog, files, wiki, pod, readings, conf, christmas, santa, guestbook
and talk. The original application basenames also work under /x16/.
PETdisk MAX uses petdisk, pilot, conference, santa, santa-write and guestbook.
PET device mappings omit the http:// prefix. The mappings do not move or
copy database files. Ordinary HTTP is supported especially for vintage
clients. HTTPS is available for modern clients without forcing a redirect.

    LOAD"HTTP://PETSGI.ORG/ML/C128/SANTA",8
    RUN

    LOAD"HTTP://PETSGI.ORG/ML/C128/SANTA/CACHE.PRG",8
    RUN

The opt-in REU region and cache behavior are unchanged. Complete a cache
session using its original root route. A short root embeds the short
follow-up location; an older root embeds the original location. Start a
fresh root session when switching between the two forms.

The Apache mapping can be generated with tools/build-short-aliases.pl.
The reference-only tools/deploy-short-urls.sh --apply installs the mapping
inside both existing vhosts, with a configuration backup, syntax check
and reload. Custom shared-hosting users can keep their normal /cgi-bin/
paths with no Apache changes. The portal builder keeps conventional CGI
paths when --origin points to a non-reference host.

No firmware or wire protocol changes. The Perl128 distribution is unchanged.

## Reference deployment verification (2026-12-28 Central)

- Apache configuration check and successful Certbot staging renewal.
- All 44 CGI mappings checked via HTTP and HTTPS, including uppercase paths
  and optional extensions. The original paths retain their response formats.
- All 11 distinct rebuilt serialcard launchers retrieved their initial native
  application in R49 serial-network emulation. X16 native IEC HTTP overlay
  also ran the short-route Hello World bootstrap.
- Modified VICE PETdisk MAX firmware retrieved the Santa program through
  the short route. PET Santa and Guestbook stat and bounded reads were
  checked over HTTP, without modifying the public records.
- C128 accelerated cache launcher and tagged page retrieval passed HEAD and
  512-byte Range reassembly, together with legacy routes and diagnostics.
- Physical device tests remain for the maintainer. No firmware was changed.
