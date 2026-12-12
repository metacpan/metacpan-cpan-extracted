package Local::WebSocketProbe;

use strict;
use warnings;

use File::Spec;
use File::Temp qw(tempdir);
use IO::Select;
use IO::Socket::INET;
use MIME::Base64 qw(encode_base64);
use FindBin qw($Bin);

use Developer::Dashboard::Config;
use Developer::Dashboard::PathRegistry;

use Local::NativeCommand qw(run_shell_command);

# repo_root()
# Input: none.
# Output: absolute path of the repository root (the pins live in t/,
#         one level below the root, and FindBin reports their directory).
sub repo_root {
    my $root = File::Spec->catdir( $Bin, '..' );
    return File::Spec->rel2abs($root);
}

# make_home()
# Builds a fresh dashboard home in a temporary directory by running the
# product's own init, the fixture shape the collector pins use.
# Input: none.
# Output: the home directory path.
sub make_home {
    my $home = tempdir( CLEANUP => 1 );
    local $ENV{HOME} = $home;
    my $root      = repo_root();
    my $dashboard = File::Spec->catfile( $root, 'bin', 'd2' );
    my $lib       = File::Spec->catdir( $root, 'lib' );
    # Every element of the init command is single-quoted with
    # embedded single quotes escaped by the standard sequence, the
    # t/1100 shape, so a quote inside any path cannot corrupt the
    # command.
    my $shell_quote = sub {
        my ($value) = @_;
        $value =~ s/'/'\\''/g;
        return "'$value'";
    };
    my $command = join( ' ', map { $shell_quote->($_) } ( $^X, "-I$lib", $dashboard, 'init' ) );
    my ( $out, $err, $exit ) = run_shell_command(
        $command,
        { timeout => 150 },
    );
    die "fixture home init failed (exit $exit): $err\n" if $exit != 0;
    return $home;
}

# paths_and_config($home)
# Input: a home built by make_home (the caller localises $ENV{HOME}).
# Output: (PathRegistry, Config) pair bound to that home.
sub paths_and_config {
    my ($home) = @_;
    my $paths  = Developer::Dashboard::PathRegistry->new_from_all_folders;
    my $config = Developer::Dashboard::Config->for_paths($paths);
    return ( $paths, $config );
}

# set_web_config($config, \%web)
# Merges the given keys into the global config's web section and saves it
# through Config's own save path.
# Input: Config object and a hash reference of web settings.
# Output: 1.
sub set_web_config {
    my ( $config, $web ) = @_;
    my $global = $config->load_global;
    $global->{web} = { %{ $global->{web} || {} }, %{$web} };
    $config->save_global($global);
    return 1;
}

# free_port()
# Input: none.
# Output: a currently-free TCP port on 127.0.0.1.
sub free_port {
    my $sock = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1',
        LocalPort => 0,
        Listen    => 1,
        Proto     => 'tcp',
    ) or die "cannot probe a free port: $!";
    my $port = $sock->sockport;
    close $sock;
    return $port;
}

# ws_handshake($port, %opts)
# Performs the RFC 6455 upgrade request against 127.0.0.1:$port.
# Options: key (the Sec-WebSocket-Key to send; a fixed one is generated
# otherwise), cookie (a Cookie header value), host (connect host,
# default 127.0.0.1), host_header (the Host header value to send;
# defaults to the connect authority), origin (an Origin header value),
# referer (a Referer header value).
# Output: (socket, status line, headers hash reference, key used). The
# socket is undef when the connection itself fails.
sub ws_handshake {
    my ( $port, %opts ) = @_;
    my $host = $opts{host} || '127.0.0.1';
    my $sock = IO::Socket::INET->new(
        PeerAddr => $host,
        PeerPort => $port,
        Proto    => 'tcp',
        Timeout  => 5,
    );
    return ( undef, undef, {}, undef ) if !$sock;
    my $key = $opts{key} || encode_base64( join( '', map { chr( int( rand(256) ) ) } 1 .. 16 ), '' );
    my @lines = (
        'GET / HTTP/1.1',
        'Host: ' . ( $opts{host_header} // "$host:$port" ),
        'Upgrade: websocket',
        'Connection: Upgrade',
        "Sec-WebSocket-Key: $key",
        'Sec-WebSocket-Version: 13',
    );
    push @lines, "Cookie: $opts{cookie}"   if defined $opts{cookie};
    push @lines, "Origin: $opts{origin}"   if defined $opts{origin};
    push @lines, "Referer: $opts{referer}" if defined $opts{referer};
    my $request = join( "\r\n", @lines ) . "\r\n\r\n";
    print {$sock} $request;
    my $raw = _read_until( $sock, "\r\n\r\n", 5 );
    return ( $sock, undef, {}, $key ) if !defined $raw;
    my ( $head, undef ) = split /\r\n\r\n/, $raw, 2;
    my @head_lines = split /\r\n/, $head;
    my $status = shift @head_lines;
    my %headers;
    for my $line (@head_lines) {
        my ( $name, $value ) = split /:\s*/, $line, 2;
        $headers{ lc $name } = $value if defined $name && defined $value;
    }
    return ( $sock, $status, \%headers, $key );
}

# _read_until($sock, $marker, $timeout)
# Reads until the marker appears, EOF, or the deadline passes.
sub _read_until {
    my ( $sock, $marker, $timeout ) = @_;
    my $buffer = '';
    my $sel    = IO::Select->new($sock);
    my $end    = time() + $timeout;
    while ( time() < $end ) {
        return $buffer if index( $buffer, $marker ) >= 0;
        if ( $sel->can_read(0.2) ) {
            my $chunk = '';
            my $n     = sysread( $sock, $chunk, 4096 );
            return $buffer if !defined $n || $n == 0;
            $buffer .= $chunk;
        }
    }
    return $buffer;
}

# ws_send_text($sock, $text)
# Sends one masked client text frame, as RFC 6455 requires of clients.
sub ws_send_text {
    my ( $sock, $text ) = @_;
    my $payload = $text;
    my $len     = length $payload;
    my $mask    = join( '', map { chr( int( rand(256) ) ) } 1 .. 4 );
    my $header;
    if ( $len < 126 ) {
        $header = pack( 'CC', 0x81, 0x80 | $len );
    }
    elsif ( $len < 65536 ) {
        $header = pack( 'CCn', 0x81, 0x80 | 126, $len );
    }
    else {
        $header = pack( 'CCNN', 0x81, 0x80 | 127, 0, $len );
    }
    my $masked = '';
    $masked .= chr( ord( substr( $payload, $_, 1 ) ) ^ ord( substr( $mask, $_ % 4, 1 ) ) ) for 0 .. $len - 1;
    print {$sock} $header . $mask . $masked;
    return 1;
}

# ws_send_frame($sock, %opts)
# Sends one client frame with explicit wire shape, for the pins that
# exercise the parser's strictness and the fragmenter: fin (default 1),
# rsv (the three RSV bits as a number 0-7, default 0), opcode (default
# 1), masked (default 1; client frames are masked on the wire unless a
# pin deliberately sends one unmasked), payload (default empty).
# Output: 1.
sub ws_send_frame {
    my ( $sock, %opts ) = @_;
    my $fin     = $opts{fin} // 1;
    my $rsv     = $opts{rsv} // 0;
    my $opcode  = $opts{opcode} // 1;
    my $masked  = $opts{masked} // 1;
    my $payload = $opts{payload} // '';
    my $len     = length $payload;
    my $b1      = ( $fin ? 0x80 : 0 ) | ( $rsv << 4 ) | $opcode;
    my $maskbit = $masked ? 0x80 : 0;
    my $header;
    if ( $len < 126 ) {
        $header = pack( 'CC', $b1, $maskbit | $len );
    }
    elsif ( $len < 65536 ) {
        $header = pack( 'CCn', $b1, $maskbit | 126, $len );
    }
    else {
        $header = pack( 'CCNN', $b1, $maskbit | 127, 0, $len );
    }
    my $body = $payload;
    my $mask = '';
    if ($masked) {
        $mask = join( '', map { chr( int( rand(256) ) ) } 1 .. 4 );
        if ($len) {
            my $stream = substr( $mask x ( int( $len / 4 ) + 1 ), 0, $len );
            $body = $payload ^ $stream;
        }
    }
    return ws_write_all( $sock, $header . $mask . $body, 30 );
}

# ws_write_all($sock, $bytes, $timeout)
# Writes the whole byte string under a deadline, for the pins that push
# large heads or frames through a peer that reads in small slices.
# Output: 1 when every byte was written, undef on timeout or error.
sub ws_write_all {
    my ( $sock, $bytes, $timeout ) = @_;
    my $sel = IO::Select->new($sock);
    my $end = time() + ( $timeout // 10 );
    my $off = 0;
    while ( $off < length $bytes ) {
        my $remain = $end - time();
        return undef if $remain <= 0;
        return undef if !$sel->can_write($remain);
        my $n = syswrite( $sock, $bytes, 65_536, $off );
        return undef if !defined $n;
        $off += $n;
    }
    return 1;
}

# ws_socket_closed($sock, $timeout)
# Reports whether the peer closes the connection within the deadline,
# draining whatever it sends meanwhile. A peer that answers and keeps
# the connection open is not closed, however much it sends.
# Output: 1 when the peer closed, 0 when the deadline passed with the
# connection still open.
sub ws_socket_closed {
    my ( $sock, $timeout ) = @_;
    my $sel = IO::Select->new($sock);
    my $end = time() + ( $timeout // 5 );
    while ( time() < $end ) {
        if ( $sel->can_read(0.2) ) {
            my $chunk = '';
            my $n     = sysread( $sock, $chunk, 16_384 );
            return 1 if !defined $n || $n == 0;
        }
    }
    return 0;
}

# ws_send_close($sock)
# Sends a masked close frame.
sub ws_send_close {
    my ($sock) = @_;
    my $mask = "\x00\x00\x00\x00";
    print {$sock} pack( 'CC', 0x88, 0x80 ) . $mask;
    return 1;
}

# ws_recv_frame($sock, $timeout)
# Reads one server frame within the deadline, answering pings with pongs.
# Output: (opcode, payload), or an empty list on timeout or close of the
# underlying socket without a frame.
sub ws_recv_frame {
    my ( $sock, $timeout ) = @_;
    my $sel = IO::Select->new($sock);
    my $end = time() + $timeout;
    while (1) {
        my $remain = $end - time();
        return if $remain <= 0;
        return if !$sel->can_read($remain);
        my $head = _read_exact( $sock, 2, $remain );
        return if !defined $head;
        my ( $b1, $b2 ) = unpack( 'CC', $head );
        my $opcode = $b1 & 0x0F;
        my $len    = $b2 & 0x7F;
        if ( $len == 126 ) {
            my $ext = _read_exact( $sock, 2, $remain );
            return if !defined $ext;
            $len = unpack( 'n', $ext );
        }
        elsif ( $len == 127 ) {
            my $ext = _read_exact( $sock, 8, $remain );
            return if !defined $ext;
            my ( $hi, $lo ) = unpack( 'NN', $ext );
            $len = $lo;
        }
        my $payload = $len ? _read_exact( $sock, $len, $remain ) : '';
        return if !defined $payload;
        if ( $opcode == 9 ) {    # ping: reply pong, keep waiting
            print {$sock} pack( 'CC', 0x8A, 0 ) ;
            next;
        }
        return ( $opcode, $payload );
    }
}

# _read_exact($sock, $count, $timeout)
# Reads exactly count bytes or returns undef.
sub _read_exact {
    my ( $sock, $count, $timeout ) = @_;
    my $buffer = '';
    my $sel    = IO::Select->new($sock);
    my $end    = time() + $timeout;
    while ( length($buffer) < $count ) {
        my $remain = $end - time();
        return undef if $remain <= 0;
        return undef if !$sel->can_read($remain);
        my $chunk = '';
        my $n     = sysread( $sock, $chunk, $count - length($buffer) );
        return undef if !defined $n || $n == 0;
        $buffer .= $chunk;
    }
    return $buffer;
}

# ws_collect_text($sock, $seconds)
# Collects text frame payloads for the given window.
# Output: list of payload strings received.
sub ws_collect_text {
    my ( $sock, $seconds ) = @_;
    my @texts;
    my $end = time() + $seconds;
    while ( time() < $end ) {
        my ( $opcode, $payload ) = ws_recv_frame( $sock, $end - time() );
        last if !defined $opcode;
        last if $opcode == 8;    # close
        push @texts, $payload if $opcode == 1;
    }
    return @texts;
}

1;

__END__

=head1 NAME

Local::WebSocketProbe - shared client and fixture helpers for the WebSocket TDD pins

=head1 PURPOSE

The item 80 WebSocket pins (t/1043 to t/1047) all need the same two things: a
fixture dashboard home built the product's own way, and a small RFC 6455
client that can handshake, send masked text frames and read server frames
under deadlines so no pin can hang. This module is those two things, kept in
one place so the five files assert behaviour instead of re-implementing the
wire protocol five times.

=head1 WHY IT EXISTS

A WebSocket test client written inline in every file would drift: one file's
frame parser would accept what another's rejects, and a framing bug in a test
would read as a product bug. One probe, written against RFC 6455 (client
frames masked, server frames unmasked, ping answered with pong), keeps the
pins honest about the module under test rather than about their own copies of
the protocol.

=head1 WHEN TO USE

Use it from the WebSocket pins only. General dashboard fixtures belong in the
existing helpers those suites already use.

=head1 HOW TO USE

  my $home = Local::WebSocketProbe::make_home();
  local $ENV{HOME} = $home;
  my ($paths, $config) = Local::WebSocketProbe::paths_and_config($home);
  Local::WebSocketProbe::set_web_config($config, { websocket_port => 0 });
  my ($sock, $status, $headers, $key) = Local::WebSocketProbe::ws_handshake($port);
  Local::WebSocketProbe::ws_send_text($sock, 'ws:collector:demo');
  my @lines = Local::WebSocketProbe::ws_collect_text($sock, 3);

=head1 WHAT USES IT

The item 80 TDD pins: t/1043-websocket-handshake-frames.t,
t/1044-websocket-config-security.t, t/1045-websocket-collector-stream.t,
t/1046-websocket-command-sharing-idle.t and
t/1047-websocket-following-webcontrol.t, and the Hugo scan loop pins
t/1048-websocket-handshake-trust.t, t/1049-websocket-resource-bounds.t
and t/1050-websocket-frame-strictness.t, which use the raw frame and
header shapes (ws_send_frame, ws_write_all, ws_socket_closed and the
handshake header options) to exercise the parser's strictness, the
resource bounds and the handshake trust checks.

=head1 EXAMPLES

See HOW TO USE. Every socket operation carries a deadline; a peer that never
answers yields undef or an empty list, never a hang.

=head1 EXPECTED STATE

The probe holds no state of its own: homes are temporary directories the
caller owns, and sockets belong to the caller.

=cut
