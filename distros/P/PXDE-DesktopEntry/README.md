# PXDE::DesktopEntry

Read Linux `.desktop` files, find apps, and start them from Perl.
A desktop file holds an app's name, icon name, and start command.

Version **0.001** needs Linux and Perl **5.36 or newer**. It is written in
Perl and does not need X11, RmlUi, GTK, or GLib. It reads desktop files but
does not change them.

## Install and test

From the source directory:

```sh
perl Makefile.PL
make test
make install
```

Reading files and finding apps use only modules that come with Perl.
To start apps or watch for file changes, also install **Linux::Event 0.120
or newer**. Those tests skip when Linux::Event is not installed.

To require all tests:

```sh
cpanm 'Linux::Event@0.120'
PXDE_REQUIRE_ASYNC=1 make test
```

The tests use their own files in temporary folders. They do not need a
running desktop or any installed apps.

## Read a desktop file

```perl
use v5.36;
use PXDE::DesktopEntry;

my $entry = PXDE::DesktopEntry->new(
    file => '/usr/share/applications/example.desktop',
);
die join("\n", $entry->errors) unless $entry->valid;

say $entry->name;
say $entry->icon // 'No icon';
my @categories = $entry->categories;
my @argv = $entry->argv(files => ['/home/me/report.txt']);
```

Replace the example path with a file on your system. `icon` returns the icon
name or path from the file. It does not find or load the image.

You can also pass `text => $text` instead of `file`. Text may be UTF-8 bytes
or a Perl string. Use just one of these options.

If the file cannot be read, `new` throws an error. If its contents are not
valid, `new` returns an entry with `valid` set to false. `errors` lists the
problems. `diagnostics` also lists problems with extra actions, such as
“New Window.” A broken action does not hide an otherwise valid app.

## Read names and other details

| Method | Result |
| --- | --- |
| `name`, `generic_name`, `comment` | App name, general name, or description |
| `icon`, `type` | Icon name or path; entry type |
| `categories`, `keywords` | Lists of strings |
| `hidden`, `no_display` | Whether the entry is removed or left out of menus |
| `terminal`, `dbus_activatable` | Whether it uses a terminal or supports D-Bus |
| `file` | Full source path, or `undef` for text input |
| `id` | Desktop-file ID, set when a catalog finds the entry |

Names and other translated fields use your language settings. To choose a
language, pass `locale => 'fr_FR'` to `new`. The default checks `LC_ALL`,
`LC_MESSAGES`, then `LANG`. If none is set, it uses the base text.

Use `get('Name')` to read a known field. A list field returns an array
reference; `list('Categories')` returns a Perl list. Both methods accept
`group` and `locale` options. Missing fields return `undef` or an empty list.

`raw($key, $group)` reads a value without decoding its escapes. Its default
group is `Desktop Entry`. Spaces next to `=` have already been removed.
Unknown fields and groups are kept. `groups` and `keys($group)` list their
names in sorted order. There is no method to write a desktop file.

## Build a command

`argv` returns a Perl list of arguments. It does not run the command.
Spaces in a file name stay within one argument.

```perl
my @argv = $entry->argv;
my @with_files = $entry->argv(files => ['/tmp/one.txt', '/tmp/two.txt']);
my @with_url = $entry->argv(urls => ['https://example.org/']);
```

Use `files` or `urls`, not both. The desktop file's `Exec` field decides
which kind of input the app accepts:

| Code | Meaning |
| --- | --- |
| `%f`, `%F` | One local file, or a list of local files |
| `%u`, `%U` | One URL, or a list of URLs; local paths also work |
| `%c` | App name in the chosen language |
| `%i` | `--icon` and the app's icon value, if set |
| `%k` | Source desktop-file path, or an empty string |
| `%%` | One percent sign |

A command with `%f` or `%u` accepts one item. Call it once per item if you
have several. With no input, file and URL codes are removed. Arguments after
those codes are kept. The library does not download remote files.

Bad quotes and unknown field codes cause errors. Commands are not passed
through a shell. Text such as `$HOME` in a supplied file name stays literal.
The desktop file can still name a shell as the program it wants to run.

`argv` returns Perl strings. If you pass them to your own process API, you
must handle text encoding. `launch` handles this step for you.

## Use desktop actions

```perl
for my $id ($entry->actions) {
    say $entry->action_name($id);
    my @argv = $entry->argv(action => $id);
}
```

`actions` lists valid action IDs in file order. `action_icon($id)` reads an
action's icon. `launch(action => $id, ...)` starts that action.

## Find and search apps

```perl
use v5.36;
use PXDE::DesktopEntry::Catalog;

my $catalog = PXDE::DesktopEntry::Catalog->new;
say $_->id . ': ' . $_->name for $catalog->applications;
my @matches = $catalog->search('text editor');
```

The catalog searches these folders in order:

1. `$XDG_DATA_HOME/applications`, or `$HOME/.local/share/applications`.
2. Each `applications` folder in `$XDG_DATA_DIRS`.
3. If `XDG_DATA_DIRS` is empty or unset, use `/usr/local/share/applications`
   and `/usr/share/applications` for step 2.

Paths must be absolute, which means they start with `/`. Relative XDG paths
are ignored. Flatpak export folders work when they are in these XDG paths.
The library does not add extra search paths on its own.

Results are sorted by desktop-file ID. For example, `vendor/app.desktop`
has the ID `vendor-app.desktop`. If two files have the same ID, the first
search folder wins. A hidden or invalid user entry does not reveal the
system entry it replaced. Files that cannot be read are skipped and reported
by `errors`.

`applications` leaves out entries that are broken, hidden, marked NoDisplay,
or not apps. It also checks the current desktop and the `TryExec` program.
`search` checks names, comments, keywords, and categories. Every search word
must match; letter case does not matter.

`entry($id)` gets the chosen entry even if it is hidden or invalid.
`visible($entry)` checks whether an entry belongs in the app list.
`errors` returns a hash reference with file paths as keys and error text as
values. `refresh` scans the folders again.

To choose your own settings, pass these options to `new`:

| Option | Example | Purpose |
| --- | --- | --- |
| `data_dirs` | `['/my/data']` | Data folders; do not add `/applications` |
| `locale` | `'fr_FR'` | Language for translated fields |
| `desktop` | `'XFCE:PXDE'` | Desktop names to check, in order |
| `path` | `'/usr/bin:/bin'` | Where to look for `TryExec` programs |

Menu layout and icon-theme lookup belong to the app that uses this library.

## Start an app

```perl
use v5.36;
use PXDE::DesktopEntry;
use Linux::Event::Loop;

my $entry = PXDE::DesktopEntry->new(file => '/path/app.desktop');
my $loop = Linux::Event::Loop->new;
my $process = $entry->launch(
    loop => $loop,
    on_exit => sub ($process) {
        say 'Exit: ' . ($process->exit_code // 'stopped by a signal');
        $loop->stop;
    },
);
$loop->run;
```

`launch` returns a `Linux::Event::Kernel::Process`. The desktop file's `Path`
sets the new process's working folder. Your own process stays in its current
folder. Errors during setup are thrown before `launch` returns.

Keep the loop running until the child exits. Linux::Event collects its exit
status, so do not call `waitpid` for the same child. `on_exit` is optional.
Dropping your process variable does not stop this cleanup. Destroying the
loop does not kill the child.

For a terminal app, pass a command prefix such as
`terminal => ['xfce4-terminal', '--disable-server', '--execute']`.
Choose flags that fit your terminal. The process object tracks the terminal;
the app inside it may have a different lifetime.

`launch` accepts the `files`, `urls`, and `action` options from `argv`.
It also passes these options to Linux::Event:

- `stdin`, `stdout`, `stderr`
- `on_stdout`, `on_stderr`, `on_stdout_eof`, `on_stderr_eof`, `on_error`
- `env`

Input and output normally use the parent's streams. If you supply `env`, it
replaces the child's whole environment. Program lookup still uses the
parent's `PATH`. Use a full program path if that matters to your app.

Text is encoded with the process's current locale. You can set
`encoding => 'UTF-8'`. File names already stored as bytes are left alone.
An encoding error stops the launch before a child is started.

D-Bus is a service some apps use to receive launch requests. This version
does not send D-Bus requests. For a `DBusActivatable` app, set
`exec_fallback => 1` to use its `Exec` command instead. This needs a valid
`Exec` field. Hidden entries cannot be launched.

This version does not send startup notices or activation tokens, choose a
GPU, or download remote files.

## Watch for changes

```perl
use v5.36;
use Linux::Event::Loop;
use PXDE::DesktopEntry::Catalog;

my $loop = Linux::Event::Loop->new;
my $catalog = PXDE::DesktopEntry::Catalog->new;
$catalog->watch(
    loop => $loop,
    on_change => sub ($catalog, $changes) {
        say 'Added: ' . join(', ', $changes->{added}->@*);
        say 'Removed: ' . join(', ', $changes->{removed}->@*);
        say 'Updated: ' . join(', ', $changes->{updated}->@*);
    },
);
$loop->run;
```

The callback gets sorted ID lists for visible apps that changed. `refresh`
returns the same kind of hash. A new source file for an existing ID counts
as an update. Comment-only edits do not send a notice.

Each catalog can have one watcher. It owns the watcher, so you need not keep
the returned handle. Call `$catalog->unwatch` to stop. The handle also has
`active` and `cancel` methods. Dropping the catalog stops its watcher.

Watching starts with a fresh scan but does not send an initial notice.
Linux inotify then reports file changes. The watcher groups events for
50 ms; `coalesce => 0.02` changes that delay to 20 ms. It rereads changed
files and scans changed folders. It handles new folders, file replacement,
and symlink targets. If the event queue overflows, it does a recovery scan.
It does not keep scanning on a fixed schedule.

Changes to `TryExec` programs are not watched. Call `refresh` after such a
change. Make a new catalog when changing XDG paths or desktop settings.
Pass `locale` when you need a fixed language.

Watch setup errors are thrown. A later watch error stops the watcher and
throws, or calls `on_error => sub ($watch, $message) { ... }` if provided.
Errors from your callbacks pass back through the event loop.

## More help

Run `perldoc PXDE::DesktopEntry` or `perldoc PXDE::DesktopEntry::Catalog`
for the full method reference. The `examples` folder has small programs to
list, launch, and watch apps. From a source checkout, try:

```sh
perl -Ilib examples/catalog.pl
perl -Ilib examples/catalog.pl text editor
```

See the [specification notes](docs/specifications.md) and
[release guide](docs/release.md). The code uses the [MIT license](LICENSE).
