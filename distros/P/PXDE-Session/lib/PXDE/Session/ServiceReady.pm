package PXDE::Session::ServiceReady;
use v5.36;
use Scalar::Util qw(weaken);
use Linux::Event::Kernel::Process 0.121;
use Linux::Event::Kernel::Timer;
use POSIX qw(SIGINT SIGTERM SIGKILL);

sub new ($class, %args) {
    require PXDE::Service::Client;
    require PXDE::Service::Endpoint;
    my $dir = $ENV{XDG_RUNTIME_DIR};
    # Validate before spawning. The service itself owns the endpoint lock.
    PXDE::Service::Endpoint::socket_path($dir);
    my $self = bless {
        loop => $args{loop}, ready => $args{on_ready}, exit => $args{on_exit},
        error => $args{on_error}, x11 => $args{x11}, dir => $dir,
        timeout => $args{timeout}, shutdown_timeout => $args{shutdown_timeout},
        state => 'starting', buffer => '',
    }, $class;
    my $weak = $self;
    weaken($weak);
    $self->{child} = Linux::Event::Kernel::Process->spawn(
        loop => $self->{loop}, stdin => 'null', stdout => 'pipe', unblock_signals => [SIGINT, SIGTERM],
        command => [@{$args{command}}, '--runtime-dir', $dir, '--notify-ready',
            $self->{x11} ? '--x11' : '--no-x11'],
        on_stdout => sub ($p, $bytes) { $weak->_stdout($bytes) if $weak },
        on_stdout_eof => sub ($p) {
            $weak->_fail("Service closed its readiness pipe\n")
                if $weak && $weak->{state} eq 'starting' && !$weak->{notified};
        },
        on_exit => sub ($p) { $weak->_exited($p) if $weak },
    );
    $self->{startup} = Linux::Event::Kernel::Timer->new(
        loop => $self->{loop}, after => $self->{timeout},
        on_timer => sub ($timer) {
            return unless $weak;
            delete $weak->{startup};
            $weak->_fail("Service readiness timed out\n");
        },
    );
    return $self;
}

sub pid ($self) { return $self->{child} ? $self->{child}->pid : undef }

sub _stdout ($self, $bytes) {
    return unless $self->{state} eq 'starting' && !$self->{notified};
    $self->{buffer} .= $bytes;
    if ($self->{buffer} =~ /\APXDE-SERVICE-READY 1\n/) {
        $self->{notified} = 1;
        delete $self->{buffer};
        # Do not connect before the child confirms that it owns the listener.
        my $ok = eval { $self->_connect; 1 };
        $self->_fail("Service connection setup failed: $@") unless $ok;
    } elsif (length($self->{buffer}) > 64 || $self->{buffer} =~ /\n/) {
        $self->_fail("Invalid service readiness notification\n");
    }
}

sub _connect ($self) {
    my $weak = $self;
    weaken($weak);
    my $client = PXDE::Service::Client->new(
        loop => $self->{loop}, runtime_dir => $self->{dir}, timeout => $self->{timeout},
        on_ready => sub ($c) {
            return unless $weak && $weak->{state} eq 'starting';
            $c->ping(sub ($c, $reply) {
                return unless $weak && $weak->{state} eq 'starting';
                return $weak->_fail("Service ping failed\n")
                    unless $reply->{status} eq 'ok' && ref($reply->{value}) eq 'HASH'
                        && $reply->{value}{pong};
                if (!$weak->{x11}) { return $weak->_ready }
                # Subscribe first, then query so no transition is missed.
                $c->subscribe('desktop.changed', sub ($c, $sub) {
                    return unless $weak && $weak->{state} eq 'starting';
                    return $weak->_fail("Service desktop subscription failed\n")
                        unless $sub->{status} eq 'ok';
                    $c->desktop_info(sub ($c, $info) {
                        return unless $weak && $weak->{state} eq 'starting';
                        return $weak->_fail("Service desktop query failed\n")
                            unless $info->{status} eq 'ok';
                        $weak->_desktop($info->{value});
                    });
                });
            });
        },
        on_event => sub ($c, $event) {
            $weak->_desktop($event->{value})
                if $weak && $weak->{state} eq 'starting'
                    && ($event->{topic} // '') eq 'desktop.changed';
        },
        on_error => sub ($c, $message) {
            $weak->_fail("Service IPC: $message\n")
                if $weak && $weak->{state} eq 'starting';
        },
    );
    if ($self->{state} eq 'starting') { $self->{client} = $client }
    else { $client->close }
}

sub _desktop ($self, $info) {
    return $self->_fail("Invalid service desktop state\n") unless ref($info) eq 'HASH';
    my $state = $info->{state} // '';
    return if $state eq 'starting';
    return $self->_ready if $state eq 'ready';
    $self->_fail("Service desktop worker is not ready ($state)\n");
}

sub _clear_startup ($self) {
    if (my $t = delete $self->{startup}) { $t->cancel }
    if (my $c = delete $self->{client}) { $c->close }
}

sub _ready ($self) {
    return unless $self->{state} eq 'starting';
    $self->{state} = 'ready';
    $self->_clear_startup;
    $self->{ready}->();
}

sub _fail ($self, $message) {
    return unless $self->{state} eq 'starting';
    $self->stop;
    $self->{error}->($message);
}

sub _send ($self, $signal) {
    my $p = $self->{child} or return;
    eval { $p->signal($signal); 1 } or warn "Could not signal service: $@";
}

sub stop ($self) {
    return if $self->{state} eq 'stopping' || $self->{state} eq 'exited';
    $self->{state} = 'stopping';
    $self->_clear_startup;
    $self->_send(SIGTERM);
    my $weak = $self;
    weaken($weak);
    $self->{deadline} = Linux::Event::Kernel::Timer->new(
        loop => $self->{loop}, after => $self->{shutdown_timeout},
        on_timer => sub ($t) {
            return unless $weak;
            delete $weak->{deadline};
            $weak->_send(SIGKILL);
        },
    );
}

sub _exited ($self, $p) {
    my $requested = $self->{state} eq 'stopping';
    $self->{state} = 'exited';
    $self->_clear_startup;
    if (my $t = delete $self->{deadline}) { $t->cancel }
    delete $self->{child};
    $self->{exit}->($requested, $p->exit_code, $p->term_signal);
}

1;

__END__

=head1 NAME

PXDE::Session::ServiceReady - Internal service startup and shutdown

=head1 DESCRIPTION

Starts a foreground PXDE service and waits for its listener notification.
Then sends an IPC ping. In X11 mode it also waits for the desktop worker.
The check uses events and one startup deadline, not repeated connections.
The process stays supervised after readiness. This is an internal module.

=cut
