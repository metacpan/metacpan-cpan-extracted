# PETSGI 0.002 post-conference handoff

The release stabilizes the demonstrated X16 serialcard and PET 4032 PETdisk MAX profiles, including the PET writable Santa proof of concept. Do not promise support for untested IEC configurations. X16 Meatloaf has an experimental CGI and protocol fixture tests, not an end-to-end machine demo.

## Source and release checklist

- Read AGENTS.md, ARCHITECTURE.md, BINDINGS.md and the deployment manual before editing framework code.
- Run `prove -lr t` with optional SQLite modules installed; also test without SQLite to keep the base installation usable.
- `perl tools/build-web.pl` regenerates the reference portal; edit the catalog/template, not just the generated pages.
- `dzil test` and `dzil build` build the CPAN candidate. Inspect MANIFEST and the archive before any PAUSE upload. Test from a fresh extraction with `perl Makefile.PL && make test`.
- Include all shipped CGI entry points, their MIT notices, source assets, the complete curated docs, dist.ini, cpanfile, MANIFEST.SKIP, client sources, portal HTML/template/assets and relevant tests.
- Do not ship live SQLite data, secrets, caches, virtual SD cards, proprietary third-party binaries or user-specific Wi-Fi settings.

## Reference hosting

`/var/www/petsgi/html` is the public document root and `/var/www/petsgi/cgi-bin` is the CGI directory. Its sibling `lib` and `server` contain code and app assets. `santa/good-list.sqlite`, `guestbook/guestbook.sqlite`, and `petdisk-files` remain private. Never initialize or reseed the live data to test a release. Set optional DB/root environment variables for copies. Preserve the existing download files and legacy flat CGI endpoints; the shipped native hierarchical CGIs are the maintained entry points. The wiki and the site application catalog should reflect the same supported profiles.

## Next release

Implement a shared-hosting deployment tool, with a dry-run plan, configurable home/document/CGI roots, Perl interpreter detection, dependency checks, safe non-overwrite defaults for data, generated per-host guides, and smoke checks. Add future machine/interface catalog entries only after repeatable native tests. Keep physical PETdisk MAX writes marked unverified. The CPAN maintainer chooses when to upload this release.

The additional PET Guestbook uses the shared X16 model, a native input editor,
sequential firmware PUT and a receipt PRG. Include its client sources,
CFG, launcher, live navigation and optional emulator proof. Its complete Windows runtime ZIP is deployed separately from the CPAN archive. Use tools/make-pet-guestbook-zip.py with the pinned upstream release archive. The 0.002 candidate remains
unpublished pending the maintainer's CPAN upload.
