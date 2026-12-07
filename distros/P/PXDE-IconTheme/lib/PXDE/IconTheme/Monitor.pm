package PXDE::IconTheme::Monitor;
use v5.36;
use Carp qw(croak);
use File::Basename qw(dirname);
use Scalar::Util qw(weaken looks_like_number);
use POSIX qw(isfinite);

sub new ($class, %opts) {
    my $theme = delete $opts{theme};
    my $loop = delete($opts{loop}) // croak 'loop is required';
    my $change = delete($opts{on_change}) // sub {};
    my $error = delete $opts{on_error};
    my $delay = delete($opts{coalesce}) // 0.05;
    croak 'on_change must be a coderef' unless ref($change) eq 'CODE';
    croak 'on_error must be a coderef' if defined($error) && ref($error) ne 'CODE';
    croak 'coalesce must be positive finite seconds'
        unless looks_like_number($delay) && isfinite($delay) && $delay > 0;
    croak 'Unknown watch options: ' . join(', ', sort keys %opts) if %opts;
    require Linux::Event;
    Linux::Event->VERSION('0.120');
    require Linux::Event::Kernel::Inotify;
    require Linux::Event::Kernel::Timer;
    my $self = bless { theme => $theme, loop => $loop, change => $change,
        error => $error, delay => $delay, active => 1, targets => {}, watches => {} }, $class;
    weaken($self->{theme});
    my $weak = $self; weaken($weak);
    $self->{inotify} = Linux::Event::Kernel::Inotify->new(
        loop => $loop,
        on_overflow => sub { $weak->_schedule if $weak && $weak->{active} },
        on_error => sub ($source, $message) { $weak->_fail($message) if $weak && $weak->{active} },
    );
    my $ok = eval {
        $self->{targets}{$_} = 1 for $theme->paths, keys $theme->{watched}->%*;
        $self->_sync;
        $theme->invalidate; # Close the gap between lookup and watch setup.
        1;
    };
    if (!$ok) { my $message = $@; $self->cancel; die $message }
    return $self;
}
sub _track ($self, $path) {
    return if !$self->{active} || exists $self->{targets}{$path};
    $self->{targets}{$path} = 1;
    my $ok = eval { $self->_ancestors($path); 1 };
    $self->_fail($@) unless $ok;
}
sub _ancestors ($self, $path) {
    while (1) {
        $self->_watch($path) if -d $path;
        my $parent = dirname($path);
        last if $parent eq $path;
        $path = $parent;
    }
}
sub _watch ($self, $path) {
    my @st = stat $path;
    return unless @st && -d _;
    my $identity = "$st[0]:$st[1]";
    if (my $old = $self->{watches}{$path}) {
        return if $old->{identity} eq $identity && $old->{watch}->is_active;
        $old->{watch}->cancel;
        delete $self->{watches}{$path};
    }
    my $weak = $self; weaken($weak);
    my $cb = sub ($event) { $weak->_event($event) if $weak && $weak->{active} };
    my %callbacks = map { $_ => $cb } qw(on_create on_delete on_moved_from on_moved_to on_modify on_close_write on_attrib on_delete_self on_move_self on_ignored on_unmount);
    my $watch = eval { $self->{inotify}->watch($path, only_dir => 1, %callbacks) };
    if (!$watch) {
        return unless -d $path;
        die $@ || "Unable to watch $path";
    }
    $self->{watches}{$path} = { identity => $identity, watch => $watch };
}
sub _sync ($self) {
    for my $path (keys $self->{watches}->%*) {
        next if -d $path && $self->{watches}{$path}{watch}->is_active;
        my $old = delete $self->{watches}{$path};
        $old->{watch}->cancel;
    }
    $self->_ancestors($_) for sort keys $self->{targets}->%*;
}
sub _within ($parent, $child) {
    return $parent eq $child || index($child, $parent eq '/' ? '/' : "$parent/") == 0;
}
sub _event ($self, $event) {
    my $path = $event->path;
    for my $target (keys $self->{targets}->%*) {
        if (_within($target, $path) || _within($path, $target)) {
            $self->_schedule;
            last;
        }
    }
}
sub _schedule ($self) {
    return if !$self->{active} || $self->{timer};
    my $weak = $self; weaken($weak);
    $self->{timer} = Linux::Event::Kernel::Timer->new(
        loop => $self->{loop}, after => $self->{delay},
        on_timer => sub { $weak->_flush if $weak && $weak->{active} },
    );
}
sub _flush ($self) {
    delete $self->{timer};
    my $theme = $self->{theme} // return $self->cancel;
    my $ok = eval { $self->_sync; $theme->invalidate; 1 };
    return $self->_fail($@) unless $ok;
    $self->{change}->($theme);
}
sub _fail ($self, $message) {
    my $callback = $self->{error};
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
    $self->{watches} = {};
    if (my $theme = $self->{theme}) {
        delete $theme->{monitor} if ($theme->{monitor} // 0) == $self;
    }
    delete $self->{loop};
    return;
}
sub DESTROY ($self) { $self->cancel }
1;

__END__

=head1 NAME

PXDE::IconTheme::Monitor - Stop or check an icon theme watcher

=head1 SYNOPSIS

    my $watch = $icons->watch(
        loop => $loop,
        on_change => sub ($icons) {
            say 'Icon cache cleared';
        },
    );

    say 'Watching' if $watch->active;
    $watch->cancel;

=head1 DESCRIPTION

The watcher uses Linux inotify to notice file changes. It clears the
resolver's cache so later lookups can see new or removed icons. It
needs Linux::Event 0.120 or newer and a running event loop.

Get this handle from L<PXDE::IconTheme/watch>. Do not call C<new>
yourself. The resolver owns the handle. You only need to keep it
if you want to check or stop the watcher later.

=head1 METHODS

=head2 active

    if ($watch->active) {
        say 'File watching is on';
    }

Returns true while the watcher is running. It becomes false after
you stop the watcher, a watch error stops it, or the resolver is
destroyed. A true value does not mean the event loop is running.

=head2 cancel

    $watch->cancel;

Stops the watcher and cancels any pending notice. Calling it again
is safe. You can also stop it with C<< $icons->unwatch >>.

The resolver can still find icons after the watcher stops. If you
need to watch again, call C<watch> on the resolver to get a new handle.

=head1 SEE ALSO

L<PXDE::IconTheme> explains setup, file change notices, error handling,
and cache behavior. Other methods in this class are internal.

=head1 AUTHOR

Joshua S. Day.

=head1 LICENSE

MIT. Copyright 2026 Joshua S. Day.

=cut
