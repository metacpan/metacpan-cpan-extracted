package PXDE::Service::Client;
use v5.36;
use Linux::Event 0.120;
use Linux::Event::Kernel::Timer;
use Scalar::Util qw(weaken looks_like_number);
use POSIX qw(isfinite);
use PXDE::Service::IPC;
use PXDE::Service::Endpoint qw(socket_path peer_uid);
use PXDE::Service::Protocol qw(encode_message decode_message valid_request valid_result valid_event);

sub new ($class, %args) {
    my $loop = delete($args{loop}) // die "loop is required\n";
    my $path = socket_path(delete $args{runtime_dir});
    my $timeout = delete($args{timeout}) // 10;
    die "timeout must be greater than zero and at most 300 seconds\n"
        unless !ref($timeout) && looks_like_number($timeout) && isfinite($timeout)
            && $timeout > 0 && $timeout <= 300;
    my %callbacks;
    for my $name (qw(on_ready on_result on_event on_error on_close)) {
        my $cb = delete($args{$name}) // ($name eq 'on_error' ? sub ($c,$e) { warn "$e\n" } : sub {});
        die "$name must be a code reference\n" unless ref($cb) eq 'CODE';
        $callbacks{$name} = $cb;
    }
    die "Unknown option: $_\n" for keys %args;
    my $self = bless { loop=>$loop, timeout=>$timeout, %callbacks,
        state=>'connecting', pending=>{}, next_id=>0, owner=>$$ }, $class;
    my $weak = $self;
    weaken($weak);
    # Assign the stream before attaching it. A connection failure can be
    # reported as soon as the loop starts managing the connection.
    $self->{stream} = PXDE::Service::IPC->connect(
        unix=>$path, timeout=>$timeout,
        on_ready=>sub ($s) { $weak->_ready($s) if $weak },
        on_message=>sub ($s,$bytes) { $weak->_receive($bytes) if $weak },
        on_eof=>sub ($s) { $weak->_fail('Service reached EOF') if $weak },
        on_error=>sub ($s,$e) { $weak->_fail("Service IPC: $e") if $weak },
        on_close=>sub ($s) { $weak->_fail('Service connection closed') if $weak },
    );
    my $ok = eval { $loop->add($self->{stream}); 1 };
    unless ($ok) {
        my $error = $@;
        $self->_shutdown('failed', 'Connection setup failed', 0);
        die $error;
    }
    return $self;
}

sub _owner ($self) { die "Client cannot cross fork\n" unless $$ == $self->{owner} }
sub CLONE_SKIP { 1 }
sub state ($self) { $self->{state} }
sub pending_count ($self) { scalar keys %{$self->{pending}} }
sub _active ($self) { $self->{state} eq 'connecting' || $self->{state} eq 'ready' }

# User callbacks must not interrupt cleanup or suppress other callbacks.
sub _call ($self,$cb,@args) {
    my $ok = eval { $cb->($self,@args); 1 };
    warn "PXDE::Service callback: $@" unless $ok;
}

sub _ready ($self,$s) {
    return unless $self->{state} eq 'connecting';
    my $uid = peer_uid($s->fh);
    return $self->_fail('Service peer has the wrong user ID') unless defined($uid) && $uid == $<;
    $self->{state} = 'ready';
    $self->_call($self->{on_ready});
}

sub _receive ($self,$bytes) {
    return unless $self->{state} eq 'ready';
    my $m = eval { decode_message($bytes) };
    return $self->_fail('Invalid service message') unless $m;
    if (valid_result($m)) {
        my $p = delete $self->{pending}{$m->{id}};
        return $self->_fail('Unexpected service result ID') unless $p;
        $p->{timer}->cancel;
        $self->_call($p->{callback},$m);
    } elsif (valid_event($m)) {
        $self->_call($self->{on_event},$m);
    } else {
        $self->_fail('Invalid service message');
    }
}

sub request ($self,$method,$args=[],$callback=undef) {
    $self->_owner;
    die "Service client is not ready\n" unless $self->{state} eq 'ready';
    die "Too many pending requests\n" if $self->pending_count >= 64;
    die "Request ID limit reached; reconnect\n" if $self->{next_id} >= 0x7fffffff;
    $callback //= $self->{on_result};
    die "callback must be a code reference\n" unless ref($callback) eq 'CODE';
    my $id = $self->{next_id}+1;
    my $m = {v=>1,type=>'request',id=>$id,method=>$method,args=>$args};
    die "Invalid service request\n" unless valid_request($m);
    my $bytes = encode_message($m); # Local validation does not kill the connection.
    $self->{next_id} = $id;
    my $weak = $self;
    weaken($weak);
    my $timer = Linux::Event::Kernel::Timer->new(
        loop=>$self->{loop}, after=>$self->{timeout},
        on_timer=>sub ($t) { $weak->_fail("Service request $id timed out") if $weak },
    );
    $self->{pending}{$id} = {timer=>$timer,callback=>$callback};
    my $ok = eval { $self->{stream}->send($bytes) };
    $self->_fail('Service send failed or output queue is full') unless $ok;
    return $id;
}

sub ping ($self,$cb=undef) { $self->request('ping',[],$cb) }
sub subscribe ($self,$topic,$cb=undef) { $self->request('subscribe',[$topic],$cb) }
sub unsubscribe ($self,$topic,$cb=undef) { $self->request('unsubscribe',[$topic],$cb) }

sub applications ($self,$query='',$category='',$offset=0,$limit=256,$cb=undef) {
    $self->request('applications.list',[$query,$category,$offset,$limit],$cb);
}
sub categories ($self,$cb=undef) { $self->request('applications.categories',[],$cb) }

sub icons ($self,$names,$cb=undef) { $self->request('icons.lookup',[$names],$cb) }
sub icon_info ($self,$cb=undef) { $self->request('icons.info',[],$cb) }

sub launch ($self,$id,$options={},$cb=undef) { $self->request('applications.launch',[$id,$options],$cb) }
sub running ($self,$cb=undef) { $self->request('applications.running',[],$cb) }

sub desktop_info ($self,$cb=undef) { $self->request('desktop.info',[],$cb) }
sub desktop_snapshot ($self,$offset=0,$limit=128,$cb=undef) {
    $self->request('desktop.snapshot',[$offset,$limit],$cb);
}
sub activate_window ($self,$id,$time=0,$cb=undef) { $self->request('desktop.activate_window',[$id,$time],$cb) }
sub minimize_window ($self,$id,$cb=undef) { $self->request('desktop.minimize_window',[$id],$cb) }
sub close_window ($self,$id,$time=0,$cb=undef) { $self->request('desktop.close_window',[$id,$time],$cb) }
sub switch_workspace ($self,$index,$time=0,$cb=undef) { $self->request('desktop.switch_workspace',[$index,$time],$cb) }
sub move_window ($self,$id,$index,$cb=undef) { $self->request('desktop.move_window',[$id,$index],$cb) }

sub _shutdown ($self,$state,$reason,$notify=1) {
    return unless $self->_active;
    $self->{state} = $state;
    my $pending = $self->{pending};
    $self->{pending} = {};
    $_->{timer}->cancel for values %$pending;
    if (my $s = delete $self->{stream}) { $s->close }
    if ($notify) {
        for my $id (sort {$a <=> $b} keys %$pending) {
            $self->_call($pending->{$id}{callback},
                {v=>1,type=>'result',id=>0+$id,status=>'unknown',
                    code=>'connection_lost',error=>$reason});
        }
        $self->_call($self->{on_error},$reason) if $state eq 'failed';
        $self->_call($self->{on_close});
    }
    return;
}
sub _fail ($self,$reason) { $self->_shutdown('failed',$reason) }
sub close ($self) {
    $self->_owner;
    $self->_shutdown('closed','Service client closed');
}
sub DESTROY ($self) {
    return unless $$ == ($self->{owner}//-1);
    local $@;
    eval { $self->_shutdown('closed','Service client destroyed',0) };
}

1;
__END__

=head1 NAME

PXDE::Service::Client - Asynchronous client for PXDE desktop services

=head1 SYNOPSIS

 use v5.36;
 use Linux::Event::Loop;
 use PXDE::Service::Client;
 my $loop = Linux::Event::Loop->new;
 my $client = PXDE::Service::Client->new(
     loop => $loop,
     on_ready => sub ($c) {
         $c->ping(sub ($c,$reply) {
             say $reply->{status};
             $c->close;
         });
     },
     on_close => sub ($c) { $loop->stop },
 );
 $loop->run if $client->state eq 'connecting' || $client->state eq 'ready';

=head1 DESCRIPTION

The client connects to the local service without waiting for replies.
It uses the caller's Linux::Event loop. It checks the server's Linux
user ID before sending requests. No threads or polling are needed.

=head1 METHODS

=head2 new(loop => $loop, runtime_dir => $dir, timeout => 10, ...)

Connect to the service. The runtime directory defaults to
C<XDG_RUNTIME_DIR>. The timeout covers connection setup and each request
in seconds. It must be greater than zero and no more than 300.

Optional callbacks:

=over 4

=item * on_ready($client) - The connection is ready. You can send requests.

=item * on_result($client, $reply) - A request completed, unless it has its own callback.

=item * on_event($client, $event) - A subscribed event arrived.

=item * on_error($client, $reason) - The connection failed. The default warns.

=item * on_close($client) - The connection ended, including after an error.

=back

Callbacks may run during setup, so use the client passed to the callback.
Callback exceptions are reported as warnings so cleanup can finish.

=head2 request($method, $args = [], $callback = undef)

Send a request and return its numeric ID. The client must be ready.
Arguments must be an array reference. Up to 64 requests can be pending.
The optional callback receives C<($client, $reply)> instead of on_result.

Replies contain an ID and a status. C<ok> means success and includes
a value. C<error> means the server rejected the request and includes
a code and error message. C<unknown> is a local result: the client
lost the connection before it received an answer.

=head2 ping($callback = undef)

Check that the service is responding.

=head2 subscribe($topic, $callback = undef), unsubscribe($topic, $callback = undef)

Start or stop receiving a topic. The change is active when the server
processes the request. Check the reply for success. Subscriptions last
only for this connection. Events have a topic and a value.

=head2 applications($query = '', $category = '', $offset = 0, $limit = 256, $callback = undef)

Request a page of matching applications. The result contains a list,
total count, revision, offset and live flag. If a revision changes
while reading pages, start again at offset zero.

=head2 categories($callback = undef)

Request the used menu categories. Subscribe to C<applications.changed>
before requesting the list to learn when it changes. Check the revision
in results and events. A false live flag means monitoring has stopped;
a reset flag means reload the whole list.

=head2 icons($names, $callback = undef)

Look up to 256 icon names using the service's configured theme and size.
The reply value contains paths (a hash of names to filenames or undef),
theme, size, revision and live. Subscribe to C<icons.changed> and look
up paths again after an event.

=head2 icon_info($callback = undef)

Get the current theme, size, revision, live flag and cached name count.

=head2 launch($id, $options = {}, $callback = undef)

Start a visible application by desktop ID. Options may contain files,
urls, or action. The reply value has id, launch_id and pid. A successful
reply means the direct child started. It does not promise a window.

=head2 running($callback = undef)

Get a list of direct children still tracked by the service.
Subscribe to C<applications.exited> to receive their exit status.
Closing the client does not stop a launched app.

=head2 desktop_info($callback = undef), desktop_snapshot($offset = 0, $limit = 128, $callback = undef)

Get desktop state or a page of windows from the shared X11 worker.
Subscribe to C<desktop.changed> to learn when to reload. A snapshot
contains the same desktop and window fields as PXDE::X11, with state,
revision, total and offset added. Restart at offset zero if the revision
changes between pages. The worker must be ready for a valid desktop state.

=head2 activate_window($id, $time = 0, $callback = undef), minimize_window($id, $callback = undef)

=head2 close_window($id, $time = 0, $callback = undef), switch_workspace($index, $time = 0, $callback = undef)

=head2 move_window($id, $index, $callback = undef)

Send desktop control requests without blocking. IDs and timestamps
follow PXDE::X11. A successful reply has value.status equal to sent.
The window manager may still refuse the operation. Watch desktop changes
for confirmation. Never replay a request with an unknown outcome.

=head2 state, pending_count

State is connecting, ready, failed or closed. Pending count is the
number of requests waiting for a reply.

=head2 close

Close the connection and report unknown results for pending requests.
This is safe to call more than once. It does not stop the caller's loop.
Dropping the client also closes the socket without running user callbacks.

=head1 RECOVERY

A timeout, bad message, lost connection or full output queue ends the
connection and fails all pending requests. Create a new client to
reconnect. Requests are never replayed because they may already have
taken effect. Recreate subscriptions after reconnecting.

=cut
