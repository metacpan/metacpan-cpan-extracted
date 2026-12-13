package Developer::Dashboard::WebSocket;

use strict;
use warnings;
our $VERSION = '6.58';

use Digest::SHA qw(sha1);
use Errno ();
use Fcntl qw(O_NONBLOCK O_RDWR O_WRONLY);
use File::Spec;
use IO::Select;
use IO::Socket::INET;
use MIME::Base64 qw(encode_base64);
use Scalar::Util qw(refaddr);
use Time::HiRes ();

use Developer::Dashboard::Config;
use Developer::Dashboard::EnvLoader;
use Developer::Dashboard::GoRoutine qw(go channel choose context waitgroup spawn process_exited terminate_process wait_process write_stdin close_stdin);
use Developer::Dashboard::JSON qw(json_encode json_encode_with_options);
use Developer::Dashboard::Platform qw(is_windows);
use POSIX ();

# The per-producer input queue bound for the send verb (item 85):
# 64 KiB of buffered payload bytes. A single payload over the
# bound is refused whole, and a send that would carry the queue
# past it draws the queue-full refusal.
use constant INPUT_QUEUE_MAX => 65536;

# Item 80: a WebSocket server built from the ground up. Transport is
# Perl core sockets only (IO::Socket::INET), with the RFC 6455
# handshake and framing implemented in this module. Concurrency is the
# GoRoutine family only: the serving loop runs on one engine routine
# started by go(), command producers are started with spawn(), fan-out
# state crosses between the serving routine and the caller's
# interpreter over named channels, shutdown is a context cancellation
# drained by a waitgroup, and no other process or thread machinery is
# touched anywhere in the module.

use constant WS_GUID   => '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';
use constant RECENT_LINES     => 50;
use constant MAX_FRAME_PAYLOAD => 4_194_304;
use constant MAX_HANDSHAKE_BYTES => 16_384;
use constant MAX_CLIENTS => 64;
use constant MAX_OUT_BUFFER    => 1_048_576;

my $NEXT_SERVER_ID = 0;

# new(%args)
# Builds a WebSocket server object. The server does not listen until
# start() is called.
# Input: paths (a PathRegistry for the dashboard home) and optional
#        idle_seconds (how long an identity may sit with no listener
#        before its producer is terminated; 30 when omitted, which is
#        the production window - the constructor argument is the
#        configuration seam the tests use) and optional
#        handshake_seconds (how long a connection may take to
#        complete its handshake before the server closes it; 30
#        when omitted, the same production window) and optional
#        setup_seconds (how long start() waits for the serving
#        routine's first setup outcome before reporting the start
#        as failed; 5 when omitted).
# Output: server object.
sub new {
    my ( $class, %args ) = @_;
    my $paths = $args{paths} or die "WebSocket server needs a paths registry\n";
    my $idle  = defined $args{idle_seconds} ? $args{idle_seconds} : 30;
    die "idle_seconds must be a non-negative number\n"
      if $idle !~ /\A\d+(?:\.\d+)?\z/;
    my $handshake = defined $args{handshake_seconds} ? $args{handshake_seconds} : 30;
    die "handshake_seconds must be a non-negative number\n"
      if $handshake !~ /\A\d+(?:\.\d+)?\z/;
    my $setup = defined $args{setup_seconds} ? $args{setup_seconds} : 5;
    die "setup_seconds must be a non-negative number\n"
      if $setup !~ /\A\d+(?:\.\d+)?\z/;
    my $id = join( ':', ++$NEXT_SERVER_ID, $$, refaddr( \$paths ) );
    my $self = bless {
        id           => $id,
        paths        => $paths,
        idle_seconds => $idle + 0,
        handshake_seconds => $handshake + 0,
        setup_seconds => $setup + 0,
        running      => 0,
        listener     => undef,
        port         => undef,
        host         => undef,
        producer_map => {},
        chan_registry => "ws:$id:registry",
        ctx_root      => "ws:$id:ctx",
        ctx_run       => "ws:$id:run",
        generation    => 0,
        wg            => "ws:$id:wg",
    }, $class;
    channel( slot => $self->{chan_registry}, 64 );
    return $self;
}

# start()
# Reads the web settings (host and websocket_port) through Config,
# binds the listener, starts the serving routine, and waits for
# the routine's first setup outcome before returning: a start
# whose serving setup fails - or does not complete within
# setup_seconds - is a failed start, reported here. From the bind
# on, start() keeps one lifecycle rule: it returns with the
# serving routine under way and the listener owned, or it dies
# with the listener closed and nothing held, so a not-running
# server never leaves a bound port behind and stop() has nothing
# to leak.
# Input: none.
# Output: true value.
sub start {
    my ($self) = @_;
    return 1 if $self->{running};
    my $config   = Developer::Dashboard::Config->for_paths( $self->{paths} );
    my $settings = $config->web_settings;
    my $host     = $settings->{host};
    my $port     = $settings->{websocket_port};
    my $listener = IO::Socket::INET->new(
        LocalAddr => $host,
        LocalPort => $port,
        Listen    => 32,
        Proto     => 'tcp',
        ReuseAddr => 1,
    ) or die "Unable to bind the websocket listener on $host:$port: $!\n";
    $self->{listener} = $listener;
    $self->{host}     = $host;
    $self->{port}     = $listener->sockport;
    my $wg_added = 0;
    my $launched = 0;
    my $started  = eval {
        $self->{producer_map} = {};
        $self->_drain_registry;
        # A cancelled context keeps its cancelled state under its name
        # in the engine, so each start generation gets a fresh run
        # context name; a restarted server must not inherit the
        # previous generation's cancellation. The setup outcome
        # channel is per generation for the same reason.
        $self->{generation}++;
        $self->{ctx_run} = "ws:$self->{id}:run:g$self->{generation}";
        my $chan_setup = "ws:$self->{id}:setup:g$self->{generation}";
        channel( slot => $chan_setup, 1 );
        context( background  => $self->{ctx_root} );
        context( with_cancel => $self->{ctx_run}, parent => $self->{ctx_root} );
        waitgroup( add => $self->{wg}, 1 );
        $wg_added = 1;
        my $cfg = {
            paths        => $self->{paths},
            host         => $host,
            wide_open    => $host eq '0.0.0.0' ? 1 : 0,
            windows      => is_windows() ? 1 : 0,
            idle_seconds => $self->{idle_seconds},
            handshake_seconds => $self->{handshake_seconds},
            listener_fd  => fileno($listener),
            chan_registry => $self->{chan_registry},
            chan_setup    => $chan_setup,
            ctx_run       => $self->{ctx_run},
            wg            => $self->{wg},
        };
        $self->{running} = 1;
        go sub { _serve($cfg) };
        $launched = 1;
        $self->_await_setup($cfg);
        1;
    };
    if ( !$started ) {
        my $error = $@ || 'unknown error';
        # The cleanup half of the lifecycle rule. A launched routine
        # is told through its generation context to leave without
        # serving (a routine still inside a blocked setup meets the
        # cancellation at its first slice check and marks the
        # waitgroup done itself; one that never returns holds that
        # count, the known limit). A waitgroup count added for a
        # routine that never launched is balanced here.
        if ($launched) {
            eval { context( cancel => $self->{ctx_run} ) };
        }
        elsif ($wg_added) {
            waitgroup( done => $self->{wg} );
        }
        $self->{running} = 0;
        if ( $self->{listener} ) {
            # The shutdown matters, not just the close: the
            # serving routine's interpreter was cloned at go time
            # and holds a duplicate of this descriptor, so closing
            # this handle alone leaves the socket bound and
            # accepting for as long as that routine lives - the
            # exact state this cleanup exists to prevent.
            # shutdown acts on the socket itself, for every
            # descriptor that refers to it.
            eval { shutdown( $self->{listener}, 2 ) };
            close $self->{listener};
            $self->{listener} = undef;
        }
        $self->{port}         = undef;
        $self->{producer_map} = {};
        die $error;
    }
    return 1;
}

# _await_setup($cfg)
# Waits for the serving routine's first setup outcome on the
# generation's outcome channel, in a bounded poll. Returns when
# the outcome is ok; dies carrying the setup error when it is a
# failure, and dies naming the bound when no outcome arrives
# within setup_seconds (a setup that blocks must not leave
# start() waiting on it forever).
# Input: configuration hash reference from start().
# Output: true value.
sub _await_setup {
    my ( $self, $cfg ) = @_;
    my $deadline = Time::HiRes::time() + $self->{setup_seconds};
    while (1) {
        my $outcome;
        my $which = choose(
            { receive => $cfg->{chan_setup}, into => \$outcome },
            { default => 1 },
        );
        if ( $which >= 0 ) {
            return 1 if ref $outcome eq 'ARRAY' && $outcome->[0] eq 'ok';
            my $error = ref $outcome eq 'ARRAY' && defined $outcome->[1]
              ? $outcome->[1]
              : 'unknown error';
            $error .= "\n" if $error !~ /\n\z/;
            die $error;
        }
        die "websocket serving setup did not complete within $self->{setup_seconds} seconds\n"
          if Time::HiRes::time() >= $deadline;
        Time::HiRes::sleep(0.005);
    }
}

# stop()
# Cancels the serving routine's context, waits for the routine to
# finish through the waitgroup, and closes the listener, so the
# websocket port refuses connections once stop() returns.
# Input: none.
# Output: true value.
sub stop {
    my ($self) = @_;
    return 1 if !$self->{running};
    $self->{running} = 0;
    context( cancel => $self->{ctx_run} );
    waitgroup( wait => $self->{wg} );
    if ( $self->{listener} ) {
        close $self->{listener};
        $self->{listener} = undef;
    }
    $self->{producer_map} = {};
    return 1;
}

# port()
# Input: none.
# Output: the port the listener is bound to, or undef before start().
sub port {
    my ($self) = @_;
    return $self->{port};
}

# producer_count($identity?)
# Observability seam: with no argument, the number of live producers;
# with a subscription string, 1 when a producer runs for that
# subscription's identity and 0 otherwise. The serving routine
# publishes a fresh registry snapshot over its channel on every
# change; this method drains whatever snapshots are waiting and
# answers from the newest.
# Input: optional subscription string.
# Output: integer count.
sub producer_count {
    my ( $self, $identity ) = @_;
    if ( defined $identity ) {
        my ( $parsed, undef ) = _parse_subscription($identity);
        return 0 if !$parsed;
        if ( $self->{running} ) {
            # The registry snapshot travels from the serving
            # routine on its own thread; give it a brief settle
            # window, so a subscription routed a moment ago is
            # counted rather than reported as no producer while
            # its routing is still in flight.
            my $deadline = Time::HiRes::time() + 1;
            while (1) {
                $self->_drain_registry;
                return 1 if $self->{producer_map}{ $parsed->{identity} };
                return 0 if Time::HiRes::time() >= $deadline;
                Time::HiRes::sleep(0.005);
            }
        }
        return $self->{producer_map}{ $parsed->{identity} } ? 1 : 0;
    }
    $self->_drain_registry if $self->{running};
    return scalar keys %{ $self->{producer_map} };
}

# _drain_registry()
# Takes every waiting registry snapshot from the serving routine and
# keeps the newest as this object's producer map.
# Input: none.
# Output: nothing.
sub _drain_registry {
    my ($self) = @_;
    while (1) {
        my $snapshot;
        my $which = choose(
            { receive => $self->{chan_registry}, into => \$snapshot },
            { default => 1 },
        );
        last if $which < 0;
        $self->{producer_map} = $snapshot if ref $snapshot eq 'HASH';
    }
    return;
}

# _subscription_form($producer)
# The subscription string a client used for a producer's
# identity, rebuilt from the producer record: the send verb
# resolves its frame against these forms, because identities
# themselves are the registry shape (a command's held identity
# is ws:cmd:<skill>:<name>, never the ws:cmd@<dotted> string the
# client sends).
# Input: producer record.
# Output: the subscription string.
sub _subscription_form {
    my ($producer) = @_;
    return 'ws:collectors' if $producer->{kind} eq 'collectors';
    return "ws:collector:$producer->{name}" if $producer->{kind} eq 'collector';
    return 'ws:cmd@d2.ws.status' if $producer->{internal_status};
    my $form = "ws:cmd\@$producer->{command}";
    $form .= "?$producer->{args}"
      if defined $producer->{args} && $producer->{args} ne '';
    return $form;
}

# _envelope_form($producer)
# The identity a producer's frames travel under (item 87): the
# canonical subscription spelling of the producer's identity.
# Where the subscription's name is the command itself, that is
# the short form (ws:cmd@<dotted>) - the two spellings of that
# identity are one subscription, and the short form is its
# canonical name. Every other identity travels under its
# registry string, which is the explicit spelling its
# subscribers used.
# Input: producer record.
# Output: the identity string for the envelope.
sub _envelope_form {
    my ($producer) = @_;
    return _subscription_form($producer) if $producer->{kind} ne 'cmd';
    return _subscription_form($producer) if $producer->{internal_status};
    return _subscription_form($producer)
      if defined $producer->{name}
      && defined $producer->{command}
      && $producer->{name} eq $producer->{command};
    return $producer->{identity};
}

# _send_refusal($state, $client, $identity, $message)
# Queues one named send refusal to the sending connection and
# flushes it, enveloped under the identity it answers (item 87)
# so the client delivers it to that subscription alone; the
# connection always stays open.
# Input: serving state, client record, subscription string form,
#        refusal text.
# Output: nothing.
sub _send_refusal {
    my ( $state, $client, $identity, $message ) = @_;
    _queue_envelope( $client, $identity, $message );
    _flush_client( $state, $client );
    return;
}

# _handle_send($cfg, $state, $client, $rest)
# The send verb (item 85). $rest is the frame after "send ":
# the identity in the subscription grammar the client used, one
# space, and the payload. Identities can contain spaces (a
# command's args), so the frame is resolved against the
# identities THIS connection holds, longest subscription-form
# match wins, and the remainder after the form and one space is
# the payload. A connection sends only to identities it holds,
# which inherits the every-bind session gate by construction.
# Only command subscriptions take input; collector streams, the
# collectors stream and internal producers draw the no-input
# refusal. A send to a command that has ended draws the ended
# refusal, kept distinct from not-held by the per-connection
# tombstone _detach_all leaves behind. An accepted payload is
# queued on the producer (payload plus a newline: the channel is
# line-oriented, as a terminal is), bounded at INPUT_QUEUE_MAX
# buffered bytes - a single payload over the bound is refused
# whole, and a send that would carry the queue past it draws
# the queue-full refusal. _drain_input moves the queue into the
# command's input channel without ever blocking the serving
# loop.
# Input: configuration, serving state, client record, frame rest.
# Output: nothing.
sub _handle_send {
    my ( $cfg, $state, $client, $rest ) = @_;
    if ( $rest !~ /\S/ ) {
        # A send frame with no identity token at all cannot be
        # parsed as a send: there is no identity to answer for,
        # so it belongs to the protocol-error class - one bare
        # connection-level frame, never an enveloped refusal
        # (an envelope needs an identity to name).
        _queue_text( $client,
            "Protocol error: invalid frame - a send frame must name an identity" );
        _flush_client( $state, $client );
        return;
    }
    my ( $identity, $form, $payload );
    for my $held ( keys %{ $client->{subs} } ) {
        my $producer = $state->{producers}{$held} or next;
        # The send names the identity in the grammar the client
        # used: either canonical spelling of the identity - the
        # short subscription form or the registry string (the
        # explicit spelling) - names the same subscription.
        my @candidates = ( _subscription_form($producer) );
        push @candidates, $producer->{identity}
          if defined $producer->{identity} && $producer->{identity} ne $candidates[0];
        for my $candidate (@candidates) {
            my $rest_payload;
            if ( $rest eq $candidate ) {
                $rest_payload = '';
            }
            elsif ( substr( $rest, 0, length($candidate) + 1 ) eq "$candidate " ) {
                $rest_payload = substr( $rest, length($candidate) + 1 );
            }
            else {
                next;
            }
            next if defined $form && length($candidate) <= length($form);
            ( $identity, $form, $payload ) = ( $held, $candidate, $rest_payload );
        }
    }
    if ( !defined $identity ) {
        my ($token) = split /\s+/, $rest, 2;
        my ($parsed) = _parse_subscription( defined $token ? $token : '' );
        if ( $parsed && $client->{ended_subs}{ $parsed->{identity} } ) {
            _send_refusal( $state, $client, $token,
                "Send refused: the command for '$token' has ended" );
            return;
        }
        _send_refusal( $state, $client, $token,
            "Send refused: this connection does not hold a subscription to '$token'" );
        return;
    }
    my $producer = $state->{producers}{$identity};
    if ( $producer->{kind} ne 'cmd' || $producer->{internal_status} ) {
        _send_refusal( $state, $client, $form, "Send refused: '$form' takes no input" );
        return;
    }
    if ( !$producer->{pid} || $producer->{terminating_at} ) {
        _send_refusal( $state, $client, $form,
            "Send refused: the command for '$form' has ended" );
        return;
    }
    my $bytes = $payload . "\n";
    if ( length($bytes) > INPUT_QUEUE_MAX
        || length( $producer->{in_queue} // '' ) + length($bytes) > INPUT_QUEUE_MAX )
    {
        _send_refusal( $state, $client, $form,
            "Send refused: the input queue for '$form' is full" );
        return;
    }
    $producer->{in_queue} .= $bytes;
    return;
}

# _drain_input($producer)
# Moves a command producer's queued input into its input
# channel: on the FIFO path it opens the write end nonblocking
# when it is not open (the open is retried on a later pass when
# the reader is not there yet), syswrites what fits, and keeps
# the remainder queued - a full channel costs a later pass,
# never a stalled loop. The write end closes again once the
# queue empties; the keeper handle opened at creation (see
# _new_command_producer) holds the read side open throughout,
# so the command never sees an end of input between sends. On
# the pipe path (Windows) the same contract runs through
# write_stdin against the producer's spawn pid: the write end
# is held for the producer's whole life, which is what keeps
# end of input away between sends there. A write to a dead
# reader drops the queue: the exit path frees the producer
# itself, and on the pipe path a fatal write error also closes
# the pipe and clears the producer's pipe pid, as the FIFO path
# closes its handle on the same condition, so a later drain
# never retries the dead pipe.
# Input: producer record.
# Output: nothing.
sub _drain_input {
    my ($producer) = @_;
    if ( $producer->{in_pipe_pid} ) {
        while ( length $producer->{in_queue} ) {
            my $written = write_stdin( $producer->{in_pipe_pid}, $producer->{in_queue} );
            if ( !defined $written ) {
                return if $!{EAGAIN} || $!{EWOULDBLOCK};
                close_stdin( $producer->{in_pipe_pid} );
                $producer->{in_pipe_pid} = undef;
                $producer->{in_queue}    = '';
                return;
            }
            last if $written == 0;
            substr( $producer->{in_queue}, 0, $written ) = '';
        }
        return;
    }
    return if !$producer->{in_fifo};
    if ( !$producer->{in_fh} ) {
        my $fh;
        return if !sysopen( $fh, $producer->{in_fifo}, O_WRONLY | O_NONBLOCK );
        $producer->{in_fh} = $fh;
    }
    my $fh = $producer->{in_fh};
    while ( length $producer->{in_queue} ) {
        my $written = syswrite( $fh, $producer->{in_queue} );
        if ( !defined $written ) {
            return if $!{EAGAIN} || $!{EWOULDBLOCK};
            close $fh;
            $producer->{in_fh}    = undef;
            $producer->{in_queue} = '';
            return;
        }
        last if $written == 0;
        substr( $producer->{in_queue}, 0, $written ) = '';
    }
    if ( !length $producer->{in_queue} && $producer->{in_fh} ) {
        close $producer->{in_fh};
        $producer->{in_fh} = undef;
    }
    return;
}

# _parse_subscription($raw)
# Parses one subscription string into its identity and parts, or
# returns the named refusal for it. Pure: used by the serving routine
# to route subscriptions and by producer_count() to canonicalise the
# identity a caller asks about (the cmd short form and the explicit
# form with the name equal to the command canonicalise identically).
# Input: raw subscription string.
# Output: (hash reference, undef) or (undef, refusal string).
sub _parse_subscription {
    my ($raw) = @_;
    return ( undef, 'Subscription refused: malformed subscription (expected a ws: subscription)' )
      if !defined $raw || $raw !~ /\Aws:/;
    if ( $raw =~ /\Aws:collectors(.*)\z/s ) {
        my $rest = $1;
        return ( undef, 'Subscription refused: the all-collectors status subscription takes no arguments' )
          if $rest ne '';
        return ( { kind => 'collectors', name => 'collectors', identity => 'ws:collectors' }, undef );
    }
    if ( $raw =~ /\Aws:collector:(.*)\z/s ) {
        my $rest = $1;
        return ( undef, 'Subscription refused: collector subscriptions take no arguments' )
          if $rest =~ /\?/;
        return ( undef, 'Subscription refused: malformed subscription (a collector subscription needs a collector name)' )
          if $rest eq '';
        return ( { kind => 'collector', name => $rest, identity => "ws:collector:$rest" }, undef );
    }
    if ( $raw =~ /\Aws:cmd\@(.*)\z/s ) {
        my ( $command, $args ) = split /\?/, $1, 2;
        return ( undef, 'Subscription refused: malformed subscription (a cmd subscription needs a command)' )
          if $command eq '';
        return (
            {
                kind     => 'cmd',
                name     => $command,
                command  => $command,
                args     => $args,
                identity => _cmd_identity( $command, $command, $args ),
            },
            undef
        );
    }
    if ( $raw =~ /\Aws:cmd:([^:]+):(.*)\z/s ) {
        my ( $name, $rest ) = ( $1, $2 );
        my ( $command, $args ) = split /\?/, $rest, 2;
        return ( undef, 'Subscription refused: malformed subscription (a cmd subscription needs a command)' )
          if $command eq '';
        return (
            {
                kind     => 'cmd',
                name     => $name,
                command  => $command,
                args     => $args,
                identity => _cmd_identity( $name, $command, $args ),
            },
            undef
        );
    }
    return ( undef, 'Subscription refused: malformed subscription (a cmd subscription needs a name and a command)' )
      if $raw =~ /\Aws:cmd:/;
    if ( $raw =~ /\Aws:([a-z][a-z0-9]*):/ ) {
        return ( undef, "Subscription refused: unknown subscription kind '$1'" );
    }
    return ( undef, 'Subscription refused: malformed subscription' );
}

# _cmd_identity($name, $command, $args)
# The canonical identity string for a command subscription.
# Input: name, dotted command, and the arguments string or undef.
# Output: identity string.
sub _cmd_identity {
    my ( $name, $command, $args ) = @_;
    # The built-in status command (item 84) is keyed by its
    # subscription string itself, so the registry, the status rows
    # and producer_count all name it the way its subscribers do.
    return 'ws:cmd@d2.ws.status' if $command eq 'd2.ws.status';
    my $identity = "ws:cmd:$name:$command";
    $identity .= "?$args" if defined $args;
    return $identity;
}

# ---------------------------------------------------------------------
# The serving routine. Everything below runs on the GoRoutine engine
# thread start() launches, in that thread's own interpreter: it builds
# its own Collector, SessionStore and SkillDispatcher against the
# paths it was handed, and it owns the listener duplicate, every
# client socket and every producer. The only traffic back to the
# caller's interpreter is the registry snapshot channel.
# ---------------------------------------------------------------------

# _serve($cfg)
# The go() callback and the serving routine's supervisor. Each
# attempt runs in two phases: the setup step (which builds the
# serving state and adopts the listener) and the serving loop
# over that state, and the phases fail differently. The first
# attempt's setup outcome is reported to start() on the
# generation's outcome channel: a setup failure there is a failed
# start, and the supervisor's work is done. After a successful
# setup, a loop exit for any reason other than cancellation - a
# failure that escaped the loop's own slice containment, or the
# force-exit seam - restarts the loop after a short pause, so
# serving resumes without a web service restart. A setup failure
# on a restart attempt is retried three times at the same pause,
# warning each time, and then the supervisor stops: a
# deterministic setup failure never heals, and must not re-die at
# quarter-second intervals forever, while a transient one gets
# its three chances. A serving-loop failure is surfaced as a
# warning naming the error, never swallowed silently. The
# waitgroup is marked done only when the supervisor leaves, which
# is what stop() waits on.
# Input: configuration hash reference from start().
# Output: nothing.
sub _serve {
    my ($cfg) = @_;
    my $first          = 1;
    my $setup_failures = 0;
    while (1) {
        my $state;
        my $setup_ok = eval { $state = _serve_setup($cfg); 1 };
        if ( !$setup_ok ) {
            my $err = $@ || 'unknown error';
            chomp $err;
            if ($first) {
                channel( send => $cfg->{chan_setup}, [ 'failed', $err ] );
                last;
            }
            $setup_failures++;
            warn "websocket serving loop failed: setup failed (retry $setup_failures of 3): $err\n";
            if ( $setup_failures >= 3 ) {
                warn "websocket serving: setup failed three times running; serving is down\n";
                last;
            }
            last if Developer::Dashboard::GoRoutine::context( err => $cfg->{ctx_run} );
            Time::HiRes::sleep(0.25);
            next;
        }
        $setup_failures = 0;
        if ( !$state ) {
            # The generation was cancelled during its setup and
            # never adopted the listener (see _serve_setup):
            # start() has already reported that start, so leave
            # without an outcome and without serving.
            last;
        }
        if ($first) {
            channel( send => $cfg->{chan_setup}, ['ok'] );
            $first = 0;
        }
        my $finished = eval { _serve_loop( $cfg, $state ); 1 };
        if ( !$finished ) {
            my $err = $@ || 'unknown error';
            warn "websocket serving loop failed: $err";
        }
        last if Developer::Dashboard::GoRoutine::context( err => $cfg->{ctx_run} );
        Time::HiRes::sleep(0.25);
    }
    waitgroup( done => $cfg->{wg} );
    return;
}

# _guard($step, $code)
# Runs one slice step of the serving loop contained: an error the
# step throws is logged with the step's name and the loop carries
# on with the next step, so ordinary client activity that makes
# any one step throw (a session lookup, a producer dereference, a
# status row build, a collector tick read) cannot end serving.
# The error is surfaced in the log, never swallowed.
# Input: step name and the code reference to run.
# Output: true when the step ran clean, false when it threw.
sub _guard {
    my ( $step, $code ) = @_;
    my $ok = eval { $code->(); 1 };
    if ( !$ok ) {
        my $error = $@ || 'unknown error';
        chomp $error;
        warn "websocket serving: $step step failed and was contained: $error\n";
    }
    return $ok;
}

# _serve_setup($cfg)
# The serving routine's setup phase: builds the collaborators the
# loop serves with and adopts the listener duplicate. Everything
# here runs before a single connection is served, and a failure
# here is a setup failure - the supervisor and start() treat it
# apart from a serving failure (see _serve and start()).
# Input: configuration hash reference.
# Output: the serving state hash reference, or undef when the
# generation was cancelled during its setup and must not serve.
sub _serve_setup {
    my ($cfg) = @_;
    require File::Spec;
    # The setup seam (item 103): while this file exists in the
    # sessions root the setup dies here, before the listener is
    # adopted - the test contract for a setup failure, standing in
    # for the failures a corrupt configuration or a broken install
    # would cause at the same phase, and an operator's brake
    # besides.
    if ( -e File::Spec->catfile( $cfg->{paths}->sessions_root, 'ws-setup-fail' ) ) {
        die "websocket serving setup failed: the ws-setup-fail seam is present in the sessions root\n";
    }
    # The blocking seam (item 103): while this file exists in the
    # sessions root the setup waits the seconds its content
    # carries (10 when the content is empty or carries no number)
    # before it proceeds - the test contract for a setup that
    # blocks past start()'s bounded wait, standing in for a
    # collaborator stuck in a native call.
    my $block_file = File::Spec->catfile( $cfg->{paths}->sessions_root, 'ws-setup-block' );
    if ( -e $block_file ) {
        my $seconds = 10;
        if ( open my $bf, '<', $block_file ) {
            my $content = do { local $/; <$bf> };
            close $bf;
            $seconds = $1 + 0 if defined $content && $content =~ /(\d+(?:\.\d+)?)/;
        }
        Time::HiRes::sleep($seconds) if $seconds > 0;
    }
    require Developer::Dashboard::Collector;
    require Developer::Dashboard::SessionStore;
    require Developer::Dashboard::SkillDispatcher;
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::Auth;
    require Developer::Dashboard::Config;
    # Named in its own right, not left to arrive transitively:
    # _command_env_overlay localises the EnvAudit inventory in
    # this interpreter, and a local on a package that was never
    # loaded here would isolate nothing.
    require Developer::Dashboard::EnvAudit;
    require File::Temp;

    my $paths       = $cfg->{paths};
    my $collectors  = Developer::Dashboard::Collector->new( paths => $paths );
    my $sessions    = Developer::Dashboard::SessionStore->new( paths => $paths );
    my $dispatcher  = Developer::Dashboard::SkillDispatcher->new( paths => $paths );
    my $auth        = Developer::Dashboard::Auth->new(
        paths => $paths,
        files => Developer::Dashboard::FileRegistry->new( paths => $paths ),
    );
    my $config       = Developer::Dashboard::Config->for_paths($paths);
    my $web_settings = $config->web_settings;
    my $sans = $web_settings->{ssl_subject_alt_names} || [];
    require Developer::Dashboard::IndicatorStore;
    require Developer::Dashboard::Prompt;
    require Developer::Dashboard::Web::App;
    my $indicators = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    my $prompt     = Developer::Dashboard::Prompt->new(
        paths      => $paths,
        indicators => $indicators,
    );
    # The minimal host for the /system/status payload builder: the
    # builder reads only its config and its prompt's indicator
    # store, so the worker carries exactly those two collaborators
    # and calls the endpoint's own method (see _status_payload).
    my $status_host = bless {
        config => $config,
        prompt => $prompt,
    }, 'Developer::Dashboard::Web::App';
    # A generation cancelled while its setup was still running -
    # start() has already reported the failure or the timeout,
    # cancelled this context and closed the listener - must never
    # adopt: the raw descriptor may have been reused since the
    # close. The setup returns no state, and the supervisor reads
    # that as this generation's exit (see _serve).
    return undef
      if Developer::Dashboard::GoRoutine::context( err => $cfg->{ctx_run} );
    my $listener    = IO::Socket::INET->new_from_fd( $cfg->{listener_fd}, 'r+' )
      or die "Unable to adopt the websocket listener: $!\n";
    $listener->blocking(0);

    return {
        listener  => $listener,
        clients   => {},    # fd => client record
        producers => {},    # identity => producer record
        dirty     => 1,     # registry snapshot owes publishing
        auth      => $auth,
        sans      => $sans,
        cfg       => $cfg,
        status_host => $status_host,
        started_at  => time(),
        collectors  => $collectors,
        sessions    => $sessions,
        dispatcher  => $dispatcher,
        # The force-exit seam (item 100): while this file exists in
        # the sessions root the loop leaves at the next slice
        # boundary, and the supervisor's restart leaves again, so
        # serving is held down until the file is removed. It is the
        # test contract for the supervision behaviour, and an
        # operator's brake besides.
        force_exit => File::Spec->catfile( $paths->sessions_root, 'ws-force-exit' ),
    };
}

# _serve_loop($cfg, $state)
# The event loop over the state _serve_setup built: accepts
# connections, performs handshakes, parses frames, routes
# subscriptions, polls producers and reaps idle identities, in
# short select slices so the run context is serviced between
# slices.
# Input: configuration hash reference and serving state.
# Output: nothing.
sub _serve_loop {
    my ( $cfg, $state ) = @_;
    my $collectors = $state->{collectors};
    my $sessions   = $state->{sessions};
    my $dispatcher = $state->{dispatcher};
    my $listener   = $state->{listener};

    while (1) {
        last if Developer::Dashboard::GoRoutine::context( err => $cfg->{ctx_run} );
        last if -e $state->{force_exit};

        my ( $readers, $writers ) = _select_sets($state);
        my ( $ready_r, $ready_w ) = IO::Select->select( $readers, $writers, undef, 0.05 );
        for my $sock ( @{ $ready_r || [] } ) {
            if ( $sock == $listener ) {
                _guard( 'accept', sub { _accept_clients( $cfg, $state ) } );
            }
            else {
                _guard( 'read', sub { _read_client( $cfg, $state, $sock, $collectors, $sessions, $dispatcher ) } );
            }
        }
        for my $sock ( @{ $ready_w || [] } ) {
            my $fd = fileno $sock;
            next if !defined $fd;
            my $client = $state->{clients}{$fd} or next;
            _guard( 'flush', sub { _flush_client( $state, $client ) } );
        }
        _guard( 'flush pending', sub { _flush_pending($state) } );
        _guard( 'producer tick', sub { _tick_producers( $cfg, $state, $collectors ) } );
        _guard( 'idle reap',     sub { _reap_idle( $cfg, $state ) } );
        _guard( 'handshake reap', sub { _reap_handshakes( $cfg, $state ) } );
        _guard( 'liveness',      sub { _tick_liveness($state) } );
        if ( $state->{dirty} ) {
            my $published = _guard( 'registry publish', sub { _publish_registry( $cfg, $state ) } );
            $state->{dirty} = 0 if $published;
        }
    }

    # Shutdown: close every client, terminate every command producer,
    # release the listener duplicate, and publish the empty registry.
    for my $producer ( values %{ $state->{producers} } ) {
        _terminate_command($producer) if $producer->{kind} eq 'cmd' && $producer->{pid};
        _close_producer_files($producer);
    }
    for my $client ( values %{ $state->{clients} } ) {
        close $client->{sock};
    }
    close $listener;
    $state->{producers} = {};
    _publish_registry( $cfg, $state );
    return;
}

# _select_sets($state)
# Builds the read and write select sets for one loop slice: the
# listener and every client for reading, and every client with a
# pending out-buffer for writing.
# Input: serving state.
# Output: (IO::Select for reading, IO::Select for writing).
sub _select_sets {
    my ($state) = @_;
    my $readers = IO::Select->new( $state->{listener} );
    my $writers = IO::Select->new;
    for my $client ( values %{ $state->{clients} } ) {
        $readers->add( $client->{sock} );
        $writers->add( $client->{sock} ) if length $client->{out};
    }
    return ( $readers, $writers );
}

# _accept_clients($cfg, $state)
# Accepts every pending connection on the listener and registers it
# in the handshake state.
# Input: configuration and serving state.
# Output: nothing.
sub _accept_clients {
    my ( $cfg, $state ) = @_;
    while ( my $sock = $state->{listener}->accept ) {
        $sock->blocking(0);
        my $peer = $sock->peerhost;
        my $fd   = fileno $sock;
        $state->{clients}{$fd} = {
            sock        => $sock,
            fd          => $fd,
            phase       => 'handshake',
            accepted_at => time(),
            in          => '',
            out         => '',
            cookie      => undef,
            peer        => $peer,
            # The one peer decision for this connection, taken at
            # accept time from the kernel-supplied address through
            # Auth's IP semantics: the command-subscription gate
            # consults it, and send inherits its standing from the
            # subscription the decision admitted. An address that
            # could not be obtained is not loopback (fail closed).
            peer_is_loopback => $state->{auth}->ip_is_loopback($peer) ? 1 : 0,
            frag_opcode => undef,
            frag_data   => '',
            subs        => {},
            ended_subs  => {},
            last_sent_at => time(),
            liveness_seq => 0,
        };
    }
    return;
}

# _read_client($cfg, $state, $sock, $collectors, $sessions, $dispatcher)
# Reads what one readable client socket offers and advances its
# state: handshake bytes until the header terminator, then frames.
# A read of zero bytes (or an error) drops the client.
# Input: configuration, serving state, the readable socket, and the
#        worker-side Collector, SessionStore and SkillDispatcher.
# Output: nothing.
sub _read_client {
    my ( $cfg, $state, $sock, $collectors, $sessions, $dispatcher ) = @_;
    my $fd     = fileno $sock;
    return if !defined $fd;
    my $client = $state->{clients}{$fd} or return;
    my $chunk  = '';
    my $n      = sysread( $sock, $chunk, 16_384 );
    if ( !defined $n || $n == 0 ) {
        _drop_client( $cfg, $state, $client );
        return;
    }
    $client->{in} .= $chunk;
    if ( $client->{phase} eq 'handshake' ) {
        if ( index( $client->{in}, "\r\n\r\n" ) < 0 ) {
            _drop_client( $cfg, $state, $client )
              if length $client->{in} > MAX_HANDSHAKE_BYTES;
            return;
        }
        _answer_handshake( $cfg, $state, $client );
        return if !$state->{clients}{$fd} || $client->{phase} ne 'open';
        return if !length $client->{in};
    }
    _consume_frames( $cfg, $state, $client, $collectors, $sessions, $dispatcher );
    return;
}

# _answer_handshake($cfg, $state, $client)
# Answers one complete upgrade request: a 101 with the RFC 6455
# accept value when the request is a websocket upgrade carrying a
# key, and a plain 400 otherwise. Before the upgrade, the web
# layer's own trust checks run on every bind, because a WebSocket
# is not same-origin-bound: the Host must be a trusted local alias
# through Auth's semantics, and a cross-site Origin (or Referer,
# its legacy fallback) is refused - both with a named 403 refusal,
# never a silent drop. Requests carrying neither Origin nor Referer
# are non-browser clients and pass the source check, mirroring the
# web layer. The session cookie is remembered for the subscription
# gate. A client that takes the open count past MAX_CLIENTS is
# dropped on the usual drop path after its 101 is flushed.
# Input: configuration, serving state and the client record (its
#        in-buffer holds the request head; any bytes past the head
#        stay buffered as frame bytes).
# Output: nothing.
sub _answer_handshake {
    my ( $cfg, $state, $client ) = @_;
    my $end = index( $client->{in}, "\r\n\r\n" );
    my $head = substr( $client->{in}, 0, $end );
    $client->{in} = substr( $client->{in}, $end + 4 );
    my %headers;
    for my $line ( split /\r\n/, $head ) {
        my ( $name, $value ) = split /:\s*/, $line, 2;
        $headers{ lc $name } = $value if defined $name && defined $value;
    }
    $client->{cookie}  = $headers{cookie};
    $client->{referer} = $headers{referer};
    my $key = $headers{'sec-websocket-key'};
    my $upgrade = lc( $headers{upgrade} // '' );
    if ( !defined $key || $key eq '' || $upgrade !~ /websocket/ ) {
        $client->{out} .= "HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\n\r\n";
        _flush_client( $state, $client );
        my $fd = $client->{fd};
        close $client->{sock};
        delete $state->{clients}{$fd} if defined $fd;
        return;
    }
    my $host = $headers{host};
    if ( defined $host && $host ne ''
        && !$state->{auth}->host_is_local_alias(
            host                 => $host,
            extra_loopback_hosts => $state->{sans},
        ) )
    {
        _refuse_handshake( $state, $client, 'untrusted Host' );
        return;
    }
    my ( $source, $source_kind ) = _browser_source( \%headers );
    if ( $source ne ''
        && !_source_is_same_site( $state, $source, $host ) )
    {
        _refuse_handshake( $state, $client, "cross-site $source_kind" );
        return;
    }
    my $accept = encode_base64( sha1( $key . WS_GUID ), '' );
    $client->{out} .=
        "HTTP/1.1 101 Switching Protocols\r\n"
      . "Upgrade: websocket\r\n"
      . "Connection: Upgrade\r\n"
      . "Sec-WebSocket-Accept: $accept\r\n\r\n";
    $client->{phase} = 'open';
    _flush_client( $state, $client );
    my $open = grep { $_->{phase} eq 'open' } values %{ $state->{clients} };
    _drop_client( $cfg, $state, $client ) if $open > MAX_CLIENTS;
    return;
}

# _refuse_handshake($state, $client, $cause)
# Answers a handshake with a named 403 refusal and closes the
# connection: the refusal always names its cause, never a silent
# drop.
# Input: serving state, the client record, and the cause text.
# Output: nothing.
sub _refuse_handshake {
    my ( $state, $client, $cause ) = @_;
    my $body = "Handshake refused: $cause\n";
    $client->{out} .=
        "HTTP/1.1 403 Forbidden\r\n"
      . "Content-Type: text/plain; charset=utf-8\r\n"
      . 'Content-Length: ' . length($body) . "\r\n"
      . "Connection: close\r\n\r\n"
      . $body;
    _flush_client( $state, $client );
    my $fd = $client->{fd};
    close $client->{sock};
    delete $state->{clients}{$fd} if defined $fd;
    return;
}

# _browser_source($headers)
# Picks the header that names the browser context a handshake came
# from, mirroring the web layer: Origin wins when present, Referer
# is the legacy fallback.
# Input: headers hash reference.
# Output: (source value, 'Origin' or 'Referer'); the value is empty
#         when the request carries neither.
sub _browser_source {
    my ($headers) = @_;
    my $origin = $headers->{origin};
    return ( $origin, 'Origin' ) if defined $origin && !ref $origin && $origin ne '';
    my $referer = $headers->{referer};
    return ( $referer, 'Referer' ) if defined $referer && !ref $referer && $referer ne '';
    return ( '', 'Origin' );
}

# _source_is_same_site($state, $source, $host)
# Decides whether one Origin or Referer value names this dashboard
# itself, mirroring the web layer's same-site rule: the serialized
# authority must equal the request's own Host header, or the source
# host must be a trusted local alias through Auth. An opaque "null"
# origin never matches.
# Input: serving state, the source header value, and the request's
#        Host header.
# Output: boolean true when the source is this dashboard's own.
sub _source_is_same_site {
    my ( $state, $source, $host ) = @_;
    my $authority = _source_authority($source);
    return 0 if !defined $authority;
    my $request_host = defined $host && !ref $host ? lc $host : '';
    $request_host =~ s/^\s+//;
    $request_host =~ s/\s+$//;
    return 1 if $request_host ne '' && lc($authority) eq $request_host;
    return 1 if $state->{auth}->host_is_local_alias(
        host                 => $authority,
        extra_loopback_hosts => $state->{sans},
    );
    return 0;
}

# _source_authority($value)
# Extracts the host[:port] authority from one Origin or Referer
# header value, mirroring the web layer: everything from the first
# path, query or fragment delimiter is dropped, and the opaque
# "null" origin and values with embedded userinfo or whitespace are
# unparsable, which callers treat as foreign.
# Input: raw header string.
# Output: authority string, or undef when unparsable.
sub _source_authority {
    my ($value) = @_;
    return undef if !defined $value;
    $value =~ s/^\s+//;
    $value =~ s/\s+$//;
    return undef if $value eq '' || lc($value) eq 'null';
    return undef if $value !~ m{\A[A-Za-z][A-Za-z0-9+.-]*://([^/?#]+)}s;
    my $authority = $1;
    return undef if $authority =~ /[\@\s]/;
    return $authority;
}

# _consume_frames($cfg, $state, $client, $collectors, $sessions, $dispatcher)
# Parses and acts on every complete frame in the client's in-buffer:
# text and binary messages go to the subscription router, a close is
# answered with a close and drops the client, a ping is answered
# with a pong. Fragmented messages are accumulated until their
# final fragment.
# Input: configuration, serving state, client record, and the
#        worker-side helpers.
# Output: nothing.
sub _consume_frames {
    my ( $cfg, $state, $client, $collectors, $sessions, $dispatcher ) = @_;
    while (1) {
        my ( $consumed, $fin, $opcode, $payload ) = _parse_frame( $client->{in} );
        last if !defined $consumed;
        if ( $consumed < 0 ) {    # beyond the payload cap, or a protocol error
            _drop_client( $cfg, $state, $client );
            return;
        }
        substr( $client->{in}, 0, $consumed ) = '';
        if ( $opcode == 8 ) {     # close
            _queue_frame( $client, 8, '' );
            _flush_client( $state, $client );
            _drop_client( $cfg, $state, $client );
            return;
        }
        if ( $opcode == 9 ) {     # ping
            _queue_frame( $client, 10, $payload );
            next;
        }
        next if $opcode == 10;    # pong: nothing to do
        if ( $opcode == 0 || $opcode == 1 || $opcode == 2 ) {
            if ( $opcode != 0 ) {
                $client->{frag_opcode} = $opcode;
                $client->{frag_data}   = '';
            }
            if ( length( $client->{frag_data} ) + length($payload) > MAX_FRAME_PAYLOAD ) {
                _drop_client( $cfg, $state, $client );
                return;
            }
            $client->{frag_data} .= $payload;
            next if !$fin;
            my $message = $client->{frag_data};
            $client->{frag_opcode} = undef;
            $client->{frag_data}   = '';
            _route_subscription( $cfg, $state, $client, $message, $collectors, $sessions, $dispatcher );
            my $fd = $client->{fd};
            return if !defined $fd || !$state->{clients}{$fd};
        }
        else {
            # A reserved opcode (3 to 7, 11 to 15) names no frame this
            # protocol speaks: a protocol error, closing the
            # connection like the other frame-layer errors.
            _drop_client( $cfg, $state, $client );
            return;
        }
    }
    return;
}

# _parse_frame($buffer)
# Parses one RFC 6455 frame from the head of the buffer. The
# reading is strict, as the RFC requires of a server: a client frame
# with any RSV bit set, or without the mask bit, is a protocol
# error, reported the same way as a frame beyond the payload cap.
# Input: the client's in-buffer.
# Output: an empty list when the frame is incomplete; (-1) when the
#         frame is a protocol error or its declared payload exceeds
#         the cap; otherwise (bytes consumed, fin flag, opcode,
#         unmasked payload).
sub _parse_frame {
    my ($buffer) = @_;
    return if length $buffer < 2;
    my ( $b1, $b2 ) = unpack 'CC', substr( $buffer, 0, 2 );
    my $fin     = $b1 & 0x80 ? 1 : 0;
    my $rsv     = ( $b1 >> 4 ) & 0x07;
    my $opcode  = $b1 & 0x0F;
    my $masked  = $b2 & 0x80 ? 1 : 0;
    return -1 if $rsv;
    return -1 if !$masked;
    my $length  = $b2 & 0x7F;
    my $offset  = 2;
    if ( $length == 126 ) {
        return if length $buffer < $offset + 2;
        $length = unpack 'n', substr( $buffer, $offset, 2 );
        $offset += 2;
    }
    elsif ( $length == 127 ) {
        return if length $buffer < $offset + 8;
        my ( $hi, $lo ) = unpack 'NN', substr( $buffer, $offset, 8 );
        return -1 if $hi;
        $length = $lo;
        $offset += 8;
    }
    return -1 if $length > MAX_FRAME_PAYLOAD;
    my $mask = '';
    if ($masked) {
        return if length $buffer < $offset + 4;
        $mask = substr( $buffer, $offset, 4 );
        $offset += 4;
    }
    return if length $buffer < $offset + $length;
    my $payload = $length ? substr( $buffer, $offset, $length ) : '';
    if ($masked) {
        my $plain = '';
        $plain .= chr( ord( substr( $payload, $_, 1 ) ) ^ ord( substr( $mask, $_ % 4, 1 ) ) )
          for 0 .. $length - 1;
        $payload = $plain;
    }
    return ( $offset + $length, $fin, $opcode, $payload );
}

# _frame_bytes($opcode, $payload)
# Serialises one server frame (FIN set, unmasked, with the RFC 6455
# length forms).
# Input: opcode and payload string.
# Output: the frame bytes.
sub _frame_bytes {
    my ( $opcode, $payload ) = @_;
    my $length = length $payload;
    my $head   = chr( 0x80 | $opcode );
    if ( $length < 126 ) {
        $head .= chr($length);
    }
    elsif ( $length < 65_536 ) {
        $head .= chr(126) . pack( 'n', $length );
    }
    else {
        $head .= chr(127) . pack( 'NN', 0, $length );
    }
    return $head . $payload;
}

# _queue_frame($client, $opcode, $payload)
# Appends one frame to the client's out-buffer and tries to flush
# it straight away. A client whose buffer grows past the cap is
# dropped by the caller-visible flag: the buffer stops growing and
# the next flush attempt closes the socket (handled in _flush_client
# through the overflow marker).
# Input: client record, opcode, payload.
# Output: nothing.
sub _queue_frame {
    my ( $client, $opcode, $payload ) = @_;
    return if $client->{overflow};
    $client->{out} .= _frame_bytes( $opcode, $payload );
    $client->{overflow} = 1 if length $client->{out} > MAX_OUT_BUFFER;
    return;
}

# _queue_text($client, $text)
# Queues one text frame. Every queued frame stamps the client's
# last-sent time: the liveness tick measures the connection's
# silence from it, so any traffic at all holds the heartbeat off.
# Input: client record and payload text.
# Output: nothing.
sub _queue_text {
    my ( $client, $text ) = @_;
    $client->{last_sent_at} = time();
    _queue_frame( $client, 1, $text );
    return;
}

# _envelope($identity, $payload)
# The one wire shape (item 87): a JSON object carrying the
# subscription identity a frame belongs to and its payload, the
# payload keeping its nature - a text line stays a string, a JSON
# snapshot stays a JSON value, never double-encoded as text. A
# client routes on the identity alone.
# Input: subscription string form and the payload value.
# Output: the envelope as JSON text.
sub _envelope {
    my ( $identity, $payload ) = @_;
    return json_encode( { identity => $identity, payload => $payload } );
}

# _queue_envelope($client, $identity, $payload)
# Queues one enveloped frame to one client.
# Input: client record, subscription string form, payload value.
# Output: nothing.
sub _queue_envelope {
    my ( $client, $identity, $payload ) = @_;
    _queue_text( $client, _envelope( $identity, $payload ) );
    return;
}

# _flush_client($state, $client)
# Writes as much of the client's out-buffer as the socket takes.
# Two failures drop the client whole instead of retrying it for
# ever: the overflow latch (the client's queued output passed the
# out-buffer bound, so its stream is already being discarded at
# queue time and the connection can never deliver it whole - the
# kernel may still accept the backlog into its own buffers, so the
# latch, not a write error, is the reliable signal), and a write
# that fails with a real error (a dead socket). A would-block
# failure under the bound is transient and the buffer is kept for
# the next slice, so a live but slow client is untouched.
# Input: serving state and client record.
# Output: nothing.
sub _flush_client {
    my ( $state, $client ) = @_;
    if ( $client->{overflow} ) {
        _drop_client( $state->{cfg} || {}, $state, $client );
        return;
    }
    return if !length $client->{out};
    my $written = syswrite( $client->{sock}, $client->{out} );
    if ( !defined $written || $written == 0 ) {
        my $errno = $! + 0;
        my $would_block = $errno == Errno::EAGAIN() || $errno == Errno::EWOULDBLOCK();
        _drop_client( $state->{cfg} || {}, $state, $client ) if !$would_block;
        return;
    }
    substr( $client->{out}, 0, $written ) = '';
    return;
}

# _flush_pending($state)
# Retries the flush of every client holding buffered output, once
# per serving slice. Select only reports a socket writable when its
# kernel buffer has room, so a client whose peer stopped reading
# would otherwise never be flushed again after the first partial
# write, and the failed write that ends it would never be seen.
# Input: serving state.
# Output: nothing.
sub _flush_pending {
    my ($state) = @_;
    for my $client ( values %{ $state->{clients} } ) {
        _flush_client( $state, $client ) if length $client->{out};
    }
    return;
}

# _tick_liveness($state)
# The connection heartbeat (item 87): a connection that has had
# no frame queued to it for 15 seconds receives one liveness
# envelope under the reserved ws:liveness identity, its payload
# an object carrying a per-connection rising sequence number.
# Any other traffic resets the clock (every queue stamps
# last_sent_at), so a busy connection never sees a beat, and the
# reserved identity is never a subscription - it sits outside
# the subscription grammar, so no client can subscribe to it.
# A client can therefore treat 45 seconds of total silence as a
# stale connection. Only established connections are beaten on:
# a socket still in its handshake phase is not in the frame
# protocol yet.
# Input: serving state.
# Output: nothing.
sub _tick_liveness {
    my ($state) = @_;
    my $now = time();
    for my $client ( values %{ $state->{clients} } ) {
        next if $client->{phase} ne 'open';
        next if $now - ( $client->{last_sent_at} // $now ) < 15;
        _queue_envelope( $client, 'ws:liveness',
            { seq => ++$client->{liveness_seq} } );
        _flush_client( $state, $client );
    }
    return;
}

# _drop_client($cfg, $state, $client)
# Removes one client everywhere: from every producer it subscribed
# to (stamping the idle clock on any producer it leaves empty) and
# from the client table, and closes its socket. The entry is keyed
# by the fd recorded on the client record at accept time, never by
# a fresh fileno of the socket, so dropping a client whose socket
# is already closed still removes its real entry.
# Input: configuration, serving state, client record.
# Output: nothing.
sub _drop_client {
    my ( $cfg, $state, $client ) = @_;
    my $fd = $client->{fd};
    return if !defined $fd || !$state->{clients}{$fd};
    delete $state->{clients}{$fd};
    for my $identity ( keys %{ $client->{subs} } ) {
        my $producer = $state->{producers}{$identity} or next;
        delete $producer->{subscribers}{$fd};
        if ( !keys %{ $producer->{subscribers} } ) {
            $producer->{last_empty_at} = time();
        }
    }
    $client->{subs} = {};
    close $client->{sock};
    return;
}

# ---------------------------------------------------------------------
# Subscriptions and producers. One producer per identity: a second
# subscriber joins the live producer's stream and no second producer
# starts. A collector producer tails the collector's combined log; a
# command producer runs the dotted command once through spawn() with
# its output redirected to a file the producer tails the same way.
# ---------------------------------------------------------------------

# _route_subscription($cfg, $state, $client, $raw, $collectors, $sessions, $dispatcher)
# Answers one subscription message: a named refusal frame for a
# malformed subscription, a failed security gate, an unknown
# collector or an unknown command; otherwise the client joins the
# identity's producer (created on first subscription). The security
# gate: it is entered for a command subscription on every bind and
# for every subscription under a 0.0.0.0 bind, and inside it a
# loopback peer is exempt for every kind (the exemption follows
# the peer, decided once at accept time), while a non-loopback
# peer must present the helper-login session; a non-command
# subscription on a loopback bind never enters the gate at all.
# Input: configuration, serving state, client record, the raw
#        subscription string, and the worker-side helpers.
# Output: nothing.
sub _route_subscription {
    my ( $cfg, $state, $client, $raw, $collectors, $sessions, $dispatcher ) = @_;
    # The send verb (item 85): a text frame "send " plus the
    # identity, a space and the payload delivers the payload to
    # that subscription's running command. It is recognised here,
    # beside the unsubscribe verb and before the subscription
    # grammar: the frame is input for a subscription the
    # connection already holds, not a new subscription, and the
    # held-only rule carries the helper-login gate with it (a
    # connection the gate refused holds nothing to send to).
    # _handle_send holds the whole contract.
    if ( defined $raw && $raw =~ /\Asend (.+)\z/s ) {
        _handle_send( $cfg, $state, $client, $1 );
        return;
    }
    # The unsubscribe verb (item 84, Ryan's ruling (b)): a text
    # frame "unsubscribe " plus the identity removes that identity
    # from this connection at once. It is recognised here, before
    # the subscription grammar (the verb is not a ws: frame) and
    # before the session gate (leaving creates nothing and must
    # stay possible on an expired session). An accepted verb is
    # silent; an identity this connection does not hold draws a
    # named refusal and the connection stays open.
    if ( defined $raw && $raw =~ /\Aunsubscribe (.+)\z/s ) {
        my $target   = $1;
        my $identity = $target;
        if ( !$client->{subs}{$identity} ) {
            # The verb names the identity in the subscription
            # grammar the client used, but a command's held
            # identity is the registry form (ws:cmd:<skill>:<name>,
            # not ws:cmd@<dotted>), so resolve the string the way
            # a subscription resolves before judging whether this
            # connection holds it. Without this, leaving a command
            # subscription was refused by name and no idle clock
            # ever started for it while the connection stayed open.
            my ($parsed) = _parse_subscription($target);
            $identity = $parsed->{identity} if $parsed;
        }
        if ( $client->{subs}{$identity} ) {
            my $producer = $state->{producers}{$identity};
            if ($producer) {
                delete $producer->{subscribers}{ $client->{fd} };
                if ( !keys %{ $producer->{subscribers} } ) {
                    $producer->{last_empty_at} = time();
                }
            }
            delete $client->{subs}{$identity};
        }
        else {
            _queue_envelope( $client, $target,
                "Subscription refused: this connection is not subscribed to '$target'" );
            _flush_client( $state, $client );
        }
        return;
    }
    my ( $parsed, $refusal ) = _parse_subscription($raw);
    if ( !$parsed ) {
        # Two failure shapes (item 87). A frame that does not open
        # with the ws: scheme is not a subscription attempt at all:
        # it draws the one bare connection-level protocol error. A
        # subscription-shaped frame that fails the grammar names
        # an identity, so its refusal travels in an envelope under
        # the identity it answers - the frame's own string, minus
        # any arguments part it carried.
        if ( $raw !~ /\Aws:/ ) {
            my ($token) = split /\s+/, $raw;
            _queue_text( $client,
                "Protocol error: invalid frame - '"
                  . ( defined $token ? $token : '' )
                  . "' is not a supported operation" );
        }
        else {
            my $attempted = $raw;
            $attempted =~ s/\?.*\z//s;
            _queue_envelope( $client, $attempted, $refusal );
        }
        _flush_client( $state, $client );
        return;
    }
    # The built-in status command's identity is canonicalised in
    # _cmd_identity, so the parse here already carries it.
    if ( $cfg->{wide_open} || $parsed->{kind} eq 'cmd' ) {
        # The loopback exemption (item 92, completed by item 109):
        # a subscription of any kind from a loopback peer needs no
        # helper-login session, on either bind - the exemption
        # follows the peer, not the kind, the decision taken once
        # at accept time and carried on the client record. Every
        # other gated case (a non-loopback peer of any kind under
        # a wide bind, and a non-loopback command peer on either
        # bind) goes through the session check exactly as before.
        my $exempt = $client->{peer_is_loopback};
        if ( !$exempt ) {
            my $session = $sessions->from_cookie(
                $client->{cookie},
                remote_addr => $client->{peer},
            );
            if ( !$session ) {
                _queue_envelope( $client, $raw,
                    'Subscription refused: the helper login is required before this subscription is accepted' );
                _flush_client( $state, $client );
                return;
            }
        }
    }
    my $identity = $parsed->{identity};
    my $producer = $state->{producers}{$identity};
    if ( !$producer ) {
        if ( $parsed->{kind} eq 'collector' ) {
            my $job = eval { $collectors->read_job( $parsed->{name} ) };
            if ( !$job ) {
                _queue_envelope( $client, $raw, "Subscription refused: unknown collector '$parsed->{name}'" );
                _flush_client( $state, $client );
                return;
            }
            $producer = _new_collector_producer( $cfg, $parsed );
        }
        elsif ( $parsed->{kind} eq 'collectors' ) {
            $producer = _new_collectors_producer( $cfg, $parsed );
        }
        elsif ( $parsed->{kind} eq 'cmd' && $parsed->{command} eq 'd2.ws.status' ) {
            $producer = _new_status_producer( $cfg, $parsed );
        }
        else {
            my ( $created, $error ) = _new_command_producer( $cfg, $parsed, $dispatcher );
            if ( !$created ) {
                _queue_envelope( $client, $raw, $error );
                _flush_client( $state, $client );
                return;
            }
            $producer = $created;
        }
        $producer->{started_at} = time();
        $producer->{owner}      = _owner_label($client);
        $state->{producers}{$identity} = $producer;
        $state->{dirty} = 1;
        # Publish the new producer at once, not only at the end of
        # the pass: a subscription whose routing does real work
        # (the all-collectors snapshot build) would otherwise keep
        # producer_count reading zero until the pass finished. The
        # end-of-pass publish still runs on the dirty flag, so this
        # earlier snapshot can only ever be overtaken, never lost.
        _publish_registry( $cfg, $state );
    }
    my $fd = $client->{fd};
    $producer->{subscribers}{$fd} = $client;
    $producer->{last_empty_at} = undef;
    $client->{subs}{$identity} = 1;
    delete $client->{ended_subs}{$identity};
    if ( $producer->{kind} eq 'collector' && $producer->{fresh} ) {
        $producer->{fresh} = 0;
        _queue_envelope( $client, _envelope_form($producer), $_ )
          for @{ $producer->{recent} };
        _flush_client( $state, $client );
    }
    if ( $producer->{kind} eq 'collectors' ) {
        my $payload = _status_payload($state);
        if ($payload) {
            $producer->{last_rows} = _payload_rows($payload);
            _stamp_output( $producer, json_encode($payload) );
            _queue_envelope( $client, _envelope_form($producer), $payload );
            _flush_client( $state, $client );
        }
    }
    if ( $producer->{kind} eq 'cmd' && $producer->{internal_status} ) {
        my $values = _status_snapshot_values( $cfg, $state );
        _stamp_output( $producer,
            join( "\n", map { json_encode_with_options($_) } @$values ) );
        _queue_envelope( $client, _envelope_form($producer), $_ )
          for @$values;
        _flush_client( $state, $client );
    }
    return;
}

# _new_collectors_producer($cfg, $parsed)
# Builds the all-collectors status producer: one shared producer
# for the ws:collectors identity, carrying the rows it last
# published so its tick can push only the rows that move.
# Input: configuration and the parsed subscription.
# Output: producer record.
sub _new_collectors_producer {
    my ( $cfg, $parsed ) = @_;
    return {
        kind          => 'collectors',
        name          => 'collectors',
        identity      => 'ws:collectors',
        subscribers   => {},
        last_empty_at => undef,
        last_rows     => {},
        last_check    => time(),
    };
}

# _new_status_producer($cfg, $parsed)
# Builds the built-in d2.ws.status producer (item 84 part 2): an
# internal producer behind the cmd grammar. The status data lives
# only in this worker's memory, so no external command could ever
# report it; the producer is special-cased here instead of being
# resolved through the skill dispatcher. Its kind stays cmd, so
# the every-bind session gate and the cmd idle rule apply
# unchanged, and it carries no pid of its own - the reaper deletes
# a pid-less cmd producer the moment its idle window closes.
# Input: configuration and the parsed subscription.
# Output: the producer record.
sub _new_status_producer {
    my ( $cfg, $parsed ) = @_;
    return {
        kind            => 'cmd',
        internal_status => 1,
        name            => 'd2.ws.status',
        command         => 'd2.ws.status',
        identity        => $parsed->{identity},
        subscribers     => {},
        last_empty_at   => undef,
        terminating_at  => undef,
        killed          => 0,
        pid             => undef,
        file            => undef,
        last_snapshot_at => 0,
    };
}

# _owner_label($client)
# The owner a status row names for a producer: the page that
# opened the creating connection, read from the handshake Referer
# the client record retained (its path is the page), or the
# connection endpoint label for a client that sent none.
# Input: client record.
# Output: owner string.
sub _owner_label {
    my ($client) = @_;
    my $referer = $client->{referer};
    if ( defined $referer && $referer ne '' ) {
        my $path = $referer;
        $path =~ s{\A[a-zA-Z][a-zA-Z0-9+.-]*://[^/]+}{};
        return $path ne '' ? $path : $referer;
    }
    return defined $client->{peer} && $client->{peer} ne ''
      ? $client->{peer}
      : 'direct connection';
}

# _tick_status($cfg, $state, $producer)
# One status producer pass: a fresh snapshot every 2 seconds.
# Each snapshot value (the summary, then one row per live
# identity) travels as its own enveloped frame (item 87); the
# producer's output stamp keeps the snapshot's joined text form,
# exactly as the pre-envelope wire carried it.
# Input: configuration, serving state, producer record.
# Output: nothing.
sub _tick_status {
    my ( $cfg, $state, $producer ) = @_;
    my $now = time();
    return if $now - $producer->{last_snapshot_at} < 2;
    $producer->{last_snapshot_at} = $now;
    my $values = _status_snapshot_values( $cfg, $state );
    _stamp_output( $producer, join( "\n", map { json_encode_with_options($_) } @$values ) );
    _broadcast( $state, $producer, $_ ) for @$values;
    return;
}

# _status_snapshot_values($cfg, $state)
# Assembles one status snapshot as its values: the server summary
# object (its uptime, the live subscription count, the total
# receivers, and the hosting process's CPU and memory figures),
# then one row per live subscription identity, including the
# status identity's own row. Figures are measured, never invented;
# a figure the platform cannot give reads null.
# Input: configuration and serving state.
# Output: array reference of hash references.
sub _status_snapshot_values {
    my ( $cfg, $state ) = @_;
    my $now = time();
    my $total_receivers = 0;
    $total_receivers += scalar keys %{ $_->{subscribers} }
      for values %{ $state->{producers} };
    my ( $server_cpu, $server_mem ) = _process_figures( $state, $$ );
    my $summary = {
        server_uptime_seconds => $now - ( $state->{started_at} || $now ),
        live_subscriptions    => scalar keys %{ $state->{producers} },
        total_receivers       => $total_receivers,
        server_cpu_percent    => $server_cpu,
        server_memory_percent => $server_mem,
    };
    my @values = ($summary);
    for my $identity ( sort keys %{ $state->{producers} } ) {
        push @values, _status_row( $cfg, $state, $state->{producers}{$identity}, $now );
    }
    return \@values;
}

# _status_snapshot($cfg, $state)
# The snapshot in its joined text form, kept for the status
# producer's output stamp (see _tick_status).
# Input: configuration and serving state.
# Output: the snapshot as newline-joined JSON lines.
sub _status_snapshot {
    my ( $cfg, $state ) = @_;
    my $values = _status_snapshot_values( $cfg, $state );
    return join "\n", map { json_encode_with_options($_) } @$values;
}

# _status_row($cfg, $state, $producer, $now)
# One identity's status row, in the plan's field set. Internal
# producers (the collectors stream and the status stream itself)
# report the hosting web process's pid and figures, as the
# documentation states; a collector row reads its loop pid from
# the collector's own records, the same read _collector_running
# makes.
# Input: configuration, serving state, producer record, now.
# Output: the row hash reference.
sub _status_row {
    my ( $cfg, $state, $producer, $now ) = @_;
    my ( $service, $activity, $pid, $producer_state );
    if ( $producer->{kind} eq 'collector' ) {
        $service  = $producer->{name};
        $activity = 'tail';
        $pid      = _collector_loop_pid( $cfg->{paths}, $producer->{name} );
        $producer_state = $producer->{ended} ? 'stopped' : ( $producer->{running} ? 'running' : 'stopped' );
    }
    elsif ( $producer->{kind} eq 'collectors' ) {
        $service        = 'collectors';
        $activity       = 'status';
        $pid            = $$;
        $producer_state = 'running';
    }
    elsif ( $producer->{internal_status} ) {
        $service        = $producer->{command};
        $activity       = $producer->{command};
        $pid            = $$;
        $producer_state = 'running';
    }
    else {
        $service  = $producer->{command};
        $activity = $producer->{command}
          . ( defined $producer->{args} && $producer->{args} ne '' ? " $producer->{args}" : '' );
        $pid = $producer->{pid};
        $producer_state = $producer->{terminating_at} ? 'terminating'
          : $producer->{pid} ? 'running' : 'ended';
    }
    my ( $cpu, $mem ) = defined $pid ? _process_figures( $producer, $pid ) : ( undef, undef );
    my $started = $producer->{started_at} || $now;
    return {
        identity       => $producer->{identity},
        owner          => $producer->{owner},
        service        => $service,
        activity       => $activity,
        subscribed     => $started,
        uptime_seconds => $now - $started,
        receivers      => scalar keys %{ $producer->{subscribers} },
        cpu_percent    => $cpu,
        memory_percent => $mem,
        last_output    => $producer->{last_output},
        last_output_at => $producer->{last_output_at},
        producer_state => $producer_state,
        producer_pid   => $pid,
    };
}

# _collector_loop_pid($paths, $name)
# The pid in one collector's loop.json state file, or undef when
# the file or the pid is not there - the pid half of the read
# _collector_running makes for its yes or no.
# Input: PathRegistry and collector name.
# Output: pid or undef.
sub _collector_loop_pid {
    my ( $paths, $name ) = @_;
    my $state_file = File::Spec->catfile( $paths->collector_dir($name), 'loop.json' );
    return undef if !-f $state_file;
    open my $fh, '<:raw', $state_file or return undef;
    local $/;
    my $text = <$fh>;
    close $fh;
    return ( defined $text && $text =~ /"pid"\s*:\s*(\d+)/ ) ? $1 + 0 : undef;
}

# _process_figures($holder, $pid)
# Measured CPU and memory for one process, on the CollectorRunner
# precedent: /proc first, and undef where the platform cannot say
# (off Linux both figures read null). CPU percent is the process's
# utime plus stime advance over the wall time since the holder's
# last sample of this pid, as a percent of one core; the first
# sample of a pid reads 0. Memory percent is the resident set
# against the system total. The sample lives on the holder (a
# producer record, or the serving state for the server's own
# figures), keyed by pid so a recycled pid restarts its sample.
# Input: the sample holder hash reference and the pid.
# Output: (cpu percent or undef, memory percent or undef).
sub _process_figures {
    my ( $holder, $pid ) = @_;
    return ( undef, undef ) if !defined $pid || !-d '/proc';
    my $stat = _read_small_file("/proc/$pid/stat");
    return ( undef, undef ) if !defined $stat;
    my $rest = $stat;
    $rest =~ s/.*\)\s+//s or return ( undef, undef );
    my @fields = split /\s+/, $rest;
    # After the parenthesised name: field 3 is state, so utime
    # (field 14) sits at index 11 and stime (field 15) at 12.
    my $ticks = ( $fields[11] || 0 ) + ( $fields[12] || 0 );
    my $now = Time::HiRes::time();
    my $cpu = 0;
    my $sample = $holder->{_figure_sample};
    if ( $sample && $sample->{pid} == $pid && $now > $sample->{at} ) {
        my $clock_ticks = _clock_ticks_per_second();
        if ($clock_ticks) {
            $cpu = 100 * ( ( $ticks - $sample->{ticks} ) / $clock_ticks ) / ( $now - $sample->{at} );
            $cpu = 0 if $cpu < 0;
            $cpu = int( $cpu * 10 + 0.5 ) / 10;
        }
    }
    $holder->{_figure_sample} = { pid => $pid, ticks => $ticks, at => $now };
    my $mem;
    my $status  = _read_small_file("/proc/$pid/status");
    my $meminfo = _read_small_file('/proc/meminfo');
    my ($rss)   = defined $status  ? $status =~ /^VmRSS:\s*(\d+)\s*kB/m       : ();
    my ($total) = defined $meminfo ? $meminfo =~ /^MemTotal:\s*(\d+)\s*kB/m : ();
    if ( defined $rss && defined $total && $total ) {
        $mem = int( 1000 * $rss / $total + 0.5 ) / 10;
    }
    return ( $cpu, $mem );
}

# _clock_ticks_per_second()
# The kernel clock ticks per second for /proc stat accounting:
# POSIX sysconf where it answers, the near-universal 100 where
# it does not.
# Input: nothing.
# Output: ticks per second.
sub _clock_ticks_per_second {
    my $ticks = eval {
        require POSIX;
        POSIX::sysconf( POSIX::_SC_CLK_TCK() );
    };
    return $ticks && $ticks > 0 ? $ticks : 100;
}

# _read_small_file($path)
# Reads one small procfs-style file whole, or undef.
# Input: file path.
# Output: content string or undef.
sub _read_small_file {
    my ($path) = @_;
    open my $fh, '<:raw', $path or return undef;
    local $/;
    my $content = <$fh>;
    close $fh;
    return $content;
}

# _status_payload($state)
# Builds the all-collectors status payload through the very
# builder the /system/status endpoint answers with - Web::App's
# _page_status_payload, called on the worker's minimal host
# carrying the same Config and the same IndicatorStore (through
# Prompt) the builder reads - so the stream and the endpoint can
# never drift apart.
# Input: serving state.
# Output: the payload hash reference, or undef when it cannot be
#         built this pass. A builder failure is never silent: it
#         warns, naming the error, and the caller sends nothing.
sub _status_payload {
    my ($state) = @_;
    my $host = $state->{status_host} or return undef;
    my $unchanged = 0;
    my $payload = eval { $host->_page_status_payload( \$unchanged, 0 ) };
    if ($@) {
        my $error = $@;
        chomp $error;
        warn "websocket status payload failed: $error";
        return undef;
    }
    return $payload && ref($payload) eq 'HASH' ? $payload : undef;
}

# _payload_rows($payload)
# Maps a status payload to its rows by collector name, each row in
# the canonical JSON the house encoder produces - the exact bytes
# a push frame carries for that row, and the form the tick diffs.
# Input: payload hash reference.
# Output: hash reference of name to row JSON.
sub _payload_rows {
    my ($payload) = @_;
    my %rows;
    for my $name ( keys %{ $payload->{hash} || {} } ) {
        $rows{$name} = json_encode( $payload->{hash}{$name} );
    }
    return \%rows;
}

# _new_collector_producer($cfg, $parsed)
# Builds a collector producer over the collector's combined log,
# primed with the recent-lines block a first subscriber is sent.
# Input: configuration and the parsed subscription.
# Output: producer record.
sub _new_collector_producer {
    my ( $cfg, $parsed ) = @_;
    my $file = File::Spec->catfile(
        $cfg->{paths}->collector_dir( $parsed->{name} ),
        'combined',
    );
    my $producer = {
        kind          => 'collector',
        name          => $parsed->{name},
        identity      => $parsed->{identity},
        file          => $file,
        log_file      => File::Spec->catfile(
            $cfg->{paths}->collector_dir( $parsed->{name} ),
            'log',
        ),
        subscribers   => {},
        last_empty_at => undef,
        running       => undef,
        ended         => 0,
        fresh         => 1,
        recent        => [],
        last_content  => undef,
        last_stat     => undef,
        state_checked_at => 0,
    };
    $producer->{recent} = _recent_block($producer);
    return $producer;
}

# _command_env_overlay($cfg, $dispatcher, $skill, $spec)
# Builds the environment overlay a command subscription hands to
# its command, the same merged skill environment the normal
# dispatcher builds for the same command: the dispatcher's skill
# environment base (the DEVELOPER_DASHBOARD_SKILL_* values and the
# child PERL5LIB) with EnvLoader's runtime layers loaded over it in
# their established order (home first, then skill root layers, then
# skill CLI layers, then deeper runtime layers, so a later layer
# wins for the same name). The load runs against a localised copy
# of the server environment, with the EnvAudit inventory and @INC
# localised alongside it (the same isolation EnvLoader's own
# into-hash loads use), so the server process's own environment is
# never mutated; the result is only the keys the base and the
# layers add or change, which is exactly the overlay spawn's env
# option applies to the child. No environment value is placed in
# the subscription identity or the status stream.
# Input: configuration, the dispatcher, the skill name, and the
# dispatcher's command spec for the command.
# Output: overlay hash reference, or undef when the environment
# could not be loaded (the caller then does not spawn at all; the
# underlying error is deliberately not propagated, because it can
# carry values from the failing environment file).
sub _command_env_overlay {
    my ( $cfg, $dispatcher, $skill, $spec ) = @_;
    my @env_layers = @{ $spec->{env_skill_layers} || $spec->{skill_layers} || [] };
    my $overlay = eval {
        my %base = $dispatcher->skill_env(
            skill_name   => $skill,
            skill_path   => $spec->{skill_path},
            skill_layers => \@env_layers,
            command      => $spec->{command_name},
        );
        my %before = %ENV;
        my %merged;
        {
            local %ENV = ( %ENV, %base );
            local $ENV{DEVELOPER_DASHBOARD_ENV_AUDIT};
            local %Developer::Dashboard::EnvAudit::AUDIT;
            local @INC = @INC;
            Developer::Dashboard::EnvLoader->load_skill_runtime_layers(
                paths        => $cfg->{paths},
                skill_layers => \@env_layers,
            );
            %merged = %ENV;
        }
        my %out;
        for my $key ( sort keys %merged ) {
            # The audit switch is server-side bookkeeping, not a
            # skill environment value, and the localised copy above
            # leaves it undefined in the merged hash; spawn env
            # values must be defined scalars, so an undefined merged
            # value never enters the overlay.
            next if $key eq 'DEVELOPER_DASHBOARD_ENV_AUDIT';
            next if !defined $merged{$key};
            next
              if exists $before{$key}
              && defined $before{$key}
              && $before{$key} eq $merged{$key};
            $out{$key} = $merged{$key};
        }
        \%out;
    };
    return $overlay;
}

# _new_command_producer($cfg, $parsed, $dispatcher)
# Resolves the dotted command through the skill dispatcher and
# starts it once through spawn(), its merged output redirected to a
# fresh file the producer tails. The command is spawned with the
# merged skill environment overlay the normal dispatcher would
# give it (see _command_env_overlay), scoped to the child through
# spawn's env option; when that environment cannot be loaded the
# command is not spawned at all and the subscription is refused
# with a terminal line naming the failure in general words.
# Input: configuration, the parsed subscription, and the dispatcher.
# Output: (producer record, undef) or (undef, refusal string).
sub _new_command_producer {
    my ( $cfg, $parsed, $dispatcher ) = @_;
    my ( $skill, $command ) = split /\./, $parsed->{command}, 2;
    my $spec = $command ? $dispatcher->command_spec( $skill, $command ) : undef;
    my $path = $spec ? $spec->{cmd_path} : undef;
    return ( undef, "Subscription refused: unknown command '$parsed->{command}'" )
      if !$path;
    my $env_overlay = _command_env_overlay( $cfg, $dispatcher, $skill, $spec );
    return ( undef, "Subscription refused: the skill environment could not be loaded for command '$parsed->{command}'" )
      if !$env_overlay;
    my @args = defined $parsed->{args} ? grep { $_ ne '' } split /\s+/, $parsed->{args} : ();
    my $tmp  = File::Temp->new( UNLINK => 0, SUFFIX => '.wslog' );
    my $file = $tmp->filename;
    close $tmp;
    # The spawned pid must BE the command's pid - the pid the stream
    # names and the idle rule terminates - so the command runs inside
    # one wrapper process, never behind a second exec'd parent. The
    # wrapper merges the command's stderr into its stdout, so the
    # stream carries both. A perl command (the skill CLI shape: a
    # perl shebang) is run in-process with autoflush on, because a
    # perl child writing to a file or pipe block-buffers its output
    # and nothing would stream until it exited; running it in the
    # wrapper with $| set makes its lines land as it prints them,
    # and its $$ is the wrapper's pid. Any other command is exec'd,
    # keeping the same pid.
    my $wrapper = _is_perl_script($path)
      ? 'open(STDERR, q{>&}, STDOUT) or exit 127; $| = 1;'
      . ' my $script = shift @ARGV; $0 = $script; my $ok = do $script;'
      . ' if ($@) { print STDERR $@; exit 255; }'
      . ' if (!defined $ok && $!) { print STDERR $!; exit 255; }'
      . ' exit 0;'
      : 'open(STDERR, q{>&}, STDOUT) or exit 127; exec { $ARGV[0] } @ARGV';
    # The send verb's input channel (item 85): on POSIX the
    # command's stdin is a per-producer FIFO. The serving side
    # opens a keeper handle on it read-write BEFORE the spawn -
    # the child's own read open then never waits for a writer,
    # and the command never sees an end of input when the last
    # real writer closes between sends. The write end is opened
    # per drain, nonblocking, in _drain_input. Any failure in
    # the FIFO setup falls back to the null device, the pre-item
    # shape, and sends then drain nowhere. On Windows the
    # channel is the native spawn's stdin pipe (issue 272 part
    # 1): the spawn creates the pipe, the serving side holds
    # its write end against the child's pid, and _drain_input
    # writes through it under the same contract.
    my ( $fifo, $keeper );
    if ( !$cfg->{windows} ) {
        my $candidate = "$file.fifo";
        if ( POSIX::mkfifo( $candidate, 0600 )
            && sysopen( $keeper, $candidate, O_RDWR ) )
        {
            $fifo = $candidate;
        }
        else {
            unlink $candidate;
            $keeper = undef;
        }
    }
    my %spawn_options = (
        stdout        => $file,
        stderr        => File::Spec->devnull(),
        process_group => 1,
        env           => $env_overlay,
    );
    if ( $cfg->{windows} ) {
        $spawn_options{stdin_pipe} = 1;
    }
    else {
        $spawn_options{stdin} = defined $fifo ? $fifo : File::Spec->devnull();
    }
    my $pid = eval {
        spawn( [ $^X, '-e', $wrapper, $path, @args ], \%spawn_options );
    };
    if ( !$pid ) {
        close $keeper if $keeper;
        unlink $fifo  if $fifo;
        return ( undef, "Subscription refused: command '$parsed->{command}' could not be started" );
    }
    return (
        {
            kind          => 'cmd',
            name          => $parsed->{name},
            command       => $parsed->{command},
            args          => $parsed->{args},
            identity      => $parsed->{identity},
            pid           => $pid,
            file          => $file,
            offset        => 0,
            partial       => '',
            subscribers   => {},
            last_empty_at => undef,
            terminating_at => undef,
            killed        => 0,
            exit_seen_at  => undef,
            output_moved_at => undef,
            escape_warned => 0,
            read_failed   => 0,
            content_observed => 0,
            in_fifo       => $fifo,
            in_keeper     => $keeper,
            in_pipe_pid   => $cfg->{windows} ? $pid : undef,
            in_fh         => undef,
            in_queue      => '',
        },
        undef
    );
}

# _is_perl_script($path)
# Whether a resolved command file is a perl script, read from its
# shebang line.
# Input: file path.
# Output: true when the shebang names perl.
sub _is_perl_script {
    my ($path) = @_;
    open my $fh, '<:raw', $path or return 0;
    my $line = <$fh>;
    close $fh;
    return ( defined $line && $line =~ /^#!.*\bperl\b/ ) ? 1 : 0;
}

# _recent_block($producer)
# The recent-lines block for a collector producer: the stdout lines
# of the collector log's most recent entries (the runs already
# completed when the subscription arrives), with the combined
# file's current content appended when it is a newer run the log
# has not recorded yet, capped at the last RECENT_LINES lines. The
# combined content is remembered as the last delivered content, so
# the follow poll only delivers a run whose output actually
# differs. The log carries the recent block because the combined
# file holds only the single latest run, and that run can be
# replaced between a subscriber arriving and the block being read;
# the log's last entries are settled history.
# Input: producer record.
# Output: array reference of lines (no trailing newlines).
sub _recent_block {
    my ($producer) = @_;
    my @lines = _log_recent_lines($producer);
    my ( $content, $signature ) = _read_collector_content($producer);
    if ( defined $content ) {
        $producer->{last_content} = $content;
        $producer->{last_stat}    = $signature;
        my @current = _content_lines($content);
        if (@current) {
            my $already = @lines >= @current
              && join( "\n", @lines[ -@current .. -1 ] ) eq join( "\n", @current );
            push @lines, @current if !$already;
        }
    }
    splice( @lines, 0, @lines - RECENT_LINES ) if @lines > RECENT_LINES;
    return \@lines;
}

# _log_recent_lines($producer)
# Extracts the stdout lines of the collector log's most recent
# entries: the log is append-only, one formatted entry per run
# (Collector's append_log_entry), so its tail is the collector's
# settled output history. Entries are walked from the newest
# backwards until RECENT_LINES lines are gathered.
# Input: producer record.
# Output: list of lines (no trailing newlines), oldest first.
sub _log_recent_lines {
    my ($producer) = @_;
    my $file = $producer->{log_file};
    return if !defined $file || !-f $file;
    open my $fh, '<:raw', $file or return;
    my $size = -s $fh;
    my $start = $size > 262_144 ? $size - 262_144 : 0;
    seek $fh, $start, 0;
    local $/;
    my $bytes = <$fh>;
    close $fh;
    return if !defined $bytes || $bytes eq '';
    my @raw = split /\n/, $bytes, -1;
    shift @raw if $start > 0 && @raw;    # the first may be a partial line
    my @entries;
    my $current;
    for my $line (@raw) {
        if ( $line =~ /^=== collector / ) {
            $current = [];
            push @entries, $current;
            next;
        }
        next if !$current;
        push @{$current}, $line;
    }
    my @blocks;
    for my $entry ( reverse @entries ) {
        my @stdout;
        my $in_stdout = 0;
        for my $line ( @{$entry} ) {
            if ( $line eq '[stdout]' ) { $in_stdout = 1; next; }
            if ( $line eq '[stderr]' || $line eq '[error]' ) { $in_stdout = 0; next; }
            push @stdout, $line if $in_stdout;
        }
        pop @stdout while @stdout && $stdout[-1] eq '';
        for (@stdout) { s/\r\z// }
        unshift @blocks, \@stdout if @stdout;
        my $total = 0;
        $total += @{$_} for @blocks;
        last if $total >= RECENT_LINES;
    }
    my @lines = map { @{$_} } @blocks;
    splice( @lines, 0, @lines - RECENT_LINES ) if @lines > RECENT_LINES;
    return @lines;
}

# _read_collector_content($producer)
# Reads a collector producer's combined file whole (it holds one
# run's output, atomically replaced per run) with its stat signature.
# Input: producer record.
# Output: (content, "dev:inode:size:mtime" signature), or an empty
#         list when the file is absent or unreadable.
sub _read_collector_content {
    my ($producer) = @_;
    my $file = $producer->{file};
    return if !-f $file;
    my @stat = stat $file;
    return if !@stat;
    open my $fh, '<:raw', $file or return;
    local $/;
    my $content = <$fh>;
    close $fh;
    return if !defined $content;
    return ( $content, join( ':', @stat[ 0, 1, 7, 9 ] ) );
}

# _content_lines($content)
# Splits file content into lines without their terminators; a
# trailing partial segment (no newline yet) is held back by the
# append poll, but a replaced run's output is complete by
# construction, so only the empty segment after a final newline is
# dropped here.
# Input: content string.
# Output: list of lines.
sub _content_lines {
    my ($content) = @_;
    return if !defined $content || $content eq '';
    my @lines = split /\n/, $content, -1;
    pop @lines if @lines && $lines[-1] eq '';
    for (@lines) { s/\r\z// }
    return @lines;
}

# _poll_collector($producer)
# The collector follow poll: the combined file is atomically
# replaced on every run, so a run is new when the file's stat
# signature moved and its content differs from the last delivered
# content. A new run's lines are the whole new content's lines.
# Input: producer record.
# Output: list of lines (no trailing newlines).
sub _poll_collector {
    my ($producer) = @_;
    my $file = $producer->{file};
    return if !-f $file;
    my @stat = stat $file;
    return if !@stat;
    my $signature = join( ':', @stat[ 0, 1, 7, 9 ] );
    return if defined $producer->{last_stat} && $signature eq $producer->{last_stat};
    my ( $content, $fresh_signature ) = _read_collector_content($producer);
    return if !defined $content;
    $producer->{last_stat} = $fresh_signature;
    return if defined $producer->{last_content} && $content eq $producer->{last_content};
    $producer->{last_content} = $content;
    return _content_lines($content);
}

# _poll_tail($producer)
# Reads every complete line appended to the producer's file since
# the last poll. A file that shrank (rotated or recreated) restarts
# from its beginning. The trailing segment without a newline stays
# in the producer's partial field until a later segment completes
# it; the completion path delivers a held partial as the final
# line (see _tick_command). A file that can no longer be read is
# not silent: once content has been observed from it, the loss is
# noted on the record (see _note_output_read_failure).
# Input: producer record.
# Output: list of lines (no trailing newlines).
sub _poll_tail {
    my ($producer) = @_;
    my $file = $producer->{file};
    if ( !-f $file ) {
        _note_output_read_failure($producer);
        return;
    }
    my $size = -s $file;
    if ( $size < $producer->{offset} ) {
        $producer->{offset}  = 0;
        $producer->{partial} = '';
    }
    return if $size == $producer->{offset};
    open my $fh, '<:raw', $file or do {
        _note_output_read_failure($producer);
        return;
    };
    seek $fh, $producer->{offset}, 0;
    local $/;
    my $bytes = <$fh>;
    close $fh;
    return if !defined $bytes || $bytes eq '';
    $producer->{offset} += length $bytes;
    $producer->{content_observed} = 1;
    my $data = $producer->{partial} . $bytes;
    my @lines = split /\n/, $data, -1;
    $producer->{partial} = pop @lines;
    for (@lines) { s/\r\z// }
    return @lines;
}

# _note_output_read_failure($producer)
# The producer's output file can no longer be read. That is a
# failure only once content has been observed from it: the witness
# is the record's content_observed flag, set when the poll offset
# first advances and never cleared - a shrink reset zeroes the
# offset, but it must not erase the fact that reading had begun,
# or a file that vanishes after a shrink would pass as one that
# never held anything. A file gone before any content existed -
# including the start window before the first write lands - is
# not known to have lost anything and stays silent. The first
# detection warns once, naming the producer by its subscription
# form, and the record carries the fact so the completion closes
# the stream with the loss named instead of the clean end (see
# _tick_command). The record still completes; nothing wedges.
# Input: producer record.
# Output: nothing.
sub _note_output_read_failure {
    my ($producer) = @_;
    return if $producer->{read_failed};
    return if !$producer->{content_observed};
    $producer->{read_failed} = 1;
    warn "websocket producer " . _subscription_form($producer)
      . ": its output can no longer be read\n";
    return;
}

# _broadcast($state, $producer, $payload)
# Sends one payload to every subscriber of a producer, flushing
# each, inside the item 87 envelope naming the producer's
# subscription form. The payload keeps its nature (a text line
# stays a string, a JSON snapshot stays a value). The output stamp
# is taken from the payload's own text form BEFORE the wrap, so
# the status rows keep carrying the raw line. A subscriber whose
# out-buffer has overflowed is dropped.
# Input: serving state, producer record, payload value.
# Output: nothing.
sub _broadcast {
    my ( $state, $producer, $payload, $own_output ) = @_;
    _stamp_output( $producer, ref $payload ? json_encode($payload) : $payload )
      if $own_output;
    my $wire = _envelope( _envelope_form($producer), $payload );
    for my $client ( values %{ $producer->{subscribers} } ) {
        _queue_text( $client, $wire );
        _flush_client( $state, $client );
    }
    return;
}

# _stamp_output($producer, $line)
# Records the producer's own most recent output line for the
# status rows (item 84): the line truncated to 200 characters,
# with the time it was produced. Server-generated end and control
# frames never call this - they are not the producer's output
# (Ryan's ruling on the item 84 preparation).
# Input: producer record and the output line.
# Output: nothing.
sub _stamp_output {
    my ( $producer, $line ) = @_;
    return if !defined $line;
    $producer->{last_output}    = length($line) > 200 ? substr( $line, 0, 200 ) : $line;
    $producer->{last_output_at} = time();
    return;
}

# _tick_producers($cfg, $state, $collectors)
# One producer pass: collector producers deliver new log lines and
# follow their collector's run state (a stop ends the stream with a
# named end frame, a start reattaches the tail on the same
# subscription); command producers deliver new output lines and end
# when their command exits.
# Input: configuration, serving state, and the Collector store.
# Output: nothing.
sub _tick_producers {
    my ( $cfg, $state, $collectors ) = @_;
    for my $identity ( sort keys %{ $state->{producers} } ) {
        my $producer = $state->{producers}{$identity} or next;
        if ( $producer->{kind} eq 'collector' ) {
            _tick_collector( $cfg, $state, $producer );
        }
        elsif ( $producer->{kind} eq 'collectors' ) {
            _tick_collectors( $cfg, $state, $producer );
        }
        else {
            _tick_command( $cfg, $state, $producer );
        }
    }
    return;
}

# _tick_collectors($cfg, $state, $producer)
# One all-collectors producer pass, once a second: the payload is
# rebuilt through the endpoint's builder and diffed against the
# rows last published. A collector whose row moved is pushed as
# the row itself, at the moment the lifecycle writes that moved
# it are seen; a collector whose row did not move is never
# pushed. When the collector set itself changes, a fresh full
# snapshot goes out instead, so a listener's picture is never
# left holding a row the payload no longer carries.
# Input: configuration, serving state, producer record.
# Output: nothing.
sub _tick_collectors {
    my ( $cfg, $state, $producer ) = @_;
    my $now = time();
    return if $now == $producer->{last_check};
    $producer->{last_check} = $now;
    my $payload = _status_payload($state) or return;
    my $rows = _payload_rows($payload);
    my @names_now  = sort keys %{$rows};
    my @names_last = sort keys %{ $producer->{last_rows} };
    if ( "@names_now" ne "@names_last" ) {
        $producer->{last_rows} = $rows;
        _broadcast( $state, $producer, $payload, 1 );
        return;
    }
    for my $name (@names_now) {
        next if $rows->{$name} eq $producer->{last_rows}{$name};
        $producer->{last_rows}{$name} = $rows->{$name};
        _broadcast( $state, $producer, $payload->{hash}{$name}, 1 );
    }
    return;
}

# _tick_collector($cfg, $state, $producer)
# One collector producer pass: run-state following, then new lines.
# Input: configuration, serving state, producer record.
# Output: nothing.
sub _tick_collector {
    my ( $cfg, $state, $producer ) = @_;
    my $now = time();
    if ( $now != $producer->{state_checked_at} ) {
        $producer->{state_checked_at} = $now;
        my $running = _collector_running( $cfg->{paths}, $producer->{name} );
        if ( defined $producer->{running} && $running != $producer->{running} ) {
            if ( !$running && !$producer->{ended} ) {
                $producer->{ended} = 1;
                _broadcast( $state, $producer,
                    "Collector '$producer->{name}' stopped - stream ended" );
            }
            elsif ( $running && $producer->{ended} ) {
                $producer->{ended} = 0;
                # Reattach: forget the delivered content so the next
                # poll delivers the restarted collector's current
                # output once, then follows its runs again.
                $producer->{last_content} = undef;
                $producer->{last_stat}    = undef;
            }
        }
        $producer->{running} = $running;
    }
    return if $producer->{ended};
    my @lines = _poll_collector($producer);
    _broadcast( $state, $producer, $_, 1 ) for @lines;
    return;
}

# _collect_ended_producer($producer)
# Collects an ended command producer's child without ever
# blocking the serving slice, and clears the recorded pid
# when it collects. No call reachable from here may wait:
# the blocking wait can stall the slice for seconds wherever
# exit-confirmation and waitability diverge - the Windows
# shape issue 291 pins - and while the slice stalls it
# cannot fan out the surviving subscriptions' ticks. The
# collection is therefore built only from calls that cannot
# wait. On Windows: the native exited check (a zero-timeout
# wait on a fresh handle) confirms the exit, and the child
# is closed out by releasing the spawn registry's kept
# handle - dropping it lets the terminated child's process
# object go away, which is the whole of a Windows
# collection once the exit status is not needed. reap_child
# is deliberately not used here: its collection step is the
# native wait itself, so it can block in the slice wherever
# the native exited check and the native wait diverge,
# which is the failure this helper exists to remove. On
# POSIX: a WNOHANG waitpid collects a zombie, and an exited
# child there is always waitable, so the diverged case does
# not arise from the platform itself. The exit status is
# not read on either arm: neither caller used the wait's
# return.
# Output: 1 when the child was collected by this call, -1
# when there is nothing left to collect - the collection
# already landed elsewhere, the issue 266 wedge, where the
# recorded pid stands reaped and process_exited still reads
# true through its no-longer-ours fallback - and 0 when the
# collection is still pending, the exit confirmed but the
# child not yet in a state the non-blocking calls can close
# out. The distinction is the callers': the tick completes
# its finalise on any answer, while the idle reaper frees
# its record on a landed or a moot collection and stands
# only on a pending one.
sub _collect_ended_producer {
    my ($producer) = @_;
    my $pid = $producer->{pid} or return 0;
    if ( is_windows() ) {
        # A pid the registry no longer holds has nothing left
        # to collect: its entry is released only by a
        # collection or a release, so the collection already
        # landed elsewhere.
        return -1 if !Developer::Dashboard::GoRoutine::is_spawn_child($pid);
        return 0 if !Developer::Dashboard::GoRoutine::process_exited($pid);
        Developer::Dashboard::GoRoutine::release_child($pid);
        $producer->{pid} = undef;
        return 1;
    }
    # The waitpid reads the child's status into $?, which is
    # the caller's own exit-status word: localise it so the
    # collection never decides the serving process's $?.
    local $?;
    my $waited = waitpid( $pid, POSIX::WNOHANG() );
    if ( $waited == $pid ) {
        $producer->{pid} = undef;
        return 1;
    }
    return -1 if $waited == -1 && $!{ECHILD};
    return 0;
}

# _tick_command($cfg, $state, $producer)
# One command producer pass: new output lines, then the exit check.
# A command's exit is confirmed over its output, not just its
# process (issue 266): when the recorded pid has exited, the
# producer stands in a confirming state while its final output
# drains. Output that still arrives after that point means work
# has escaped supervision - it re-parented out of the recorded
# pid and its process group - so no stream-ended frame is sent,
# the surviving output keeps streaming to any attached receiver,
# a warning naming the producer and the shutdown failure goes to
# the serving loop's stderr once, and the record is freed as
# completed only when the output has been quiet for the idle
# window. A producer whose output stays quiet completes after a
# short confirmation window: drained once more, its subscribers
# told the stream ended and detached, and the identity freed.
# Input: configuration, serving state, producer record.
# Output: nothing.
my $EXIT_CONFIRM_SECONDS = 2;
sub _tick_command {
    my ( $cfg, $state, $producer ) = @_;
    if ( $producer->{internal_status} ) {
        _tick_status( $cfg, $state, $producer );
        return;
    }
    my $offset_before = $producer->{offset};
    my @lines = _poll_tail($producer);
    _broadcast( $state, $producer, $_, 1 ) for @lines;
    $producer->{output_moved_at} = Time::HiRes::time()
      if $producer->{offset} != $offset_before;
    _drain_input($producer) if length $producer->{in_queue};
    return if !$producer->{pid} && !$producer->{escape_warned};
    return if $producer->{terminating_at} && !$producer->{escape_warned};
    return if $producer->{pid} && !process_exited( $producer->{pid} );
    my $now = Time::HiRes::time();
    if ( !defined $producer->{exit_seen_at} ) {
        # First sight of the exit: drain what is already written
        # and stand in the confirming state. The growth baseline
        # is taken after this drain, so the command's own final
        # output never reads as surviving work.
        $producer->{exit_seen_at} = $now;
        my @rest = _poll_tail($producer);
        _broadcast( $state, $producer, $_, 1 ) for @rest;
        $producer->{output_moved_at} = $now;
        return;
    }
    if ( !$producer->{escape_warned}
        && defined $producer->{output_moved_at}
        && $producer->{output_moved_at} > $producer->{exit_seen_at} )
    {
        $producer->{escape_warned} = 1;
        warn "websocket producer $producer->{identity}: the recorded process has exited but output is still arriving, so the command's work has escaped supervision and its shutdown cannot be confirmed";
    }
    my $complete = $producer->{escape_warned}
      ? $now - ( $producer->{output_moved_at} // $now ) >= $cfg->{idle_seconds}
      : $now - $producer->{exit_seen_at} >= $EXIT_CONFIRM_SECONDS;
    return if !$complete;
    my @rest = _poll_tail($producer);
    _broadcast( $state, $producer, $_, 1 ) for @rest;
    # A held partial segment is the producer's final line: the
    # command has ended, so no later segment can complete it,
    # and discarding it would lose the tail of the output.
    if ( length( $producer->{partial} // '' ) ) {
        my $tail = $producer->{partial};
        $tail =~ s/\r\z//;
        _broadcast( $state, $producer, $tail, 1 );
        $producer->{partial} = '';
    }
    _broadcast( $state, $producer,
        $producer->{read_failed}
          ? "Command '$producer->{command}' finished - output could not be read, stream ended"
          : "Command '$producer->{command}' finished - stream ended" );
    # The collection is attempted without blocking (issue
    # 291): whether it lands now or is left outstanding, the
    # finalise completes - the record goes either way, so an
    # ending subscription can never stall the slice behind a
    # wait the platform is not ready to answer.
    _collect_ended_producer($producer);
    $producer->{pid} = undef;
    _detach_all( $state, $producer );
    _close_producer_files($producer);
    delete $state->{producers}{ $producer->{identity} };
    $state->{dirty} = 1;
    return;
}

# _collector_running($paths, $name)
# Whether a collector's loop is currently running, read from the
# loop's own records: its loop.json state file inside the collector
# directory, or its pidfile in the collectors root, with the named
# pid alive.
# Input: PathRegistry and collector name.
# Output: true when the loop is running.
sub _collector_running {
    my ( $paths, $name ) = @_;
    my $state_file = File::Spec->catfile( $paths->collector_dir($name), 'loop.json' );
    if ( -f $state_file ) {
        if ( open my $fh, '<:raw', $state_file ) {
            local $/;
            my $text = <$fh>;
            close $fh;
            if ( defined $text && $text =~ /"pid"\s*:\s*(\d+)/ ) {
                return kill( 0, $1 ) ? 1 : 0;
            }
        }
        return 0;
    }
    my $pid_file = File::Spec->catfile( $paths->collectors_root, "$name.pid" );
    if ( -f $pid_file ) {
        if ( open my $fh, '<', $pid_file ) {
            my $pid = <$fh>;
            close $fh;
            if ( defined $pid && $pid =~ /(\d+)/ ) {
                return kill( 0, $1 ) ? 1 : 0;
            }
        }
        return 0;
    }
    return 0;
}

# _reap_handshakes($cfg, $state)
# The handshake bound: a connection that has not completed its
# handshake within handshake_seconds of being accepted is closed,
# so a client that connects and stalls (or sends nothing) cannot
# hold a slot for the life of the routine. Completed handshakes
# leave the phase and are never reaped here.
# Input: configuration and serving state.
# Output: nothing.
sub _reap_handshakes {
    my ( $cfg, $state ) = @_;
    my $bound = $cfg->{handshake_seconds};
    return if !defined $bound;
    my $now = time();
    # Collect first, drop after: _drop_client deletes from the
    # clients hash, and deleting while iterating its values can
    # silently skip entries, which would let a stalled connection
    # escape this reap pass.
    my @stalled;
    for my $client ( values %{ $state->{clients} } ) {
        next if $client->{phase} ne 'handshake';
        next if $now - $client->{accepted_at} < $bound;
        push @stalled, $client;
    }
    _drop_client( $cfg, $state, $_ ) for @stalled;
    return;
}

# _reap_idle($cfg, $state)
# The idle rule: an identity with no listener for longer than the
# idle window is terminated and freed. A collector producer simply
# stops (the collector itself is never touched); a command producer
# has its running command terminated (TERM first, KILL after a
# second's grace) and is freed once the process is gone.
# Input: configuration and serving state.
# Output: nothing.
sub _reap_idle {
    my ( $cfg, $state ) = @_;
    my $now = time();
    for my $identity ( sort keys %{ $state->{producers} } ) {
        my $producer = $state->{producers}{$identity} or next;
        if ( $producer->{kind} eq 'cmd' && $producer->{terminating_at} ) {
            # An escaped producer (issue 266) is freed by its tick
            # under the quiet-output rule, never by this branch:
            # its recorded pid is already gone, and the record
            # stands until the surviving output stops.
            next if $producer->{escape_warned};
            if ( $producer->{pid} && process_exited( $producer->{pid} ) ) {
                # The same non-blocking collection as the tick's
                # finalise (issue 291): the record is freed once
                # the collection lands - or once it is moot, the
                # pid already reaped elsewhere (issue 266) - and
                # stands for the next sweep only while a
                # collection is genuinely pending.
                if ( _collect_ended_producer($producer) != 0 ) {
                    _close_producer_files($producer);
                    delete $state->{producers}{$identity};
                    $state->{dirty} = 1;
                }
            }
            elsif ( $producer->{pid} && !$producer->{killed}
                && $now - $producer->{terminating_at} >= 1 )
            {
                _signal_producer( $producer, 'KILL' );
                $producer->{killed} = 1;
            }
            next;
        }
        next if keys %{ $producer->{subscribers} };
        next if !defined $producer->{last_empty_at};
        next if $now - $producer->{last_empty_at} < $cfg->{idle_seconds};
        if ( $producer->{kind} eq 'collector' ) {
            _close_producer_files($producer);
            delete $state->{producers}{$identity};
            $state->{dirty} = 1;
        }
        elsif ( $producer->{kind} eq 'collectors' ) {
            delete $state->{producers}{$identity};
            $state->{dirty} = 1;
        }
        else {
            _terminate_command($producer);
            $producer->{terminating_at} = $now;
            if ( !$producer->{pid} && !$producer->{escape_warned} ) {
                _close_producer_files($producer);
                delete $state->{producers}{$identity};
                $state->{dirty} = 1;
            }
        }
    }
    return;
}

# _signal_producer($producer, $signal)
# Signals a command producer's whole process family (Michael's
# process-tree ruling, item 84): command producers spawn as
# process-group leaders, so the signal goes to the group - the
# negative pid - and children the command spawned end with it
# instead of surviving orphaned. A group that no longer answers
# falls back to signalling the process itself. Both termination
# paths (the idle rule and the shutdown teardown) and the KILL
# escalation go through here, so the family is the unit at every
# step.
# Input: producer record and signal name.
# Output: nothing.
sub _signal_producer {
    my ( $producer, $signal ) = @_;
    my $pid = $producer->{pid} or return;
    my $sent = kill $signal, -$pid;
    terminate_process( $pid, $signal ) if !$sent;
    return;
}

# _terminate_command($producer)
# Sends TERM to a command producer's whole family, if it is
# still there.
# Input: producer record.
# Output: nothing.
sub _terminate_command {
    my ($producer) = @_;
    return if !$producer->{pid};
    if ( process_exited( $producer->{pid} ) ) {
        # Collecting the pid never frees the record: the record's
        # owner decides when it goes (the tick, under the
        # quiet-output rule for an escaped producer). The
        # collection itself is the non-blocking one (issue 291),
        # and it is not a lesser collection for that: on the
        # shutdown path this call is the last chance to collect
        # the pid, and the non-blocking collection lands wherever
        # the platform lets it land without waiting - a zombie is
        # collected by the WNOHANG wait, and a terminated Windows
        # child is closed out by releasing its kept handle - so
        # no exited pid is left standing for want of a wait this
        # path may not perform.
        _collect_ended_producer($producer);
        $producer->{pid} = undef;
        return;
    }
    _signal_producer( $producer, 'TERM' );
    return;
}

# _detach_all($state, $producer)
# Detaches every subscriber of a producer (used when a command
# producer ends under its subscribers): their subscriptions to this
# identity are forgotten; their connections stay open.
# Input: serving state and producer record.
# Output: nothing.
sub _detach_all {
    my ( $state, $producer ) = @_;
    for my $client ( values %{ $producer->{subscribers} } ) {
        delete $client->{subs}{ $producer->{identity} };
        # The send verb's tombstone (item 85): the identity is
        # remembered as ended on this connection, so a later send
        # to it draws the ended refusal rather than not-held. It
        # lives and dies with the client record, so a reconnect
        # collapses the two refusals again, as documented.
        $client->{ended_subs}{ $producer->{identity} } = 1;
    }
    $producer->{subscribers} = {};
    return;
}

# _close_producer_files($producer)
# Removes a command producer's output file and its input channel
# (the write and keeper handles and the FIFO itself, item 85).
# Collector producers own no files (the log is the collector's).
# Input: producer record.
# Output: nothing.
sub _close_producer_files {
    my ($producer) = @_;
    if ( $producer->{kind} eq 'cmd' && $producer->{file} ) {
        unlink $producer->{file};
        $producer->{file} = undef;
    }
    if ( $producer->{in_fh} ) {
        close $producer->{in_fh};
        $producer->{in_fh} = undef;
    }
    if ( $producer->{in_keeper} ) {
        close $producer->{in_keeper};
        $producer->{in_keeper} = undef;
    }
    if ( $producer->{in_fifo} ) {
        unlink $producer->{in_fifo};
        $producer->{in_fifo} = undef;
    }
    if ( $producer->{in_pipe_pid} ) {
        close_stdin( $producer->{in_pipe_pid} );
        $producer->{in_pipe_pid} = undef;
    }
    $producer->{in_queue} = '';
    return;
}

# _publish_registry($cfg, $state)
# Publishes the current producer identity set to the caller's
# interpreter over the registry channel (a buffered try-send: the
# caller's next producer_count drains to the newest snapshot).
# Input: configuration and serving state.
# Output: nothing.
sub _publish_registry {
    my ( $cfg, $state ) = @_;
    my $snapshot = { map { $_ => 1 } keys %{ $state->{producers} } };
    choose( { send => [ $cfg->{chan_registry}, $snapshot ] }, { default => 1 } );
    return;
}

1;

__END__

=head1 NAME

Developer::Dashboard::WebSocket - the dashboard's WebSocket server (item 80)

=head1 PURPOSE

A WebSocket server for the dashboard, built from the ground up in
this module: core sockets for transport, the RFC 6455 handshake and
framing implemented here, and the GoRoutine family for all
concurrency. It serves three subscription kinds on its own listener:
collector log streams (ws:collector:<name>), which tail a registered
collector's log with follow; command streams
(ws:cmd:<name>:<dotted.command>?<args> and its short form
ws:cmd@<dotted.command>?<args>), which run a dotted CLI command once
per identity and stream its output to every subscriber of that
identity; and the all-collectors status stream (ws:collectors),
which carries every collector's status row, snapshot first and then
a push as each row moves.

=head1 WHY IT EXISTS

The dashboard page needs live collector logs and live command output
without polling, and the item 80 specification fixes how that server
may be built: no CPAN WebSocket module, no Starman or Plack for this
server, no direct process or thread machinery - the GoRoutine family
is the concurrency model, exactly as it is everywhere else in the
product. Building the protocol in-module keeps those promises in one
auditable place (the t/1043 source pin reads this file for them).

=head1 WHEN TO USE

The web control layer (RuntimeManager) starts and stops this server
with the web service, so its lifecycle follows the web's start, stop
and restart: a restart is a stop and a start, and the listener is
released and rebound with the web's. Direct use is for tests and
tools that need a server bound to a fixture home's web settings.

=head1 HOW TO USE

  my $server = Developer::Dashboard::WebSocket->new(
      paths             => $paths,
      idle_seconds      => 30,    # optional; 30 is the production default
      handshake_seconds => 30,    # optional; 30 is the production default
      setup_seconds     => 5,     # optional; 5 is the production default
  );
  $server->start;            # binds web_settings' websocket_port
  my $port  = $server->port;
  my $total = $server->producer_count;
  my $one   = $server->producer_count('ws:collector:demo');
  $server->stop;             # releases the listener

Construction requires the paths registry and dies without it;
idle_seconds, handshake_seconds and setup_seconds are optional
and must each be a non-negative number. start binds the listener
before anything is served, and a bind failure dies there,
synchronously, rather than leaving a half-started server behind.
start also waits for the serving routine's first setup outcome:
when the setup the loop serves with cannot be built - or does
not complete within setup_seconds - start dies carrying that
failure with the listener closed, so a started server is always
a serving one.

The handshake is the RFC 6455 opening handshake: the accept value
is the base64 SHA-1 of the client's key with the protocol GUID.
Client frames are unmasked as they are read, fragmented messages
are reassembled across continuation frames, a ping is answered
with a pong, and a close frame ends the connection. The frame
reading is strict: a client frame with any RSV bit set, or without
the mask bit, is a protocol error and closes the connection.

Because a WebSocket is not same-origin-bound, the handshake also
performs the web layer's own trust checks on every bind: the Host
must be a trusted local alias through Auth's semantics, and a
cross-site Origin (or Referer, its legacy fallback) is refused -
both as a named 403 refusal. Requests carrying neither header are
non-browser clients and pass the source check, mirroring the web
layer.

The listener bounds what an unauthenticated caller can make it
hold: the handshake head is capped at 16 KB, a reassembled
fragmented message is capped in total at the 4 MB single-frame
payload cap, at most 64 clients are held open at once, and a
connection that has not completed its handshake within 30
seconds of being accepted is dropped - in each case the excess
is dropped on the usual drop path, and a client inside every
bound is unaffected.

The websocket port is a web setting: Config's web_settings reports
websocket_port (7531 when unset), read through the same accessors as
the other web settings. The bind follows the web host setting:
127.0.0.1 by default. The helper login (the web's own session,
presented as the dashboard_session cookie) is required before a
command subscription from a non-loopback peer is accepted, on every
bind, and before any subscription from a non-loopback peer under a
0.0.0.0 bind; a subscription of any kind from a loopback peer is
accepted with no session on either bind (the exemption follows the
peer, decided once at accept time through Auth's IP loopback
semantics), and a non-command subscription on a loopback bind runs
without it.

Subscriptions arrive as one text frame after the handshake.
Refusals are named, never silent: a malformed subscription, an
unknown collector, arguments on a collector subscription, an
unknown command and a security refusal each answer with a text
frame naming the cause, and so does a frame that is neither a
subscription nor one of the two verbs, with the connection
staying open. One producer runs per identity; a second
subscriber joins the live stream. An identity with no listener for
longer than the idle window is terminated and freed: for a
collector stream the tail stops and the collector itself is never
touched; for a command stream the running command is terminated
with its whole process family (commands spawn as process-group
leaders and termination signals the group, the KILL escalation
included);
for the status stream the producer is simply freed, as there is
nothing running to terminate.
A collector stop ends its stream with a named end frame, and a
collector start reattaches the tail for live subscriptions.

A connection leaves one identity with the unsubscribe verb, a
text frame of the form C<unsubscribe E<lt>identityE<gt>>. The
verb is accepted in silence and the stream stops; the
connection's receivers for the identity drop at once, and the
last listener leaving hands the producer to the idle rule as
usual. An identity the connection does not hold is refused by
name, and the connection stays open. Subscribing again on the
same connection re-primes the stream.

A connection sends input to a command it holds with the send
verb, a text frame of the form C<send E<lt>identityE<gt>
E<lt>payloadE<gt>>, resolved against the identities the
connection holds, longest match wins. The payload is written as
bytes to the running command's own stdin; only command
subscriptions take input. The refusals are named, with the
connection staying open: an identity not held; an identity that
takes no input (collector streams, the status streams and the
internal producers); a command that has already ended, kept
distinct from not held while the connection lives; and a full
input queue. Input is buffered per producer up to 64 KiB and a
payload larger than the bound is refused whole. Sending input
works the same on Windows as on the other platforms: the same
per-command queue, the same bound and the same refusals.

The all-collectors identity, ws:collectors, takes no arguments
and is a status stream, not a log: its one shared producer answers
every subscription with a full snapshot of every registered
collector's current status, in exactly the payload the
/system/status endpoint returns - the snapshot is built through
that endpoint's own payload builder, so the two can never drift -
and then pushes each collector's row at the moment the row moves,
as the collector lifecycle writes land. A collector whose row
does not move is never pushed, and a stop that moves no row
pushes nothing. The identity cannot collide with a collector
named all: ws:collector:all still means that collector's log.

A collector's combined file holds its latest run's output and is
atomically replaced on every run (Collector's write_result), so
the collector tail is a replacement watch: on subscription the
recent lines come from the collector log's most recent entries
(the settled history the combined file's single latest run cannot
guarantee), with the combined file's current content appended
when it is a newer run, and each later run whose output differs
is delivered line by line as it lands.

=head1 WHAT USES IT

RuntimeManager starts and stops the server with the web service.
The item 80 pins (t/1043 to t/1050, through Local::WebSocketProbe)
exercise it directly.

=head1 EXAMPLES

  ws:collector:ws.demo
      Recent lines of the ws.demo collector's log, then new lines
      as they are written.

  ws:cmd:demo:wsfixture.lines?alpha beta
      Runs wsfixture.lines with the arguments alpha and beta and
      streams its output; the identity is name + command + args.

  ws:cmd@wsfixture.lines?alpha beta
      The short form: the command serves as the name, so this is
      the same identity and stream as
      ws:cmd:wsfixture.lines:wsfixture.lines?alpha beta.

  ws:collectors
      A snapshot of every registered collector's status, in the
      /system/status payload shape, then a push each time a
      collector's status row changes.

  ws:cmd@d2.ws.status
      The built-in status command: a snapshot of the stream
      server itself - a summary plus one row per live identity
      (owner, service, activity, receivers, CPU and memory, the
      latest output, the producer's state and pid) - repeated
      every 2 seconds.

=head1 SAFETY

The listener binds the web host setting and defaults to loopback,
like the web itself. Command subscriptions run real commands with
the caller's privileges, so they are gated on the web's own
session check on every bind, with one exception: a connection
whose peer is loopback needs no session for any subscription -
the exemption follows the peer, not the bind. A
connection from anywhere else keeps the session requirement, and
sending input to a command inherits that gate, because a connection can
send only to a subscription it holds; collector
subscriptions and the all-collectors status subscription are
gated on that check for a non-loopback peer under a non-loopback
bind. The security shape is the web's shape, not a new one.

=cut
