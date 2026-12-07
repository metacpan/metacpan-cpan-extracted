package PXDE::Session::WMReady;
use v5.36;
use PXDE::XCB 0.001 qw(PROPERTY_CHANGE STRUCTURE_NOTIFY SUBSTRUCTURE_NOTIFY WINDOW);
use Scalar::Util qw(weaken);

# The exclusive root event mask held by a normal X11 window manager.
use constant REDIRECT => 1 << 20;

sub new ($class, %args) {
    my $x = PXDE::XCB->new;
    my $root = $x->screen->{root};
    my $atom = $x->intern_atom('_NET_SUPPORTING_WM_CHECK');
    # Subscribe before the preflight check and before starting the child.
    $x->select_input($root, PROPERTY_CHANGE | SUBSTRUCTURE_NOTIFY);
    die "A window manager is already running on DISPLAY\n"
        if $x->get_window_attributes($root)->{all_event_masks} & REDIRECT;
    my $self = bless { x => $x, root => $root, atom => $atom,
        loop => $args{loop}, ready => $args{on_ready}, error => $args{on_error},
        dirty => 1, stage => 'idle' }, $class;
    my $weak = $self;
    weaken($weak);
    $self->{watch} = $self->{loop}->watch(
        fd => $x->file_descriptor,
        read => sub ($w) { $weak->_pump if $weak },
        error => sub ($w) { $weak->_fail("X11 connection lost\n") if $weak },
    );
    $self->_schedule;
    return $self;
}

sub close ($self) {
    my $x = delete $self->{x} or return;
    if (my $w = delete $self->{watch}) { $w->cancel }
    if (my $d = delete $self->{deferred}) { $d->cancel }
    delete $self->{request};
    delete $self->{ready};
    delete $self->{error};
    $x->close;
    return;
}

sub DESTROY ($self) { local $@; eval { $self->close } }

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

sub _fail ($self, $message) {
    my $callback = $self->{error} or return;
    $self->close;
    $callback->($message);
}

sub _event ($self, $e) {
    die "Unexpected X11 error $e->{error_code}\n" if $e->{name} eq 'Error';
    if ($e->{name} eq 'PropertyNotify' && $e->{atom} == $self->{atom}
        && ($e->{window} == $self->{root} || $e->{window} == ($self->{candidate} // 0))) {
        $self->{dirty} = 1;
    } elsif ($e->{name} eq 'DestroyNotify' || $e->{name} eq 'CreateNotify'
        || $e->{name} eq 'MapNotify') {
        $self->{dirty} = 1;
    }
}

sub _request ($self, $stage, $op, @args) {
    $self->{stage} = $stage;
    $self->{request} = $self->{x}->request($op, @args);
    die "X11 flush failed\n" unless $self->{x}->flush > 0;
}

sub _property ($self, $window, $stage) {
    $self->_request($stage, 'get_property', $window, $self->{atom}, WINDOW, 0, 1);
}

sub _window ($reply) {
    return 0 unless $reply && $reply->{type} == WINDOW && $reply->{format} == 32
        && !$reply->{bytes_after} && length($reply->{value}) == 4;
    return unpack('L', $reply->{value});
}

sub _advance ($self) {
    my $x = $self->{x};
    if ($self->{stage} eq 'idle') {
        return (0, 0) unless $self->{dirty};
        $self->{dirty} = 0;
        $self->_property($self->{root}, 'root');
        return (1, 0);
    }
    my $result = $self->{request}->poll;
    return (0, 0) unless defined $result;
    delete $self->{request};
    my $stage = $self->{stage};
    $self->{stage} = 'idle';
    die "X11 connection lost\n" if $result->{status} eq 'connection_error';
    if ($result->{status} eq 'error') {
        return (0, 0) if $stage eq 'child' && $result->{error}{error_code} == 3;
        die "X11 readiness request failed ($result->{error}{error_code})\n";
    }
    my $p = $result->{reply};
    if ($stage eq 'root') {
        my $id = _window($p);
        return (0, 0) if !$id || $id == $self->{root};
        if ($id != ($self->{candidate} // 0)) {
            if (my $old = delete $self->{candidate}) {
                eval { $x->select_input($old, 0) };
            }
            # Checked subscription may make one X11 round trip. Read the
            # child property after subscribing so changes cannot be missed.
            my $ok = eval { $x->select_input($id, PROPERTY_CHANGE | STRUCTURE_NOTIFY); 1 };
            if (!$ok) {
                return (0, 0) if $@ =~ /X11 protocol error 3 \(/;
                die $@;
            }
            $self->{candidate} = $id;
        }
        $self->_property($id, 'child');
        return (1, 0);
    }
    if ($stage eq 'child') {
        return (0, 0) if _window($p) != $self->{candidate};
        $self->_request('attributes', 'get_window_attributes', $self->{root});
        return (1, 0);
    }
    return (0, !!($p->{all_event_masks} & REDIRECT));
}

sub _pump ($self) {
    my $x = $self->{x} or return;
    my $ready;
    my $ok = eval {
        my $count = 0;
        while ($count < 64 && (my $e = $x->poll_event)) {
            $count++; $self->_event($e);
        }
        my ($more, $valid) = $self->_advance;
        while ($count < 64 && (my $e = $x->poll_queued_event)) {
            $count++; $self->_event($e);
        }
        $ready = $valid && !$self->{dirty} && $count < 64;
        $self->_schedule if !$ready && ($more || $count == 64
            || ($self->{stage} eq 'idle' && $self->{dirty}));
        1;
    };
    return $self->_fail($@) unless $ok;
    if ($ready) {
        my $callback = $self->{ready};
        $self->close;
        $callback->();
    }
}

1;

__END__

=head1 NAME

PXDE::Session::WMReady - Internal X11 window manager readiness check

=head1 DESCRIPTION

Used by PXDE::Session. Watches root and support-window changes. Checks
the EWMH support window and the root redirect mask. Does not take over
the display. Connection setup and checked subscriptions can wait for
X11; property and attribute replies during startup are collected through
the event loop. This is an internal module, not a public API.

=cut
