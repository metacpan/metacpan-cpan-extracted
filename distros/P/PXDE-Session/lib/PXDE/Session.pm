package PXDE::Session;
use v5.36;
use Carp qw(croak);
use POSIX qw(SIGTERM SIGKILL SIGINT);
use Scalar::Util qw(blessed weaken);
use Linux::Event 0.121;
use Linux::Event::Loop;
use Linux::Event::Kernel::Process 0.121;
use Linux::Event::Kernel::Signal;
use Linux::Event::Kernel::Timer;
use PXDE::Session::Config;

our $VERSION = '0.001';

sub new ($class, %option) {
    my $config = delete($option{config}) // PXDE::Session::Config->new;
    croak 'config must be a PXDE::Session::Config object'
        unless blessed($config) && $config->isa('PXDE::Session::Config');
    my $ready = delete($option{on_ready}) // sub ($session) {};
    croak 'on_ready must be a code reference' unless ref($ready) eq 'CODE';
    croak 'Unknown option: ' . join(', ', sort keys %option) if %option;
    return bless {
        config => $config, on_ready => $ready, state => 'new', status => undef,
        loop => Linux::Event::Loop->new, components => {}, component_order => [], autostart => {}, autostart_order => [],
        component_specs => {}, restart_count => {}, restart_timers => {},
    }, $class;
}

sub state ($self) { return $self->{state} }
sub status ($self) { return $self->{status} }
sub loop ($self) { return $self->{loop} }
sub child_pid ($self) { return $self->{child} ? $self->{child}->pid : undef }

sub service_pid ($self) { return $self->{service} ? $self->{service}->pid : undef }

sub component_pid ($self, $name) {
    return $self->{components}{$name} ? $self->{components}{$name}->pid : undef;
}

sub component_restart_count ($self, $name) {
    return $self->{restart_count}{$name} // 0;
}

sub autostart_pid ($self, $id) {
    return $self->{autostart}{$id} ? $self->{autostart}{$id}->pid : undef;
}

sub start ($self) {
    croak 'Session can only be started once' unless $self->{state} eq 'new';
    $self->{state} = 'starting';
    my $ok = eval {
        $self->{signal} = Linux::Event::Kernel::Signal->new(
            loop => $self->{loop}, signals => [SIGINT, SIGTERM],
            on_signal => sub ($watch, $number, $count) { $self->stop },
        );
        if ($self->{config}->x11) {
            die "DISPLAY is required for X11 mode\n" unless length($ENV{DISPLAY} // '');
            require PXDE::Session::WMReady;
            my $weak = $self;
            weaken($weak);
            $self->{wm_ready} = PXDE::Session::WMReady->new(
                loop => $self->{loop},
                on_ready => sub { $weak->_wm_ready if $weak },
                on_error => sub ($message) { $weak->_startup_failed($message) if $weak },
            );
            $self->{startup_deadline} = Linux::Event::Kernel::Timer->new(
                loop => $self->{loop}, after => $self->{config}->startup_timeout,
                on_timer => sub ($timer) {
                    delete $self->{startup_deadline};
                    $self->_startup_failed("Window manager readiness timed out\n");
                },
            );
        }
        $self->{child} = Linux::Event::Kernel::Process->spawn(
            loop => $self->{loop},
            command => $self->{config}->window_manager,
            stdin => 'null', unblock_signals => [SIGINT, SIGTERM],
            on_exit => sub ($process) {
                my $code = $process->exit_code;
                my $sig = $process->term_signal;
                my $requested = $self->{state} eq 'stopping';
                my $status = $requested ? ($self->{failure} // 0)
                    : defined($code) ? $code : defined($sig) ? 128 + $sig : 1;
                if (!$requested && $self->{state} eq 'starting' && !$status) {
                    $status = 1;
                }
                delete $self->{child};
                if ($self->{service} || keys %{$self->{components}} || keys %{$self->{autostart}} || keys %{$self->{restart_timers}}) {
                    $self->{failure} = $status || (!$requested ? 1 : 0);
                    if ($self->{state} eq 'stopping') { $self->_advance_shutdown }
                    else { $self->stop }
                } else {
                    $self->_finish($status);
                }
            },
        );
        $self->_wm_ready unless $self->{config}->x11;
        1;
    };
    if (!$ok) {
        my $error = $@;
        $self->_finish(1);
        die $error;
    }
    return $self;
}

sub _clear_startup ($self) {
    if (my $timer = delete $self->{startup_deadline}) { $timer->cancel }
    if (my $monitor = delete $self->{wm_ready}) { $monitor->close }
}

sub _startup_failed ($self, $message) {
    warn $message;
    $self->{failure} = 1;
    $self->stop;
}

sub _wm_ready ($self) {
    return unless $self->{state} eq 'starting';
    $self->_clear_startup;
    my $command = $self->{config}->service_command;
    return $self->_start_components unless $command;
    my $weak = $self;
    weaken($weak);
    my $ok = eval {
        require PXDE::Session::ServiceReady;
        $self->{service} = PXDE::Session::ServiceReady->new(
            loop => $self->{loop}, command => $command,
            x11 => $self->{config}->x11, timeout => $self->{config}->startup_timeout,
            shutdown_timeout => $self->{config}->shutdown_timeout,
            on_ready => sub { $weak->_start_components if $weak },
            on_error => sub ($message) { $weak->_startup_failed($message) if $weak },
            on_exit => sub ($requested, $code, $signal) {
                return unless $weak;
                delete $weak->{service};
                unless ($requested && $weak->{state} eq 'stopping') {
                    warn "PXDE service exited unexpectedly\n";
                    $weak->{failure} = 1;
                }
                if ($weak->{state} eq 'stopping') {
                    $weak->_advance_shutdown;
                } else {
                    $weak->stop;
                }
            },
        );
        1;
    };
    $self->_startup_failed("Cannot start PXDE service: $@") unless $ok;
}

sub _start_components ($self) {
    return unless $self->{state} eq 'starting';
    for my $entry (@{$self->{config}->components}) {
        my $name = $entry->{name};
        $self->{component_specs}{$name} = $entry;
        push @{$self->{component_order}}, $name;
        my $ok = eval { $self->_spawn_component($name); 1 };
        return $self->_startup_failed("Cannot start component $name: $@") unless $ok;
    }
    $self->_start_autostart;
}

sub _spawn_component ($self, $name) {
    my $weak = $self;
    weaken($weak);
    $self->{components}{$name} = Linux::Event::Kernel::Process->spawn(
        loop => $self->{loop}, command => $self->{component_specs}{$name}{command},
        stdin => 'null', unblock_signals => [SIGINT, SIGTERM],
        on_exit => sub ($p) { $weak->_component_exit($name, $p) if $weak },
    );
}

sub _recover_component ($self, $name, $reason) {
    return unless $self->{state} eq 'running';
    my $entry = $self->{component_specs}{$name};
    my $limit = $entry->{restart_limit} // 0;
    my $count = $self->component_restart_count($name);
    if ($count >= $limit) {
        return $self->_startup_failed("Component $name $reason; restart limit exhausted ($count/$limit)\n");
    }
    warn "Component $name $reason; scheduling restart " . ($count + 1) . "/$limit\n";
    my $weak = $self;
    weaken($weak);
    $self->{restart_timers}{$name} = Linux::Event::Kernel::Timer->new(
        loop => $self->{loop}, after => $entry->{restart_delay} // 1,
        on_timer => sub ($timer) {
            return unless $weak;
            delete $weak->{restart_timers}{$name};
            return unless $weak->{state} eq 'running';
            ++$weak->{restart_count}{$name};
            my $ok = eval { $weak->_spawn_component($name); 1 };
            unless ($ok) {
                my $error = "$@";
                $error =~ s/\s+\z//;
                $weak->_recover_component($name, "restart failed ($error)");
            }
        },
    );
}

sub _cancel_restarts ($self) {
    my $timers = $self->{restart_timers};
    $self->{restart_timers} = {};
    $_->cancel for values %$timers;
}

sub _start_autostart ($self) {
    return unless $self->{state} eq 'starting';
    return $self->_ready unless $self->{config}->autostart;
    my @entries;
    my $ok = eval {
        require PXDE::Session::Autostart;
        @entries = PXDE::Session::Autostart->entries;
        1;
    };
    return $self->_startup_failed("Cannot load autostart: $@") unless $ok;
    my $weak = $self;
    weaken($weak);
    for my $item (@entries) {
        my ($id, $entry) = @$item;
        my $started = eval {
            $self->{autostart}{$id} = PXDE::Session::Autostart->spawn(
                $entry, loop => $self->{loop},
                terminal => $self->{config}->autostart_terminal,
                on_exit => sub ($p) {
                    return unless $weak;
                    delete $weak->{autostart}{$id};
                    if ($weak->{state} eq 'stopping') { $weak->_advance_shutdown }
                    elsif (($p->exit_code // 1) != 0) { warn "Autostart $id exited with an error\n" }
                },
            );
            push @{$self->{autostart_order}}, $id;
            1;
        };
        warn "Cannot start autostart $id: $@" unless $started;
    }
    $self->_ready;
}

sub _component_exit ($self, $name, $process) {
    delete $self->{components}{$name};
    if ($self->{state} ne 'stopping') {
        my $code = $process->exit_code;
        my $sig = $process->term_signal;
        my $reason = defined($code) ? "exit $code" : defined($sig) ? "signal $sig" : 'unknown status';
        if ($self->{state} eq 'running') {
            $self->_recover_component($name, "exited unexpectedly ($reason)");
        } else {
            $self->_startup_failed("Component $name exited unexpectedly ($reason)\n");
        }
    } else {
        $self->_advance_shutdown;
    }
}

sub _ready ($self) {
    return unless $self->{state} eq 'starting';
    $self->_clear_startup;
    $self->{state} = 'running';
    my $ok = eval { $self->{on_ready}->($self); 1 };
    $self->_startup_failed($@) unless $ok;
}

sub run ($self) {
    $self->start if $self->{state} eq 'new';
    $self->{loop}->run if $self->{state} ne 'stopped';
    croak 'Session loop stopped before the child exited'
        unless $self->{state} eq 'stopped';
    return $self->{status};
}

sub _send ($self, $number) {
    my $child = $self->{child} or return;
    # The child may have exited just before the signal was sent.
    # Its exit event still owns reaping and final cleanup.
    eval { $child->signal($number); 1 }
        or warn "Could not signal session child: $@";
    return;
}

sub stop ($self) {
    return $self if $self->{state} eq 'stopping' || $self->{state} eq 'stopped';
    if ($self->{state} eq 'new') {
        $self->{state} = 'stopped';
        $self->{status} = 0;
        return $self;
    }
    $self->{state} = 'stopping';
    $self->_cancel_restarts;
    $self->_clear_startup;
    $self->_advance_shutdown;
    return $self;
}

sub _shutdown_processes ($self) {
    return (
        (map { [$_, $self->{autostart}{$_}] } reverse @{$self->{autostart_order}}),
        (map { [$_, $self->{components}{$_}] } reverse @{$self->{component_order}}),
    );
}

sub _advance_shutdown ($self) {
    # Give all remaining desktop components a common grace period.
    # Do not stop the service while any of them is still running.
    if (keys %{$self->{components}} || keys %{$self->{autostart}}) {
        return if $self->{component_shutdown};
        $self->{component_shutdown} = 1;
        for my $item ($self->_shutdown_processes) {
            my ($name, $p) = @$item;
            next unless $p;
            eval { $p->signal(SIGTERM); 1 } or warn "Could not stop $name: $@";
        }
        my $weak = $self;
        weaken($weak);
        $self->{component_deadline} = Linux::Event::Kernel::Timer->new(
            loop => $self->{loop}, after => $self->{config}->shutdown_timeout,
            on_timer => sub ($t) {
                return unless $weak;
                delete $weak->{component_deadline};
                for my $item ($weak->_shutdown_processes) {
                    my ($name, $p) = @$item;
                    next unless $p;
                    eval { $p->signal(SIGKILL); 1 } or warn "Could not kill $name: $@";
                }
            },
        );
        return;
    }
    if (my $t = delete $self->{component_deadline}) { $t->cancel }
    if ($self->{service}) { $self->{service}->stop }
    else { $self->_stop_wm }
}

sub _stop_wm ($self) {
    return $self->_finish($self->{failure} // 0) unless $self->{child};
    return if $self->{deadline};
    $self->_send(SIGTERM);
    $self->{deadline} = Linux::Event::Kernel::Timer->new(
        loop => $self->{loop}, after => $self->{config}->shutdown_timeout,
        on_timer => sub ($timer) {
            delete $self->{deadline};
            $self->_send(SIGKILL);
        },
    );
    return $self;
}

sub _finish ($self, $status) {
    $self->_cancel_restarts;
    $self->_clear_startup;
    delete $self->{on_ready};
    if (my $t = delete $self->{component_deadline}) { $t->cancel }
    if (my $timer = delete $self->{deadline}) { $timer->cancel }
    if (my $signal = delete $self->{signal}) { $signal->cancel }
    $self->{state} = 'stopped';
    $self->{status} = $status;
    $self->{loop}->stop;
    return;
}

1;

__END__

=head1 NAME

PXDE::Session - Start and supervise a PXDE desktop session

=head1 SYNOPSIS

  use PXDE::Session;
  use PXDE::Session::Config;

  # A safe example that does not use your desktop.
  my $config = PXDE::Session::Config->new(
      window_manager => [$^X, '-e', 'exit 0'],
  );
  my $session = PXDE::Session->new(config => $config);
  exit $session->run;

=head1 DESCRIPTION

This session manager starts the foreground window manager and an optional
shared desktop service, followed by configured desktop components.
It watches these processes until they exit. In X11 mode it checks for an existing window manager before launch
and waits for EWMH readiness. Use a private Xvfb display for X11 tests.

Linux::Event watches the child and handles SIGINT and SIGTERM.
There is no polling loop, extra thread, GTK, GLib or RmlUi.
Children inherit the current environment. Standard input is connected
to /dev/null. The service's stdout is reserved for its readiness notice;
other output streams are inherited.

=head1 METHODS

=head2 new(config => $config)

Make a session with its own event loop. No program is started yet.
The optional C<on_ready> callback takes the session object. It runs once
when the session enters running state. With a service configured, this
happens only after the service responds to IPC and its X11 worker is ready.
Configured desktop components and enabled autostart apps have been
spawned at this point, but
may not have opened their windows yet. Without X11 or a service the
callback runs inside start.
The config object is optional. See L<PXDE::Session::Config>.

=head2 start

Start the configured program and set up signal handling. Returns the
session. A session can only be started once. Startup errors are raised
and leave the session stopped with status 1.

=head2 run

Start the session if needed and run its loop until the child exits.
Return the window manager's exit code, or 128 plus its signal number.
Service, component or startup failure returns nonzero. A requested shutdown
returns 0 once the managed children have been collected.

=head2 stop

Ask autostart apps and desktop components to stop first, then the service (if enabled),
then the window manager. Each stage has a grace period before SIGKILL.
The desktop components share one grace period. Keep the loop running
until all managed children exit. Calling stop again is safe. Calling it before start closes the
unused session without starting a child.

=head2 state

Return new, starting, running, stopping or stopped. In X11 mode,
running means a window manager has passed the EWMH readiness check and,
if enabled, the shared service is ready. All configured desktop
components have been started. This does not prove their windows are ready.

=head2 status

Return the final exit code, or undef before the session stops.

=head2 child_pid

Return the managed child's PID, or undef when there is no child.

=head2 service_pid

Return the managed service PID, or undef if disabled or exited.

=head2 component_pid($name)

Return the PID of a named desktop component, or undef if it is not running.

=head2 component_restart_count($name)

Return the number of restart attempts made for a named component in this
session. The initial launch does not count. A pending restart does not
count until it is attempted. Unknown names return zero.

=head2 autostart_pid($id)

Return the PID of a running autostart app by its desktop filename,
or undef if it is not running.

=head2 loop

Return the session's Linux::Event loop. You may add timers or other
event sources. Do not stop the loop directly while a child is alive.
Use the session's stop method instead.

=head1 LIMITS

Only direct children are managed. They must stay in the foreground.
The optional shared service starts after window manager readiness and
stops before the window manager. Unexpected service exit ends the session.
A configured desktop component may restart after an unexpected exit if
its settings allow it. The session ends if the restart limit is exhausted
or the initial launch fails. Pending restarts are cancelled on logout.
Autostart apps are optional: an app exit or failed launch does not end
the session. Live direct autostart children are stopped at logout.
This release does not manage descendants, restart the shared service
or window manager. See the README for manual display manager setup. The
X11 check is not an atomic lock against another manager starting at the
same time. Never use a replacement command on an existing desktop.

=head1 LICENSE

MIT. See the LICENSE file.

=cut
