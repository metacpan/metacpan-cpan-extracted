package PXDE::X11::Client;
use v5.36;
use Linux::Event 0.120;
use Linux::Event::Kernel::Process;
use Linux::Event::Kernel::Timer;
use PXDE::X11::IPC;
use Socket qw(AF_UNIX SOCK_STREAM);
use POSIX qw(SIGKILL);
use Scalar::Util qw(weaken looks_like_number);
use File::Spec;
use Storable qw(dclone);
our $VERSION = '0.004';

sub new ($class, %args) {
    my $loop = delete $args{loop} // die "loop is required\n";
    my $display = delete $args{display};
    my $timeout = delete $args{timeout} // 10;
    die "timeout must be between 0 and 300 seconds (exclusive of zero)\n"
        unless looks_like_number($timeout) && $timeout > 0 && $timeout <= 300;
    my %callbacks;
    for my $name (qw(on_change on_result on_error on_exit)) {
        my $cb = delete $args{$name} // ($name eq 'on_error' ? sub ($self, $error) { warn $error } : sub {});
        die "$name must be a code reference\n" unless ref($cb) eq 'CODE';
        $callbacks{$name} = $cb;
    }
    die "Unknown option: $_\n" for keys %args;
    my $self = bless {
        loop => $loop, timeout => $timeout, %callbacks,
        state => 'starting', pending => {}, next_id => 0,
        reaped => 0, owner => $$,
    }, $class;
    my $weak = $self;
    weaken($weak);
    # Process owns reaping. The independent guard also works if the client
    # object is dropped before the process exits.
    my $guard = $self->{guard} = {};
    socketpair(my $parent, my $child, AF_UNIX, SOCK_STREAM, 0)
        or die "socketpair: $!\n";
    my @inc = map { '-I' . File::Spec->rel2abs($_) } grep { !ref } @INC;
    my @cmd = ($^X, @inc, '-MPXDE::X11::Worker', '-e',
        'PXDE::X11::Worker::run()', '--');
    push @cmd, $display if defined $display;
    my $process = Linux::Event::Kernel::Process->spawn(
        loop => $loop, command => \@cmd, stdin => $child,
        stdout => 'null',
        on_exit => sub ($p) {
            my $timer = delete $guard->{kill_timer};
            $timer->cancel if $timer;
            $weak->_exited($p) if $weak;
        },
        on_error => sub ($p, $error) {
            $weak->_fail("Worker process error: $error\n") if $weak;
        },
    );
    $self->{process} = $process;
    close $child;
    my $ok = eval {
        $self->{stream} = PXDE::X11::IPC->new(
            loop => $loop, fh => $parent,
            on_message => sub ($s, $bytes) { $weak->_receive($bytes) if $weak },
            on_eof => sub ($s) { $weak->_fail("Worker IPC reached EOF\n") if $weak },
            on_close => sub ($s) { $weak->_fail("Worker IPC closed\n") if $weak },
            on_error => sub ($s, $error) { $weak->_fail("Worker IPC: $error\n") if $weak },
        );
        $self->{startup} = Linux::Event::Kernel::Timer->new(
            loop => $loop, after => $timeout,
            on_timer => sub ($timer) { $weak->_fail("Worker startup timed out\n") if $weak },
        );
        1;
    };
    unless ($ok) {
        my $error = $@;
        $self->_shutdown('failed', $error, 1, 0);
        die $error;
    }
    return $self;
}

sub _owner ($self) { die "Client cannot cross fork\n" unless $$ == $self->{owner} }
sub CLONE_SKIP { 1 }
sub state ($self) { $self->{state} }
sub pid ($self) { $self->{process}->pid }
sub is_reaped ($self) { $self->{reaped} }
sub snapshot ($self) { defined($self->{snapshot}) ? dclone($self->{snapshot}) : undef }

sub _active ($self) {
    return $self->{state} eq 'starting' || $self->{state} eq 'ready';
}

sub _receive ($self, $bytes) {
    return unless $self->_active;
    my $m = eval { PXDE::X11::IPC->decode_message($bytes) };
    return $self->_fail("Invalid worker message: $@") unless $m;
    my $type = $m->{type} // '';
    if ($type eq 'snapshot' && ref($m->{state}) eq 'HASH'
        && ref($m->{state}{windows}) eq 'ARRAY') {
        if (my $timer = delete $self->{startup}) { $timer->cancel }
        $self->{state} = 'ready';
        $self->{snapshot} = $m->{state};
        $self->{on_change}->($self, dclone($m->{state}));
        return;
    }
    if ($type eq 'result' && defined($m->{id}) && !ref($m->{id})
        && exists $self->{pending}{$m->{id}}
        && (($m->{status} // '') eq 'sent' || ($m->{status} // '') eq 'error')) {
        my $timer = delete $self->{pending}{$m->{id}};
        $timer->cancel;
        delete $m->{type};
        $self->{on_result}->($self, $m);
        return;
    }
    $self->_fail("Unexpected worker message\n");
}

sub _request ($self, $method, @args) {
    $self->_owner;
    die "Desktop client is not ready\n" unless $self->{state} eq 'ready';
    die "Too many pending desktop requests\n" if keys(%{$self->{pending}}) >= 64;
    die "Request ID limit reached; reconnect\n" if $self->{next_id} >= 0x7fffffff;
    my $id = ++$self->{next_id};
    my $weak = $self;
    weaken($weak);
    $self->{pending}{$id} = Linux::Event::Kernel::Timer->new(
        loop => $self->{loop}, after => $self->{timeout},
        on_timer => sub ($timer) {
            $weak->_fail("Worker request $id timed out\n") if $weak;
        },
    );
    my $ok = eval {
        $self->{stream}->send_message({ type => 'request', id => $id,
            method => $method, args => \@args });
        1;
    };
    $self->_fail("Cannot send worker request: $@") unless $ok;
    return $id;
}
sub activate_window ($self, $id, $time = 0) { $self->_request('activate_window', $id, $time) }
sub minimize_window ($self, $id) { $self->_request('minimize_window', $id) }
sub close_window ($self, $id, $time = 0) { $self->_request('close_window', $id, $time) }
sub switch_workspace ($self, $index, $time = 0) { $self->_request('switch_workspace', $index, $time) }
sub move_window ($self, $id, $index) { $self->_request('move_window', $id, $index) }

sub _shutdown ($self, $state, $reason, $force, $notify = 1) {
    return unless $self->_active;
    $self->{state} = $state;
    delete $self->{snapshot};
    if (my $timer = delete $self->{startup}) { $timer->cancel }
    my $pending = $self->{pending};
    $self->{pending} = {};
    $_->cancel for values %$pending;
    if (my $stream = delete $self->{stream}) { $stream->close }
    my $p = $self->{process};
    if ($p && !$self->{reaped} && $p->is_running) {
        # Normal close delivers EOF; an unresponsive worker is killed after
        # a short grace period. On timeout/error kill immediately.
        if ($force) {
            eval { $p->signal(SIGKILL) };
        } else {
            $self->{guard}{kill_timer} = Linux::Event::Kernel::Timer->new(
                loop => $self->{loop}, after => 1,
                on_timer => sub ($timer) { eval { $p->signal(SIGKILL) } if $p->is_running },
            );
        }
    }
    if ($notify) {
        for my $id (sort { $a <=> $b } keys %$pending) {
            $self->{on_result}->($self, { id => 0+$id, status => 'unknown', error => $reason });
        }
    }
}

sub _fail ($self, $error) {
    return unless $self->_active;
    $self->_shutdown('failed', $error, 1);
    $self->{on_error}->($self, $error);
}

sub _exited ($self, $p) {
    $self->{reaped} = 1;
    $self->_fail("Worker exited unexpectedly\n") if $self->_active;
    $self->{state} = 'closed' if $self->{state} eq 'closing';
    $self->{on_exit}->($self, { exit_code => $p->exit_code, signal => $p->term_signal });
}

sub close ($self) {
    $self->_owner;
    $self->_shutdown('closing', "Desktop client closed\n", 0);
}

sub DESTROY ($self) {
    return unless $$ == ($self->{owner} // -1);
    local $@;
    eval { $self->_shutdown('closing', "Desktop client destroyed\n", 0, 0) };
}

1;
__END__

=head1 NAME

PXDE::X11::Client - Asynchronous desktop client with an isolated X11 worker

=head1 SYNOPSIS

 use Linux::Event::Loop;
 use PXDE::X11::Client;
 my $loop = Linux::Event::Loop->new;
 my $desktop = PXDE::X11::Client->new(
     loop => $loop,
     on_change => sub ($client, $state) {
         say scalar(@{$state->{windows}}), " windows";
     },
     on_result => sub ($client, $result) {
         say "$result->{id}: $result->{status}";
     },
     on_error => sub ($client, $error) { warn $error },
     on_exit => sub ($client, $status) { $loop->stop },
 );
 $loop->run;

=head1 DESCRIPTION

The client starts a fresh Perl worker with Linux::Event::Kernel::Process.
Only the worker opens X11. Private Unix socket IPC uses length-prefixed
UTF-8 JSON and bounded queues. No listening socket, service installation,
or separate daemon is required. X11 round trips cannot block the client
loop. Process creation itself is synchronous.

=head1 METHODS

=head2 new(loop => $loop, display => $display, timeout => 10, ...)

The optional display defaults to DISPLAY. Timeout applies to the first
snapshot and each control request (seconds, greater than zero up to 300).
The caller owns the loop.

Callbacks: on_change($client, $snapshot), on_result($client, $result),
on_error($client, $error), and on_exit($client, $status). All are optional.
on_exit reports exit_code and signal (undef when not applicable).

=head2 snapshot

Return a copy of the latest snapshot, or undef before readiness or after
shutdown/failure. Same fields as PXDE::X11.

=head2 state, pid, is_reaped

State is starting, ready, closing, closed, or failed. PID identifies the
worker; is_reaped becomes true after Linux::Event collects exit status.

=head2 activate_window($id, $time = 0), minimize_window($id), close_window($id, $time = 0)

=head2 switch_workspace($index, $time = 0), move_window($id, $index)

Same arguments as PXDE::X11. Requires ready state. Returns a request ID
without waiting for X11. At most 64 requests can be outstanding.

on_result receives a hash with id and status: sent (X11 accepted the
message, not confirmation that the WM performed it), error (worker rejected
the request or the X11 send failed), or unknown (transport loss, timeout
or shutdown with no reply). Error/unknown results also have error text.
Never automatically replay an unknown request: it may have taken effect.
Observe snapshots for actual desktop changes.

=head2 close

Close IPC and request graceful worker shutdown. A worker that does not
exit within one second is killed. Pending requests get unknown results.
Continue driving the loop until on_exit/is_reaped; do not reap the child
yourself. Close is idempotent and does not block on the child. Destructor
also initiates shutdown but does not invoke result callbacks.

=head1 RECOVERY AND LIMITS

Worker loss invalidates the cache, fails outstanding requests and reports
on_error. A timeout kills the worker. There is no automatic restart or
replay: create a new Client after on_exit to reconnect. An idle worker
stuck inside X11 is not detected until a request times out or it is closed.
The client belongs to one process/interpreter. IPC frame size is limited
to 8 MiB and queued output to 16 MiB; over-limit traffic fails the connection.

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
