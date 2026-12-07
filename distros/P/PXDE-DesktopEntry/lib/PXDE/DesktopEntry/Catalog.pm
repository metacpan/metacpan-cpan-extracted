package PXDE::DesktopEntry::Catalog;
use v5.36;
use Carp qw(croak);
use File::Spec ();
use File::Basename qw(dirname basename);
use Cwd qw(abs_path);
use JSON::PP ();
use PXDE::DesktopEntry;
our $VERSION = '0.001';

sub new ($class, %option) {
    my $dirs = delete $option{data_dirs};
    my $locale = delete $option{locale};
    my $desktop = delete($option{desktop}) // ($ENV{XDG_CURRENT_DESKTOP} // '');
    my $path = delete($option{path}) // ($ENV{PATH} // '/usr/bin:/bin');
    croak 'Unknown catalog options: ' . join(', ', sort keys %option) if %option;
    if (!defined $dirs) {
        my $home = $ENV{XDG_DATA_HOME};
        $home = ($ENV{HOME} // '') . '/.local/share' if !defined($home) || $home eq '';
        $dirs = [$home, split /:/, ($ENV{XDG_DATA_DIRS} || '/usr/local/share:/usr/share')];
    }
    croak 'data_dirs must be an array reference' unless ref($dirs) eq 'ARRAY';
    my %seen;
    my @roots;
    for my $dir (@$dirs) {
        next unless defined($dir) && !ref($dir) && $dir =~ m{\A/} && $dir !~ /\0/;
        my $root = File::Spec->canonpath("$dir/applications");
        push @roots, $root unless $seen{$root}++;
    }
    my $self = bless {
        roots => \@roots, locale => $locale, desktop => $desktop, path => $path,
        records => {}, directories => {}, links => {}, winners => {}, signatures => {}, io_errors => {},
    }, $class;
    $self->refresh;
    return $self;
}
sub roots ($self) { @{ $self->{roots} } }
sub _within ($path, $parent) { $path eq $parent || index($path, $parent eq "/" ? "/" : "$parent/") == 0 }
sub _scan ($self, $path, $rank, $visit = undef, $ancestors = undef) {
    my $root = $self->{roots}[$rank];
    if (!defined $ancestors) {
        $ancestors = {};
        # Incremental subtree scans need the same cycle guard as a root scan.
        my $parent = dirname($path);
        while (_within($parent, $root)) {
            my @st = stat $parent;
            $ancestors->{"$st[0]:$st[1]"} = 1 if @st;
            last if $parent eq $root;
            $parent = dirname($parent);
        }
    }
    if (-l $path) {
        my (@targets, %seen);
        my $link = $path;
        while (-l $link && !$seen{$link}++) {
            my $target = readlink $link;
            last unless defined $target;
            $target = File::Spec->rel2abs($target, dirname($link));
            my $parent = abs_path(dirname($target));
            $target = "$parent/" . basename($target) if defined $parent;
            push @targets, $target;
            $link = $target;
        }
        $self->{links}{$path} = \@targets if @targets;
    }
    if (-d $path) {
        my @st = stat $path;
        return unless @st;
        my $identity = "$st[0]:$st[1]";
        return if $ancestors->{$identity};
        $self->{directories}{$path} = $identity;
        $visit->($path) if $visit;
        opendir my $dh, $path or do { $self->{io_errors}{$path} = "Cannot read directory: $!"; return };
        my @names = sort grep { $_ ne '.' && $_ ne '..' } readdir $dh;
        closedir $dh;
        my %below = (%$ancestors, $identity => 1);
        $self->_scan("$path/$_", $rank, $visit, \%below) for @names;
        return;
    }
    return unless $path =~ /\.desktop\z/ && -f $path;
    my $relative = substr($path, length($root) + 1);
    (my $id = $relative) =~ s{/}{-}g;
    my $entry = eval { PXDE::DesktopEntry->new(file => $path, locale => $self->{locale}) };
    if (!$entry) { $self->{io_errors}{$path} = "$@"; return }
    $entry->{id} = $id;
    $self->{records}{$path} = { rank => $rank, id => $id, entry => $entry };
}
sub _rebuild ($self) {
    my %winner;
    for my $path (sort {
        $self->{records}{$a}{rank} <=> $self->{records}{$b}{rank} || $a cmp $b
    } keys %{ $self->{records} }) {
        my $record = $self->{records}{$path};
        $winner{$record->{id}} //= $record->{entry};
    }
    $self->{winners} = \%winner;
    my %next;
    my $json = JSON::PP->new->canonical;
    for my $entry ($self->applications) {
        $next{$entry->id} = $json->encode([$entry->file, $entry->{raw}]);
    }
    my $old = $self->{signatures};
    my $changes = {
        added => [sort grep { !exists $old->{$_} } keys %next],
        removed => [sort grep { !exists $next{$_} } keys %$old],
        updated => [sort grep { exists($old->{$_}) && $old->{$_} ne $next{$_} } keys %next],
    };
    $self->{signatures} = \%next;
    return $changes;
}
sub refresh ($self) {
    $self->{records} = {}; $self->{directories} = {}; $self->{links} = {}; $self->{io_errors} = {};
    for my $rank (0 .. $#{ $self->{roots} }) { $self->_scan($self->{roots}[$rank], $rank) }
    return $self->_rebuild;
}
sub _refresh_paths ($self, $paths, $visit = undef) {
    # Parent paths subsume dirty children. Ordinary file writes read one file.
    my @minimal;
    for my $path (sort { length($a) <=> length($b) || $a cmp $b } @$paths) {
        push @minimal, $path unless grep { _within($path, $_) } @minimal;
    }
    for my $path (@minimal) {
        for my $table (qw(records directories links io_errors)) {
            delete $self->{$table}{$_} for grep { _within($_, $path) } keys %{ $self->{$table} };
        }
        for my $rank (0 .. $#{ $self->{roots} }) {
            my $root = $self->{roots}[$rank];
            if (_within($path, $root)) { $self->_scan($path, $rank, $visit) }
            elsif (_within($root, $path)) { $self->_scan($root, $rank, $visit) }
        }
    }
    return $self->_rebuild;
}
sub _executable ($program, $path) {
    return 0 unless defined($program) && length($program) && $program !~ /\0/;
    return -f $program && -x _ if $program =~ m{\A/};
    return 0 if $program =~ m{/};
    for my $dir (split /:/, $path, -1) {
        my $file = (length($dir) ? $dir : '.') . "/$program";
        return 1 if -f $file && -x _;
    }
    return 0;
}
sub visible ($self, $entry) {
    return 0 unless $entry->valid && ($entry->type // '') eq 'Application';
    return 0 if $entry->hidden || $entry->no_display;
    my $try = $entry->get('TryExec');
    return 0 if defined($try) && !_executable($try, $self->{path});
    my %only = map { $_ => 1 } $entry->list('OnlyShowIn');
    my %not = map { $_ => 1 } $entry->list('NotShowIn');
    for my $desktop (split /:/, $self->{desktop}) {
        return 1 if $only{$desktop};
        return 0 if $not{$desktop};
    }
    return !defined($entry->raw('OnlyShowIn'));
}
sub entry ($self, $id) { $self->{winners}{$id} }
sub applications ($self) {
    return grep { $self->visible($_) } map { $self->{winners}{$_} } sort keys %{ $self->{winners} };
}
sub search ($self, $query) {
    my @words = grep { length } split /\s+/, fc($query);
    return grep {
        my $entry = $_;
        my $text = fc join ' ', map { $_ // '' }
            ($entry->name, $entry->generic_name, $entry->comment, $entry->keywords, $entry->categories);
        !grep { index($text, $_) < 0 } @words;
    } $self->applications;
}
sub errors ($self) {
    my %errors = %{ $self->{io_errors} };
    for my $record (values %{ $self->{records} }) {
        my @issues = $record->{entry}->diagnostics;
        $errors{$record->{entry}->file} = join('; ', @issues) if @issues;
    }
    return \%errors;
}
sub watch ($self, %option) {
    croak 'Catalog is already being watched' if $self->{monitor};
    require PXDE::DesktopEntry::Monitor;
    $self->{monitor} = PXDE::DesktopEntry::Monitor->new(catalog => $self, %option);
    return $self->{monitor};
}
sub unwatch ($self) {
    my $monitor = delete $self->{monitor};
    $monitor->cancel if $monitor;
    return;
}
sub DESTROY ($self) { $self->unwatch }
1;

__END__

=head1 NAME

PXDE::DesktopEntry::Catalog - Find, search, and watch Linux apps

=head1 SYNOPSIS

    use v5.36;
    use PXDE::DesktopEntry::Catalog;

    my $catalog = PXDE::DesktopEntry::Catalog->new;
    say $_->id . ': ' . $_->name for $catalog->applications;
    my @found = $catalog->search('text editor');

=head1 DESCRIPTION

A catalog reads desktop files from the XDG data folders. It chooses which
file to use for each app and filters the list for the current desktop.
It needs no GUI or X11 connection. Reading and searching use only Perl core
modules. Watching for changes needs Linux::Event 0.120 or newer.

=head1 CREATE A CATALOG

=head2 new

    my $catalog = PXDE::DesktopEntry::Catalog->new;
    my $catalog = PXDE::DesktopEntry::Catalog->new(
        data_dirs => ['/my/data'],
        desktop => 'XFCE:PXDE',
        locale => 'fr_FR',
        path => '/usr/bin:/bin',
    );

All options are optional:

=over 4

=item C<data_dirs>

An array reference of data folders. Do not add C</applications>; the catalog
adds that part. An empty array gives an empty catalog.

By default, the first folder is C<XDG_DATA_HOME> or C<$HOME/.local/share>.
Next come the folders in C<XDG_DATA_DIRS>. If that variable is empty or unset,
they are C</usr/local/share> and C</usr/share>.

XDG paths must be absolute, which means they start with C</>. Relative paths
are ignored. Repeated paths are used once. Flatpak export folders work when
they are included in these paths. No extra paths are added on their behalf.

=item C<desktop>

Desktop names joined with colons, such as C<XFCE:PXDE>. The default is
C<XDG_CURRENT_DESKTOP>. This is used to check C<OnlyShowIn> and C<NotShowIn>.
The first matching desktop name decides whether to show the app.

=item C<locale>

The language for translated fields. Without this option, entries use the
language rules in L<PXDE::DesktopEntry>. Set it for a fixed language.

=item C<path>

Folders joined with colons, used to find C<TryExec> programs. The default
is C<PATH>, or C</usr/bin:/bin> if PATH is not set.

=back

The catalog saves the chosen data folders, desktop names, and TryExec search
path. Make a new catalog to change them.

=head1 FIND AND READ ENTRIES

=head2 applications

Return a list of L<PXDE::DesktopEntry> objects sorted by desktop-file ID.
It leaves out broken entries, non-apps, Hidden and NoDisplay entries,
desktop mismatches, and entries whose TryExec program is not available.

The catalog searches subfolders. A file at C<vendor/app.desktop> gets the
ID C<vendor-app.desktop>. If an ID appears in more than one data folder,
the first folder wins before display filters are applied.

A hidden, invalid, or NoDisplay user entry does not reveal the system entry
it replaced. Files that cannot be read are skipped and reported by C<errors>.
If two paths within the same data folder have the same ID, their full paths
are sorted and the first is used.

=head2 search

    my @found = $catalog->search('text editor');

Return visible apps whose details match all search words. It checks names,
general names, comments, keywords, and categories. Letter case does not matter.
An empty search returns all visible apps. Results stay in ID order.

=head2 entry

    my $entry = $catalog->entry('vendor-app.desktop');

Return the chosen entry, or C<undef> if that ID is not known. The entry may
be hidden or invalid. Check C<valid> before using it.

=head2 visible

    my $show = $catalog->visible($entry);

Return true if the entry passes the catalog's display filters.

=head2 roots

Return a list of the full application-folder paths being searched.

=head2 errors

    my $errors = $catalog->errors;
    warn "$_: $errors->{$_}\n" for sort keys %$errors;

Return a hash reference. Keys are paths; values are error messages. This
includes read errors and problems found in entries or their actions.

=head2 refresh

    my $changes = $catalog->refresh;

Scan the folders again. The result is a hash reference with three array
references: C<added>, C<removed>, and C<updated>. Each is a sorted list of
IDs. These describe changes to the visible app list. A different source file
for an existing ID counts as an update. Comment-only edits do not count.

=head1 WATCH FOR CHANGES

=head2 watch

    use Linux::Event::Loop;
    my $loop = Linux::Event::Loop->new;
    my $watch = $catalog->watch(
        loop => $loop,
        on_change => sub ($catalog, $changes) {
            say 'Added: ' . join(', ', $changes->{added}->@*);
            say 'Removed: ' . join(', ', $changes->{removed}->@*);
            say 'Updated: ' . join(', ', $changes->{updated}->@*);
        },
    );
    $loop->run;

Requires Linux::Event 0.120 or newer. C<loop> and C<on_change> are required.
Each catalog can have one active watcher. The callback receives the catalog
and a changes hash in the same format as C<refresh>.

The catalog owns the returned L<PXDE::DesktopEntry::Monitor> handle. You need
not keep it. C<active> reports whether it is running; C<cancel> stops it.
The handle does not keep the catalog alive.

Watching starts with a fresh scan. It does not send an initial callback.
Inotify then reports file changes. The watcher rereads changed files and
scans changed folders. It handles missing roots, new folders, moves, file
replacement, and symlink targets. If the event queue overflows, it scans
again to recover. It does not scan on a fixed schedule.

These extra options are available:

=over 4

=item C<coalesce>

A positive delay in seconds used to group bursts of events. The default is
C<0.05>, or 50 ms. C<coalesce =E<gt> 0.02> sets a 20 ms delay.

=item C<on_error>

    on_error => sub ($watch, $message) { warn $message }

Called after a watch error stops the watcher. Without this callback, the
error is thrown. Setup errors always throw. Errors in your own callbacks
pass back through the event loop.

=back

Changes to TryExec programs are not watched. Call C<refresh> after such a
change. Make a new catalog to use new XDG paths or desktop settings.

=head2 unwatch

    $catalog->unwatch;

Stop watching and cancel pending notices. It is safe to call this when no
watcher is active. Dropping the catalog also stops its watcher.

=head1 LIMITS

The catalog does not arrange menus or look up images in icon themes.
Use the returned entries to build the interface your app needs.

=head1 SEE ALSO

L<PXDE::DesktopEntry>, L<PXDE::DesktopEntry::Monitor>, L<Linux::Event::Loop>.
The source package has more examples in README.md and the examples folder.

=head1 LICENSE

MIT. Copyright 2026 Joshua S. Day.

=cut
