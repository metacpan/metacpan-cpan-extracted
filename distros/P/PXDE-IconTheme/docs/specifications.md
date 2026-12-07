# Specification notes

- [Icon Theme 0.13](https://specifications.freedesktop.org/icon-theme/latest/)
- [Icon Naming 0.8.90](https://specifications.freedesktop.org/icon-naming/latest/)
- [XDG Base Directory 0.8](https://specifications.freedesktop.org/basedir/latest/)

The resolver follows directory order from index.theme, base directory
order, then PNG/SVG/XPM order. It treats Scalable as a size interval,
and Threshold as Size plus or minus Threshold. The published pseudocode
has inconsistent spellings and expressions for these types; the code
uses the intervals described by the metadata table, with distance in
physical pixels. Exact matches must have the requested scale.

The XDG user data location is included in addition to the older
HOME/.icons path. hicolor is searched after all non-hicolor parents.
The library makes no assumptions about the user's desktop settings.

Names supplied by applications are exact by default. Optional generic
fallback tries less specific names in the current theme before parents.
The library does not enforce the naming guidelines on installed application
IDs, which may contain uppercase characters.

The parser requires UTF-8, an Icon Theme first group, and the required
Name, Comment and Directories keys. Invalid individual directories are
skipped; the first metadata file is authoritative even if invalid.
Names are not localized or unescaped for display in this initial release.
Icon sidecar metadata and rendering are out of scope.

The five-second timestamp check runs only when a lookup or discovery
method is called; it is not a periodic poll. Inotify is opt-in and
observes visited directories and their ancestors. Changes outside those
paths (such as external symlink targets) may require explicit invalidation.
