# Release guide

Version: 0.002

The same source archive can be used for GitHub and CPAN.

## Build and check the archive

Start with a clean checkout of main. Use Linux and Perl 5.36 or newer.
Install Linux::Event 0.120 or newer to run all tests.

```sh
perl Makefile.PL
PXDE_REQUIRE_ASYNC=1 make test
podchecker lib/PXDE/IconTheme.pm lib/PXDE/IconTheme/Monitor.pm
PXDE_REQUIRE_ASYNC=1 make disttest
make dist
perl tools/check-dist.pl PXDE-IconTheme-0.002.tar.gz

stage=$(mktemp -d)
make pure_install DESTDIR="$stage"
perl tools/check-install.pl "$stage"
rm -rf -- "$stage"
```

The archive check compares the file list with MANIFEST and looks for
unwanted build files. The install check loads both modules from a
temporary install folder and tests a lookup.

Check that the CI jobs for Perl 5.36, 5.40, and 5.44 pass on the release
commit. Also check that the version in the module and Changes agree.

## Publish on GitHub

After the checks pass, make a tag named v0.002 at the release commit.
Create a GitHub release for that tag and attach PXDE-IconTheme-0.002.tar.gz.
Use the release notes below. Do not use GitHub's automatic source zip
as the CPAN archive.

## Publish on CPAN

Upload the same PXDE-IconTheme-0.002.tar.gz file using PAUSE.
The first upload of a new module may need the normal PAUSE indexing
and permission checks. Check the indexing report after upload.
Do not include MYMETA files, a generated Makefile, or blib in the archive.

## Release notes

PXDE::IconTheme 0.002 adds batch icon lookup for desktop applications.

- Use lookup_many to find several icons in one call.
- Reuse temporary directory listings to avoid repeated file checks.
- Keep the same icon search order, format rules, and cache invalidation.
- Add tests for matching individual lookup results and refreshing directory listings.

Requires Linux and Perl 5.36 or newer. File watching needs
Linux::Event 0.120 or newer.
