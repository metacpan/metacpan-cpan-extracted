package PXDE::IconTheme;
use v5.36;
use Carp qw(croak);
use Encode qw(decode FB_CROAK);
use File::Basename qw(dirname);
use File::Spec;
use Storable qw(dclone);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);

our $VERSION = '0.002';

sub _absolute ($path) {
    defined($path) && !ref($path) && $path =~ m{\A/} && $path !~ /\0/;
}
sub _theme_name ($name) {
    defined($name) && !ref($name) && $name =~ /\A[A-Za-z0-9_.+-]+\z/
        && $name ne '.' && $name ne '..';
}
sub _directory ($path) {
    defined($path) && length($path) && $path !~ /[\x00-\x1f\\]/
        && !grep { $_ eq '' || $_ eq '.' || $_ eq '..' } split m{/}, $path, -1;
}
sub _positive ($n) {
    defined($n) && !ref($n) && $n =~ /\A[0-9]{1,9}\z/ && $n > 0;
}
sub _unique (@items) {
    my %seen;
    return grep { !$seen{$_}++ } @items;
}

sub default_paths ($class) {
    my $home = $ENV{HOME};
    my $data = $ENV{XDG_DATA_HOME};
    $data = _absolute($home) ? "$home/.local/share" : undef
        unless defined($data) && length($data);
    my $dirs = $ENV{XDG_DATA_DIRS};
    $dirs = '/usr/local/share:/usr/share' unless defined($dirs) && length($dirs);
    return _unique(
        (_absolute($home) ? ("$home/.icons") : ()),
        (map { File::Spec->catdir($_, 'icons') }
            grep { _absolute($_) } ($data, split /:/, $dirs)),
        '/usr/share/pixmaps',
    );
}

sub new ($class, %opts) {
    my $theme = delete($opts{theme}) // 'hicolor';
    croak 'Invalid theme name' unless _theme_name($theme);
    my $paths = delete($opts{paths}) // [$class->default_paths];
    croak 'paths must be an array reference of absolute paths'
        unless ref($paths) eq 'ARRAY' && !grep { !_absolute($_) } @$paths;
    my $formats = _formats(delete($opts{formats}) // [qw(png svg xpm)]);
    croak 'Unknown options: ' . join(', ', sort keys %opts) if %opts;
    return bless {
        theme => $theme, paths => [_unique(map { File::Spec->canonpath($_) } @$paths)],
        formats => $formats, metadata => {}, results => {}, stamps => {}, watched => {},
    }, $class;
}

sub _formats ($formats) {
    croak 'formats must be a nonempty array reference of png, svg or xpm'
        unless ref($formats) eq 'ARRAY' && @$formats &&
            !grep { !defined($_) || ref($_) || $_ !~ /\A(?:png|svg|xpm)\z/ } @$formats;
    my %allowed = map { $_ => 1 } @$formats;
    return [grep { $allowed{$_} } qw(png svg xpm)];
}

sub theme ($self) { $self->{theme} }
sub paths ($self) { $self->{paths}->@* }

sub _stamp ($path) {
    my @st = Time::HiRes::stat($path);
    return @st ? join(':', @st[0,1,9,10]) : '';
}
sub _track ($self, $path) {
    return if exists $self->{watched}{$path};
    $self->{watched}{$path} = 1;
    $self->{monitor}->_track($path) if $self->{monitor};
}
sub _top ($self, $path) {
    $self->_track($path);
    $self->{stamps}{$path} //= _stamp($path);
}
sub _fresh ($self) {
    my $now = clock_gettime(CLOCK_MONOTONIC);
    return if defined($self->{last_check}) && $now - $self->{last_check} < 5;
    $self->{last_check} = $now;
    $self->_top($_) for $self->paths;
    for my $path (keys $self->{stamps}->%*) {
        my $stamp = _stamp($path);
        if ($stamp ne $self->{stamps}{$path}) {
            $self->invalidate;
            last;
        }
    }
}
sub invalidate ($self) {
    $self->{metadata} = {};
    $self->{results} = {};
    $self->{stamps} = {};
    delete $self->{last_check};
    %{$self->{batch_dirs}} = () if $self->{batch_dirs};
    return;
}

sub _read_index ($file) {
    open my $fh, '<:raw', $file or return;
    my $raw = do { local $/; <$fh> };
    close $fh;
    return unless defined $raw;
    my $text = eval { decode('UTF-8', $raw, FB_CROAK) };
    return if $@;
    my (%groups, $group);
    for my $line (split /\n/, $text) {
        $line =~ s/\r\z//;
        next if $line =~ /\A\s*(?:#|\z)/;
        if ($line =~ /\A\s*\[([^\[\]\x00-\x1f]+)\]\s*\z/) {
            $group = $1;
            return if !%groups && $group ne 'Icon Theme';
            return if exists $groups{$group};
            $groups{$group} = {};
        }
        elsif (defined($group) && $line =~ /\A\s*([^=\s]+)\s*=\s*(.*?)\s*\z/) {
            return if exists $groups{$group}{$1};
            $groups{$group}{$1} = $2;
        }
        else { return }
    }
    return \%groups;
}
sub _list ($value) {
    return () unless defined $value;
    return grep { length } map { s/\A\s+|\s+\z//gr } split /,/, $value;
}
sub _range ($dir, $kv) {
    return unless $kv && _positive($kv->{Size});
    my $size = 0 + $kv->{Size};
    my $scale = $kv->{Scale} // 1;
    return unless _positive($scale);
    my $type = $kv->{Type} // 'Threshold';
    my ($min, $max) = ($size, $size);
    if ($type eq 'Scalable') {
        ($min, $max) = ($kv->{MinSize} // $size, $kv->{MaxSize} // $size);
        return unless _positive($min) && _positive($max) && $min <= $size && $size <= $max;
    }
    elsif ($type eq 'Threshold') {
        my $threshold = $kv->{Threshold} // 2;
        return unless $threshold =~ /\A[0-9]{1,9}\z/;
        ($min, $max) = ($size - $threshold, $size + $threshold);
    }
    elsif ($type ne 'Fixed') { return }
    return { dir => $dir, size => $size, scale => 0+$scale, type => $type,
        min => 0+$min, max => 0+$max, context => $kv->{Context} };
}

sub _metadata ($self, $name) {
    return $self->{metadata}{$name} if exists $self->{metadata}{$name};
    my $file;
    for my $root ($self->paths) {
        my $dir = "$root/$name";
        $self->_top($dir);
        $file //= "$dir/index.theme" if -f "$dir/index.theme";
    }
    my $result;
    if (defined $file) {
        my $groups = _read_index($file);
        my $head = $groups ? $groups->{'Icon Theme'} : undef;
        if ($head && defined($head->{Name}) && length($head->{Name})
            && exists($head->{Comment}) && exists($head->{Directories})) {
            my @dirs;
            for my $dir (_unique(_list($head->{Directories}), _list($head->{ScaledDirectories}))) {
                next unless _directory($dir);
                my $range = _range($dir, $groups->{$dir});
                push @dirs, $range if $range;
            }
            $result = {
                id => $name, name => $head->{Name}, comment => $head->{Comment},
                hidden => ($head->{Hidden} // '') eq 'true' ? 1 : 0,
                index => $file, inherits => [grep { _theme_name($_) } _list($head->{Inherits})],
                directories => \@dirs,
            };
        }
    }
    return $self->{metadata}{$name} = $result;
}
sub theme_info ($self, $name = $self->{theme}) {
    croak 'Invalid theme name' unless _theme_name($name);
    $self->_fresh;
    my $info = $self->_metadata($name);
    return $info ? dclone($info) : undef;
}
sub themes ($self) {
    $self->_fresh;
    my %names;
    for my $root ($self->paths) {
        opendir my $dh, $root or next;
        for my $name (readdir $dh) {
            next unless _theme_name($name) && -d "$root/$name";
            $names{$name} = 1;
        }
        closedir $dh;
    }
    return grep { $self->_metadata($_) } sort keys %names;
}
sub _walk ($self, $name, $seen, $out) {
    return if $name eq 'hicolor' || $seen->{$name}++;
    my $meta = $self->_metadata($name) // return;
    push @$out, $meta;
    $self->_walk($_, $seen, $out) for $meta->{inherits}->@*;
}
sub _chain ($self) {
    my (@out, %seen);
    $self->_walk($self->{theme}, \%seen, \@out);
    my $fallback = $self->_metadata('hicolor');
    push @out, $fallback if $fallback;
    return @out;
}
sub _in_directory ($self, $dir, $name, $formats) {
    $self->_track($dir);
    my $names;
    if (my $batch = $self->{batch_dirs}) {
        if (!exists $batch->{$dir}) {
            # A listing is only a negative filter. Keep the normal file
            # checks for hits and for directories that cannot be read.
            my $listing;
            if (opendir(my $dh, $dir)) {
                local $! = 0;
                my @files = readdir $dh;
                $listing = { map { $_ => 1 } @files } unless $!;
                closedir $dh;
            } elsif ($!{ENOENT} || $!{ENOTDIR}) {
                $listing = {};
            }
            $batch->{$dir} = $listing;
        }
        $names = $batch->{$dir};
    }
    for my $ext (@$formats) {
        next if defined($names) && $name !~ /[^\x00-\x7f]/ && !exists $names->{"$name.$ext"};
        my $file = "$dir/$name.$ext";
        return $file if -f $file && -r _;
    }
    return;
}
sub _in_theme ($self, $meta, $name, $size, $scale, $formats) {
    my ($best, $distance);
    my $pixels = $size * $scale;
    # Directory order precedes base path and format order.
    for my $dir ($meta->{directories}->@*) {
        next unless $dir->{scale} == $scale && $size >= $dir->{min} && $size <= $dir->{max};
        for my $root ($self->paths) {
            my $file = $self->_in_directory("$root/$meta->{id}/$dir->{dir}", $name, $formats);
            return $file if defined $file;
        }
    }
    for my $dir ($meta->{directories}->@*) {
        my ($lo, $hi) = map { $_ * $dir->{scale} } ($dir->{min}, $dir->{max});
        my $d = $pixels < $lo ? $lo - $pixels : $pixels > $hi ? $pixels - $hi : 0;
        next if defined($distance) && $d >= $distance;
        for my $root ($self->paths) {
            my $file = $self->_in_directory("$root/$meta->{id}/$dir->{dir}", $name, $formats);
            next unless defined $file;
            ($best, $distance) = ($file, $d);
            last;
        }
    }
    return $best;
}
sub _resolve ($self, $names, $size, $scale, $formats) {
    for my $meta ($self->_chain) {
        for my $name (@$names) {
            my $file = $self->_in_theme($meta, $name, $size, $scale, $formats);
            return $file if defined $file;
        }
    }
    for my $name (@$names) {
        for my $root ($self->paths) {
            my $file = $self->_in_directory($root, $name, $formats);
            return $file if defined $file;
        }
    }
    return;
}
sub lookup ($self, $name, %opts) {
    return undef unless defined($name) && !ref($name) && length($name) && $name !~ /\0/;
    my $size = delete($opts{size}) // 48;
    my $scale = delete($opts{scale}) // 1;
    croak 'size and scale must be positive integers' unless _positive($size) && _positive($scale);
    my $formats = exists($opts{formats}) ? _formats(delete $opts{formats}) : $self->{formats};
    my $generic = delete($opts{generic}) // 0;
    croak 'Unknown lookup options: ' . join(', ', sort keys %opts) if %opts;
    $self->_fresh;
    # Desktop entries may point to an absolute filename. Do not reinterpret it.
    if (_absolute($name)) {
        my ($ext) = $name =~ /\.([^.\/]+)\z/;
        return undef unless defined($ext) && grep { $_ eq $ext } @$formats;
        return -f $name && -r _ ? $name : undef;
    }
    # Accept actual installed application names, including mixed-case app IDs.
    return undef if $name =~ m{[/\\\x00-\x20\x7f]} || $name eq '.' || $name eq '..';
    my $key = join "\0", $name, 0+$size, 0+$scale, $generic ? 1 : 0, @$formats;
    return $self->{results}{$key} if exists $self->{results}{$key};
    my @names = ($name);
    if ($generic) {
        my $short = $name;
        push @names, $short while $short =~ s/-[^-]+\z// && length($short);
    }
    return $self->{results}{$key} = $self->_resolve(\@names, $size, $scale, $formats);
}

sub lookup_many ($self, $names, %opts) {
    croak 'lookup_many requires an array reference of icon names'
        unless ref($names) eq 'ARRAY' && !grep { !defined($_) || ref($_) } @$names;
    local $self->{batch_dirs} = {};
    my %result;
    for my $name (@$names) {
        $result{$name} = $self->lookup($name, %opts) unless exists $result{$name};
    }
    return \%result;
}

sub watch ($self, %opts) {
    croak 'Already watching' if $self->{monitor};
    require PXDE::IconTheme::Monitor;
    return $self->{monitor} = PXDE::IconTheme::Monitor->new(theme => $self, %opts);
}
sub unwatch ($self) {
    $self->{monitor}->cancel if $self->{monitor};
    return;
}
sub DESTROY ($self) { $self->unwatch }

1;

__END__

=head1 NAME

PXDE::IconTheme - Find icon files in Linux desktop themes

=head1 SYNOPSIS

    use v5.36;
    use PXDE::IconTheme;

    my $icons = PXDE::IconTheme->new(theme => 'Tango');

    my $file = $icons->lookup('folder', size => 32);
    say $file // 'No icon found';

    my $hd = $icons->lookup('folder', size => 32, scale => 2);

    my $png = $icons->lookup('folder', formats => ['png']);

=head1 BATCH LOOKUP

    my $files = $icons->lookup_many(['folder', 'utilities-terminal'], size => 32);

Returns a hash reference of names to filenames or undef. It uses the same
options and search order as lookup, and reuses folder listings only during
this call.

=head1 DESCRIPTION

An icon theme is a set of image files used by a desktop. Apps can ask for
an icon by name, such as C<folder>, instead of knowing its full path.

PXDE::IconTheme finds that path. It reads the theme's C<index.theme> file
to learn where icons are stored and which sizes are available. It can
also look in other themes when an icon is missing.

The library returns a filename or C<undef>. It does not load, check the
image contents, resize, or draw the image. The caller chooses how to show
it. You can use it in an app launcher, file manager, panel, or command
line tool.

Linux and Perl 5.36 or newer are required. Basic use needs only modules
that come with Perl. No running desktop, X11, GTK, GLib, RmlUi, or
PXDE::DesktopEntry is required. File watching is optional and needs
Linux::Event 0.120 or newer.

=head1 GETTING STARTED

=head2 Choose a theme

    my $icons = PXDE::IconTheme->new(theme => 'Tango');

Use the theme's folder name, not its display name. Names are case
sensitive. Choose a theme that is installed on your system.

The default is C<hicolor>. The library does not read the active theme
from your desktop settings. To switch themes, create a new resolver.

=head2 Find an icon

    my $path = $icons->lookup('document-open', size => 32);

    if (defined $path) {
        say "Use $path";
    }
    else {
        say 'Use a placeholder icon';
    }

A missing icon is not an error. Your app can choose a placeholder or
leave the icon blank. A returned path may point to a PNG, SVG, or XPM
file. Your image library must support the file type.

=head2 Use a desktop entry

    use PXDE::DesktopEntry;

    my $entry = PXDE::DesktopEntry->new(
        file => '/usr/share/applications/example.desktop',
    );
    die join("\n", $entry->errors) unless $entry->valid;

    my $path = $icons->lookup($entry->icon, size => 32);

Replace the example path with an installed desktop file. The icon field
may be a name or an absolute filename. You can pass either one to
C<lookup>. A missing icon field returns C<undef>.

=head1 METHODS

=head2 new

    my $icons = PXDE::IconTheme->new(
        theme   => 'Tango',
        formats => ['png', 'svg'],
    );

Creates a resolver. All options are optional.

=over 4

=item theme

The case-sensitive theme folder name. Defaults to C<hicolor>.
Use letters, digits, dots, underscores, plus signs, or hyphens.
An empty name, C<.>, C<..>, or a path is not valid.

An installed theme is not required to create the object. If it is
missing, lookups can still find hicolor or loose icons.

=item paths

An array reference of absolute search folders, in order.

    my $icons = PXDE::IconTheme->new(
        theme => 'Example',
        paths => ['/home/me/icons', '/usr/share/icons'],
    );

This replaces the full default list; it does not add to it. An empty
list disables named icon searches. Folders may be missing at startup.
Duplicate paths are removed.

=item formats

A nonempty array reference of allowed lowercase file extensions.
The choices are C<png>, C<svg>, and C<xpm>. All three are allowed by
default. The order of this list does not set a preference: the search
always tries PNG, then SVG, then XPM, skipping formats you left out.

=back

Invalid options cause an exception.

=head2 default_paths

    my @paths = PXDE::IconTheme->default_paths;

Returns the default icon search folders as a Perl list. The search
order is:

=over 4

=item 1. C<$HOME/.icons>

The older user icon folder, if HOME is an absolute path.

=item 2. C<$XDG_DATA_HOME/icons>

The user's data folder. If XDG_DATA_HOME is empty or unset, the
default is C<$HOME/.local/share/icons>.

=item 3. Each folder in C<$XDG_DATA_DIRS>, with C</icons> added

This variable is a colon-separated list. If it is empty or unset, the
default folders are C</usr/local/share/icons> and C</usr/share/icons>.

=item 4. C</usr/share/pixmaps>

A common place for loose application icons.

=back

Relative environment paths are ignored. Missing folders are kept in
the list so that they can be used if they are created later.

=head2 paths

    my @paths = $icons->paths;

Returns the actual search folders for this resolver, in order.

=head2 theme

    my $id = $icons->theme;

Returns the selected theme's folder name.

=head2 themes

    for my $id ($icons->themes) {
        my $info = $icons->theme_info($id);
        next unless $info;
        next if $info->{hidden};
        say "$id: $info->{name}";
    }

Returns a sorted list of theme folder names with usable index files.
Each name appears once, even if the theme has files in several search
folders. Hidden themes are included in the list.

A hidden theme can still provide icons. Its hidden flag simply tells
a theme chooser not to show it as a normal choice.

=head2 theme_info

    my $info = $icons->theme_info('Tango');
    say $info->{name} if $info;

Returns a hash reference with theme details, or C<undef> if the theme
has no usable index. Omit the name to read the selected theme. The
result is a copy, so changes to it do not affect later lookups.

The hash contains:

=over 4

=item id

The theme folder name.

=item name, comment

The display name and description from the index file. This release
uses the base values, not translated versions or decoded escapes.

=item hidden

True if the theme is marked hidden.

=item index

The full path of the index file used.

=item inherits

An array reference of parent theme names, in the order given in
the index file.

=item directories

An array reference of hashes, one for each usable icon directory.
Each hash contains C<dir> (relative folder path), C<size> (base size),
C<scale> (pixel scale), C<type> (Fixed, Scalable, or Threshold),
C<min> and C<max> (logical size range), and C<context> (the icon
group, such as Applications, or undef if not set).

=back

The first index file in search order describes the whole theme.
Icons can be spread across several search folders. A broken first
index is not replaced by a lower priority index. Invalid directory
entries are skipped.

=head2 lookup

    my $path = $icons->lookup('folder', size => 32, scale => 2);

    my $png = $icons->lookup('folder', formats => ['png']);

Finds a readable regular file and returns its path, or C<undef>.
Named results may come from the cache. A file can change after a lookup,
so the caller should still handle errors when opening it.

Pass the icon name without a file extension, or pass a full absolute
filename. Names are case sensitive. Relative paths with slashes are
not supported. Undefined or empty names return C<undef>. Absolute
filenames must exist, be readable, and use an allowed extension.
They are checked directly each time; size and scale do not change them.

The optional settings are:

=over 4

=item size

The requested logical icon size in pixels. Defaults to 48.
Must be a positive integer.

=item scale

The screen scale, as a positive integer. Defaults to 1.
A size of 32 at scale 2 calls for 64 physical pixels.

=item formats

Overrides the resolver's format list for this lookup only.

=item generic

Defaults to false. If true, the library can try shorter versions
of a dash-separated icon name. For example, C<input-mouse-usb> can
fall back to C<input-mouse> and then C<input>.

The full name is tried first within each theme. Shorter names in that
theme can win over the full name in a parent. Leave this off for
application IDs and other names where you need an exact match.

=back

Invalid size, scale, format, or unknown options cause an exception
when a nonempty usable name is supplied for lookup.

=head1 HOW ICONS ARE FOUND

=head2 Theme order

The library searches the selected theme first. If it has no suitable
file, the library visits each parent in the order listed in the index.
It follows each parent's own parents before moving to the next parent.
Missing themes and loops in the parent list are skipped.

Next comes C<hicolor>, the standard fallback theme, if installed.
Finally, the library looks for loose files directly in the search
folders. A loose file is an icon that is not inside a theme.

An icon in the selected theme wins even if a parent has a closer size.

=head2 Size and scale

Each theme lists directories and their sizes in its index file.
There are three directory types:

=over 4

=item Fixed

A single size, such as 32 pixels.

=item Scalable

A range of sizes, such as 16 through 128 pixels.

=item Threshold

A base size with some room on either side. A size of 24 and a
threshold of 2 matches sizes from 22 through 26.

=back

First, the library looks for a directory with the right scale and
logical size or size range. If no allowed icon file is found, it
chooses the closest physical size among files in that theme.

Equal matches follow the directory order from the index, then the
search folder order, then PNG, SVG, and XPM. This makes repeated
lookups with the same files and settings give the same result.

=head1 CACHE AND FILE CHANGES

The library saves theme data and named lookup results in memory.
It saves both found icons and misses. This avoids reading the same
index files and checking the same filenames over and over.

=head2 invalidate

    $icons->invalidate;

Clears cached theme data, found icons, and missing icons for this
resolver. The next lookup reads the files again. It does not change
your selected theme, paths, or allowed formats, and it does not stop
an active watcher.

Without a watcher, the library checks timestamps on the icon search
folders and known theme roots when you call C<lookup>, C<themes>,
or C<theme_info>. These checks run at most once every five seconds
during normal use. They are not a timer or background poll.

Changes deep inside a theme may not change the root timestamp.
Installers should update that timestamp after changing theme files.
Call C<invalidate> if you need to see a change right away.

=head2 watch

    use Linux::Event::Loop;

    my $loop = Linux::Event::Loop->new;

    my $watch = $icons->watch(
        loop => $loop,
        on_change => sub ($icons) {
            say $icons->lookup('folder') // 'No icon';
        },
    );

    $loop->run;

Starts optional file watching and returns a
L<PXDE::IconTheme::Monitor> handle. Linux::Event 0.120 or newer is
required only for this feature.

Linux inotify reports changes to the search folders, known theme roots,
and icon directories visited by lookups. The watcher also watches
existing parent folders so it can notice new folders. It does not scan
every icon in a theme. A short one-shot timer groups nearby events.

The options are:

=over 4

=item loop

Required. Your Linux::Event loop.

=item on_change

Optional code reference. It receives the resolver after the cache is
cleared. Use it to look up icons again or tell your interface to refresh.
It can run even if the changed file did not affect a displayed icon.

=item on_error

Optional code reference. It receives the watch handle and an error
message. A watch error stops the watcher. Without this callback,
the error is thrown.

=item coalesce

The time in seconds used to group file events. Defaults to 0.05
(50 milliseconds). Must be a positive finite number.

=back

Keep your event loop running to receive notices. The resolver owns
the watch handle, so you do not need to keep it yourself. Only one
watcher can run per resolver. Starting a second one is an error.

If the kernel loses some events because its event queue is full,
the library clears its cache and checks the watched paths again.

External symlink targets are not watched separately. Absolute icon
paths outside the search paths are not watched either. If these files
change, look them up again or clear your cache as needed. The library
does not watch desktop settings or notify you about a theme selection
change.

=head2 unwatch

    $icons->unwatch;

Stops watching and cancels any pending notice. You can call it more
than once, or call C<cancel> on the watch handle. Lookups still work
after watching stops. You can start a new watcher later.

=head1 LIMITS

This library resolves filenames only. It does not choose the desktop
theme, read icon image data, check image contents, read icon sidecar
metadata, or draw icons. It does not promise that every installed
theme is valid. Use a placeholder for missing icons, and handle
image loading errors in your own app.

=head1 SEE ALSO

L<https://specifications.freedesktop.org/icon-theme/latest/>,
L<https://specifications.freedesktop.org/icon-naming/latest/>,
L<https://specifications.freedesktop.org/basedir/latest/>,
L<PXDE::IconTheme::Monitor>, L<Linux::Event>

=head1 BUGS

Report bugs at L<https://github.com/haxmeister/perl-PXDE-IconTheme/issues>.
Include your Perl version, the theme name, the icon name, and the size
and scale you requested.

=head1 AUTHOR

Joshua S. Day.

=head1 LICENSE

MIT. Copyright 2026 Joshua S. Day.

=cut
