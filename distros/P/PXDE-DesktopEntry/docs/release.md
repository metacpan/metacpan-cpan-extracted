# Prepare version 0.001

This is the first release of PXDE::DesktopEntry. It needs Linux and Perl
5.36 or newer. Linux::Event 0.120 or newer is needed only to start apps or
watch for changes.

## Release notes

PXDE::DesktopEntry 0.001 reads Linux desktop files and helps Perl programs
find and start apps.

- Read UTF-8 text, translated names, lists, and desktop actions.
- Build command arguments without passing them through a shell.
- Find apps through XDG paths, with user files taking priority.
- Filter and search apps by their names and other details.
- Start apps with Linux::Event and collect their exit status.
- Watch app folders and symlink targets with inotify.

The library needs no GUI toolkit. It does not edit desktop files or resolve
icon themes. D-Bus launching is not included. Callers can choose to use an
app's Exec command instead.

## Build the release archive

Use a clean checkout of `main` with Linux::Event installed:

```sh
git switch main
git pull --ff-only
perl Makefile.PL
PXDE_REQUIRE_ASYNC=1 make test
PXDE_REQUIRE_ASYNC=1 make disttest
make dist
perl tools/check-dist.pl PXDE-DesktopEntry-0.001.tar.gz
```

If you already built this archive, move the old file aside before running
`make dist` again. The build will not overwrite an existing archive.

`make disttest` builds and tests a fresh copy of the package. The archive
check compares its contents with its file list. It also checks for stray
build files and Git files.

To test an install without changing your Perl setup:

```sh
stage_dir=$(mktemp -d)
make pure_install DESTDIR="$stage_dir"
perl tools/check-install.pl "$stage_dir"
```

## Publish when ready

Check that the `main` CI run passed on Perl 5.36, 5.40, and 5.44. Use the
release notes above when creating the GitHub release. Use tag `v0.001` for
the tested commit and attach `PXDE-DesktopEntry-0.001.tar.gz`.

Preparing the archive does not create a tag or a GitHub release. CPAN upload
is a separate step and still needs the project owner's explicit approval.
