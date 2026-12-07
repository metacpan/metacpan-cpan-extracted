package PXDE::Launcher;
use v5.36;
use Carp qw(croak);
use PXDE::DesktopEntry::Catalog 0.001;
use PXDE::IconTheme 0.001;

our $VERSION = '0.001';

# Main categories from the desktop menu specification, in display order.
my @categories = (
    [AudioVideo => 'Multimedia'], [Development => 'Development'],
    [Education => 'Education'], [Game => 'Games'], [Graphics => 'Graphics'],
    [Network => 'Internet'], [Office => 'Office'], [Science => 'Science'],
    [Settings => 'Settings'], [System => 'System'], [Utility => 'Accessories'],
);
my %labels = (map { @$_ } @categories);
$labels{Other} = 'Other';

sub new ($class, %opt) {
    my $theme = delete($opt{theme}) // 'hicolor';
    my $self = bless {
        catalog => delete($opt{catalog}) // PXDE::DesktopEntry::Catalog->new,
        icons => delete($opt{icons}) // PXDE::IconTheme->new(
            theme => $theme, formats => ['png', 'svg']),
        loop => delete($opt{loop}),
        terminal => delete($opt{terminal}),
        exec_fallback => delete($opt{exec_fallback}) // 1,
        icon_size => delete($opt{icon_size}) // 32,
    }, $class;
    croak 'Unknown launcher options: ' . join(', ', sort keys %opt) if %opt;
    croak 'icon_size must be a positive integer' unless $self->{icon_size} =~ /\A[1-9][0-9]*\z/;
    croak 'terminal must be a nonempty array reference'
        if defined($self->{terminal}) && (ref($self->{terminal}) ne 'ARRAY' || !@{$self->{terminal}});
    return $self;
}
sub catalog ($self) { $self->{catalog} }
sub icons ($self) { $self->{icons} }
sub loop ($self) { $self->{loop} }
sub refresh ($self) { $self->{catalog}->refresh }
sub _groups ($entry) {
    my %has = map { $_ => 1 } $entry->categories;
    my @groups = grep { $has{$_} } map { $_->[0] } @categories;
    # Audio and Video are often present without the combined main category.
    push @groups, 'AudioVideo' if !$has{AudioVideo} && ($has{Audio} || $has{Video});
    return @groups ? @groups : ('Other');
}
sub categories ($self) {
    my %used;
    $used{$_} = 1 for map { _groups($_) } $self->{catalog}->applications;
    return map { +{id => $_, label => $labels{$_}} }
        grep { $used{$_} } ((map { $_->[0] } @categories), 'Other');
}
sub applications ($self, %opt) {
    my $query = delete($opt{query}) // '';
    my $category = delete($opt{category}) // '';
    croak 'Unknown search options' if %opt;
    croak 'Unknown category' if length($category) && !exists $labels{$category};
    my @entries = $query =~ /\S/ ? $self->{catalog}->search($query) : $self->{catalog}->applications;
    @entries = grep { my $e = $_; grep { $_ eq $category } _groups($e) } @entries if length $category;
    @entries = sort { fc($a->name) cmp fc($b->name) || $a->id cmp $b->id } @entries;
    return @entries;
}
sub icon_path ($self, $entry) {
    my $name = $entry->icon;
    return undef unless defined($name) && length($name);
    return scalar $self->{icons}->lookup($name, size => $self->{icon_size}, formats => ['png', 'svg']);
}
sub icon_paths ($self, $entries) {
    my $icons = $self->{icons};
    # Work with the first published IconTheme as well as the batch API.
    return [map { scalar $self->icon_path($_) } @$entries]
        unless $icons->can('lookup_many');
    my @names = map { scalar $_->icon } @$entries;
    my @valid = grep { defined($_) && length($_) } @names;
    my $paths = $icons->lookup_many(\@valid, size => $self->{icon_size}, formats => ['png', 'svg']);
    return [map { defined($_) && length($_) ? $paths->{$_} : undef } @names];
}
sub launch ($self, $id, %opt) {
    my $entry = $self->{catalog}->entry($id);
    croak "Application is not visible: $id" unless $entry && $self->{catalog}->visible($entry);
    croak 'launch requires a Linux::Event loop' unless $self->{loop};
    return $entry->launch(
        terminal => $self->{terminal}, exec_fallback => $self->{exec_fallback},
        %opt, loop => $self->{loop});
}
1;

__END__

=head1 NAME

PXDE::Launcher - Find, search, and start desktop apps

=head1 SYNOPSIS

    use v5.36;
    use PXDE::Launcher;
    use Linux::Event::Loop;

    my $loop = Linux::Event::Loop->new;
    my $launcher = PXDE::Launcher->new(
        loop => $loop,
        theme => 'Tango',
        terminal => ['xfce4-terminal', '--disable-server', '--execute'],
    );

    say $_->name for $launcher->applications(query => 'editor');

=head1 DESCRIPTION

This class supplies the app list for a desktop launcher. It does not open
a window or run an event loop. It uses PXDE::DesktopEntry to find apps and
PXDE::IconTheme to find their icons.

=head1 METHODS

=head2 new(%options)

C<loop> is the Linux::Event loop used to start apps. It is optional if you
only want to list apps. C<theme> is an icon theme name (default hicolor).
C<icon_size> sets the requested icon size (default 32). C<terminal> is an
array of command arguments used to open terminal apps. You can supply your
own C<catalog> or C<icons> object instead of using the defaults.

C<exec_fallback> defaults to true. This uses the Exec command for apps that
request D-Bus activation. It does not send D-Bus messages.

=head2 applications(%options)

Returns a list of visible desktop entries, sorted by app name and then ID.
Use C<query> to search or C<category> to select a main category ID. Both
filters can be used together. An empty filter matches all apps.

=head2 categories

Returns hash references with C<id> and C<label> keys for categories that
have apps. An app can belong to more than one category. Apps without a
main category go into Other.

=head2 icon_path($entry)

Returns a PNG or SVG filename, or undef if no icon is found.

=head2 icon_paths($entries)

Returns an array reference of icon filenames in the same order as the
entries. Missing icons are undef. Uses batch lookup when the installed
PXDE::IconTheme supports it.

=head2 launch($id, %options)

Starts a visible app by its desktop file ID and returns its process
object. Options are passed to the desktop entry launch method. The
launcher uses its own event loop. Keep that loop running to collect
the child's exit status. Setup errors are thrown.

=head2 refresh

Scans desktop files again and returns the catalog's change report.

=head2 catalog, icons, loop

Return the objects used by the launcher.

=head1 LICENSE

MIT. Copyright 2026 Joshua S. Day.

=cut
