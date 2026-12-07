package PXDE::DesktopEntry::Monitor;
use v5.36;
use Carp qw(croak);
use File::Basename qw(dirname);
use Scalar::Util qw(weaken);
use POSIX qw(isfinite);
use Scalar::Util qw(looks_like_number);

sub new ($class, %option) {
    my $catalog = delete($option{catalog}) // croak 'catalog is required';
    my $loop = delete($option{loop}) // croak 'watch requires loop';
    my $change = delete($option{on_change}) // croak 'watch requires on_change';
    my $error = delete $option{on_error};
    my $delay = delete($option{coalesce}) // 0.05;
    croak 'on_change must be a coderef' unless ref($change) eq 'CODE';
    croak 'on_error must be a coderef' if defined($error) && ref($error) ne 'CODE';
    croak 'coalesce must be positive finite seconds' if !looks_like_number($delay) || !isfinite($delay) || $delay <= 0;
    croak 'Unknown watch options: ' . join(', ', sort keys %option) if %option;
    require Linux::Event;
    Linux::Event->VERSION('0.120');
    require Linux::Event::Kernel::Inotify;
    require Linux::Event::Kernel::Timer;
    my $self = bless { catalog => $catalog, loop => $loop, on_change => $change,
        on_error => $error, delay => $delay, watches => {}, dirty => {}, active => 1 }, $class;
    weaken($self->{catalog});
    my $weak = $self; weaken($weak);
    $self->{inotify} = Linux::Event::Kernel::Inotify->new(
        loop => $loop,
        on_overflow => sub { $weak->_overflow if $weak && $weak->{active} },
        on_error => sub ($source, $message) { $weak->_fail($message) if $weak && $weak->{active} },
    );
    my $ok = eval {
        $self->_sync;
        # Close the gap between catalog construction and watch registration.
        # Register each new directory before enumerating its children.
        $catalog->_refresh_paths([$catalog->roots], sub ($path) { $self->_watch($path) });
        $self->_sync;
        1;
    };
    if (!$ok) { my $message = $@; $self->cancel; die $message }
    return $self;
}
sub _watch ($self, $path) {
    return unless -d $path;
    my @st = stat $path;
    return unless @st;
    my $identity = "$st[0]:$st[1]";
    if (my $old = $self->{watches}{$path}) {
        return if $old->{identity} eq $identity && $old->{watch}->is_active;
        $old->{watch}->cancel;
        delete $self->{watches}{$path};
    }
    my $weak = $self; weaken($weak);
    my $callback = sub ($event) { $weak->_event($event) if $weak && $weak->{active} };
    my %callbacks = map { $_ => $callback } qw(on_create on_delete on_moved_from on_moved_to on_modify on_close_write on_attrib on_delete_self on_move_self on_ignored on_unmount);
    my $watch = eval { $self->{inotify}->watch($path, only_dir => 1, %callbacks) };
    if (!$watch) {
        return if !-d $path; # directory disappeared between stat and add_watch
        die $@;
    }
    $self->{watches}{$path} = { identity => $identity, watch => $watch };
}
sub _sync ($self) {
    my $catalog = $self->{catalog} // return;
    my %wanted = map { $_ => 1 } keys %{ $catalog->{directories} };
    my @targets = map { @$_ } values %{ $catalog->{links} };
    for my $root ($catalog->roots, map { dirname($_) } @targets) {
        # Ancestors cover initially absent roots and replacement of data dirs.
        my $path = $root;
        while (1) {
            $wanted{$path} = 1 if -d $path;
            my $parent = dirname($path);
            last if $parent eq $path;
            $path = $parent;
        }
    }
    for my $path (keys %{ $self->{watches} }) {
        next if $wanted{$path} && -d $path;
        my $old = delete $self->{watches}{$path};
        $old->{watch}->cancel;
    }
    $self->_watch($_) for sort keys %wanted;
}
sub _event ($self, $event) {
    my $catalog = $self->{catalog} // return $self->cancel;
    my $path = $event->path;
    my $linked = 0;
    for my $source (keys %{ $catalog->{links} }) {
        if (grep { PXDE::DesktopEntry::Catalog::_within($_, $path) } @{ $catalog->{links}{$source} }) {
            $self->{dirty}{$source} = 1;
            $linked = 1;
        }
    }
    $self->_schedule if $linked;
    my $relevant = 0;
    for my $root ($catalog->roots) {
        if (PXDE::DesktopEntry::Catalog::_within($root, $path)) { $relevant = 1; last }
        if (PXDE::DesktopEntry::Catalog::_within($path, $root)) {
            $relevant = $event->is_directory || -d $path || exists($catalog->{directories}{$path}) || $path =~ /\.desktop\z/;
            last;
        }
    }
    return unless $relevant;
    $self->{dirty}{$path} = 1;
    $self->_schedule;
}
sub _overflow ($self) {
    $self->{dirty}{$_} = 1 for $self->{catalog}->roots;
    $self->_schedule;
}
sub _schedule ($self) {
    return if $self->{timer};
    my $weak = $self; weaken($weak);
    $self->{timer} = Linux::Event::Kernel::Timer->new(
        loop => $self->{loop}, after => $self->{delay},
        on_timer => sub { $weak->_flush if $weak && $weak->{active} },
    );
}
sub _flush ($self) {
    delete $self->{timer};
    my $catalog = $self->{catalog} // return $self->cancel;
    my @dirty = keys %{ $self->{dirty} };
    $self->{dirty} = {};
    my $changes;
    my $ok = eval {
        $changes = $catalog->_refresh_paths(\@dirty, sub ($path) { $self->_watch($path) });
        $self->_sync;
        1;
    };
    return $self->_fail($@) unless $ok;
    $self->{on_change}->($catalog, $changes) if grep { @{ $changes->{$_} } } qw(added removed updated);
}
sub _fail ($self, $message) {
    my $callback = $self->{on_error};
    $self->cancel;
    if ($callback) { $callback->($self, "$message") }
    else { die $message }
    return;
}
sub active ($self) { $self->{active} }
sub cancel ($self) {
    return unless $self->{active};
    $self->{active} = 0;
    $self->{timer}->cancel if $self->{timer};
    delete $self->{timer};
    $self->{inotify}->close if $self->{inotify};
    $self->{watches} = {}; $self->{dirty} = {};
    if (my $catalog = $self->{catalog}) { delete $catalog->{monitor} if ($catalog->{monitor} // 0) == $self }
    delete $self->{loop};
    return;
}
sub DESTROY ($self) { $self->cancel }
1;

__END__

=head1 NAME

PXDE::DesktopEntry::Monitor - A handle for watching an app catalog

=head1 SYNOPSIS

    my $watch = $catalog->watch(
        loop => $loop,
        on_change => sub ($catalog, $changes) {
            say 'Added: ' . join(', ', $changes->{added}->@*);
        },
    );

    say 'Watching' if $watch->active;
    $watch->cancel;

=head1 DESCRIPTION

Get this handle from L<PXDE::DesktopEntry::Catalog/watch>. Do not call
C<new> yourself. The catalog owns the handle, so you need not save it unless
you want to check or stop it later.

=head1 METHODS

=head2 active

Return true while the watcher is running. It becomes false after you cancel
it, the catalog is dropped, or a watch error stops it.

=head2 cancel

Stop the watcher and cancel pending notices. Calling it again is safe.
You can also stop it with C<< $catalog->unwatch >>. After it stops, you can
call C<watch> on the catalog to start a new watcher.

=head1 SEE ALSO

L<PXDE::DesktopEntry::Catalog> explains event grouping, callbacks, errors,
and which changes are watched. Other methods in this class are internal.

=head1 LICENSE

MIT. Copyright 2026 Joshua S. Day.

=cut
