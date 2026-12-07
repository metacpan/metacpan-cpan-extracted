package PXDE::X11;
use v5.36;
use Linux::Event 0.120;
use PXDE::XCB 0.001 qw(PROPERTY_CHANGE STRUCTURE_NOTIFY);
use Encode qw(decode FB_DEFAULT);
use Scalar::Util qw(weaken);
use Storable qw(dclone);
use JSON::PP ();
use MIME::Base64 qw(encode_base64);
our $VERSION = '0.004';

my @root_keys = qw(_NET_CLIENT_LIST _NET_ACTIVE_WINDOW _NET_NUMBER_OF_DESKTOPS
    _NET_CURRENT_DESKTOP _NET_DESKTOP_NAMES);
my @window_keys = qw(_NET_WM_NAME WM_NAME _NET_WM_DESKTOP _NET_WM_STATE
    _NET_WM_WINDOW_TYPE);
my @extra_atoms = qw(_NET_WM_ICON UTF8_STRING STRING WINDOW CARDINAL ATOM
    _NET_WM_STATE_HIDDEN _NET_WM_STATE_SKIP_TASKBAR _NET_CLOSE_WINDOW WM_CHANGE_STATE);
my $json = JSON::PP->new->canonical;
# Bound both the property read and the size of the JSON snapshot.
use constant ICON_EDGE => 24;
use constant ICON_READ_UNITS => 262144;
use constant ICON_WINDOW_LIMIT => 512;

sub new ($class, %args) {
    my $loop = delete $args{loop} // die "loop is required\n";
    my $change = delete $args{on_change} // sub {};
    my $error = delete $args{on_error} // sub ($self, $error) { die $error };
    my $display = delete $args{display};
    die "Unknown option: $_\n" for keys %args;
    die "Callbacks must be code references\n"
        unless ref($change) eq 'CODE' && ref($error) eq 'CODE';
    my $x = PXDE::XCB->new(display => $display);
    my $self = bless {
        loop => $loop, x => $x, root => $x->screen->{root},
        change => $change, error => $error, dirty => 1,
        pending => [], subscribed => {}, stage => 'idle',
        icons => {}, icon_dirty => {},
    }, $class;
    # Startup is deliberately synchronous; the eventual worker owns this.
    for my $name (@root_keys, @window_keys, @extra_atoms) {
        $self->{atoms}{$name} = $x->intern_atom($name);
    }
    $self->{root_atoms} = { map { $self->{atoms}{$_} => 1 } @root_keys };
    $self->{window_atoms} = { map { $self->{atoms}{$_} => 1 } @window_keys };
    $x->select_input($self->{root}, PROPERTY_CHANGE);
    my $weak = $self;
    weaken($weak);
    $self->{watch} = $loop->watch(
        fd => $x->file_descriptor,
        read => sub ($watch) { $weak->_pump if $weak },
        error => sub ($watch) { $weak->_fail("X11 connection lost\n") if $weak },
    );
    $self->_schedule;
    return $self;
}

sub snapshot ($self) {
    return defined $self->{snapshot} ? dclone($self->{snapshot}) : undef;
}

# Pager requests go to the root; the window manager decides whether to act.
use constant WM_EVENT_MASK => (1 << 19) | (1 << 20);
use constant SOURCE_PAGER => 2;

sub _uint32 ($value, $name) {
    die "Invalid $name: expected an unsigned 32-bit integer\n"
        unless defined($value) && !ref($value) && $value =~ /\A[0-9]+\z/
        && $value <= 0xffffffff;
    return 0 + $value;
}

sub _control_state ($self) {
    die "X11 monitor is closed\n" unless $self->{x};
    my $state = $self->{snapshot} // die "Desktop state not ready\n";
    die "No EWMH client list available\n" unless $state->{managed};
    return $state;
}

sub _target ($self, $id) {
    my $state = $self->_control_state;
    $id = _uint32($id, 'window ID');
    die "Window $id is not in the managed client list\n"
        unless $id && grep { $_->{xid} == $id } @{$state->{windows}};
    return $id;
}

sub _workspace ($self, $index, $allow_all = 0) {
    my $state = $self->_control_state;
    $index = _uint32($index, 'workspace');
    return $index if $allow_all && $index == 0xffffffff;
    die "Workspace $index is outside the current desktop range\n"
        unless defined($state->{workspace_count}) && $index < $state->{workspace_count};
    return $index;
}

sub _message ($self, $window, $name, @data) {
    my $ok = eval {
        $self->{x}->send_client_message($self->{root}, $window,
            $self->{atoms}{$name}, 32, pack('L5', @data), WM_EVENT_MASK, 0);
        1;
    };
    my $error = $@;
    # Checked send may read pending replies and events into libxcb's queues.
    # Arrange another pump even if the server rejected the send.
    $self->_schedule;
    die $error unless $ok;
    return 1;
}

sub activate_window ($self, $id, $timestamp = 0) {
    $id = $self->_target($id);
    $timestamp = _uint32($timestamp, 'X11 timestamp');
    return $self->_message($id, '_NET_ACTIVE_WINDOW', SOURCE_PAGER, $timestamp, 0, 0, 0);
}

sub minimize_window ($self, $id) {
    $id = $self->_target($id);
    return $self->_message($id, 'WM_CHANGE_STATE', 3, 0, 0, 0, 0);
}

sub close_window ($self, $id, $timestamp = 0) {
    $id = $self->_target($id);
    $timestamp = _uint32($timestamp, 'X11 timestamp');
    return $self->_message($id, '_NET_CLOSE_WINDOW', $timestamp, SOURCE_PAGER, 0, 0, 0);
}

sub switch_workspace ($self, $index, $timestamp = 0) {
    $index = $self->_workspace($index);
    $timestamp = _uint32($timestamp, 'X11 timestamp');
    return $self->_message($self->{root}, '_NET_CURRENT_DESKTOP', $index, $timestamp, 0, 0, 0);
}

sub move_window ($self, $id, $index) {
    $id = $self->_target($id);
    $index = $self->_workspace($index, 1);
    return $self->_message($id, '_NET_WM_DESKTOP', $index, SOURCE_PAGER, 0, 0, 0);
}

sub close ($self) {
    return unless $self->{x};
    my $watch = delete $self->{watch};
    $watch->cancel if $watch;
    my $deferred = delete $self->{deferred};
    $deferred->cancel if $deferred;
    my $x = delete $self->{x};
    $x->close;
    $self->{pending} = [];
    $self->{icons} = {};
    $self->{icon_dirty} = {};
}

sub DESTROY ($self) {
    local $@;
    eval { $self->close };
}

sub _fail ($self, $error) {
    return unless $self->{x};
    $self->close;
    $self->{error}->($self, $error);
}

sub _schedule ($self) {
    return if !$self->{x} || $self->{deferred};
    my $weak = $self;
    weaken($weak);
    $self->{deferred} = $self->{loop}->defer(sub {
        return unless $weak;
        delete $weak->{deferred};
        $weak->_pump;
    });
}

sub _event ($self, $e) {
    if ($e->{name} eq 'Error') {
        # This monitor sends checked requests; unexpected protocol errors
        # are not silently swallowed.
        die "Unexpected X11 error $e->{error_code}\n";
    }
    if ($e->{name} eq 'PropertyNotify') {
        if ($e->{window} == $self->{root}) {
            $self->{dirty} = 1 if $self->{root_atoms}{$e->{atom}};
        } elsif ($self->{subscribed}{$e->{window}}) {
            if ($e->{atom} == $self->{atoms}{_NET_WM_ICON}) {
                delete $self->{icons}{$e->{window}};
                $self->{icon_dirty}{$e->{window}} = 1;
                $self->{dirty} = 1;
            } else {
                $self->{dirty} = 1 if $self->{window_atoms}{$e->{atom}};
            }
        }
    } elsif ($e->{name} eq 'DestroyNotify') {
        if (delete $self->{subscribed}{$e->{window}}) {
            delete $self->{icons}{$e->{window}};
            $self->{icon_dirty}{$e->{window}} = 1;
            $self->{dirty} = 1;
        }
    }
}

sub _request ($self, $window, $key) {
    my $icon = $key eq '_NET_WM_ICON';
    delete $self->{icon_dirty}{$window} if $icon;
    my $request = $self->{x}->request('get_property',
        $window, $self->{atoms}{$key}, $icon ? $self->{atoms}{CARDINAL} : 0,
        0, $icon ? ICON_READ_UNITS : 1048576);
    push @{$self->{pending}}, [$window, $key, $request];
}

sub _collect ($self) {
    # X11 replies on a connection arrive in request order. Stop at the
    # first pending reply: polling a later cookie could otherwise read an
    # earlier reply into XCB's private queue without another fd notification.
    while (@{$self->{pending}}) {
        my ($window, $key, $request) = @{$self->{pending}[0]};
        my $result = $request->poll;
        last unless defined $result;
        shift @{$self->{pending}};
        if ($result->{status} eq 'connection_error') {
            die "X11 connection lost ($result->{connection_error})\n";
        }
        if ($result->{status} eq 'error') {
            my $code = $result->{error}{error_code};
            if ($window != $self->{root} && $code == 3) {
                $self->{gone}{$window} = 1;
                delete $self->{subscribed}{$window};
                delete $self->{icons}{$window};
                delete $self->{icon_dirty}{$window};
                next;
            }
            die "X11 property $key on $window failed ($code)\n";
        }
        if ($key eq '_NET_WM_ICON') {
            # A notification during this request invalidates the reply.
            # The next refresh will retry rather than cache stale data.
            unless ($self->{icon_dirty}{$window} || $self->{gone}{$window}) {
                my $p = $result->{reply};
                $self->{icons}{$window} = $p->{type} == $self->{atoms}{CARDINAL}
                    && $p->{format} == 32 && !$p->{bytes_after}
                    ? _decode_icon($p->{value}) : undef;
            }
        } else {
            $self->{properties}{$window}{$key} = $result->{reply};
        }
    }
}

# EWMH: repeated width, height, and width*height native-order ARGB words.
# Validate the entire sequence before decoding the selected image. Never
# allocate memory proportional to untrusted dimensions.
sub _decode_icon ($bytes) {
    return undef unless defined($bytes) && length($bytes)
        && length($bytes) <= ICON_READ_UNITS * 4 && length($bytes) % 4 == 0;
    my ($pos, $best, $score) = (0, undef, undef);
    my $len = length($bytes);
    while ($pos < $len) {
        return undef if $len - $pos < 8;
        my ($w, $h) = unpack('L2', substr($bytes, $pos, 8));
        $pos += 8;
        return undef unless $w && $h && $w <= int(($len - $pos) / 4 / $h);
        my $size = $w * $h * 4;
        my $edge = $w > $h ? $w : $h;
        # Prefer the smallest image that does not need enlargement.
        my $rank = $edge >= ICON_EDGE ? $edge - ICON_EDGE
            : ICON_READ_UNITS + ICON_EDGE - $edge;
        if (!defined($score) || $rank < $score) {
            $best = [$w, $h, $pos];
            $score = $rank;
        }
        $pos += $size;
    }
    my ($w, $h, $offset) = @$best;
    my $edge = $w > $h ? $w : $h;
    my ($ow, $oh) = ($w, $h);
    if ($edge > ICON_EDGE) {
        $ow = int($w * ICON_EDGE / $edge) || 1;
        $oh = int($h * ICON_EDGE / $edge) || 1;
    }
    my $rgba = '';
    for my $y (0 .. $oh - 1) {
        for my $x (0 .. $ow - 1) {
            my $i = int(($y + 0.5) * $h / $oh) * $w + int(($x + 0.5) * $w / $ow);
            my $argb = unpack('L', substr($bytes, $offset + 4 * $i, 4));
            $rgba .= pack('C4', ($argb >> 16) & 255, ($argb >> 8) & 255,
                $argb & 255, ($argb >> 24) & 255);
        }
    }
    return { width => $ow, height => $oh, rgba_base64 => encode_base64($rgba, '') };
}

sub _property ($self, $window, $key, $type, $format) {
    my $p = $self->{properties}{$window}{$key};
    return undef unless $p && $p->{type} == $self->{atoms}{$type}
        && $p->{format} == $format;
    # Do not silently interpret incomplete window lists or other properties.
    die "X11 property $key exceeds supported read length\n" if $p->{bytes_after};
    return $p->{value};
}

sub _numbers ($self, $window, $key, $type) {
    my $bytes = $self->_property($window, $key, $type, 32);
    return defined($bytes) ? [unpack('L*', $bytes)] : undef;
}

sub _first ($self, $window, $key, $type) {
    return ($self->_numbers($window, $key, $type) // [])->[0];
}

sub _title ($self, $window) {
    my $bytes = $self->_property($window, '_NET_WM_NAME', 'UTF8_STRING', 8);
    return decode('UTF-8', $bytes, FB_DEFAULT) if defined $bytes;
    $bytes = $self->_property($window, 'WM_NAME', 'STRING', 8);
    return defined($bytes) ? decode('ISO-8859-1', $bytes) : '';
}

sub _subscribe ($self, $window, $mask) {
    my $ok = eval { $self->{x}->select_input($window, $mask); 1 };
    return 1 if $ok;
    my $error = $@;
    return 0 if $error =~ /X11 protocol error 3 \(/;
    die $error;
}

sub _advance ($self) {
    my $x = $self->{x};
    my $root = $self->{root};
    if ($self->{stage} eq 'idle') {
        return (0, undef) unless $self->{dirty};
        $self->{dirty} = 0;
        $self->{properties} = {};
        $self->{gone} = {};
        $self->{stage} = 'root';
        $self->_request($root, $_) for @root_keys;
        die "X11 flush failed\n" unless $x->flush > 0;
        return (1, undef);
    }
    return (0, undef) if @{$self->{pending}};
    if ($self->{stage} eq 'root') {
        my $list = $self->_numbers($root, '_NET_CLIENT_LIST', 'WINDOW');
        $self->{managed} = defined($list) ? 1 : 0;
        my %seen;
        my @ids = grep { $_ && $_ != $root && !$seen{$_}++ } @{$list // []};
        $self->{ids} = \@ids;
        $self->{todo} = [@ids];
        my %keep = map { $_ => 1 } @ids;
        my $limit = @ids < ICON_WINDOW_LIMIT ? scalar @ids : ICON_WINDOW_LIMIT;
        $self->{icon_ids} = { map { $_ => 1 } @ids[0 .. $limit - 1] };
        for my $id (keys %{$self->{icons}}, keys %{$self->{icon_dirty}}) {
            next if $self->{icon_ids}{$id};
            delete $self->{icons}{$id};
            delete $self->{icon_dirty}{$id};
        }
        $self->{unsubscribe} = [grep { !$keep{$_} } keys %{$self->{subscribed}}];
        $self->{stage} = 'windows';
    }
    # Limit subscriptions and queries per loop turn; subscriptions are checked
    # XCB operations and can block. The eventual worker isolates that latency.
    if (@{$self->{unsubscribe}}) {
        for (splice @{$self->{unsubscribe}}, 0, 8) {
            $self->_subscribe($_, 0);
            delete $self->{subscribed}{$_};
        }
        return (1, undef);
    }
    if (@{$self->{todo}}) {
        for my $id (splice @{$self->{todo}}, 0, 8) {
            if (!$self->{subscribed}{$id}) {
                unless ($self->_subscribe($id, PROPERTY_CHANGE | STRUCTURE_NOTIFY)) {
                    $self->{gone}{$id} = 1;
                    next;
                }
                $self->{subscribed}{$id} = 1;
            }
            $self->_request($id, $_) for @window_keys;
            $self->_request($id, '_NET_WM_ICON')
                if $self->{icon_ids}{$id} && !exists $self->{icons}{$id};
        }
        die "X11 flush failed\n" unless $x->flush > 0;
        return (1, undef);
    }
    my @windows;
    for my $id (@{$self->{ids}}) {
        next if $self->{gone}{$id};
        my %states = map { $_ => 1 } @{
            $self->_numbers($id, '_NET_WM_STATE', 'ATOM') // []};
        push @windows, {
            xid => $id, title => $self->_title($id),
            workspace => $self->_first($id, '_NET_WM_DESKTOP', 'CARDINAL'),
            hidden => $states{$self->{atoms}{_NET_WM_STATE_HIDDEN}} ? 1 : 0,
            skip_taskbar => $states{$self->{atoms}{_NET_WM_STATE_SKIP_TASKBAR}} ? 1 : 0,
            window_types => $self->_numbers($id, '_NET_WM_WINDOW_TYPE', 'ATOM') // [],
            icon => $self->{icons}{$id},
        };
    }
    my $names = $self->_property($root, '_NET_DESKTOP_NAMES', 'UTF8_STRING', 8);
    my @names = defined($names) ? split(/\0/, $names, -1) : ();
    pop @names if @names && $names[-1] eq '';
    my $snapshot = {
        managed => $self->{managed}, windows => \@windows,
        active_window => $self->_first($root, '_NET_ACTIVE_WINDOW', 'WINDOW'),
        current_workspace => $self->_first($root, '_NET_CURRENT_DESKTOP', 'CARDINAL'),
        workspace_count => $self->_first($root, '_NET_NUMBER_OF_DESKTOPS', 'CARDINAL'),
        workspace_names => [map { decode('UTF-8', $_, FB_DEFAULT) } @names],
    };
    $self->{stage} = 'idle';
    delete @{$self}{qw(properties gone ids todo unsubscribe)};
    my $encoded = $json->encode($snapshot);
    return (0, undef) if defined($self->{encoded}) && $encoded eq $self->{encoded};
    $self->{encoded} = $encoded;
    $self->{snapshot} = $snapshot;
    return (0, dclone($snapshot));
}

sub _pump ($self) {
    return unless $self->{x};
    my $snapshot;
    my $ok = eval {
        my $x = $self->{x};
        my $count = 0;
        while ($count < 64 && (my $event = $x->poll_event)) {
            $count++;
            $self->_event($event);
        }
        $self->_collect;
        my ($more, $next) = $self->_advance;
        $snapshot = $next;
        # Reply polling and checked operations can move events into XCB's
        # private queue even when the descriptor is no longer readable.
        while ($count < 64 && (my $event = $x->poll_queued_event)) {
            $count++;
            $self->_event($event);
        }
        $self->_schedule if $count == 64 || $more
            || ($self->{stage} eq 'idle' && $self->{dirty});
        1;
    };
    return $self->_fail($@) unless $ok;
    $self->{change}->($self, $snapshot) if defined $snapshot && $self->{x};
}

1;

__END__

=head1 NAME

PXDE::X11 - Watch and control desktop state on an X11 display

=head1 SYNOPSIS

 use Linux::Event::Loop;
 use PXDE::X11;
 my $loop = Linux::Event::Loop->new;
 my $desktop = PXDE::X11->new(
     loop => $loop,
     on_change => sub ($desktop, $state) {
         say "Windows: ", scalar @{$state->{windows}};
     },
 );
 $loop->run;

=head1 METHODS

=head2 new(loop => $loop, display => $display, on_change => $callback, on_error => $callback)

Watch the selected display. Omit display to use DISPLAY. The first snapshot
arrives through on_change after the loop runs. The callback receives the
monitor and a copy of the new state. on_error receives the monitor and error
text after the connection is closed; the default throws.

=head2 snapshot

Return a copy of the most recent state, or undef before the first snapshot.
Fields: managed (whether the EWMH client list exists), windows (ordered
array of hashes), active_window, current_workspace, workspace_count and
workspace_names. Missing numeric properties are undef. Workspace numbers
start at zero. A window has xid, title, workspace (0xffffffff means all
workspaces), hidden, skip_taskbar, and window_types (atom IDs).
Hidden is the EWMH hidden flag, not an independent minimized-state test.
The optional icon value is undef or a hash containing width, height and
rgba_base64 (straight-alpha, row-major RGBA bytes encoded as base64).
The monitor chooses an icon from _NET_WM_ICON, shrinks it to fit 24 by 24
pixels without enlarging it, and caches the result until the property
changes or the window leaves the client list. Missing, malformed, or
oversized properties yield undef. For bounded IPC, only the first 512
managed windows are considered for icons. The icon property read is
limited to 1 MiB. No legacy pixmap or icon-theme fallback is performed.

=head2 close

Stop watching and release the connection. Safe to call again. The caller
owns the Linux::Event loop. Do not use this object across a fork.

=head1 DESKTOP CONTROL

These methods send requests to the window manager using EWMH or ICCCM.
They return 1 after a checked X11 send succeeds, not after the window
manager performs the action. The window manager may ignore or refuse
a request. The monitor does not change its cache optimistically; observe
subsequent snapshots to see the actual result.

Call these methods after the first managed snapshot. Window IDs must be
present in that snapshot; workspace numbers must be within its workspace
count. A window or workspace may disappear after validation. Invalid
arguments or failed sends throw. The checked send can block.

Optional timestamps are unsigned 32-bit X server event times (milliseconds),
not Unix time. Pass the timestamp of the triggering user event if available.
The default 0 means CurrentTime; some window managers may refuse activation
without a recent user timestamp. Requests identify PXDE as a pager.

=head2 activate_window($xid, $timestamp = 0)

Request focus/activation through _NET_ACTIVE_WINDOW.

=head2 minimize_window($xid)

Request iconification through ICCCM WM_CHANGE_STATE, IconicState (3).
Use activate_window to request restoration. Does not directly unmap a window.

=head2 close_window($xid, $timestamp = 0)

Request normal window-manager close through _NET_CLOSE_WINDOW.
Does not directly destroy the window or kill its client.

=head2 switch_workspace($index, $timestamp = 0)

Request a switch to a zero-based workspace through _NET_CURRENT_DESKTOP.

=head2 move_window($xid, $index)

Request moving a window through _NET_WM_DESKTOP. Pass 4294967295
(0xffffffff) to request that the window appear on all workspaces.

=head1 LIMITATIONS

This is the direct monitor and controller. For applications, use
L<PXDE::X11::Client> to isolate X11 operations in a worker.
It uses X11 notifications to refresh state, batches asynchronous property
reads, and does not periodically poll the desktop. Startup, event-mask
changes, checked control messages and flushing can block. Snapshots are eventually consistent, not
atomic; changes during collection trigger another refresh. It refreshes
the complete client list on relevant changes, so very busy desktops may
require more granular updates later. Legacy COMPOUND_TEXT titles are not
decoded. It does not implement RandR. IPC is provided by L<PXDE::X11::Client>.

=head1 LICENSE

MIT License

Copyright (c) 2026 Joshua S. Day

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

=cut
