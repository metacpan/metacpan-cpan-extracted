package DBD::ClickHouse::HTTP;

use 5.016;
use strict;
use warnings;

use Compress::Raw::Zlib ();
use Encode ();
use Errno ();
use IO::Compress::Gzip ();
use IO::Socket::INET ();
use Socket ();
use Symbol ();

use DBD::ClickHouse::Parser ();

our $VERSION = '0.15';

# Large streaming responses are megabytes. A bigger read keeps the
# per-row path from spending its time in syscalls.
my $BODY_CHUNK = 4 * 1048576;
# Header and chunk-size lines are short; do not slurp BODY_CHUNK into rbuf
# or a single 4 MiB read trips the 1 MiB line cap before the newline is seen.
my $LINE_CHUNK = 64 * 1024;

my $THREAD_GEN = 0;

our $ZSTD_LOADED;    # undef = unchecked, 1 = available, 0 = unavailable
our $ZSTD_ERROR;

sub has_zstd {
    if (!defined $ZSTD_LOADED) {
        my $ok = eval {
            require IO::Compress::Zstd;
            require IO::Uncompress::UnZstd;
            1;
        };
        if ($ok) {
            $ZSTD_LOADED = 1;
            $ZSTD_ERROR  = undef;
        }
        else {
            $ZSTD_LOADED = 0;
            $ZSTD_ERROR  = $@;
        }
    }
    return $ZSTD_LOADED ? 1 : 0;
}

sub require_zstd {
    if (!has_zstd()) {
        _throw(
            protocol => 'zstd compression requested, but IO::Compress::Zstd is not installed '
                . '(install IO::Compress::Zstd, or use compression=gzip or compression=0)'
        );
    }
    return 1;
}

sub _resolve_body_encoding {
    my ($opt) = @_;
    my $enc = $opt->{body_encoding};
    if (defined $enc && $enc ne '') {
        my $lc = lc $enc;
        if ($lc eq 'zstd') {
            return 'zstd';
        }
        if ($lc eq 'gzip' || $lc eq '1') {
            return 'gzip';
        }
        return '';
    }
    if ($opt->{gzip_body}) {
        return 'gzip';
    }
    return '';
}

sub _resolve_accept_encoding {
    my ($opt) = @_;
    my $enc = $opt->{accept_encoding};
    if (defined $enc && $enc ne '') {
        my $lc = lc $enc;
        if ($lc eq 'zstd') {
            return 'zstd, gzip';
        }
        if ($lc eq 'gzip' || $lc eq '1') {
            return 'gzip';
        }
        return '';
    }
    if ($opt->{accept_gzip}) {
        return 'gzip';
    }
    return '';
}


sub CLONE { $THREAD_GEN++; }

sub new {
    my ($class, %opt) = @_;
    my $config = $opt{config} || { %opt };
    my $self = bless {
        config => $config,
        socket => $opt{socket},
        rbuf   => '',
        gen    => $THREAD_GEN,
        pid    => $$,
        busy   => 0,
    }, $class;
    _arm_nosigpipe($self->{socket}) if $self->{socket};
    return $self;
}

sub _cfg { $_[0]{config} }

sub close_socket {
    my ($self) = @_;
    $self->_drop;
    return 1;
}

sub busy { $_[0]{busy} ? 1 : 0 }

sub request {
    my ($self, %opt) = @_;
    my $stream = $self->open(%opt);
    my $body = eval { $stream->read_all };
    my $err = $@;
    if ($err) {
        $stream->abort;
        die $err;
    }
    my $res = {
        status  => $stream->{status},
        reason  => $stream->{reason},
        headers => $stream->{headers},
        body    => $body,
    };
    $stream->finish;
    return $res;
}

# Read a response that is already buffered on the current socket.
# Used by unit tests that inject a socketpair.
sub read_response {
    my ($self) = @_;
    my ($status, $reason, $headers) = $self->_read_headers;
    $self->{busy} = 1;
    my $stream = DBD::ClickHouse::HTTP::Stream->_new(
        client  => $self,
        status  => $status,
        reason  => $reason,
        headers => $headers,
    );
    my $body = eval { $stream->read_all };
    my $err = $@;
    if ($err) {
        $stream->abort;
        die $err;
    }
    $stream->finish;
    return {
        status  => $status,
        reason  => $reason,
        headers => $headers,
        body    => $body,
    };
}

sub open {
    my ($self, %opt) = @_;
    if ($self->{busy}) {
        _throw(protocol => 'connection is busy with an open response; finish the active statement first');
    }
    $self->_ensure_socket;
    my $bytes = $self->build_request(%opt);
    my $attempt = $opt{_attempt} || 0;
    # With body_cb only the request head is written here, so a stale
    # keep-alive socket is still retried before any body piece is consumed.
    my $ok = eval { $self->_write_all($bytes); 1 };
    if (!$ok) {
        my $err = $@;
        $self->_drop;
        my $reconnect = $self->_cfg->{auto_reconnect};
        $reconnect = 1 if !defined $reconnect;
        if ($attempt < 1 && $reconnect && _is_conn_error($err)) {
            $opt{_attempt} = $attempt + 1;
            return $self->open(%opt);
        }
        die $err;
    }
    if ($opt{body_cb}) {
        my $body_enc = _resolve_body_encoding(\%opt);
        my $sent = eval { $self->_write_body_cb($opt{body_cb}, $body_enc); 1 };
        if (!$sent) {
            my $err = $@;
            # The server may have answered early (for example a bad column
            # list) and closed. Prefer its error over our EPIPE.
            if (ref $err && ref($err) eq 'DBD::ClickHouse::HTTP::Error' && $err->{kind} eq 'connection') {
                my @early = eval { $self->_read_headers };
                if (@early) {
                    $self->{busy} = 1;
                    return DBD::ClickHouse::HTTP::Stream->_new(
                        client => $self, status => $early[0], reason => $early[1], headers => $early[2],
                    );
                }
            }
            $self->_drop;
            die $err;
        }
    }
    my ($status, $reason, $headers) = eval { $self->_read_headers };
    if ($@) {
        my $err = $@;
        $self->_drop;
        die $err;
    }
    $self->{busy} = 1;
    return DBD::ClickHouse::HTTP::Stream->_new(
        client  => $self,
        status  => $status,
        reason  => $reason,
        headers => $headers,
    );
}

# Send a request body produced piece by piece with chunked transfer
# encoding. $cb returns the next piece (bytes or characters) or undef at the
# end. A die inside $cb propagates after the socket is dropped, so the
# server sees a truncated body and does not commit a partial final block.
sub _write_body_cb {
    my ($self, $cb, $enc) = @_;
    if (defined $enc && $enc eq '1') {
        $enc = 'gzip';
    }
    $enc = '' if !defined $enc;
    my $deflate;
    my $zstd;
    my $zout = '';
    if ($enc eq 'gzip') {
        my $status;
        ($deflate, $status) = Compress::Raw::Zlib::Deflate->new(
            -WindowBits   => Compress::Raw::Zlib::WANT_GZIP(),
            -Level        => 1,
            -AppendOutput => 1,
        );
        _throw(protocol => "gzip encoder init failed ($status)") unless $deflate;
    }
    elsif ($enc eq 'zstd') {
        require_zstd();
        $zstd = IO::Compress::Zstd->new(\$zout, Level => 3)
            or _throw(protocol => "zstd encoder init failed: $IO::Compress::Zstd::ZstdError");
    }
    my $ok = eval {
        while (1) {
            my $piece = $cb->();
            last if !defined $piece;
            next if $piece eq '';
            $piece = Encode::encode('UTF-8', $piece) if utf8::is_utf8($piece);
            if ($deflate) {
                my $z = '';
                $deflate->deflate($piece, $z) == Compress::Raw::Zlib::Z_OK()
                    or _throw(protocol => 'request gzip failed');
                $piece = $z;
                next if $piece eq '';
            }
            elsif ($zstd) {
                $zstd->print($piece)
                    or _throw(protocol => "request zstd failed: $IO::Compress::Zstd::ZstdError");
                if (length($zout) == 0) {
                    next;
                }
                $piece = $zout;
                $zout = '';
            }
            $self->_write_all(sprintf('%x', length $piece) . "\r\n" . $piece . "\r\n");
        }
        if ($deflate) {
            my $z = '';
            $deflate->flush($z) == Compress::Raw::Zlib::Z_OK()
                or _throw(protocol => 'request gzip flush failed');
            $self->_write_all(sprintf('%x', length $z) . "\r\n" . $z . "\r\n") if length $z;
        }
        elsif ($zstd) {
            $zstd->close()
                or _throw(protocol => "request zstd flush failed: $IO::Compress::Zstd::ZstdError");
            if (length $zout) {
                $self->_write_all(sprintf('%x', length $zout) . "\r\n" . $zout . "\r\n");
                $zout = '';
            }
        }
        $self->_write_all("0\r\n\r\n");
        1;
    };
    if (!$ok) {
        my $err = $@;
        $self->_drop unless ref $err && ref($err) eq 'DBD::ClickHouse::HTTP::Error' && $err->{kind} eq 'connection';
        die $err;
    }
    return 1;
}


sub build_request {
    my ($self, %opt) = @_;
    my $cfg = $self->_cfg;
    my $body = defined $opt{body} ? $opt{body} : '';
    $body = Encode::encode('UTF-8', $body) if utf8::is_utf8($body);

    my $streamed = $opt{body_cb} ? 1 : 0;
    my $body_enc = ($streamed || length($body) > 0) ? _resolve_body_encoding(\%opt) : '';
    my $accept_enc = _resolve_accept_encoding(\%opt);
    if ($body_enc eq 'gzip' && !$streamed) {
        my $gz = '';
        IO::Compress::Gzip::gzip(\$body, \$gz)
            or _throw(protocol => "request gzip failed: $IO::Compress::Gzip::GzipError");
        $body = $gz;
    }
    elsif ($body_enc eq 'zstd' && !$streamed) {
        require_zstd();
        my $zbuf = '';
        IO::Compress::Zstd::zstd(\$body, \$zbuf, Level => 3)
            or _throw(protocol => "request zstd failed: $IO::Compress::Zstd::ZstdError");
        $body = $zbuf;
    }


    my $path = $opt{path} || '/';
    my $params = $opt{params} || [];
    if (@$params) {
        my $qs = join '&', map {
            DBD::ClickHouse::Parser::url_encode($_->[0]) . '='
                . DBD::ClickHouse::Parser::url_encode(defined $_->[1] ? $_->[1] : '')
        } @$params;
        $path .= ($path =~ /\?/ ? '&' : '?') . $qs;
    }

    my $host = $cfg->{host} // 'localhost';
    my $port = $cfg->{port} // 8123;
    my $host_hdr = ($host =~ /:/ && $host !~ /\A\[/) ? "[$host]:$port" : "$host:$port";

    my @lines = (
        "POST $path HTTP/1.1",
        "Host: $host_hdr",
        "User-Agent: DBD-ClickHouse/$VERSION",
        'Connection: keep-alive',
        ($streamed ? 'Transfer-Encoding: chunked' : 'Content-Length: ' . length($body)),
        'Content-Type: text/plain; charset=utf-8',
    );
    if ($accept_enc) {
        push @lines, "Accept-Encoding: $accept_enc";
    }
    if ($body_enc) {
        push @lines, "Content-Encoding: $body_enc";
    }

    my $headers = $opt{headers} || {};
    for my $name (sort keys %$headers) {
        my $value = $headers->{$name};
        next if !defined $value;
        _throw(protocol => "refusing header $name") if $name =~ /[\r\n:]/ || "$value" =~ /[\r\n]/;
        push @lines, $name . ': ' . $value;
    }
    return join("\r\n", @lines) . "\r\n\r\n" . ($streamed ? '' : $body);
}

sub _ensure_socket {
    my ($self) = @_;
    if ($self->{socket} && !$self->_socket_usable) {
        $self->_drop;
    }
    $self->_connect unless $self->{socket};
}

sub _socket_usable {
    my ($self) = @_;
    return 0 if $self->{gen} != $THREAD_GEN;
    return 0 if defined $self->{pid} && $self->{pid} != $$;
    my $sock = $self->{socket} or return 0;
    return 0 if $self->{busy};
    my $fn = fileno($sock);
    return 0 if !defined $fn;
    my $rin = '';
    vec($rin, $fn, 1) = 1;
    my $n = select($rin, undef, undef, 0);
    return 0 if !defined $n;
    return 1 if $n == 0;
    my $buf = '';
    my $r = recv($sock, $buf, 1, Socket::MSG_PEEK());
    return 0 if !defined $r || length($buf) == 0;
    # Unexpected bytes already waiting. Drop the socket rather than
    # desynchronise the next response.
    return 0;
}

sub _connect {
    my ($self) = @_;
    my $cfg = $self->_cfg;
    my $host = $cfg->{host} // 'localhost';
    my $port = $cfg->{port} // ($cfg->{ssl} ? 8443 : 8123);
    my $timeout = $cfg->{connect_timeout};
    $timeout = 10 if !defined $timeout;

    my $sock;
    if ($cfg->{ssl}) {
        my $loaded = eval { require IO::Socket::SSL; 1 };
        if (!$loaded) {
            _throw(connect => 'TLS was requested but IO::Socket::SSL is not installed');
        }
        my %ssl = (
            PeerHost        => $host,
            PeerPort        => $port,
            Timeout         => $timeout,
            SSL_hostname    => ($cfg->{ssl_hostname} || $host),
            SSL_verify_mode => $cfg->{ssl_verify}
                ? IO::Socket::SSL::SSL_VERIFY_PEER()
                : IO::Socket::SSL::SSL_VERIFY_NONE(),
        );
        $ssl{SSL_ca_file}   = $cfg->{ssl_ca_file} if $cfg->{ssl_ca_file};
        $ssl{SSL_ca_path}   = $cfg->{ssl_ca_path} if $cfg->{ssl_ca_path};
        $ssl{SSL_cert_file} = $cfg->{ssl_cert}    if $cfg->{ssl_cert};
        $ssl{SSL_key_file}  = $cfg->{ssl_key}     if $cfg->{ssl_key};
        $sock = IO::Socket::SSL->new(%ssl);
        if (!$sock) {
            my $err = IO::Socket::SSL::errstr() || $!;
            my $kind = ($err =~ /timeout|timed out/i) ? 'timeout' : 'connect';
            _throw($kind => "TLS connect to $host:$port failed: $err");
        }
    }
    else {
        $sock = IO::Socket::INET->new(
            PeerHost => $host,
            PeerPort => $port,
            Proto    => 'tcp',
            Timeout  => $timeout,
        );
        if (!$sock) {
            my $err = "$!";
            my $kind = ($!{ETIMEDOUT} || $err =~ /timeout|timed out/i) ? 'timeout' : 'connect';
            _throw($kind => "connect to $host:$port failed: $err");
        }
    }
    $sock->autoflush(1);
    binmode $sock;
    _arm_nosigpipe($sock);
    $self->{socket} = $sock;
    $self->{rbuf} = '';
    $self->{gen} = $THREAD_GEN;
    $self->{pid} = $$;
    return $sock;
}

sub _drop {
    my ($self) = @_;
    my $sock = delete $self->{socket};
    $self->{rbuf} = '';
    $self->{busy} = 0;
    if ($sock) {
        # macOS raises SIGPIPE from shutdown() when the peer has already
        # gone. Ignore it; closing a dead keep-alive socket is not fatal.
        local $SIG{PIPE} = 'IGNORE';
        eval { shutdown($sock, 2); close $sock; };
    }
    return 1;
}

sub _arm_nosigpipe {
    my ($sock) = @_;
    return unless $sock && defined &Socket::SO_NOSIGPIPE;
    my $flag = eval { Socket::SO_NOSIGPIPE() };
    return if !defined $flag || $flag eq '';
    setsockopt($sock, Socket::SOL_SOCKET(), $flag, pack('I', 1));
    return 1;
}

sub _write_all {
    my ($self, $bytes) = @_;
    my $sock = $self->{socket} or _throw(connection => 'socket is closed');
    my $off = 0;
    my $len = length $bytes;
    # A keep-alive server can close between requests. The default SIGPIPE
    # action kills the process, and macOS has no MSG_NOSIGNAL. Ignore the
    # signal for this write so the caller gets a connection error instead.
    # SO_NOSIGPIPE, when the kernel has it, covers the same case inside
    # library code that writes the fd without this handler.
    local $SIG{PIPE} = 'IGNORE';
    while ($off < $len) {
        my $timeout = $self->_cfg->{write_timeout} || 0;
        if ($timeout > 0) {
            my $fn = fileno($sock);
            _throw(connection => 'socket is closed') if !defined $fn;
            my $win = '';
            vec($win, $fn, 1) = 1;
            my $sel = select(undef, $win, undef, $timeout);
            if (!defined $sel) {
                next if $!{EINTR};
                _throw(connection => "select for write failed: $!");
            }
            _throw(timeout => "write timeout after ${timeout}s") if $sel == 0;
        }
        my $w = syswrite($sock, $bytes, $len - $off, $off);
        if (!defined $w) {
            next if $!{EINTR};
            if ($!{EPIPE}) {
                _throw(connection => 'write failed: connection closed (EPIPE)');
            }
            _throw(connection => "write failed: $!");
        }
        _throw(connection => 'write returned 0') if $w == 0;
        $off += $w;
    }
    return 1;
}

sub _sysread_some {
    my ($self, $n) = @_;
    my $sock = $self->{socket} or _throw(connection => 'socket is closed');
    $n ||= 65536;
    while (1) {
        my $timeout = $self->_cfg->{read_timeout} || 0;
        if ($timeout > 0) {
            my $fn = fileno($sock);
            _throw(connection => 'socket is closed') if !defined $fn;
            my $rin = '';
            vec($rin, $fn, 1) = 1;
            my $sel = select($rin, undef, undef, $timeout);
            if (!defined $sel) {
                next if $!{EINTR};
                _throw(connection => "select for read failed: $!");
            }
            _throw(timeout => "read timeout after ${timeout}s") if $sel == 0;
        }
        my $buf = '';
        my $r = sysread($sock, $buf, $n);
        if (!defined $r) {
            next if $!{EINTR} || $!{EAGAIN} || $!{EWOULDBLOCK};
            _throw(connection => "read failed: $!");
        }
        return undef if $r == 0;
        return $buf;
    }
}

sub _read_exact {
    my ($self, $n) = @_;
    while (length($self->{rbuf}) < $n) {
        my $need = $n - length($self->{rbuf});
        $need = $BODY_CHUNK if $need > $BODY_CHUNK;
        my $chunk = $self->_sysread_some($need);
        _throw(connection => 'unexpected EOF from ClickHouse') if !defined $chunk;
        $self->{rbuf} .= $chunk;
    }
    return substr($self->{rbuf}, 0, $n, '');
}

sub _read_line {
    my ($self) = @_;
    while (1) {
        my $i = index($self->{rbuf}, "\n");
        if ($i >= 0) {
            my $line = substr($self->{rbuf}, 0, $i + 1, '');
            $line =~ s/\r?\n\z//;
            return $line;
        }
        my $chunk = $self->_sysread_some($LINE_CHUNK);
        if (!defined $chunk) {
            return undef if $self->{rbuf} eq '';
            my $rest = $self->{rbuf};
            $self->{rbuf} = '';
            $rest =~ s/\r?\n\z//;
            return $rest;
        }
        $self->{rbuf} .= $chunk;
        _throw(protocol => 'HTTP line exceeded 1 MiB') if length($self->{rbuf}) > 1024 * 1024;
    }
}

sub _read_headers {
    my ($self) = @_;
    while (index($self->{rbuf}, "\r\n\r\n") < 0 && index($self->{rbuf}, "\n\n") < 0) {
        my $chunk = $self->_sysread_some($LINE_CHUNK);
        _throw(connection => 'EOF before HTTP headers') if !defined $chunk;
        $self->{rbuf} .= $chunk;
        _throw(protocol => 'HTTP headers exceeded 1 MiB') if length($self->{rbuf}) > 1024 * 1024;
    }
    my $sep = 4;
    my $i = index($self->{rbuf}, "\r\n\r\n");
    if ($i < 0) {
        $i = index($self->{rbuf}, "\n\n");
        $sep = 2;
    }
    my $head = substr($self->{rbuf}, 0, $i + $sep, '');
    my @lines = split /\r?\n/, $head;
    my $status_line = shift @lines // '';
    if ($status_line !~ /\AHTTP\/\d+(?:\.\d+)?\s+(\d{3})\s*(.*)\z/) {
        _throw(protocol => "bad HTTP status line: $status_line");
    }
    my ($code, $reason) = ($1 + 0, $2);
    if ($code == 100) {
        return $self->_read_headers;
    }
    my %h;
    my $last;
    for my $line (@lines) {
        next if $line eq '';
        if ($line =~ /\A[ \t]/ && defined $last) {
            $h{$last} .= ' ' . $line;
            next;
        }
        my ($k, $v) = split /:\s*/, $line, 2;
        next if !defined $k || !defined $v;
        $k = lc $k;
        if (exists $h{$k}) { $h{$k} .= ', ' . $v; }
        else { $h{$k} = $v; }
        $last = $k;
    }
    return ($code, $reason, \%h);
}

sub _is_conn_error {
    my ($err) = @_;
    return 0 unless ref $err && $err->isa('DBD::ClickHouse::HTTP::Error');
    return $err->{kind} && $err->{kind} =~ /\A(?:connect|connection|timeout)\z/;
}

sub _throw {
    my ($kind, $message) = @_;
    die DBD::ClickHouse::HTTP::Error->new(kind => $kind, message => $message);
}

package DBD::ClickHouse::HTTP::Error;

use overload '""' => sub { $_[0]{message} . "\n" }, fallback => 1;

sub new {
    my ($class, %a) = @_;
    return bless \%a, $class;
}

sub kind    { $_[0]{kind} }
sub message { $_[0]{message} }

package DBD::ClickHouse::HTTP::Stream;

sub _new {
    my ($class, %o) = @_;
    my $headers = $o{headers} || {};
    my $te = lc($headers->{'transfer-encoding'} || '');
    my $ce = lc($headers->{'content-encoding'} || '');
    my $conn = lc($headers->{connection} || '');
    my $self = bless \%o, $class;
    if ($te =~ /\bchunked\b/) {
        $self->{mode} = 'chunked';
        $self->{chunk_left} = 0;
    }
    elsif (defined $headers->{'content-length'} && $headers->{'content-length'} =~ /\A\d+\z/) {
        $self->{mode} = 'length';
        $self->{left} = $headers->{'content-length'} + 0;
        $self->{done} = 1 if $self->{left} == 0;
    }
    else {
        $self->{mode} = 'eof';
    }
    $self->{close_after} = ($conn =~ /\bclose\b/ || $self->{mode} eq 'eof') ? 1 : 0;
    if ($ce =~ /\bzstd\b/) {
        DBD::ClickHouse::HTTP::require_zstd();
        $self->{zstd_mode} = 1;
    }
    elsif ($ce =~ /\bgzip\b/) {
        my ($inf, $status) = Compress::Raw::Zlib::Inflate->new(
            WindowBits   => Compress::Raw::Zlib::WANT_GZIP() + Compress::Raw::Zlib::MAX_WBITS(),
            AppendOutput => 1,
            ConsumeInput => 1,
        );
        DBD::ClickHouse::HTTP::_throw(protocol => "gzip decoder init failed ($status)")
            unless $inf;
        $self->{inflate} = $inf;
        $self->{zbuf} = '';
    }

    return $self;
}

sub status  { $_[0]{status} }
sub reason  { $_[0]{reason} }
sub headers { $_[0]{headers} }

sub read_all {
    my ($self) = @_;
    my $body = '';
    while (1) {
        my $chunk = $self->read_chunk;
        last if !defined $chunk;
        $body .= $chunk;
    }
    return $body;
}

sub read_chunk {
    my ($self) = @_;
    return undef if $self->{finished} && $self->{done};
    if ($self->{zstd_mode}) {
        return $self->_read_zstd;
    }
    if ($self->{inflate}) {
        return $self->_read_inflated;
    }
    return $self->_read_plain;
}

sub _read_plain {
    my ($self) = @_;
    return undef if $self->{done} && $self->{mode} ne 'chunked';
    my $client = $self->{client};
    if ($self->{mode} eq 'length') {
        return undef if !$self->{left};
        my $n = $self->{left} > $BODY_CHUNK ? $BODY_CHUNK : $self->{left};
        my $data = $client->_read_exact($n);
        $self->{left} -= length $data;
        $self->{done} = 1 if $self->{left} <= 0;
        return $data;
    }
    if ($self->{mode} eq 'chunked') {
        return $self->_read_one_chunk;
    }
    if (length($client->{rbuf})) {
        my $data = $client->{rbuf};
        $client->{rbuf} = '';
        return $data;
    }
    my $data = $client->_sysread_some($BODY_CHUNK);
    if (!defined $data) {
        $self->{done} = 1;
        return undef;
    }
    return $data;
}

sub _read_one_chunk {
    my ($self) = @_;
    my $client = $self->{client};
    if ($self->{chunks_done}) {
        $self->{done} = 1;
        return undef;
    }
    if (!$self->{chunk_left}) {
        my $line = $client->_read_line;
        DBD::ClickHouse::HTTP::_throw(protocol => 'truncated chunked body')
            if !defined $line;
        $line =~ s/;.*\z//;
        $line =~ s/\s+\z//;
        DBD::ClickHouse::HTTP::_throw(protocol => "bad chunk size '$line'")
            unless $line =~ /\A[0-9A-Fa-f]+\z/;
        my $size = hex $line;
        if ($size == 0) {
            while (1) {
                my $trailer = $client->_read_line;
                last if !defined $trailer || $trailer eq '';
            }
            $self->{chunks_done} = 1;
            $self->{done} = 1;
            return undef;
        }
        $self->{chunk_left} = $size;
    }
    my $n = $self->{chunk_left} > $BODY_CHUNK ? $BODY_CHUNK : $self->{chunk_left};
    my $data = $client->_read_exact($n);
    $self->{chunk_left} -= length $data;
    if ($self->{chunk_left} == 0) {
        my $crlf = $client->_read_exact(2);
        DBD::ClickHouse::HTTP::_throw(protocol => 'chunk is missing its trailing CRLF')
            unless $crlf eq "\r\n";
    }
    return $data;
}

sub _read_inflated {
    my ($self) = @_;
    return undef if $self->{zdone} && ($self->{zbuf} // '') eq '';
    my $out = '';
    my $guard = 0;
    while ($out eq '' && !$self->{zdone} && $guard++ < 100000) {
        if (($self->{zbuf} // '') eq '') {
            my $in = $self->_read_plain;
            if (!defined $in) {
                $self->{zdone} = 1;
                last;
            }
            $self->{zbuf} = $in;
        }
        my $status = $self->{inflate}->inflate($self->{zbuf}, $out);
        my $ok = $status == Compress::Raw::Zlib::Z_OK()
            || $status == Compress::Raw::Zlib::Z_STREAM_END()
            || $status == Compress::Raw::Zlib::Z_BUF_ERROR();
        DBD::ClickHouse::HTTP::_throw(protocol => "gzip inflate failed ($status)")
            unless $ok;
        $self->{zdone} = 1 if $status == Compress::Raw::Zlib::Z_STREAM_END();
    }
    return undef if $out eq '';
    return $out;
}

sub _read_zstd {
    my ($self) = @_;
    if ($self->{zdone}) {
        return undef;
    }
    if (!$self->{unzstd}) {
        my $first;
        while (1) {
            my $in = $self->_read_plain;
            if (!defined $in) {
                $self->{zdone} = 1;
                return undef;
            }
            if ($in ne '') {
                $first = $in;
                last;
            }
        }
        my $fh = Symbol::gensym();
        tie *$fh, 'DBD::ClickHouse::HTTP::PullFH', $first, sub {
            return $self->_read_plain;
        };
        my $uz = IO::Uncompress::UnZstd->new(
            $fh,
            Transparent => 0,
            MultiStream => 1,
            Strict      => 1,
        );
        if (!$uz) {
            $self->{zdone} = 1;
            DBD::ClickHouse::HTTP::_throw(
                protocol => "zstd decoder init failed: $IO::Uncompress::UnZstd::UnZstdError"
            );
        }
        $self->{unzstd} = $uz;
        $self->{zstd_fh} = $fh;
    }
    my $out = '';
    my $n = $self->{unzstd}->read($out, 65536);
    if (!defined $n || $n < 0) {
        $self->{zdone} = 1;
        DBD::ClickHouse::HTTP::_throw(
            protocol => "zstd decompress failed: $IO::Uncompress::UnZstd::UnZstdError"
        );
    }
    if ($n == 0) {
        $self->{zdone} = 1;
        return undef;
    }
    return $out;
}

package DBD::ClickHouse::HTTP::PullFH;

sub TIEHANDLE {
    my ($class, $initial, $cb) = @_;
    return bless {
        buf => (defined $initial ? $initial : ''),
        cb  => $cb,
        eof => 0,
    }, $class;
}

sub READ {
    my ($self, undef, $len, $offset) = @_;
    $offset ||= 0;
    while (length($self->{buf}) < $len && !$self->{eof}) {
        my $chunk = $self->{cb}->();
        if (!defined $chunk) {
            $self->{eof} = 1;
            last;
        }
        if ($chunk ne '') {
            $self->{buf} .= $chunk;
        }
    }
    my $avail = length($self->{buf});
    my $take = $avail < $len ? $avail : $len;
    if ($take == 0) {
        return 0;
    }
    my $data = substr($self->{buf}, 0, $take, '');
    if ($offset > 0) {
        $_[1] = '' if !defined $_[1];
        substr($_[1], $offset) = $data;
    }
    else {
        $_[1] = $data;
    }
    return $take;
}

sub BINMODE { return 1; }
sub CLOSE   { return 1; }

package DBD::ClickHouse::HTTP::Stream;

sub finish {
    my ($self) = @_;
    return if $self->{finished};
    $self->{finished} = 1;
    my $client = $self->{client} or return;
    if ($self->{done} && !$self->{close_after} && ($client->{rbuf} // '') eq '') {
        $client->{busy} = 0;
        return;
    }
    $client->_drop;
}

sub abort {
    my ($self) = @_;
    return if $self->{finished};
    $self->{finished} = 1;
    $self->{client}->_drop if $self->{client};
}

sub DESTROY {
    my ($self) = @_;
    return if $self->{finished};
    return if ${^GLOBAL_PHASE} && ${^GLOBAL_PHASE} eq 'DESTRUCT';
    eval { $self->abort };
}

1;

__END__

=head1 NAME

DBD::ClickHouse::HTTP - minimal HTTP/1.1 client used by DBD::ClickHouse

=head1 DESCRIPTION

A small keep-alive HTTP client with chunked transfer, gzip, optional zstd
via L<IO::Compress::Zstd>, connect and read timeouts, and optional TLS via
L<IO::Socket::SSL>. It exists so result
rows can be pulled off the socket without buffering the whole response.

=cut
