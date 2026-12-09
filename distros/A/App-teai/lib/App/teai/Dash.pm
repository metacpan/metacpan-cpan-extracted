package App::teai::Dash;
use v5.36;
use Cpanel::JSON::XS ();
use Digest::SHA ();
use Encode ();
use EV;
use Fcntl qw(O_WRONLY O_CREAT O_EXCL);
use Scalar::Util ();
use App::teai::Err;
use App::teai::Bus ();
use App::teai::Config ();
use App::teai::Presence ();
use App::teai::Wire ();

our $VERSION = '0.09';
our @PAGES = qw(App::teai::Dash::Sessions App::teai::Dash::Mail App::teai::Dash::Threads App::teai::Dash::Rounds);

my $MAX_BODY = 4194304;
my $READ_TIMEOUT = 30;
my $POLL = 5;
my $KEEPALIVE = 15;
my $SHUTDOWN_BOUND = 2;
my $RESCAN = 1;
my $PREVIEW = 160;
my $RETRY_MS = 2000;
my $RESULT_TTL = 600;
my $RESULT_MAX = 100;
my %EXIT = (INT => 130, TERM => 143);
my $CSP = "default-src 'self'; frame-ancestors 'none'; form-action 'self'";
my @SECURE = (
    'Cache-Control' => 'no-store', 'Content-Security-Policy' => $CSP,
    'Referrer-Policy' => 'no-referrer', 'X-Content-Type-Options' => 'nosniff',
);
my $JSON = Cpanel::JSON::XS->new->utf8->canonical;
my %ESC = ('&' => '&amp;', '<' => '&lt;', '>' => '&gt;', '"' => '&quot;', "'" => '&#39;');
my $LISTEN = qr/\A(\[[^\]]*\]|[^:\[\]]+):([0-9]{1,5})\z/;
my $IPV4 = qr/\A([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\z/;

my $APP_JS = <<'JS';
(function () {
  'use strict';
  var list = document.getElementById('events');
  var watch = document.body.getAttribute('data-watch') || '';
  var slow = watch === 'any' || watch.indexOf('thread:') === 0;
  var loaded = Date.now();
  var touched = false, timer = null, es = null, hiddenAt = document.hidden ? Date.now() : 0;
  document.addEventListener('input', function () { touched = true; });
  function busy() {
    var a = document.activeElement;
    return touched || !!(a && /^(INPUT|TEXTAREA|SELECT|BUTTON)$/.test(a.tagName));
  }
  function wanted(type, d) {
    if (watch === 'any') return type === 'msg';
    if (watch === 'presence') return type === 'presence';
    if (watch.indexOf('thread:') === 0) return type === 'msg' && d.thread === watch.slice(7);
    if (watch.indexOf('to:') === 0) return type === 'msg' && d.to === watch.slice(3);
    return false;
  }
  function seen(type, d, text) {
    if (list) {
      var li = document.createElement('li');
      li.textContent = text;
      list.insertBefore(li, list.firstChild);
      while (list.children.length > 20) list.removeChild(list.lastChild);
    }
    if (!wanted(type, d) || timer) return;
    var wait = slow ? Math.max(2000, 10000 - (Date.now() - loaded)) : 2000;
    timer = setTimeout(function () { timer = null; if (!busy()) { close(); location.reload(); } }, wait);
  }
  function open() {
    if (es) return;
    es = new EventSource('/events');
    es.addEventListener('msg', function (e) {
      var d = JSON.parse(e.data);
      seen('msg', d, '#' + d.seq + ' ' + d.time + ' ' + d.from + ' -> ' + d.to + ' ' + d.kind
        + (d.thread ? ' thread=' + d.thread : '') + (d.re ? ' re=' + d.re : '') + ': ' + d.preview);
    });
    es.addEventListener('presence', function (e) {
      var d = JSON.parse(e.data), live = 0;
      Object.keys(d).forEach(function (s) { if (d[s].live && d[s].live.length) live++; });
      seen('presence', d, 'presence: ' + live + ' live');
    });
  }
  function close() {
    if (es) { es.close(); es = null; }
  }
  function refresh() {
    if (watch && !busy()) { close(); location.reload(); return true; }
    return false;
  }
  document.addEventListener('visibilitychange', function () {
    if (document.hidden) { hiddenAt = Date.now(); close(); return; }
    var away = hiddenAt ? Date.now() - hiddenAt : 0;
    hiddenAt = 0;
    if (away > 2000 && refresh()) return;
    open();
  });
  window.addEventListener('pagehide', close);
  window.addEventListener('pageshow', function (e) {
    if (!document.hidden) hiddenAt = 0;
    if (e.persisted && refresh()) return;
    if (!document.hidden) open();
  });
  if (!document.hidden) open();
})();
JS

my $APP_CSS = <<'CSS';
:root { color-scheme: light dark; --fg: #1d1f21; --bg: #fafafa; --muted: #666; --line: #ddd; --accent: #2a6fdb; --warn: #b3261e; }
@media (prefers-color-scheme: dark) { :root { --fg: #e4e4e4; --bg: #17181a; --muted: #9a9a9a; --line: #333; --accent: #7aa7ff; --warn: #ff8a80; } }
body { margin: 0 auto; max-width: 80rem; padding: 0 1rem 2rem; font: 15px/1.45 system-ui, sans-serif; color: var(--fg); background: var(--bg); }
header { display: flex; flex-wrap: wrap; gap: .5rem 2rem; align-items: baseline; justify-content: space-between; border-bottom: 1px solid var(--line); padding: .6rem 0; }
nav a { margin-right: 1rem; color: var(--accent); text-decoration: none; }
a { color: var(--accent); }
h1 { font-size: 1.3rem; }
h2 { font-size: 1.05rem; }
.who, .note, .counts, .head, .pending { color: var(--muted); }
.error { color: var(--warn); font-weight: 600; }
.scroll { overflow-x: auto; }
table { border-collapse: collapse; width: 100%; }
th, td { text-align: left; padding: .3rem .5rem; border-bottom: 1px solid var(--line); vertical-align: top; white-space: nowrap; }
td form { display: inline; }
.head { font: 13px/1.4 ui-monospace, monospace; }
pre { white-space: pre-wrap; overflow-wrap: anywhere; margin: .3rem 0; padding: .5rem; border-left: 3px solid var(--line); }
article { border-bottom: 1px solid var(--line); padding: .4rem 0; }
label { display: block; margin: .5rem 0; }
input[type=text], textarea, select { font: inherit; width: 100%; box-sizing: border-box; padding: .3rem; }
input[type=checkbox] { margin-right: .4rem; }
textarea { min-height: 12rem; }
button { font: inherit; padding: .2rem .8rem; }
footer { margin-top: 2rem; border-top: 1px solid var(--line); color: var(--muted); font-size: 13px; }
footer ol { padding-left: 1.2rem; font-family: ui-monospace, monospace; }
CSS

sub esc ($text) { ($text // '') =~ s/([&<>"'])/$ESC{$1}/gr }

sub _loopback ($addr) {
    return 0 unless defined $addr;
    $addr =~ s/\A::ffff://i;
    return 1 if $addr eq '::1';
    my @o = $addr =~ $IPV4 or return 0;
    return $o[0] == 127 && !grep({ $_ > 255 } @o) ? 1 : 0;
}

sub _listen ($text) {
    my $bad = sub { App::teai::Err::fail(2, "invalid listen address '$text'") };
    my ($host, $port) = $text =~ $LISTEN or $bad->();
    $bad->() if $port > 65535;
    my $bind;
    if (my @o = $host =~ $IPV4) {
        $bad->() if grep { $_ > 255 } @o;
        $bind = join '.', map { $_ + 0 } @o if $o[0] == 127;
    }
    elsif ($host eq '[::1]') { $bind = '::1' }
    elsif (lc $host eq 'localhost') { $bind = '127.0.0.1' }
    App::teai::Err::fail(2, "dash listens on loopback only, not $text") unless defined $bind;
    return ($host, $bind, $port + 0);
}

sub _json ($v) { $JSON->encode($v) =~ s/([<>&'])/sprintf '\\u%04x', ord $1/ger }

sub _secs ($knob, $default) {
    my $v = $ENV{$knob};
    return defined $v && $v =~ /\A(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)\z/ && $v > 0 ? $v : $default;
}

sub _any_loopback () {
    while (1) {
        my $addr = sprintf '127.%d.%d.%d', int rand 256, int rand 256, 1 + int rand 254;
        return "$addr:0" unless $addr eq '127.0.0.1';
    }
}

sub _random_hex ($path = '/dev/urandom') {
    open my $fh, '<:raw', $path or App::teai::Err::fail(3, "cannot read $path: $!");
    my $n = read $fh, my $raw, 16;
    App::teai::Err::fail(3, "cannot read $path: " . (defined $n ? 'short read' : $!)) unless ($n // 0) == 16;
    return unpack 'H32', $raw;
}

sub _log ($e) {
    my ($line) = split /\n/, App::teai::Bus::_text($e);
    print STDERR 'teai: dash callback died: ', $line // '', "\n";
}

sub _read_id ($file) {
    open my $fh, '<', $file or do {
        return undef if $!{ENOENT};
        App::teai::Err::fail(3, "cannot read $file: $!");
    };
    my $n = read $fh, my $text, 256;
    App::teai::Err::fail(3, "cannot read $file: $!") unless defined $n;
    return $text =~ /\A([A-Za-z0-9_-]{1,64})\n?\z/ ? $1 : undef;
}

sub _write_id ($file, $id) {
    my $tmp = "$file.$$.tmp";
    my $line = "$id\n";
    unlink $tmp;
    my $fh;
    my $ok = sysopen($fh, $tmp, O_WRONLY | O_CREAT | O_EXCL, 0600) && chmod(0600, $tmp)
        && (syswrite($fh, $line) // -1) == length $line && close($fh) && rename($tmp, $file);
    return if $ok;
    my $e = "$!";
    unlink $tmp;
    App::teai::Err::fail(3, "cannot write $file: $e");
}

sub _operator ($bus, $project) {
    my $file = App::teai::Config::state_dir() . '/operator';
    my $old = _read_id($file);
    my $attrs = { agent => 'shell', project => $project, role => 'operator' };
    if (defined $old && !$bus->await(sub ($done) { $bus->removed($old, $done) })) {
        my $kept = eval { $bus->await(sub ($done) { own_inbox($bus, $old, $attrs, $done) }) };
        return $old if $kept;
        my $e = $@;
        die $e unless ref $e && eval { $e->isa('App::teai::Err') } && $e->{removed};
    }
    my $new = $bus->await(sub ($done) { $bus->new_session($attrs, $done) });
    _write_id($file, $new);
    print STDERR "teai: the operator session $old was removed; using $new\n" if defined $old;
    return $new;
}

sub own_inbox ($bus, $id, $attrs, $cb) {
    my $set = sub ($what) {
        $bus->set_session_attrs($id, $attrs, sub ($ok, $e = undef) {
            return $cb->(undef, $e) if defined $e;
            return $cb->(1) if $ok;
            $cb->(undef, eval { App::teai::Err::fail(3, "the inbox of the operator session $id went away while it was $what") } // $@);
        });
    };
    $bus->consumer_info($id, sub ($info, $err = undef) {
        return $cb->(undef, $err) if defined $err;
        if ($info) {
            my $have = App::teai::Bus::attrs_of(ref $info->{config} eq 'HASH' ? $info->{config}{metadata} : undef);
            return $cb->(1) unless grep { ($have->{$_} // '') ne ($attrs->{$_} // '') } keys %$attrs;
            return $set->('updated');
        }
        $bus->ensure_consumer($id, sub ($ok, $e = undef) {
            return $cb->(undef, $e) if defined $e;
            $set->('created');
        });
    });
}

sub run (%o) {
    my $listen = $o{listen} // _any_loopback();
    my ($host, $bind, $port) = _listen($listen);
    eval { require Feersum; Feersum->VERSION('1.509'); 1 }
        or App::teai::Err::fail(2, 'dash needs the Feersum module: install Feersum');
    my $project = App::teai::_need_project($o{project});
    require IO::Socket::IP;
    for my $page (@PAGES) {
        (my $file = "$page.pm") =~ s{::}{/}g;
        require $file;
    }
    my $bus = App::teai::Bus->new(%{ $o{config} }, reconnect => 1);
    my $operator = _operator($bus, $project);
    my $sock = IO::Socket::IP->new(LocalHost => $bind, LocalPort => $port, Listen => 128, ReuseAddr => 1)
        or App::teai::Err::fail(3, "cannot listen on $listen: " . ($@ || $!));
    $port = $sock->sockport;
    my $url_host = $bind eq '::1' ? '[::1]' : $bind;
    my $self = bless {
        bus => $bus, operator => $operator, project => $project, port => $port,
        token => _random_hex(), secret => _random_hex(),
        hosts => { map { (lc("$_:$port") => 1) } '127.0.0.1', 'localhost', '[::1]', $url_host, $host },
        clients => {}, client_n => 0, results => {}, result_order => [],
    }, __PACKAGE__;
    $self->{routes} = [
        [ GET => qr{\A/events\z}, sub ($c) { $c->{dash}->_events($c) }, 'local' ],
        [ GET => qr{\A/app\.js\z}, sub ($c) { $c->_static('application/javascript; charset=utf-8', $APP_JS) }, 'local' ],
        [ GET => qr{\A/app\.css\z}, sub ($c) { $c->_static('text/css; charset=utf-8', $APP_CSS) }, 'local' ],
        [ GET => qr{\A/result/([^/]+)\z}, sub ($c, $id) { $c->{dash}->_result($c, $id) }, 'local' ],
        map { $_->routes } @PAGES,
    ];
    Scalar::Util::weaken(my $weak = $self);
    my $f = $self->{feersum} = Feersum->new_instance;
    $f->use_socket($sock);
    $f->request_handler(sub ($req) { $weak->_request($req) if $weak });
    $f->max_body_len($MAX_BODY);
    $f->read_timeout($READ_TIMEOUT);
    $self->_follow('new');
    $self->{poll_t} = EV::timer 0, _secs(TEAI_TEST_DASH_POLL => $POLL), sub { $weak->_poll if $weak };
    my $keep = _secs(TEAI_TEST_DASH_KEEPALIVE => $KEEPALIVE);
    $self->{keep_t} = EV::timer $keep, $keep, sub { $weak->_send(": keepalive\n\n") if $weak };
    for my $name (sort keys %EXIT) {
        $self->{sig}{$name} = EV::signal $name, sub { $weak->_shutdown($EXIT{$name}) if $weak };
    }
    App::teai::_write_stdout("http://$url_host:$port/?t=$self->{token}\n") or App::teai::Err::fail(3, "write failed: $!");
    local $EV::DIED = sub { _log($@) };
    until (defined $self->{exit}) {
        eval { EV::run(EV::RUN_ONCE); 1 } or _log($@);
    }
    return $self->{exit};
}

sub _shutdown ($self, $code) {
    return if $self->{stopping}++;
    $self->{bound_t} = EV::timer $SHUTDOWN_BOUND, 0, sub { $self->{exit} //= $code };
    undef $self->{$_} for qw(poll_t keep_t rescan_t);
    my $scan = delete $self->{scan};
    $scan->cancel if $scan;
    $self->_drop($_) for keys %{ $self->{clients} };
    for my $cb (map { splice @$_ } values %{ delete $self->{closing} // {} }) {
        eval { $cb->(); 1 } or _log($@);
    }
    my $left = 2;
    my $end = sub (@) { $self->{exit} //= $code unless --$left };
    $self->{feersum}->graceful_shutdown($end);
    $self->{bus}->flush($end);
}

sub _cookie ($header, $name) {
    for my $part (split /\s*;\s*/, $header // '') {
        my ($k, $v) = split /=/, $part, 2;
        return $v if defined $v && $k eq $name;
    }
    return undef;
}

sub _same ($given, $want) {
    return 0 unless defined $given && defined $want;
    my ($g, $w) = map { Digest::SHA::sha1(Encode::encode('UTF-8', $_)) } $given, $want;
    return $g eq $w ? 1 : 0;
}

sub _unescape ($s) {
    my $bytes = ($s // '') =~ tr/+/ /r =~ s/%([0-9A-Fa-f]{2})/chr hex $1/ger;
    return (App::teai::Wire::text_in($bytes))[0];
}

sub _form ($s) {
    my %p;
    for my $pair (grep { length } split /&/, $s // '') {
        my ($k, $v) = split /=/, $pair, 2;
        push @{ $p{ _unescape($k) } }, _unescape($v);
    }
    return \%p;
}

sub _body ($req) {
    return '' unless ($req->header('content-type') // '') =~ m{\Aapplication/x-www-form-urlencoded\s*(?:;|\z)}i;
    my $in = $req->input or return '';
    my $body = '';
    while ($in->read(my $chunk, 65536)) { $body .= $chunk }
    $in->close;
    return $body;
}

sub _token_for ($self, $path) { Digest::SHA::sha1_hex(Encode::encode('UTF-8', "$self->{secret} $path")) }

sub _respond ($self, $req, $status, $headers, $bytes) {
    eval { $req->send_response($status, [ @SECURE, @$headers ], \$bytes); 1 };
}

sub _plain ($self, $req, $status, $text, @headers) {
    $self->_respond($req, $status, [ 'Content-Type' => 'text/plain; charset=utf-8', @headers ], $text);
}

sub _request ($self, $req) {
    my ($method, $path) = ($req->method, $req->path);
    return $self->_plain($req, 403, 'forbidden')
        if $self->{stopping} || !_loopback($req->remote_address) || !$self->{hosts}{ lc($req->header('host') // '') };
    if ($method eq 'GET' && $path eq '/' && (my $t = _form($req->query)->{t})) {
        return $self->_plain($req, 403, 'forbidden') unless _same($t->[0], $self->{token});
        return $self->_plain($req, 303, 'see /', Location => '/',
            'Set-Cookie' => "teai_dash_$self->{port}=$self->{token}; Path=/; HttpOnly; SameSite=Lax");
    }
    return $self->_plain($req, 403, 'forbidden')
        unless _same(_cookie($req->header('cookie'), "teai_dash_$self->{port}"), $self->{token});
    my ($route, @caps, %allow);
    for my $r (@{ $self->{routes} }) {
        next unless $path =~ $r->[1];
        my @got = @{^CAPTURE};
        $allow{ $r->[0] } = 1;
        next unless $r->[0] eq $method;
        ($route, @caps) = ($r, @got);
        last;
    }
    return $self->_plain($req, 404, 'not found') unless %allow;
    return $self->_plain($req, 405, 'method not allowed', Allow => join ', ', sort keys %allow) unless $route;
    my $params = _form($method eq 'POST' ? _body($req) : $req->query);
    return $self->_plain($req, 403, 'forbidden')
        if $method eq 'POST' && !_same(($params->{f} // [])->[0], $self->_token_for($path));
    my $c = App::teai::Dash::Ctx->new(dash => $self, req => $req, path => $path, params => $params);
    my $go = sub { eval { $route->[2]->($c, @caps); 1 } or $c->fail($@) };
    return $go->() if $route->[3];
    $self->{bus}->when_up(App::teai::Bus::now(), $go, sub ($e) { $c->fail($e) });
}

sub _layout ($self, $title, $html, $watch) {
    my $nav = join '', map { '<a href="' . esc($_->[1]) . '">' . esc($_->[0]) . '</a>' }
        map { $_->can('nav') ? $_->nav : () } @PAGES;
    my $w = defined $watch ? ' data-watch="' . esc($watch) . '"' : '';
    my $t = esc($title);
    return qq{<!doctype html>\n<html lang="en"><head><meta charset="utf-8">}
        . qq{<meta name="viewport" content="width=device-width, initial-scale=1">}
        . qq{<title>$t - teai dash</title><link rel="stylesheet" href="/app.css"><script src="/app.js" defer></script></head>\n}
        . qq{<body$w><header><nav>$nav</nav><p class="who">operator } . esc($self->{operator})
        . ', project ' . esc($self->{project}) . qq{</p></header>\n<main><h1>$t</h1>\n$html\n</main>\n}
        . qq{<footer><h2>Live</h2><ol id="events"></ol></footer></body></html>\n};
}

sub _prune_results ($self, $now = App::teai::Bus::now()) {
    my ($order, $store) = @$self{qw(result_order results)};
    delete $store->{ shift @$order } while @$order && $now - $store->{ $order->[0] }{at} >= $RESULT_TTL;
    delete $store->{ shift @$order } while @$order > $RESULT_MAX;
}

sub _store_result ($self, $status, $title, $html, $now = App::teai::Bus::now()) {
    my $id = _random_hex();
    $self->{results}{$id} = { status => $status, title => $title, html => $html, at => $now };
    push @{ $self->{result_order} }, $id;
    $self->_prune_results($now);
    return $id;
}

sub _get_result ($self, $id, $now = App::teai::Bus::now()) {
    $self->_prune_results($now);
    return $self->{results}{$id};
}

sub _result ($self, $c, $id) {
    my $r = $self->_get_result($id);
    return $c->page(404, 'Not found', qq{<p>This result has expired or was not found.</p>\n<p><a href="/">sessions</a></p>})
        unless $r;
    $c->page($r->{status}, $r->{title}, $r->{html});
}

sub _events ($self, $c) {
    my $req = $c->{req};
    my $w = $req->start_streaming(200, [ @SECURE, 'Content-Type' => 'text/event-stream; charset=utf-8' ]);
    $c->{done} = 1;
    my $id = ++$self->{client_n};
    $self->{clients}{$id} = $w;
    $self->_poll if keys %{ $self->{clients} } == 1;
    Scalar::Util::weaken(my $weak = $self);
    my $drop = sub { $weak->_drop($id) if $weak };
    $w->on_eof(sub (@) { $drop->() });
    $req->response_guard(App::teai::Dash::Guard->new($drop));
    $w->write("retry: $RETRY_MS\n\n");
}

sub _drop ($self, $id) {
    my $w = delete $self->{clients}{$id} or return;
    eval { $w->close };
}

sub _send ($self, $text) {
    for my $id (sort { $a <=> $b } keys %{ $self->{clients} }) {
        my $w = $self->{clients}{$id} or next;
        eval { $w->write($text); 1 } or $self->_drop($id);
    }
}

sub _follow ($self, $from) {
    Scalar::Util::weaken(my $weak = $self);
    $self->{scan} = $self->{bus}->scan(
        filter => 'teai.>', from => $from, follow => 'forever', label => 'dash',
        record => sub ($r) { $weak->_record($r) if $weak; 0 },
        done => sub ($n, $e = undef) {
            return unless $weak && !$weak->{stopping};
            delete $weak->{scan};
            my $next = defined $weak->{last} ? $weak->{last} + 1 : 'new';
            $weak->{rescan_t} = EV::timer $RESCAN, 0, sub { $weak->_follow($next) if $weak && !$weak->{stopping} };
        },
    );
}

sub _record ($self, $r) {
    $self->{last} = $r->{seq};
    return unless %{ $self->{clients} };
    my $body = $r->{body} // '';
    my %data = (
        bytes => length(Encode::encode('UTF-8', $body)), preview => substr($body =~ s/\s+/ /gr, 0, $PREVIEW),
        map { $_ => $r->{$_} } qw(from kind re seq thread time to via),
    );
    $self->_send("event: msg\nid: $r->{seq}\ndata: " . _json(\%data) . "\n\n");
}

sub _poll ($self) {
    return if $self->{polling} || $self->{stopping};
    if (!%{ $self->{clients} }) { delete $self->{presence}; return }
    $self->{polling} = 1;
    Scalar::Util::weaken(my $weak = $self);
    my $got = sub ($list, $err = undef) {
        return unless $weak;
        $weak->{polling} = 0;
        return if defined $err || $weak->{stopping};
        my %plain = map {
            my $p = $list->{$_};
            ($_ => { %$p, (defined $p->{error} ? (error => App::teai::Bus::_text($p->{error})) : ()) });
        } keys %$list;
        my $now = _json({ map {
            my %p = %{ $plain{$_} };
            delete $p{seen};
            $p{entries} = [ map { my %e = %$_; delete $e{seen}; \%e } @{ $p{entries} } ] if ref $p{entries} eq 'ARRAY';
            ($_ => \%p)
        } keys %plain });
        my $was = $weak->{presence};
        $weak->{presence} = $now;
        $weak->_send("event: presence\ndata: " . _json(\%plain) . "\n\n") if defined $was && $was ne $now;
    };
    return if eval { App::teai::Presence::list($self->{bus}, $got); 1 };
    $self->{polling} = 0;
    _log($@);
}

package # hide
    App::teai::Dash::Guard;
use v5.36;

sub new ($class, $cb) { bless { cb => $cb }, $class }
sub DESTROY ($self) { $self->{cb}->() if ${^GLOBAL_PHASE} ne 'DESTRUCT' }

package App::teai::Dash::Ctx;
use v5.36;

sub new ($class, %a) { bless {%a}, $class }
sub bus ($c) { $c->{dash}{bus} }
sub operator ($c) { $c->{dash}{operator} }
sub project ($c) { $c->{dash}{project} }
sub param ($c, $name) { my $v = $c->{params}{$name}; $v ? $v->[0] : undef }
sub params ($c, $name) { @{ $c->{params}{$name} // [] } }

sub form ($c, $action, $hidden, $inner, $button) {
    my $esc = \&App::teai::Dash::esc;
    return join '', '<form method="post" action="', $esc->($action), '">',
        (map { '<input type="hidden" name="' . $esc->($_) . '" value="' . $esc->($hidden->{$_}) . '">' }
            sort keys %{ $hidden // {} }),
        '<input type="hidden" name="f" value="', $c->{dash}->_token_for($action), '">',
        $inner // '', '<button type="submit">', $esc->($button), '</button></form>';
}

sub page ($c, $status, $title, $html, %o) {
    return if $c->{done}++;
    $c->{dash}->_respond($c->{req}, $status, [ 'Content-Type' => 'text/html; charset=utf-8' ],
        Encode::encode('UTF-8', $c->{dash}->_layout($title, $html, $o{watch})));
}

sub result ($c, $status, $title, $html) {
    return if $c->{done}++;
    my $id = $c->{dash}->_store_result($status, $title, $html);
    $c->{dash}->_plain($c->{req}, 303, "see /result/$id", Location => "/result/$id");
}

sub _fail_page ($err, $html = '') {
    my $code = ref $err && eval { $err->isa('App::teai::Err') } ? App::teai::Err::code($err) : 3;
    my $status = $code == 1 || $code == 2 ? 400 : $code == 4 ? 409 : 502;
    return ($status, 'Error',
        '<p class="error">' . App::teai::Dash::esc('teai: ' . App::teai::Bus::_text($err)) . "</p>\n$html");
}

sub fail ($c, $err, $html = '') { $c->page(_fail_page($err, $html)) }

sub fail_result ($c, $err, $html = '') { $c->result(_fail_page($err, $html)) }

sub fail_after ($c, $err, $html = '') {
    my ($status, $title, $body) = _fail_page($err, $html);
    $status >= 500 ? $c->result($status, $title, $body) : $c->page($status, $title, $body);
}

sub cb ($c, $code) {
    return sub (@args) {
        my $want = wantarray;
        my @r;
        eval { if ($want) { @r = $code->(@args) } else { $r[0] = $code->(@args) } 1 }
            or $c->{done} ? App::teai::Dash::_log($@) : $c->fail($@);
        return $want ? @r : $r[0];
    };
}

sub hold ($c, $start, $then) {
    my ($h, $over);
    $h = $start->($c->cb(sub (@r) { $over = 1; undef $h; $then->(@r) }));
    undef $h if $over;
    $c->on_close(sub { my $x = $h; undef $h; $x->cancel if $x });
}

sub own_inbox ($c, $then) {
    my $attrs = { agent => 'shell', project => $c->project, role => 'operator' };
    App::teai::Dash::own_inbox($c->bus, $c->operator, $attrs, $c->cb(sub ($ok, $e = undef) {
        defined $e ? $c->fail($e) : $then->();
    }));
}

sub on_close ($c, $cb) {
    push @{ $c->{closing} }, $cb;
    return if $c->{guarded}++;
    my $list = $c->{closing};
    my $key = Scalar::Util::refaddr($list);
    Scalar::Util::weaken(my $dash = $c->{dash});
    $dash->{closing}{$key} = $list if $dash;
    $c->{req}->response_guard(App::teai::Dash::Guard->new(sub {
        delete $dash->{closing}{$key} if $dash;
        for my $cb (splice @$list) { eval { $cb->(); 1 } or App::teai::Dash::_log($@) }
    }));
}

sub _static ($c, $type, $text) {
    return if $c->{done}++;
    $c->{dash}->_respond($c->{req}, 200, [ 'Content-Type' => $type ], $text);
}

package App::teai::Dash;

1;
__END__

=head1 NAME

App::teai::Dash - loopback web console for the caller's project

=head1 DESCRIPTION

Called as L<App::teai/dash>; serves from teai's EV loop over Feersum.
Pages are C<@PAGES>: L<App::teai::Dash::Sessions>,
L<App::teai::Dash::Mail>, L<App::teai::Dash::Threads> and
L<App::teai::Dash::Rounds>.

=over 4

=item C<run(%o)>

C<listen> (default a random C<127.X.Y.Z:0>, never C<127.0.0.1>),
C<project>, C<config>. Loopback only (code 2 otherwise; code 2 without
Feersum). Prints C<http://HOST:PORT/?t=TOKEN> and serves; returns 130
or 143 (L</Shutdown>).

=item C<own_inbox($bus, $id, \%attrs, $cb)>

The inbox C<$id> with attributes C<%attrs>: recreates a missing one
(C<Bus::ensure_consumer>) and updates drifted attributes
(C<Bus::set_session_attrs>). Calls back with 1.

=item C<esc($text)>

C<&>, C<E<lt>>, C<E<gt>>, C<"> and C<'> escaped for HTML.

=item C<@PAGES>

The page modules; see L</Pages>.

=back

=head2 The operator session

The dashboard acts as its own session (agent C<shell>, role
C<operator>), id in the C<operator> file of C<Config::state_dir>
(mode 0600). A missing or invalid file, or a removed id, gets a new
session (removed: C<teai: the operator session ID was removed; using
NEW> on stderr). No presence entry.

=head2 Requests

Loopback only, cookie C<teai_dash_PORT> with TOKEN (else C<403>).
C<GET /?t=TOKEN> sets it and answers C<303> to C</>. POSTs also carry
the form token C<f> (else C<403>); only urlencoded bodies to 4 MiB are
read. Responses are no-store with a strict content policy. Unknown
path: C<404>; wrong method: C<405>; hub down: C<502>.

=head2 Pages

A page module has C<routes> and maybe C<nav> (C<[LABEL, HREF]>). A
handler gets an C<App::teai::Dash::Ctx> and responds once; its
callbacks go through C<cb>, and a die elsewhere only logs C<teai: dash
callback died: ERROR>. A GET handler never acks, NAKs or locks.

The context methods:

=over 4

=item C<bus($c)>, C<operator($c)>, C<project($c)>

The Bus, the operator id and the project.

=item C<param($c, $name)>, C<params($c, $name)>

First, or all, values of a query or form field, UTF-8 decoded.

=item C<form($c, $action, $hidden, $inner, $button)>

A POST form to C<$action> carrying its C<f>.

=item C<page($c, $status, $title, $html, %o)>

The page in the layout. C<watch> (C<presence>, C<thread:T>,
C<to:SESSION>, C<any>) picks what reloads it; see below.

=item C<result($c, $status, $title, $html)>

Stores the page (10 minutes, at most 100) and answers C<303> to
C</result/ID>, so a reload does not repeat a POST.

=item C<fail($c, $err, $html = '')>

The error as a page: C<400> for code 1 or 2, C<409> for 4, C<502> for
3 or a plain error. C<fail_result> and C<fail_after> store as
C<result> instead, the latter only for 5xx.

=item C<cb($c, $code)>

A die in C<$code> answers with C<fail>, or logs once the page went.

=item C<hold($c, $start, $then)>

Keeps the handle C<$start> returns; its C<cancel> runs when the
connection closes first.

=item C<own_inbox($c, $then)>

C<$then> once the operator's inbox exists with its attributes, else
C<fail>.

=item C<on_close($c, $cb)>

C<$cb> once the connection closes, or at INT or TERM while open.

=back

=head2 Browser script and events

C</app.js> follows C</events> and reloads 2 seconds after a matching
event, never while a form field has the focus or changed. C</events>
is one C<Bus::scan> of C<teai.E<gt>> from C<new> for every client:
messages without bodies (C<preview> is 160 characters), a C<presence>
event on change, and C<: keepalive> every 15 seconds.

=head2 Shutdown

INT and TERM close the streams, stop the scan, run open C<on_close>
and shut down within 2 seconds; C<run> returns 130 or 143.

=head1 AUTHOR


vividsnow

=head1 LICENSE

Same terms as Perl itself.

=cut
