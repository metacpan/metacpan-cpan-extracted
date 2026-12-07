# PXDE::IconTheme

Find icon files in Linux desktop themes.

Desktop apps often ask for an icon by name, such as `folder`.
PXDE::IconTheme turns that name into a path to an image file. It can
also check absolute icon paths from desktop files. It does not load,
resize, or draw images.

Use it in an app launcher, panel, file manager, or any Perl program
that needs Linux icons. It works without a running desktop.

## Requirements

- Linux and Perl 5.36 or newer.
- No required non-core Perl modules.
- Linux::Event 0.120 or newer, only if you want file watching.

There are no X11, RmlUi, GTK, GLib, or PXDE::DesktopEntry dependencies.

## Install

From the source directory:

```sh
perl Makefile.PL
make test
make install
```

The tests create their own temporary icon themes. They do not use
your desktop or its installed icons.

To run the optional file watching tests, install Linux::Event first:

```sh
cpanm 'Linux::Event@0.120'
PXDE_REQUIRE_ASYNC=1 make test
```

The environment variable makes missing optional test dependencies an
error instead of a skip.

## Find an icon

```perl
use v5.36;
use PXDE::IconTheme;

my $icons = PXDE::IconTheme->new(theme => 'Tango');

my $path = $icons->lookup('folder', size => 32);
say $path // 'No icon found';
```

On a system with Tango installed, this may return:

```text
/usr/share/icons/Tango/32x32/places/folder.png
```

Use a theme installed on your computer. Theme names are case sensitive.
If you do not choose a theme, the library uses hicolor. It does not read
your desktop settings.

A missing icon returns undef. Your program can show a placeholder
instead. A path does not guarantee that the image itself is valid, so
your image loader should still handle errors.

### Find several icons at once

```perl
my $paths = $icons->lookup_many(['folder', 'utilities-terminal'], size => 32);
say $paths->{folder} // 'No icon found';
```

The result maps each requested name to a filename or undef. Batch lookup
uses temporary directory listings during the call to reduce repeated
file checks. It follows the same rules as individual lookups.

### High-DPI screens

```perl
my $path = $icons->lookup('folder', size => 32, scale => 2);
```

Size means the logical size. Scale means how many physical pixels
make up one logical pixel. Size 32 with scale 2 means 64 physical pixels.
The library prefers a directory with the right scale and size.

### Limit the image formats

PNG, SVG, and XPM are supported as filenames. Your image loader may
not support them all.

```perl
my $icons = PXDE::IconTheme->new(
    theme   => 'Tango',
    formats => ['png'],
);

my $path = $icons->lookup('folder', size => 32);
```

Or change the allowed formats for just one lookup:

```perl
my $path = $icons->lookup('folder', formats => ['png', 'svg']);
```

The format list is a filter, not a preference order. PNG is checked
first, then SVG, then XPM, within each candidate folder.

### Use a desktop file

```perl
use PXDE::DesktopEntry;

my $entry = PXDE::DesktopEntry->new(
    file => '/usr/share/applications/example.desktop',
);
die join("\n", $entry->errors) unless $entry->valid;

my $path = $icons->lookup($entry->icon, size => 32);
```

Replace the example path with a desktop file on your system.
The icon field may be an icon name or an absolute filename. Both
work with lookup. Absolute files are checked directly; the requested
size and scale do not change their paths. A file must be readable
and have an allowed extension.

PXDE::DesktopEntry is a separate, optional library.

## Find installed themes

```perl
for my $id ($icons->themes) {
    my $info = $icons->theme_info($id);
    next unless $info && !$info->{hidden};
    say "$id: $info->{name}";
}
```

The theme ID is its folder name. The display name is read from
index.theme. Hidden themes are still usable, but are often left out
of theme choosers.

Theme info also includes the description, index path, parent theme
names, and the available icon directories and sizes. See the POD for
the full list of fields. This release does not translate display names
or decode their escape sequences.

## Where the library looks

Default search folders, in order:

| Folder | Purpose |
| --- | --- |
| $HOME/.icons | Older user themes |
| $XDG_DATA_HOME/icons | User themes; defaults to ~/.local/share/icons |
| $XDG_DATA_DIRS with /icons added | Shared themes; defaults to /usr/local/share/icons and /usr/share/icons |
| /usr/share/pixmaps | Loose icons |

XDG_DATA_DIRS is a colon-separated list. Empty or unset variables use
their defaults. Relative environment paths are ignored.

You can see the actual search paths:

```perl
say for $icons->paths;
```

Or replace the entire list with your own absolute folders:

```perl
my $icons = PXDE::IconTheme->new(
    theme => 'Example',
    paths => ['/home/me/icons', '/usr/share/icons'],
);
```

A theme can have files in more than one search folder. The first
index.theme found describes the whole theme. A broken first index
does not fall back to a lower priority index. Bad directory entries
are skipped.

### Theme inheritance

A theme may list other themes as parents. If an icon is missing, the
library follows this order:

1. The selected theme.
2. Its parents, in the order listed in the theme index, including their parents.
3. The hicolor fallback theme, if installed.
4. Loose icon files in the search folders.

Missing parents and loops in the parent list do not stop the search.
An icon in the selected theme wins even if a parent has a closer size.

### Size matching

A theme index describes three types of folders:

| Type | Meaning |
| --- | --- |
| Fixed | One size, such as 32 pixels |
| Scalable | A range of sizes, such as 16 to 128 |
| Threshold | A size with some room on either side |

The library first looks for the right logical size and scale.
If no icon matches, it looks for the closest physical size within
that theme. Equal matches use the index folder order, search path
order, and format order.

### Generic icon names

Names are exact by default. Use the name without adding an extension.
Mixed-case application IDs are allowed. For device icons you can opt
in to shorter dash-separated names:

```perl
my $path = $icons->lookup('input-mouse-usb', generic => 1);
```

This can try input-mouse and input after input-mouse-usb, within each
theme before moving to a parent. Leave this off for application icons
and other names that should match exactly.

## Cache and file changes

The library saves theme data and named lookup results in memory. It
also saves misses, so it does not keep searching for the same missing
icon. To clear all saved results:

```perl
$icons->invalidate;
```

The next lookup reads the files again. Without file watching, the
library checks timestamps on search folders and known theme roots
on demand, at most once every five seconds during normal use. There
is no background polling. Changes deep in a theme may not update
these timestamps. Use invalidate for immediate updates.

### Watch for changes with Linux::Event

```perl
use Linux::Event::Loop;

my $loop = Linux::Event::Loop->new;

my $watch = $icons->watch(
    loop => $loop,
    on_change => sub ($icons) {
        say $icons->lookup('folder') // 'No icon';
    },
);

$loop->run;
```

File watching uses Linux inotify. It watches the search paths,
known theme folders, and icon folders used by lookups. It also
watches existing parent folders so it can detect new folders.
It does not scan all the icons in a theme.

A short one-shot timer groups nearby changes, then the library clears
its cache and calls on_change. Your app can use that notice to refresh
its icons. The callback can run even if none of your visible icons
changed.

The default grouping time is 0.05 seconds (50 milliseconds). Set
coalesce to change it. The optional on_error callback receives the
watch handle and a message. A watch error stops the watcher.

External symlink targets and absolute icon paths outside the search
paths are not watched separately. Absolute paths are checked each
time you look them up.

To stop watching:

```perl
$icons->unwatch;
# Or:
$watch->cancel;
```

You can still look up icons and start a new watcher later.

## API at a glance

| Method | Result or action |
| --- | --- |
| new | Create a resolver |
| lookup | Find a filename or return undef |
| lookup_many | Find filenames for several icon names |
| themes | List installed theme IDs |
| theme_info | Read a copy of a theme's details, or undef |
| theme | Get the selected theme ID |
| paths | List the resolver's search folders |
| default_paths | List default search folders |
| invalidate | Clear the cache |
| watch | Start file watching and return a handle |
| unwatch | Stop file watching |

See the full POD for options, defaults, return values and errors:

```sh
perldoc -Ilib PXDE::IconTheme
perldoc -Ilib PXDE::IconTheme::Monitor
```

## Try the examples

Run these from the source directory:

```sh
perl -Ilib examples/themes.pl
perl -Ilib examples/lookup.pl folder Tango 32
perl -Ilib examples/lookup.pl folder Tango 32 2
perl -Ilib examples/watch.pl folder Tango
```

The last example needs Linux::Event. Replace Tango with your theme.
On XFCE you can check your active icon theme using:

```sh
xfconf-query -c xsettings -p /Net/IconThemeName
```

The library itself has no XFCE dependency.

## Specifications and limits

See [specification notes](docs/specifications.md) for the search rules.
This release resolves filenames only. It does not read desktop settings,
load images, read icon sidecar metadata, or draw icons.

## Report a bug

Use the [GitHub issue tracker](https://github.com/haxmeister/perl-PXDE-IconTheme/issues).
Include your Perl version, theme name, icon name, size, and scale.

## License

MIT. Copyright 2026 Joshua S. Day.
