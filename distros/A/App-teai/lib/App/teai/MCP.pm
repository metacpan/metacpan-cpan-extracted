package App::teai::MCP;
use v5.36;
use EV;
use Cpanel::JSON::XS ();
use Cpanel::JSON::XS::Type ();
use Fcntl qw(F_GETFL F_SETFL O_NONBLOCK);
use IO::Handle ();

our $VERSION = '0.08';

my $MAX_LINE = 4 * 1024 * 1024;
my $CHUNK = 65536;
my $DRAIN = 2;
my $HIGH = 1024 * 1024;
my $LOW = 256 * 1024;
my $CLIP = 80;
my $LATEST = '2025-11-25';
my %LEGACY = map { $_ => 1 } qw(2024-11-05 2025-03-26 2025-06-18 2025-11-25);
my @MODERN = ('2026-07-28');
my $VERSION_KEY = 'io.modelcontextprotocol/protocolVersion';
my %SIGNAL_EXIT = (INT => 130, TERM => 143, HUP => 129);

my $WIRE = Cpanel::JSON::XS->new->utf8->canonical;
my $TEXT = Cpanel::JSON::XS->new->canonical;

my %TYPE_NAME = (
    Cpanel::JSON::XS::Type::JSON_TYPE_BOOL()   => 'boolean',
    Cpanel::JSON::XS::Type::JSON_TYPE_INT()    => 'integer',
    Cpanel::JSON::XS::Type::JSON_TYPE_FLOAT()  => 'number',
    Cpanel::JSON::XS::Type::JSON_TYPE_STRING() => 'string',
    Cpanel::JSON::XS::Type::JSON_TYPE_NULL()   => 'null',
);

my %METHOD = (
    'initialize'      => \&_initialize,
    'ping'            => sub ($self, $req) { $self->_result($req, {}) },
    'tools/list'      => \&_tools_list,
    'tools/call'      => \&_tools_call,
    'server/discover' => \&_discover,
);

sub new ($class, %o) {
    my $server = $o{server} // {};
    my $log = $o{log} // \*STDERR;
    $log->autoflush(1);
    return bless {
        tools => $o{tools} // {},
        fallback => $o{fallback},
        in => $o{in} // \*STDIN,
        out => $o{out} // \*STDOUT,
        log => $log,
        info => { name => '' . ($server->{name} // 'teai'), version => '' . ($server->{version} // $VERSION) },
    }, $class;
}

sub _json_type ($t) {
    return 'object' if ref $t eq 'HASH';
    return 'array' if ref $t eq 'ARRAY';
    return defined $t ? $TYPE_NAME{$t} // 'unknown' : 'unknown';
}

sub _is_string ($t) { _json_type($t) eq 'string' }

sub _is_id ($t) { my $n = _json_type($t); $n eq 'string' || $n eq 'integer' || $n eq 'number' }

sub _id_key ($id, $t) {
    my $copy = $id;
    return _is_string($t) ? "s:$copy" : 'n:' . (0 + $copy);
}

sub _label ($v) {
    return '-' unless defined $v && !ref $v;
    my $copy = $v;
    $copy = substr($copy, 0, 64) =~ s/[^\w.:\/-]/?/gr;
    return length $copy ? $copy : '-';
}

sub clip ($v) { length $v > $CLIP ? substr($v, 0, $CLIP - 3) . "..." : $v }

sub _nonblock ($fh) {
    my $fl = fcntl $fh, F_GETFL, 0;
    fcntl $fh, F_SETFL, $fl | O_NONBLOCK if defined $fl;
    return $fl;
}

sub run ($self) {
    local $SIG{PIPE} = 'IGNORE';
    my ($in, $out) = @$self{qw(in out)};
    binmode $_ for $in, $out;
    my %flags = (in => _nonblock($in), out => _nonblock($out));
    @$self{qw(ibuf scan skip calls queue later holds seq queued)} = ('', 0, 0, {}, [], [], 0, 0, 0);
    my $w = $self->{w} = {};
    $w->{read} = EV::io $in, EV::READ, sub { $self->_on_read };
    $w->{write} = EV::io_ns $out, EV::WRITE, sub { $self->_on_write };
    for my $sig (sort keys %SIGNAL_EXIT) {
        next if $sig eq 'HUP' && ($SIG{HUP} // '') eq 'IGNORE';
        $w->{$sig} = EV::signal $sig, sub { $self->_stop($SIGNAL_EXIT{$sig}) };
    }
    EV::run(EV::RUN_ONCE()) until $self->{overdue} || $self->_quiet;
    $w->{$_}->stop for qw(read write);
    $self->_finish($_, 0, 'cancelled') for $self->_calls;
    $self->_run_later;
    if ($self->{holds}) {
        my $up;
        $w->{settle} = EV::timer $DRAIN, 0, sub { $up = 1 };
        EV::run(EV::RUN_ONCE()) until $up || !$self->{holds};
    }
    %$w = ();
    delete @$self{qw(w calls queue later)};
    for my $k (keys %flags) {
        fcntl $self->{$k}, F_SETFL, $flags{$k} if defined $flags{$k};
    }
    return $self->{code};
}

sub _quiet ($self) {
    defined $self->{code} && !%{ $self->{calls} } && !@{ $self->{queue} } && !@{ $self->{later} } && !$self->{holds};
}

sub _calls ($self) { sort { $a->{seq} <=> $b->{seq} } values %{ $self->{calls} } }

sub _say ($self, $text) { print { $self->{log} } "teai mcp: $text\n" }

sub _stop ($self, $code) {
    return if defined $self->{code};
    $self->{code} = $code;
    $self->_reading;
    $self->{w}{drain} = EV::timer $DRAIN, 0, sub { $self->{overdue} = 1 };
    $self->_cancel($_) for grep { $_->{state} eq 'running' } $self->_calls;
}

sub _reading ($self) {
    my $w = $self->{w} or return;
    if (defined $self->{code} || $self->{eof} || $self->{full} || $self->{paused}) {
        $w->{read}->stop;
        return;
    }
    $w->{read}->start;
    return unless $self->{backlog};
    $w->{backlog} //= EV::timer 0, 0, sub {
        delete $w->{backlog};
        $self->_feed('') unless defined $self->{code};
    };
}

sub _on_read ($self) {
    return $self->_feed('') if $self->{backlog};
    my $chunk;
    my $n = sysread $self->{in}, $chunk, $CHUNK;
    if (!defined $n) {
        return if $!{EAGAIN} || $!{EWOULDBLOCK} || $!{EINTR};
        $self->_say("read failed: $!");
        $self->{eof} = 1;
        return $self->_stop(3);
    }
    return $self->_eof unless $n;
    $self->_feed($chunk);
}

sub _feed ($self, $chunk) {
    if ($self->{skip}) {
        my $i = index $chunk, "\n";
        return if $i < 0;
        substr $chunk, 0, $i + 1, '';
        $self->{skip} = 0;
    }
    $self->{ibuf} .= $chunk;
    while ((my $i = index $self->{ibuf}, "\n", $self->{scan}) >= 0) {
        return $self->{backlog} = 1 if $self->{full} || $self->{paused};
        my $line = substr $self->{ibuf}, 0, $i + 1, '';
        $self->{scan} = 0;
        chop $line;
        if (length $line > $MAX_LINE) { $self->_too_long }
        else { $self->_line($line) }
        return if defined $self->{code};
    }
    $self->{backlog} = 0;
    $self->{scan} = length $self->{ibuf};
    return if $self->{scan} <= $MAX_LINE;
    @$self{qw(ibuf scan skip)} = ('', 0, 1);
    $self->_too_long;
}

sub _too_long ($self) { $self->_error(undef, -32600, 'Invalid Request: line longer than 4 MiB') }

sub _eof ($self) {
    $self->{eof} = 1;
    $self->_reading;
    my $rest = $self->{skip} ? '' : $self->{ibuf};
    @$self{qw(ibuf scan skip)} = ('', 0, 0);
    $self->_line($rest) if length $rest;
    $self->_stop(0);
}

sub _line ($self, $line) {
    return unless $line =~ /\S/;
    my ($msg, $types);
    return $self->_error(undef, -32700, 'Parse error') unless eval { $msg = $WIRE->decode($line, $types); 1 };
    return $self->_error(undef, -32600, 'Invalid Request') unless ref $msg eq 'HASH';
    my $has_id = exists $msg->{id};
    my $id_ok = $has_id && _is_id($types->{id});
    return if $has_id && !exists $msg->{method} && (exists $msg->{result} || exists $msg->{error});
    return $self->_error($id_ok ? $msg->{id} : undef, -32600, 'Invalid Request')
        unless _is_string($types->{jsonrpc}) && $msg->{jsonrpc} eq '2.0'
        && _is_string($types->{method}) && (!$has_id || $id_ok);
    my $params = $msg->{params};
    my $req = {
        id => $msg->{id},
        id_type => $types->{id},
        method => $msg->{method},
        params => ref $params eq 'HASH' ? $params : undef,
        types => ref $types->{params} eq 'HASH' ? $types->{params} : {},
    };
    return $self->_notification($req) unless $has_id;
    my $meta = $req->{params} && $req->{params}{_meta};
    if (ref $meta eq 'HASH' && exists $meta->{$VERSION_KEY}) {
        my $v = $meta->{$VERSION_KEY};
        my $mt = ref $req->{types}{_meta} eq 'HASH' ? $req->{types}{_meta}{$VERSION_KEY} : undef;
        return $self->_error($req->{id}, -32022, 'Unsupported protocol version',
            { supported => [@MODERN], requested => defined $v ? clip(ref $v ? $TEXT->encode($v) : $v) : undef })
            unless _is_string($mt) && grep { $v eq $_ } @MODERN;
        $req->{modern} = 1;
    }
    my $h = $METHOD{ $req->{method} } or return $self->_error($req->{id}, -32601, 'Method not found');
    $self->$h($req);
}

sub _notification ($self, $req) {
    return unless $req->{method} eq 'notifications/cancelled' && $req->{params};
    my $rid = $req->{params}{requestId};
    return unless _is_id($req->{types}{requestId});
    my $call = $self->{calls}{ _id_key($rid, $req->{types}{requestId}) } or return;
    $self->_cancel($call);
}

sub _result ($self, $req, $result) {
    $result->{resultType} = 'complete' if $req->{modern};
    $self->_send({ jsonrpc => '2.0', id => $req->{id}, result => $result });
}

sub _error ($self, $id, $code, $message, $data = undef) {
    $self->_send({
        jsonrpc => '2.0', id => $id,
        error => { code => $code, message => $message, (defined $data ? (data => $data) : ()) },
    });
}

sub _initialize ($self, $req) {
    my $p = $req->{params} // {};
    my $want = $p->{protocolVersion};
    my $v = _is_string($req->{types}{protocolVersion}) && $LEGACY{$want} ? "$want" : $LATEST;
    $self->_result($req, { protocolVersion => $v, capabilities => { tools => {} }, serverInfo => { %{ $self->{info} } } });
}

sub _discover ($self, $req) {
    $self->_send({ jsonrpc => '2.0', id => $req->{id}, result => {
        resultType => 'complete',
        supportedVersions => [@MODERN],
        capabilities => { tools => {} },
        _meta => { 'io.modelcontextprotocol/serverInfo' => { %{ $self->{info} } } },
        ttlMs => 0,
        cacheScope => 'private',
    } });
}

sub _tools_list ($self, $req) {
    my $t = $self->{tools};
    my @tools = map {
        { name => $_, description => $t->{$_}{description} // '', inputSchema => $t->{$_}{schema} // { type => 'object' } }
    } sort keys %$t;
    $self->_result($req, { tools => \@tools, ($req->{modern} ? (ttlMs => 0, cacheScope => 'private') : ()) });
}

sub _type_ok ($want, $have, $value) {
    return 1 if $want eq $have;
    return 1 if $want eq 'number' && $have eq 'integer';
    return 1 if $want eq 'integer' && $have eq 'number' && $value == int $value;
    return 0;
}

sub _check ($schema, $value, $type, $path) {
    return undef unless ref $schema eq 'HASH';
    my $have = _json_type($type);
    if (defined(my $want = $schema->{type})) {
        my @want = ref $want eq 'ARRAY' ? @$want : ($want);
        return "$path must be " . join(' or ', @want) unless grep { _type_ok($_, $have, $value) } @want;
    }
    if ($have eq 'object') {
        my $props = ref $schema->{properties} eq 'HASH' ? $schema->{properties} : {};
        for my $k (ref $schema->{required} eq 'ARRAY' ? @{ $schema->{required} } : ()) {
            return "$path.$k is required" unless exists $value->{$k};
        }
        my $extra = exists $schema->{additionalProperties} && !$schema->{additionalProperties};
        for my $k (sort keys %$value) {
            if (!$props->{$k}) {
                return "$path." . clip($k) . " is not allowed" if $extra;
                next;
            }
            my $e = _check($props->{$k}, $value->{$k}, $type->{$k}, "$path.$k");
            return $e if defined $e;
        }
    }
    elsif ($have eq 'array' && ref $schema->{items} eq 'HASH') {
        for my $i (0 .. $#$value) {
            my $e = _check($schema->{items}, $value->[$i], $type->[$i], "$path\[$i]");
            return $e if defined $e;
        }
    }
    return undef;
}

sub _tools_call ($self, $req) {
    my ($p, $pt) = @$req{qw(params types)};
    my $name = $p ? $p->{name} : undef;
    my $reject = sub ($why) {
        $self->_say('tools/call ' . _label($name) . ' id=' . _label($req->{id}) . ' error');
        $self->_error($req->{id}, -32602, "Invalid params: $why");
    };
    return $reject->('params must be an object') unless $p;
    return $reject->('name must be a string') unless _is_string($pt->{name});
    my $tool = $self->{tools}{$name} // $self->{fallback};
    return $reject->("unknown tool " . clip($name)) unless ref $tool eq 'HASH' && ref $tool->{call} eq 'CODE';
    my $args = $p->{arguments};
    my $at = $pt->{arguments};
    if (!defined $args) { ($args, $at) = ({}, {}) }
    my $why = _check({ %{ $tool->{schema} // {} }, type => 'object' }, $args, $at, 'arguments');
    return $reject->($why) if defined $why;
    my $key = _id_key($req->{id}, $req->{id_type});
    return $self->_error($req->{id}, -32600, 'Invalid Request: duplicate id in flight') if $self->{calls}{$key};

    my $call = {
        id => $req->{id}, key => $key, seq => ++$self->{seq}, name => $name, label => _label($req->{id}),
        modern => $req->{modern}, state => 'running',
    };
    my $ctx = $call->{ctx} = {
        envelope => 1 + length $WIRE->encode({ jsonrpc => '2.0', id => $req->{id}, result => {
            content => [{ type => 'text', text => '' }], ($req->{modern} ? (resultType => 'complete') : ()),
        } }),
    };
    my $done = sub ($obj = undef, $text = undef) {
        return if $call->{done}++;
        $self->_done($call, $obj, $text);
    };
    $ctx->{done} = $done;
    $ctx->{hold} = sub { App::teai::MCP::Hold->new(\$self->{holds}) };
    $self->{calls}{$key} = $call;
    $self->_tool_code($call, 'call', $tool->{call}, $args, $ctx) or $done->(undef, 'internal error');
    $self->_on_cancel($call) if $call->{cancelled} && !$call->{done};
}

sub _tool_code ($self, $call, $what, $code, @args) {
    $self->{paused}++;
    $self->_reading;
    my $ok = eval { $code->(@args); 1 };
    $self->{paused}--;
    $self->_reading;
    $self->_say("$call->{name} $what died (id=$call->{label})") unless $ok;
    return $ok;
}

sub _done ($self, $call, $obj, $text) {
    return $self->_finish($call, 0, 'cancelled') if $call->{cancelled} || $call->{finished} || $self->{dead};
    my $result;
    if (defined $obj) {
        my $json = eval { $TEXT->encode($obj) };
        if (defined $json) { $result = { content => [{ type => 'text', text => $json }] } }
        else { $text = 'internal error: result not encodable'; $call->{substituted} = 1 }
    }
    $result //= { content => [{ type => 'text', text => defined $text ? "$text" : 'error' }], isError => Cpanel::JSON::XS::true() };
    $result->{resultType} = 'complete' if $call->{modern};
    $call->{outcome} = $result->{isError} ? 'error' : 'ok';
    $call->{state} = 'queued';
    $self->_send({ jsonrpc => '2.0', id => $call->{id}, result => $result }, $call);
}

sub _send ($self, $msg, $call = undef) {
    if ($self->{dead}) {
        $self->_finish($call, 0, 'cancelled') if $call;
        return;
    }
    my $line = eval { $WIRE->encode($msg) } // do {
        @$call{qw(substituted outcome)} = (1, 'error') if $call;
        $WIRE->encode({ jsonrpc => '2.0', id => $msg->{id}, error => { code => -32603, message => 'Internal error' } });
    };
    my $entry = { line => "$line\n", off => 0, call => $call };
    $call->{entry} = $entry if $call;
    push @{ $self->{queue} }, $entry;
    $self->{queued} += length $entry->{line};
    if (!$self->{full} && $self->{queued} > $HIGH) {
        $self->{full} = 1;
        $self->_reading;
    }
    $self->{w}{write}->start;
}

sub _unqueue ($self, $n) {
    $self->{queued} -= $n;
    return unless $self->{full} && $self->{queued} < $LOW;
    $self->{full} = 0;
    $self->_reading;
}

sub _on_write ($self) {
    my $q = $self->{queue};
    while (my $e = $q->[0]) {
        my $n = syswrite $self->{out}, $e->{line}, length($e->{line}) - $e->{off}, $e->{off};
        if (!defined $n) {
            return if $!{EAGAIN} || $!{EWOULDBLOCK} || $!{EINTR};
            return $self->_fatal("$!");
        }
        $e->{off} += $n;
        $self->_unqueue($n);
        return if $e->{off} < length $e->{line};
        shift @$q;
        $self->_finish($e->{call}, $e->{call}{substituted} ? 0 : 1, $e->{call}{outcome}) if $e->{call};
    }
    $self->{w}{write}->stop;
}

sub _fatal ($self, $err) {
    $self->{dead} = 1;
    $self->{w}{write}->stop;
    $self->_say("write failed: $err");
    $self->{queued} = 0;
    for my $e (splice @{ $self->{queue} }) {
        $self->_finish($e->{call}, 0, 'cancelled') if $e->{call};
    }
    $self->{code} = 3 if defined $self->{code} && $self->{code} == 0;
    $self->_stop(3);
}

sub _cancel ($self, $call) {
    return if $call->{finished};
    if ($call->{state} eq 'running') {
        $call->{cancelled}++;
        return $self->_on_cancel($call);
    }
    my $e = $call->{entry};
    if ($e->{off}) { $e->{call} = undef }
    else {
        @{ $self->{queue} } = grep { $_ != $e } @{ $self->{queue} };
        $self->_unqueue(length $e->{line});
    }
    $self->_finish($call, 0, 'cancelled');
}

sub _on_cancel ($self, $call) {
    my $cb = $call->{ctx} && $call->{ctx}{on_cancel};
    return unless ref $cb eq 'CODE' && !$call->{cancel_called}++;
    $self->_tool_code($call, 'on_cancel', $cb);
}

sub _finish ($self, $call, $ok, $outcome) {
    return if $call->{finished}++;
    delete $self->{calls}{ $call->{key} };
    delete $call->{entry};
    $self->_say("tools/call $call->{name} id=$call->{label} $outcome");
    my $ctx = delete $call->{ctx};
    push @{ $self->{later} }, sub {
        my $cb = $ctx->{on_written};
        $self->_tool_code($call, 'on_written', $cb, $ok) if ref $cb eq 'CODE';
        delete @$ctx{qw(on_written on_cancel)};
    };
    $self->{w}{later} //= EV::timer 0, 0, sub { $self->_run_later };
}

sub _run_later ($self) {
    delete $self->{w}{later} if $self->{w};
    while (my $cb = shift @{ $self->{later} }) { $cb->() }
}

package # hide
    App::teai::MCP::Hold;
use v5.36;

sub new ($class, $count) {
    $$count++;
    return bless { count => $count }, $class;
}

sub DESTROY ($self) { ${ $self->{count} }-- }

1;
__END__

=head1 NAME

App::teai::MCP - stdio MCP server core, transport only

=head1 DESCRIPTION

Speaks newline-delimited JSON-RPC 2.0 and knows nothing about mail.
C<teai mcp> builds it with L<App::teai::MCP::Tools>; see
L<App::teai/mcp>.

=over 4

=item C<new($class, %o)>

C<tools> (name to C<{description, schema, call}>); C<fallback> (never
listed, answers unknown tool names); C<in>, C<out> (STDIN, STDOUT);
C<log> (STDERR); C<server> (C<{name, version}>, defaults C<teai> and
this module's version).

=item C<run($self)>

Serves inside the EV loop. Returns 0 at stdin EOF; 130, 143 or 129 on
INT, TERM or HUP (HUP left alone when ignored); 3 on a failed read or
write.

=item C<clip($v)>

C<$v> cut to 80 characters for error messages.

=back

=head2 Protocol

Tools capability only: C<initialize> (versions 2024-11-05 to
2025-11-25), C<server/discover> (2026-07-28), C<ping>,
C<tools/list>, C<tools/call>. Lines over 4 MiB are dropped (error
-32600). Each C<tools/call> logs C<teai mcp: tools/call NAME id=ID
ok|error|cancelled>. Stdin pauses while a tool runs and while over 1
MiB of responses waits.

=head2 Tools

Arguments are checked against C<schema> before C<call>; a mismatch is
error -32602. C<$ctx> holds C<done> (once: hash ref for the result,
C<(undef, $text)> for a tool error), C<envelope> (line bytes besides
the result text), C<on_written> (once the line is out: 1, else 0),
C<on_cancel> (set synchronously in C<call>; once on cancel, EOF,
signal or failed write while C<done> is pending) and C<hold> (a guard
shutdown waits at most 2 + 2 seconds for).

=head1 AUTHOR


vividsnow

=head1 LICENSE

Same terms as Perl itself.

=cut
