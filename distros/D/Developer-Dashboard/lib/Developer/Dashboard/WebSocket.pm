package Developer::Dashboard::WebSocket;

use strict;
use warnings;
our $VERSION = '6.43';

use Digest::SHA qw(sha1);
use Errno ();
use File::Spec;
use IO::Select;
use IO::Socket::INET;
use MIME::Base64 qw(encode_base64);
use Scalar::Util qw(refaddr);
use Time::HiRes ();

use Developer::Dashboard::Config;
use Developer::Dashboard::GoRoutine qw(go channel choose context waitgroup spawn process_exited terminate_process wait_process);
use Developer::Dashboard::JSON qw(json_encode);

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
#        configuration seam the tests use).
# Output: server object.
sub new {
    my ( $class, %args ) = @_;
    my $paths = $args{paths} or die "WebSocket server needs a paths registry\n";
    my $idle  = defined $args{idle_seconds} ? $args{idle_seconds} : 30;
    die "idle_seconds must be a non-negative number\n"
      if $idle !~ /\A\d+(?:\.\d+)?\z/;
    my $id = join( ':', ++$NEXT_SERVER_ID, $$, refaddr( \$paths ) );
    my $self = bless {
        id           => $id,
        paths        => $paths,
        idle_seconds => $idle + 0,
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
# binds the listener, and starts the serving routine. A bind failure
# dies here, synchronously, before anything is started.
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
    $self->{producer_map} = {};
    $self->_drain_registry;
    # A cancelled context keeps its cancelled state under its name
    # in the engine, so each start generation gets a fresh run
    # context name; a restarted server must not inherit the
    # previous generation's cancellation.
    $self->{generation}++;
    $self->{ctx_run} = "ws:$self->{id}:run:g$self->{generation}";
    context( background  => $self->{ctx_root} );
    context( with_cancel => $self->{ctx_run}, parent => $self->{ctx_root} );
    waitgroup( add => $self->{wg}, 1 );
    my $cfg = {
        paths        => $self->{paths},
        host         => $host,
        wide_open    => $host eq '0.0.0.0' ? 1 : 0,
        idle_seconds => $self->{idle_seconds},
        listener_fd  => fileno($listener),
        chan_registry => $self->{chan_registry},
        ctx_run       => $self->{ctx_run},
        wg            => $self->{wg},
    };
    $self->{running} = 1;
    go sub { _serve($cfg) };
    return 1;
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
# The go() callback: runs the serving loop until the run context is
# cancelled, then releases everything and marks the waitgroup done,
# whatever happened inside. A serving-loop failure is surfaced as
# a warning naming the error, never swallowed silently.
# Input: configuration hash reference from start().
# Output: nothing.
sub _serve {
    my ($cfg) = @_;
    my $finished = eval { _serve_loop($cfg); 1 };
    warn "websocket serving loop failed: $@" if !$finished;
    waitgroup( done => $cfg->{wg} );
    return;
}

# _serve_loop($cfg)
# The event loop: accepts connections, performs handshakes, parses
# frames, routes subscriptions, polls producers and reaps idle
# identities, in short select slices so the run context is
# serviced between slices.
# Input: configuration hash reference.
# Output: nothing.
sub _serve_loop {
    my ($cfg) = @_;
    require Developer::Dashboard::Collector;
    require Developer::Dashboard::SessionStore;
    require Developer::Dashboard::SkillDispatcher;
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::Auth;
    require Developer::Dashboard::Config;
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
    my $listener    = IO::Socket::INET->new_from_fd( $cfg->{listener_fd}, 'r+' )
      or die "Unable to adopt the websocket listener: $!\n";
    $listener->blocking(0);

    my $state = {
        listener  => $listener,
        clients   => {},    # fd => client record
        producers => {},    # identity => producer record
        dirty     => 1,     # registry snapshot owes publishing
        auth      => $auth,
        sans      => $sans,
        cfg       => $cfg,
        status_host => $status_host,
    };

    while (1) {
        last if Developer::Dashboard::GoRoutine::context( err => $cfg->{ctx_run} );

        my ( $readers, $writers ) = _select_sets($state);
        my ( $ready_r, $ready_w ) = IO::Select->select( $readers, $writers, undef, 0.05 );
        for my $sock ( @{ $ready_r || [] } ) {
            if ( $sock == $listener ) {
                _accept_clients( $cfg, $state );
            }
            else {
                _read_client( $cfg, $state, $sock, $collectors, $sessions, $dispatcher );
            }
        }
        for my $sock ( @{ $ready_w || [] } ) {
            my $fd = fileno $sock;
            next if !defined $fd;
            my $client = $state->{clients}{$fd} or next;
            _flush_client( $state, $client );
        }
        _flush_pending($state);
        _tick_producers( $cfg, $state, $collectors );
        _reap_idle( $cfg, $state );
        if ( $state->{dirty} ) {
            _publish_registry( $cfg, $state );
            $state->{dirty} = 0;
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
            in          => '',
            out         => '',
            cookie      => undef,
            peer        => $peer,
            frag_opcode => undef,
            frag_data   => '',
            subs        => {},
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
    $client->{cookie} = $headers{cookie};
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
# Queues one text frame.
# Input: client record and payload text.
# Output: nothing.
sub _queue_text {
    my ( $client, $text ) = @_;
    _queue_frame( $client, 1, $text );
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
# gate: a command subscription requires the helper-login session on
# every bind (a command runs with caller arguments, so the loopback
# bind is no exception), and under a 0.0.0.0 bind every subscription
# requires it; a collector subscription on a loopback bind is the
# one shape that runs without a session.
# Input: configuration, serving state, client record, the raw
#        subscription string, and the worker-side helpers.
# Output: nothing.
sub _route_subscription {
    my ( $cfg, $state, $client, $raw, $collectors, $sessions, $dispatcher ) = @_;
    my ( $parsed, $refusal ) = _parse_subscription($raw);
    if ( !$parsed ) {
        _queue_text( $client, $refusal );
        _flush_client( $state, $client );
        return;
    }
    if ( $cfg->{wide_open} || $parsed->{kind} eq 'cmd' ) {
        my $session = $sessions->from_cookie(
            $client->{cookie},
            remote_addr => $client->{peer},
        );
        if ( !$session ) {
            _queue_text( $client,
                'Subscription refused: the helper login is required before this subscription is accepted' );
            _flush_client( $state, $client );
            return;
        }
    }
    my $identity = $parsed->{identity};
    my $producer = $state->{producers}{$identity};
    if ( !$producer ) {
        if ( $parsed->{kind} eq 'collector' ) {
            my $job = eval { $collectors->read_job( $parsed->{name} ) };
            if ( !$job ) {
                _queue_text( $client, "Subscription refused: unknown collector '$parsed->{name}'" );
                _flush_client( $state, $client );
                return;
            }
            $producer = _new_collector_producer( $cfg, $parsed );
        }
        elsif ( $parsed->{kind} eq 'collectors' ) {
            $producer = _new_collectors_producer( $cfg, $parsed );
        }
        else {
            my ( $created, $error ) = _new_command_producer( $cfg, $parsed, $dispatcher );
            if ( !$created ) {
                _queue_text( $client, $error );
                _flush_client( $state, $client );
                return;
            }
            $producer = $created;
        }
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
    if ( $producer->{kind} eq 'collector' && $producer->{fresh} ) {
        $producer->{fresh} = 0;
        _queue_text( $client, $_ ) for @{ $producer->{recent} };
        _flush_client( $state, $client );
    }
    if ( $producer->{kind} eq 'collectors' ) {
        my $payload = _status_payload($state);
        if ($payload) {
            $producer->{last_rows} = _payload_rows($payload);
            _queue_text( $client, json_encode($payload) );
            _flush_client( $state, $client );
        }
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
        subscribers   => {},
        last_empty_at => undef,
        last_rows     => {},
        last_check    => time(),
    };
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

# _new_command_producer($cfg, $parsed, $dispatcher)
# Resolves the dotted command through the skill dispatcher and
# starts it once through spawn(), its merged output redirected to a
# fresh file the producer tails.
# Input: configuration, the parsed subscription, and the dispatcher.
# Output: (producer record, undef) or (undef, refusal string).
sub _new_command_producer {
    my ( $cfg, $parsed, $dispatcher ) = @_;
    my ( $skill, $command ) = split /\./, $parsed->{command}, 2;
    my $path = $command ? $dispatcher->command_path( $skill, $command ) : undef;
    return ( undef, "Subscription refused: unknown command '$parsed->{command}'" )
      if !$path;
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
    my $pid = eval {
        spawn(
            [ $^X, '-e', $wrapper, $path, @args ],
            {
                stdin  => File::Spec->devnull(),
                stdout => $file,
                stderr => File::Spec->devnull(),
            },
        );
    };
    return ( undef, "Subscription refused: command '$parsed->{command}' could not be started" )
      if !$pid;
    return (
        {
            kind          => 'cmd',
            name          => $parsed->{name},
            command       => $parsed->{command},
            identity      => $parsed->{identity},
            pid           => $pid,
            file          => $file,
            offset        => 0,
            partial       => '',
            subscribers   => {},
            last_empty_at => undef,
            terminating_at => undef,
            killed        => 0,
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
# from its beginning.
# Input: producer record.
# Output: list of lines (no trailing newlines).
sub _poll_tail {
    my ($producer) = @_;
    my $file = $producer->{file};
    return if !-f $file;
    my $size = -s $file;
    if ( $size < $producer->{offset} ) {
        $producer->{offset}  = 0;
        $producer->{partial} = '';
    }
    return if $size == $producer->{offset};
    open my $fh, '<:raw', $file or return;
    seek $fh, $producer->{offset}, 0;
    local $/;
    my $bytes = <$fh>;
    close $fh;
    return if !defined $bytes || $bytes eq '';
    $producer->{offset} += length $bytes;
    my $data = $producer->{partial} . $bytes;
    my @lines = split /\n/, $data, -1;
    $producer->{partial} = pop @lines;
    for (@lines) { s/\r\z// }
    return @lines;
}

# _broadcast($state, $producer, $line)
# Sends one line as a text frame to every subscriber of a producer,
# flushing each. A subscriber whose out-buffer has overflowed is
# dropped.
# Input: serving state, producer record, line text.
# Output: nothing.
sub _broadcast {
    my ( $state, $producer, $line ) = @_;
    for my $client ( values %{ $producer->{subscribers} } ) {
        _queue_text( $client, $line );
        _flush_client( $state, $client );
    }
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
        _broadcast( $state, $producer, json_encode($payload) );
        return;
    }
    for my $name (@names_now) {
        next if $rows->{$name} eq $producer->{last_rows}{$name};
        $producer->{last_rows}{$name} = $rows->{$name};
        _broadcast( $state, $producer, $rows->{$name} );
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
    _broadcast( $state, $producer, $_ ) for @lines;
    return;
}

# _tick_command($cfg, $state, $producer)
# One command producer pass: new output lines, then the exit check.
# A command that has exited is drained once more, its subscribers
# are told the stream ended and detached, and the identity is freed.
# Input: configuration, serving state, producer record.
# Output: nothing.
sub _tick_command {
    my ( $cfg, $state, $producer ) = @_;
    my @lines = _poll_tail($producer);
    _broadcast( $state, $producer, $_ ) for @lines;
    return if !$producer->{pid};
    return if $producer->{terminating_at};
    if ( process_exited( $producer->{pid} ) ) {
        my @rest = _poll_tail($producer);
        _broadcast( $state, $producer, $_ ) for @rest;
        _broadcast( $state, $producer,
            "Command '$producer->{command}' finished - stream ended" );
        wait_process( $producer->{pid} );
        $producer->{pid} = undef;
        _detach_all( $state, $producer );
        _close_producer_files($producer);
        delete $state->{producers}{ $producer->{identity} };
        $state->{dirty} = 1;
    }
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
            if ( $producer->{pid} && process_exited( $producer->{pid} ) ) {
                wait_process( $producer->{pid} );
                $producer->{pid} = undef;
                _close_producer_files($producer);
                delete $state->{producers}{$identity};
                $state->{dirty} = 1;
            }
            elsif ( $producer->{pid} && !$producer->{killed}
                && $now - $producer->{terminating_at} >= 1 )
            {
                terminate_process( $producer->{pid}, 'KILL' );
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
            if ( !$producer->{pid} ) {
                _close_producer_files($producer);
                delete $state->{producers}{$identity};
                $state->{dirty} = 1;
            }
        }
    }
    return;
}

# _terminate_command($producer)
# Sends TERM to a command producer's process, if it is still there.
# Input: producer record.
# Output: nothing.
sub _terminate_command {
    my ($producer) = @_;
    return if !$producer->{pid};
    if ( process_exited( $producer->{pid} ) ) {
        wait_process( $producer->{pid} );
        $producer->{pid} = undef;
        return;
    }
    terminate_process( $producer->{pid}, 'TERM' );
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
    }
    $producer->{subscribers} = {};
    return;
}

# _close_producer_files($producer)
# Removes a command producer's output file. Collector producers own
# no files (the log is the collector's).
# Input: producer record.
# Output: nothing.
sub _close_producer_files {
    my ($producer) = @_;
    if ( $producer->{kind} eq 'cmd' && $producer->{file} ) {
        unlink $producer->{file};
        $producer->{file} = undef;
    }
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
      paths        => $paths,
      idle_seconds => 30,    # optional; 30 is the production default
  );
  $server->start;            # binds web_settings' websocket_port
  my $port  = $server->port;
  my $total = $server->producer_count;
  my $one   = $server->producer_count('ws:collector:demo');
  $server->stop;             # releases the listener

Construction requires the paths registry and dies without it;
idle_seconds is optional and must be a non-negative number. start
binds the listener before anything is served, and a bind failure
dies there, synchronously, rather than leaving a half-started
server behind.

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
payload cap, and at most 64 clients are held open at once - in
each case the excess is dropped on the usual drop path, and a
client inside every bound is unaffected.

The websocket port is a web setting: Config's web_settings reports
websocket_port (7531 when unset), read through the same accessors as
the other web settings. The bind follows the web host setting:
127.0.0.1 by default. The helper login (the web's own session,
presented as the dashboard_session cookie) is required before a
command subscription is accepted on every bind, and before any
subscription under a 0.0.0.0 bind; a collector subscription on a
loopback bind runs without it.

Subscriptions arrive as one text frame after the handshake.
Refusals are named, never silent: a malformed subscription, an
unknown collector, arguments on a collector subscription, an
unknown command and a security refusal each answer with a text
frame naming the cause. One producer runs per identity; a second
subscriber joins the live stream. An identity with no listener for
longer than the idle window is terminated and freed: for a
collector stream the tail stops and the collector itself is never
touched; for a command stream the running command is terminated;
for the status stream the producer is simply freed, as there is
nothing running to terminate.
A collector stop ends its stream with a named end frame, and a
collector start reattaches the tail for live subscriptions.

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

=head1 SAFETY

The listener binds the web host setting and defaults to loopback,
like the web itself. Command subscriptions run real commands with
the caller's privileges, so they are gated on the web's own
session check on every bind, loopback included; collector
subscriptions and the all-collectors status subscription are
gated on that check under a non-loopback bind. The security
shape is the web's shape, not a new one.

=cut
