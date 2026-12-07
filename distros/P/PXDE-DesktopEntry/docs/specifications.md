# How this library follows the standards

This work used these official standards, checked on 2026-12-06:

- [Desktop Entry 1.5](https://specifications.freedesktop.org/desktop-entry/latest/)
- [XDG Base Directory 0.8](https://specifications.freedesktop.org/basedir/latest/)
- [Desktop Menu 1.1](https://specifications.freedesktop.org/menu/latest/)

## Reading files

The reader keeps unknown fields and groups. It checks known field types.
It chooses translated text from the requested language, then tries less
specific forms before using the base text.

Both LF and CRLF line endings work. Comments may contain bytes that are not
UTF-8. Other text must be valid UTF-8. Repeated keys or groups are errors.

A file with `Hidden=true` can leave out the usual required fields. This lets
a small user file hide a system app. Broken actions are left out of the
action list. They do not make the main entry invalid.

## Reading Exec

The reader handles desktop-file escapes first, then command quotes.
It expands field codes only once. Values added by those codes stay intact.

It rejects unknown codes, broken quotes, and more than one file or URL code.
Codes that add several arguments must stand alone. Field codes inside quotes
are rejected because the standard does not define their result. `%%` still
works inside quotes to produce a percent sign.

A program must use a full path or a name with no slash. Relative paths such
as `./app` are rejected. A single-file code rejects more than one input;
the caller can launch once per file. Remote files must be downloaded or
converted by the caller.

## Choosing apps

The catalog uses the XDG folder order. It searches subfolders and builds IDs
from their paths. The first folder wins when an ID appears more than once.

The standard leaves one case open: `foo-bar.desktop` and `foo/bar.desktop`
in the same folder tree have the same ID. This library sorts their full
paths and chooses the first one. This gives the same result on each scan.

The catalog does not read menu XML or decide where categories belong.
It also does not look up icons in an icon theme.

## D-Bus support

D-Bus can pass launch requests to apps through `org.freedesktop.Application`.
The service name is the desktop filename without `.desktop`. To form the
object path, replace dots with slashes, add a leading slash, and replace
hyphens with underscores.

The requests are `Activate`, `Open`, and `ActivateAction`. This version does
not send them. A caller must choose `exec_fallback => 1` to use the app's
`Exec` field instead. That cannot work if the entry has no `Exec` field.
Startup notices and GPU hints can be read but are not acted on.

## Linux::Event support

The code was checked against Linux::Event 0.120 at commit
`2d729e0e1032c2267a2a55ed15a1a71d3e5a8dd8`.

- `Kernel::Process->spawn` starts apps and collects their exit status.
- `Kernel::Inotify` watches files and reports lost events.
- `Kernel::Timer` sets the short delay used to group file events.

These modules load only when starting apps or watching files. Tests use real
processes and inotify events. See [README.md](../README.md) for examples and
known limits.
