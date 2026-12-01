use v5.36;
use lib 'lib', 't/lib';
use Test::More 0.96;
BEGIN { plan skip_all => 'no Feersum 1.509' unless eval { require Feersum; Feersum->VERSION('1.509'); 1 } }
use Cwd ();
use Encode ();
use File::Temp qw(tempdir);
use IO::Socket::INET;
use IO::Socket::IP;
use JSON::PP ();
use Time::HiRes ();
use TempNats;
use DashClient;
use App::teai::Config;
use App::teai::Bus;
use App::teai::Wire ();
use App::teai ();
use App::teai::Dash ();

my $srv = TempNats->start;
my $state = $srv->dir . '/state';
my $env = $srv->env(XDG_STATE_HOME => $state, TEAI_PROJECT => 'P', TEAI_TEST_DASH_POLL => '0.3');
my ($rc, $out, $err) = teai($env, 'init');
is $rc, 0, 'init' or diag $err;

local @ENV{keys %$env} = values %$env;
delete @ENV{grep { /^TEAI_/ && !exists $env->{$_} } keys %ENV};
my $bus = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
sub call ($m, @a) { $bus->await(sub ($done) { $bus->$m(@a, $done) }) }
my $json = JSON::PP->new->canonical;
sub entry ($host, $s, $pid, %v) {
    call('kv_put', 'teai_peers', "$host.$s.$pid-1", $json->encode({ pid => $pid, ts => App::teai::Wire::utc_now(), %v }));
}
sub last_seq () {
    $bus->await(sub ($done) { $bus->js->stream_info('TEAI', sub ($i, $e = undef, @) { $done->($i && $i->{state}{last_seq}, $e) }) });
}
sub left_in ($s) { my $i = call('consumer_info', $s) // {}; ($i->{num_pending} // 0) + ($i->{num_ack_pending} // 0) }
sub slurp ($f) { open my $fh, '<', $f or return undef; local $/; <$fh> }
sub row ($html, $id) { $html =~ m{<tr id="\Q$id\E">(.*?)</tr>}s ? $1 : '' }
sub in_process (@args) {
    my ($of, $ef) = map { $srv->dir . "/in_process.$_" } qw(out err);
    open my $so, '>&', \*STDOUT or die $!;
    open my $se, '>&', \*STDERR or die $!;
    open STDOUT, '>', $of or die $!;
    open STDERR, '>', $ef or die $!;
    my $rc = App::teai::run(@args);
    open STDOUT, '>&', $so or die $!;
    open STDERR, '>&', $se or die $!;
    my ($o, $e) = map { open my $f, '<', $_ or die $!; local $/; <$f> // '' } $of, $ef;
    return ($rc, $o, $e);
}
sub consumers () {
    my $list = $bus->await(sub ($done) { $bus->js->consumer_list('TEAI', sub ($r, $e = undef, @) { $done->($r, $e) }) });
    return @{ $list->{consumers} // [] };
}
sub ephemeral () { scalar grep { ($_->{name} // '') !~ /\A[sp]_/ } consumers() }
sub until_true ($cond, $secs = 10) {
    my $t = Time::HiRes::time() + $secs;
    until ($cond->()) { return 0 if Time::HiRes::time() > $t; Time::HiRes::sleep(0.05) }
    return 1;
}
sub durables () {
    return { map { ($_->{name} => [ $_->{ack_floor}{stream_seq}, $_->{delivered}{stream_seq}, $_->{num_ack_pending} ]) }
        grep { ($_->{name} // '') =~ /\A[sp]_/ } consumers() };
}
sub post_result ($client, $path, $form, $name, %o) {
    my $p = $client->post($path, $form, %o);
    is $p->{status}, 303, "$name: 303" or diag $p->{body};
    my $loc = $p->{headers}{location} // '';
    like $loc, qr{\A/result/[0-9a-f]{32}\z}, "$name: redirects to /result/<id>";
    my $g = $client->get($loc);
    return wantarray ? ($g, $loc) : $g;
}

is App::teai::Dash::esc(q{<a href="x">'&'</a>}), '&lt;a href=&quot;x&quot;&gt;&#39;&amp;&#39;&lt;/a&gt;', 'esc escapes & < > " \'';
is App::teai::Dash::esc(undef), '', 'esc of undef is empty';
{
    package FakeReq { sub response_guard ($self, $g) { push @{ $self->{guards} }, $g } }
    my $req = bless {}, 'FakeReq';
    my $c = App::teai::Dash::Ctx->new(req => $req);
    my @ran;
    $c->on_close(sub { push @ran, 1 });
    $c->on_close(sub { push @ran, 2 });
    is scalar @{ $req->{guards} }, 1, 'on_close registers one guard';
    is_deeply \@ran, [], 'nothing runs before it is released';
    delete $req->{guards};
    is_deeply \@ran, [ 1, 2 ], 'then every callback runs, in order';
}
{
    my $tmp = tempdir(CLEANUP => 1);
    local @ENV{qw(XDG_STATE_HOME HOME)} = ('relative', $tmp);
    is App::teai::Config::state_dir(), "$tmp/.local/state/teai", 'state_dir: ~/.local/state/teai unless XDG_STATE_HOME is absolute';
    is((stat "$tmp/.local/state/teai")[2] & 07777, 0700, 'created 0700');
    chmod 0755, "$tmp/.local/state/teai";
    App::teai::Config::state_dir();
    is((stat "$tmp/.local/state/teai")[2] & 07777, 0700, 'another mode set to 0700');
    mkdir "$tmp/$_" for qw(x elsewhere);
    symlink "$tmp/elsewhere", "$tmp/x/teai" or die "symlink: $!";
    local $ENV{XDG_STATE_HOME} = "$tmp/x";
    my $e = eval { App::teai::Config::state_dir(); 1 } ? undef : $@;
    is_deeply [ App::teai::Err::code($e), App::teai::Err::msg($e) ], [ 3, "unsafe state dir $tmp/x/teai" ],
        'a symlinked state dir: code 3';
}
ok App::teai::Dash::_loopback($_), "a loopback peer: $_" for qw(127.0.0.1 127.9.8.7 ::1 ::ffff:127.0.0.1);
ok !App::teai::Dash::_loopback($_), "not a loopback peer: $_" for qw(10.0.0.1 128.0.0.1 ::2 ::ffff:10.0.0.1 1127.0.0.1), "";

{
    local @INC = (sub ($self, $file) { die "Can't locate Feersum.pm here\n" if $file eq 'Feersum.pm'; return }, @INC);
    delete local $INC{'Feersum.pm'};
    ($rc, $out, $err) = in_process('dash');
    is_deeply [ $rc, $out, $err ], [ 2, '', "teai: dash needs the Feersum module: install Feersum\n" ],
        'without Feersum: exit 2 naming the module';
}
for my $bad ('0.0.0.0:0', '192.168.1.10:0', '[::]:0', 'example.com:80') {
    is_deeply [ in_process('dash', '--listen', $bad) ], [ 2, '', "teai: dash listens on loopback only, not $bad\n" ],
        "--listen $bad: loopback only";
}
for my $bad ('x', '127.0.0.1', '127.0.0.1:99999', '127.0.0.256:0', ':80', '127.0.0.1:-1') {
    is_deeply [ in_process('dash', '--listen', $bad) ], [ 2, '', "teai: invalid listen address '$bad'\n" ],
        "--listen $bad: invalid";
}
is_deeply [ in_process('dash', 'extra') ], [ 2, '', "teai: usage: teai dash [--listen ADDR:PORT] [--project P]\n" ],
    'an extra argument: usage';
{
    my $cwd = Cwd::getcwd();
    my $tmp = tempdir(CLEANUP => 1);
    chdir $tmp or die "$tmp: $!";
    delete local $ENV{TEAI_PROJECT};
    ($rc, $out, $err) = in_process('dash');
    chdir $cwd or die "$cwd: $!";
    is_deeply [ $rc, $out, $err ], [ 2, '', "teai: no project: add --project P, or set TEAI_PROJECT or .teai/id\n" ],
        'no project: exit 2';
}
{
    my $hold = IO::Socket::INET->new(Listen => 1, LocalAddr => '127.0.0.1', LocalPort => 0) or die "listen: $!";
    my $port = $hold->sockport;
    my $busy = DashClient->start($env, '--listen', "127.0.0.1:$port");
    my ($brc, $bout, $berr) = $busy->{proc}->wait(20);
    is_deeply [ $brc, $bout ], [ 3, '' ], 'a port in use: exit 3';
    like $berr, qr/\Ateai: cannot listen on 127\.0\.0\.1:$port: \S.*\n\z/, 'cannot listen, with the error';
}

my $d = DashClient->start($env, '--listen', '127.0.0.1:0');
like $d->{url} // '', qr{\Ahttp://127\.0\.0\.1:\d+/\?t=[0-9a-f]{32}\z}, 'dash prints its URL' or diag $d->err;
my $port = $d->{port};
my $r = $d->get("/?t=$d->{token}", cookie => 0);
is $r->{status}, 303, 'the token in the URL: 303';
is $r->{headers}{location}, '/', 'to /';
is $r->{headers}{'set-cookie'}, "teai_dash_$port=$d->{token}; Path=/; HttpOnly; SameSite=Lax", 'and the cookie';
is $d->get('/?t=' . ('0' x 32), cookie => 0)->{status}, 403, 'a wrong token in the URL: 403';
$r = $d->get('/', cookie => 0);
is_deeply [ $r->{status}, $r->{body} ], [ 403, 'forbidden' ], 'no cookie: 403 forbidden';
is $d->get('/', cookie => 'x' x 32)->{status}, 403, 'a wrong cookie: 403';
is $d->get('/', host => "evil.example:$port")->{status}, 403, 'a foreign Host';
is $d->get('/', host => '127.0.0.1:1')->{status}, 403, 'a Host with another port';
is $d->get('/', host => '127.0.0.1')->{status}, 403, 'a Host without the port';
is $d->get('/', headers => {}, host => "localhost:$port")->{status}, 200, 'Host localhost:PORT';
is $d->get('/', host => "[::1]:$port")->{status}, 200, 'Host [::1]:PORT';
$r = $d->get('/');
is $r->{status}, 200, 'GET / with the cookie: 200' or diag $r->{body};
like $r->{headers}{'content-type'}, qr{\Atext/html; charset=utf-8\z}i, 'HTML';
for my $resp ($r, $d->get('/', cookie => 0), $d->get('/nope'), $d->get("/?t=$d->{token}", cookie => 0)) {
    is $resp->{headers}{'content-security-policy'}, "default-src 'self'; frame-ancestors 'none'; form-action 'self'",
        "CSP on a $resp->{status}";
    is_deeply [ @{ $resp->{headers} }{qw(cache-control referrer-policy x-content-type-options)} ],
        [ 'no-store', 'no-referrer', 'nosniff' ], "the other headers on a $resp->{status}";
}
is $d->get('/nope')->{status}, 404, 'an unknown path: 404';
is $d->post('/', {})->{status}, 405, 'POST /: 405';
is $d->get('/session/rm')->{status}, 405, 'GET /session/rm: 405';
$r = $d->get('/app.js');
is $r->{status}, 200, '/app.js';
like $r->{headers}{'content-type'}, qr{\Aapplication/javascript}, 'as JavaScript';
like $r->{body}, qr/new EventSource\('\/events'\)/, 'it opens /events';
like $r->{body}, qr/textContent/, 'and writes with textContent';
unlike $r->{body}, qr/innerHTML/, 'never innerHTML';
like $r->{body}, qr/watch\.indexOf\('to:'\) === 0\) return type === 'msg' && d\.to === watch\.slice\(3\)/,
    'a to: watch matches mail to that session';
like $r->{body}, qr/if \(!busy\(\)\) \{ close\(\); location\.reload\(\); \}/, 'it closes its event stream before it reloads';
like $r->{body}, qr/function close\(\) \{\n\s+if \(es\) \{ es\.close\(\); es = null; \}/, 'closing it closes the EventSource';
like $r->{body}, qr/hiddenAt = document\.hidden \? Date\.now\(\) : 0;/, 'tracks when the page was hidden';
like $r->{body}, qr/function refresh\(\) \{\n\s+if \(watch && !busy\(\)\) \{ close\(\); location\.reload\(\); return true; \}/,
    'refresh reloads only when watched and not busy';
like $r->{body}, qr/addEventListener\('visibilitychange', function \(\) \{\n\s+if \(document\.hidden\) \{ hiddenAt = Date\.now\(\); close\(\); return; \}\n\s+var away = hiddenAt \? Date\.now\(\) - hiddenAt : 0;\n\s+hiddenAt = 0;\n\s+if \(away > 2000 && refresh\(\)\) return;\n\s+open\(\);/,
    'a hidden page closes it, reloads if hidden over 2 s and otherwise opens it again';
like $r->{body}, qr/addEventListener\('pagehide', close\)/, 'leaving the page closes it';
like $r->{body}, qr/addEventListener\('pageshow', function \(e\) \{\n\s+if \(!document\.hidden\) hiddenAt = 0;\n\s+if \(e\.persisted && refresh\(\)\) return;\n\s+if \(!document\.hidden\) open\(\);/,
    'a bfcache pageshow refreshes when watched and not busy';
like $r->{body}, qr/if \(!document\.hidden\) open\(\);\n\}\)\(\);/, 'a page opens it only while shown';
like $r->{body}, qr/var slow = watch === 'any' \|\| watch\.indexOf\('thread:'\) === 0;/, 'any and thread: pages are slow';
like $r->{body}, qr/var wait = slow \? Math\.max\(2000, 10000 - \(Date\.now\(\) - loaded\)\) : 2000;/,
    'they reload at most once in 10 seconds';
$r = $d->get('/app.css');
is $r->{status}, 200, '/app.css';
like $r->{headers}{'content-type'}, qr{\Atext/css}, 'as CSS';
like $d->get('/')->{body}, qr{<script src="/app\.js"}, 'the page loads /app.js';

my $opfile = "$state/teai/operator";
my $opline = slurp($opfile) // '';
like $opline, qr/\Ashell-[a-z0-9]{10}\n\z/, 'the state file holds one id';
(my $op = $opline) =~ s/\n\z//;
is((stat $opfile)[2] & 07777, 0600, 'mode 0600');
is((stat "$state/teai")[2] & 07777, 0700, 'the state dir 0700');
is_deeply call('session_attrs', $op), { agent => 'shell', project => 'P', role => 'operator' }, 'the operator session: shell, P, operator';
like $d->get('/')->{body}, qr/\Q$op\E/, 'the page names it';
is_deeply [ map { $_->{session} } grep { $_->{session} eq $op } @{ call('sessions') } ], [$op], 'it is a session on the hub';
ok !grep({ /\.\Q$op\E\./ } keys %{ call('kv_entries', 'teai_peers') }), 'the dashboard writes no presence entry';

my $rev = call('new_session', { agent => 'codex', project => 'P', role => 'rev' });
entry('h1', $rev, 100, agent => 'codex', kind => 'mcp', project => 'P', role => 'rev');
entry('h2', $rev, 101, agent => 'codex', kind => 'mcp', project => 'P', role => 'rev');
call('kv_put', 'teai_leads', 'P', $json->encode({ session => $rev, epoch => 1, since => App::teai::Wire::utc_now() }));
my $idle = call('new_session', { agent => 'shell' });
$r = $d->get('/');
my $line = row($r->{body}, "s-$rev");
like $line, qr/\brev\b/, 'sessions: the role';
like $line, qr/\bh1, h2\b/, 'the hosts';
like $line, qr/\bmcp\b/, 'the live kind';
like $line, qr/>P</, 'the project';
like row($r->{body}, 'lead-P'), qr/\Q$rev\E/, 'the lead of P';
like row($r->{body}, "s-$idle"), qr/>no</, 'an idle session is not live';
like $r->{body}, qr/<p class="counts">\d+ sessions, 1 live/, 'the counts';
unlike row($r->{body}, "s-$op"), qr/<form/, 'no remove form for the operator';

my $frm = $d->form_token('/', '/session/rm');
like $frm // '', qr/\A[0-9a-f]{40}\z/, 'the remove form carries its token';
is $d->post('/session/rm', { id => $idle })->{status}, 403, 'rm without f: 403';
is $d->post('/session/rm', { id => $idle, f => 'x' })->{status}, 403, 'rm with a wrong f: 403';
is $d->post('/session/rm', { id => $idle, f => $frm }, host => "evil.example:$port")->{status}, 403, 'rm from a foreign Host: 403';
is $d->post('/session/rm', { id => $idle, f => $frm }, cookie => 0)->{status}, 403, 'rm without the cookie: 403';
is $d->request('POST', '/session/rm', type => 'text/plain', body => "id=$idle&f=$frm")->{status}, 403,
    'rm as text/plain: 403';
ok call('consumer_info', $idle), 'the session is kept';
$r = post_result($d, '/session/rm', { id => $idle, f => $frm }, 'rm of an idle session');
is $r->{status}, 200, 'rm of an idle session: result 200' or diag $r->{body};
like $r->{body}, qr/removed \Q$idle\E/, 'says so';
ok !call('consumer_info', $idle), 'it is gone';
is $json->decode(call('kv_get', 'teai_removed', $idle) // '{}')->{by}, $op, 'its mark is by the operator';
$r = $d->post('/session/rm', { id => $idle, f => $frm });
is $r->{status}, 400, 'rm of a missing session: 400';
like $r->{body}, qr/teai: no session \Q$idle\E/, 'no session';
is $d->post('/session/rm', { id => 'a.b', f => $frm })->{status}, 400, 'an invalid id: 400';
is $d->post('/session/rm', { id => $op, f => $frm })->{status}, 400, 'the operator session: 400';
ok call('consumer_info', $op), 'the operator is kept';
$r = $d->post('/session/rm', { id => $rev, f => $frm });
is $r->{status}, 400, 'rm of a live session: 400';
like $r->{body}, qr/in use \(live=mcp\)/, 'with the reason';
like $r->{body}, qr{<form method="post" action="/session/rm">.*name="force" value="1"}s, 'and a force form';
like $r->{body}, qr/name="sure" value="1"/, 'with a confirm box';
$r = $d->post('/session/rm', { id => $rev, force => 1, f => $frm });
is $r->{status}, 400, 'force without sure: 400';
like $r->{body}, qr/name="sure" value="1"/, 'asks again';
ok call('consumer_info', $rev), 'kept';
$r = post_result($d, '/session/rm', { id => $rev, force => 1, sure => 1, f => $frm }, 'force with sure');
is $r->{status}, 200, 'force with sure: result 200' or diag $r->{body};
ok !call('consumer_info', $rev), 'removed';
$r = $d->get('/');
is row($r->{body}, "s-$rev"), '', 'a removed session is not listed, though its presence entries stay';
is row($r->{body}, 'lead-P'), '', 'and the lease of P it held is gone';

my $t = call('new_session', { agent => 'kimi', project => 'P' });
my $fc = $d->form_token('/compose', '/compose');
like $fc // '', qr/\A[0-9a-f]{40}\z/, 'the compose form carries its token';
isnt $fc, $frm, 'another action, another token';
like $d->get("/compose?to=session:$t")->{body}, qr/value="session:\Q$t\E"/, '?to= fills the address';
$r = $d->get('/compose?to=%22%3E%3Cscript%3Ex%3C%2Fscript%3E&thread=%3Cb%20x=%27y%27%3E');
like $r->{body}, qr/value="&quot;&gt;&lt;script&gt;x&lt;\/script&gt;"/, '?to= is escaped';
like $r->{body}, qr/value="&lt;b x=&#39;y&#39;&gt;"/, '?thread= is escaped';
unlike $r->{body}, qr/<script>x|<b x=/, 'neither raw';
my $before = last_seq();
is $d->post('/compose', { to => "session:$t", kind => 'msg', body => 'x' })->{status}, 403, 'compose without f: 403';
is $d->post('/compose', { to => "session:$t", kind => 'msg', body => 'x', f => $frm })->{status}, 403,
    "another action's token: 403";
is $d->post('/compose', { to => "session:$t", kind => 'msg', body => 'x', f => $fc }, host => "evil.example:$port")->{status},
    403, 'compose from a foreign Host: 403';
is last_seq(), $before, 'nothing sent';
my $loc;
($r, $loc) = post_result($d, '/compose', { to => "session:$t", kind => 'msg', thread => 'T1', body => '<b>hi</b>', f => $fc }, 'compose to session');
is $r->{status}, 200, 'compose to session: result 200' or diag $r->{body};
like $r->{body}, qr{<nav>}, 'result page has nav';
my ($seq) = $r->{body} =~ /#(\d+) to \Q$t\E/;
ok $seq, 'it names #SEQ';
my $after_compose = last_seq();
my $r_again = $d->get($loc);
is $r_again->{status}, 200, 'reloading the result page: 200';
like $r_again->{body}, qr/#\Q$seq\E to \Q$t\E/, 'shows the same result';
is last_seq(), $after_compose, 'reloading the result page does not send again';
my $r_missing = $d->get('/result/' . ('0' x 32));
is $r_missing->{status}, 404, 'unknown result id: 404';
like $r_missing->{body}, qr{<nav>.*<a href="/">}s, '404 result page has nav and a link back';
my $m = call('message', $seq);
is_deeply [ @$m{qw(from to kind thread body)} ], [ $op, $t, 'msg', 'T1', '<b>hi</b>' ], 'stored from the operator';
is_deeply [ @$m{qw(project agent role)} ], [ 'P', 'shell', 'operator' ], 'with its project, agent and role';

call('kv_delete', 'teai_peers', $_) for "h1.$rev.100-1", "h2.$rev.101-1";
my ($l1, $l2) = map { call('new_session', { agent => 'grok', project => 'P' }) } 1, 2;
entry('h1', $l1, 200, agent => 'grok', kind => 'wait', project => 'P');
entry('h1', $l2, 201, agent => 'grok', kind => 'mcp', project => 'P');
entry('h1', $op, 202, agent => 'shell', kind => 'wait', project => 'P', role => 'operator');
$r = post_result($d, '/compose', { to => 'live:P', kind => 'msg', body => 'all', f => $fc }, 'compose to live:P');
is $r->{status}, 200, 'compose to live:P: result 200' or diag $r->{body};
my %copy = reverse $r->{body} =~ /#(\d+) to ([a-z]+-[a-z0-9]{10})\b/g;
is_deeply [ sort keys %copy ], [ sort $l1, $l2 ], 'both copies listed, the operator left out';
is call('message', $copy{$l1})->{via}, 'live:P', 'a copy carries via';
{
    my $empty = length App::teai::Wire::encode_payload({ body => '', project => 'P', agent => 'shell', role => 'operator', kind => 'msg' });
    my $edge = 'x' x (App::teai::Wire::MAX_PAYLOAD - $empty);
    ok eval { App::teai::Wire::encode_payload({ body => $edge, project => 'P', agent => 'shell', role => 'operator', kind => 'msg' }); 1 },
        'edge body fits without via';
    my $before_edge = last_seq();
    my $re = $d->post('/compose', { to => 'live:P', kind => 'msg', body => $edge, f => $fc });
    is $re->{status}, 400, 'body that fits without via and not with it gives 400 for live:P';
    like $re->{body}, qr/teai: message too large/, 'with the size error';
    is last_seq(), $before_edge, 'nothing sent';
}
call('kv_delete', 'teai_peers', "h1.$op.202-1");
$r = post_result($d, '/compose', { to => "session:$t", kind => 'ask', body => 'q?', f => $fc }, 'an ask');
is $r->{status}, 200, 'an ask: result 200';
my ($ask) = $r->{body} =~ /#(\d+) to \Q$t\E/;
is call('message', $ask)->{kind}, 'ask', 'the ask is stored';
like $r->{body}, qr{/inbox}, 'and its reply is in the inbox';
$r = $d->post('/compose', { to => 'live:Q', kind => 'msg', body => 'x', f => $fc });
is $r->{status}, 400, 'nobody live: 400';
like $r->{body}, qr/teai: no live session for live:Q/, 'says so';
is $d->post('/compose', { to => 'bogus', body => 'x', f => $fc })->{status}, 400, 'an invalid target: 400';
$r = $d->post('/compose', { to => '<x>', body => 'x', f => $fc });
is $r->{status}, 400, 'a target with HTML: 400';
like $r->{body}, qr/teai: invalid target &#39;&lt;x&gt;&#39;/, 'the error page echoes it escaped';
unlike $r->{body}, qr/<x>/, 'never raw';
is $d->post('/compose', { to => "session:$t", kind => 'reply', body => 'x', f => $fc })->{status}, 400, 'an invalid kind: 400';
is $d->post('/compose', { to => "session:$t", thread => 'a.b', body => 'x', f => $fc })->{status}, 400, 'an invalid thread: 400';
is $d->post('/compose', { to => "session:$t", body => 'x' x 1048000, f => $fc })->{status}, 400, 'too large: 400';
$r = post_result($d, '/compose', { to => 'session:codex-ghostghost', kind => 'msg', body => 'x', f => $fc }, 'compose to a session without an inbox');
is $r->{status}, 200, 'compose to a session without an inbox: result 200';
like $r->{body}, qr{<p class="note">session codex-ghostghost has no inbox yet; the message waits until it is created</p>},
    'with the note the CLI gives';
$r = post_result($d, '/compose', { to => "session:$rev", kind => 'msg', body => 'x', f => $fc }, 'compose to a removed session');
like $r->{body}, qr{<p class="note">session \Q$rev\E was removed; nothing will read this message</p>}, 'and for a removed session';
unlike post_result($d, '/compose', { to => "session:$t", kind => 'msg', body => 'x', f => $fc }, 'compose to session with inbox')->{body}, qr/class="note"/,
    'none for a session with an inbox';

($rc, $out) = teai($srv->env(TEAI_SESSION => $t), 'send', "session:$op", '--thread', 'T2', 'what?');
my ($q) = $out =~ /\A(\d+)\n\z/;
ok $q, 'mail to the operator';
like $d->get("/compose?re=$q")->{body}, qr/what\?/, '?re= shows the message';
($rc, $out) = teai($srv->env(TEAI_SESSION => $t), 'send', "session:$op", '<img src=x onerror="alert(1)">');
my ($img) = $out =~ /\A(\d+)\n\z/;
$r = $d->get("/compose?re=$img");
like $r->{body}, qr/&lt;img src=x onerror=&quot;alert\(1\)&quot;&gt;/, 'a hostile body on the ?re= page is escaped';
unlike $r->{body}, qr/<img/, 'never raw';
$r = post_result($d, '/compose', { re => $q, body => "line1\r\nline2", f => $fc }, 'a reply');
is $r->{status}, 200, 'a reply: result 200' or diag $r->{body};
my ($rep) = $r->{body} =~ /#(\d+)/;
$m = call('message', $rep);
is_deeply [ @$m{qw(from to kind re thread body)} ], [ $op, $t, 'reply', $q, 'T2', "line1\nline2" ],
    'stored with re, on the thread, CRLF made LF';
$r = $d->post('/compose', { re => $seq, body => 'x', f => $fc });
is $r->{status}, 400, 'a reply to mail not addressed to the operator: 400';
like $r->{body}, qr/teai: message #$seq is not addressed to this session/, 'says so';

($rc, $out) = teai($srv->env(TEAI_SESSION => $t), 'send', "session:$op", '<script>x</script>');
my ($evil) = $out =~ /\A(\d+)\n\z/;
my $pend = left_in($op);
my $snap = durables();
$r = $d->get('/inbox');
is $r->{status}, 200, 'GET /inbox: 200' or diag $r->{body};
like $r->{body}, qr{&lt;script&gt;x&lt;/script&gt;}, 'the body is escaped';
unlike $r->{body}, qr{<script>x}, 'never raw';
like $r->{body}, qr/id="m$q"/, 'the earlier mail is listed';
like $r->{body}, qr{href="/compose\?re=$evil"}, 'with a reply link';
like $r->{body}, qr/<p class="pending">pending $pend</, 'and the pending count';
like $r->{body}, qr/<body data-watch="to:\Q$op\E">/, 'the inbox watches mail to the operator';
is left_in($op), $pend, 'the GET leaves the inbox as it was';
is_deeply durables(), $snap, 'and every consumer';
my $fr = $d->form_token('/inbox', '/inbox/read');
like $fr // '', qr/\A[0-9a-f]{40}\z/, 'the read form carries its token';
is $d->post('/inbox/read', { upto => $evil })->{status}, 403, 'read without f: 403';
is left_in($op), $pend, 'nothing acked';
($rc, $out) = teai($srv->env(TEAI_SESSION => $t), 'send', "session:$op", 'later');
my ($later) = $out =~ /\A(\d+)\n\z/;
$r = post_result($d, '/inbox/read', { upto => $evil, f => $fr }, 'POST /inbox/read');
is $r->{status}, 200, 'POST /inbox/read: result 200' or diag $r->{body};
like $r->{body}, qr/marked $pend read/, 'says how many';
is left_in($op), 1, 'mail up to SEQ acked, the later one handed back';
$r = post_result($d, '/inbox/read', { upto => $later, f => $fr }, 'POST /inbox/read later');
is left_in($op), 0, 'then pending 0';
is $d->post('/inbox/read', { upto => 'x', f => $fr })->{status}, 400, 'an invalid upto: 400';

{
    my $s = $d->stream;
    is $s->{status}, 200, 'GET /events: 200';
    like $s->{headers}{'content-type'}, qr{\Atext/event-stream}, 'an event stream';
    is $s->{headers}{'content-security-policy'}, "default-src 'self'; frame-ancestors 'none'; form-action 'self'", 'with the CSP';
    my $body = "<i>ev</i> \t one\n\n two & 'three'";
    ($rc, $out) = teai($srv->env(TEAI_SESSION => $t), 'send', "session:$op", '--thread', 'T3', $body);
    my ($e) = $out =~ /\A(\d+)\n\z/;
    my $ev = $s->next(3, sub ($ev) { ($ev->{event} // '') eq 'msg' && ($ev->{id} // '') eq ($e // '') });
    ok $ev, 'a send: an msg event within 3 s';
    my $data = eval { $json->decode($ev->{data} // '') } // {};
    is_deeply [ sort keys %$data ], [qw(bytes from kind preview re seq thread time to via)], 'its keys, no body';
    is_deeply [ @$data{qw(seq from to kind thread re via)} ], [ $e, $t, $op, 'msg', 'T3', undef, undef ], 'its values';
    is $data->{bytes}, length Encode::encode('UTF-8', $body), 'bytes';
    is $data->{preview}, q{<i>ev</i> one two & 'three'}, 'the preview: whitespace runs as one space, the tags as text';
    unlike $ev->{data} // '', qr/[<>&']/, 'the event data carries no HTML metacharacter';
    my $long = join ' ', ('word') x 100;
    ($rc, $out) = teai($srv->env(TEAI_SESSION => $t), 'send', "session:$op", $long);
    my ($e2) = $out =~ /\A(\d+)\n\z/;
    $ev = $s->next(3, sub ($ev) { ($ev->{id} // '') eq ($e2 // '') });
    is length(($json->decode($ev->{data} // '{}'))->{preview} // ''), 160, 'the preview is cut at 160 characters';
    entry('h9', $t, 300, agent => 'kimi', kind => 'wait', project => 'P');
    $ev = $s->next(2, sub ($ev) {
        return 0 unless ($ev->{event} // '') eq 'presence';
        my $p = eval { $json->decode($ev->{data}) } // {};
        return grep { $_ eq 'h9' } @{ ($p->{$t} // {})->{hosts} // [] };
    });
    ok $ev, 'a presence key put: a presence event within 2 s';
    entry('h9', $t, 300, agent => 'kimi', kind => 'wait', project => 'P');
    ok !$s->next(1, sub ($ev) { ($ev->{event} // '') eq 'presence' }), 'none for a plain beat, which only moves seen';
    $s->close;
}

{
    my $snap2 = durables();
    my $pend2 = left_in($op);
    for my $path ('/', '/compose', "/compose?to=session:$t", "/compose?re=$q", '/inbox', '/app.js', '/app.css') {
        is $d->get($path)->{status}, 200, "GET $path";
    }
    my ($st) = $d->events(0.5);
    is $st, 200, 'GET /events';
    is_deeply durables(), $snap2, 'the GET pages leave every ack floor, delivery and held count as it was';
    is left_in($op), $pend2, 'and the operator inbox';
}

{
    my $gone = call('new_session', { agent => 'shell' });
    $bus->await(sub ($done) { $bus->js->stream_delete('KV_teai_peers', sub (@r) { $done->(1) }) });
    $r = $d->post('/session/rm', { id => $gone, f => $frm });
    is $r->{status}, 502, 'rm while presence cannot be read: 502';
    like $r->{body}, qr/teai: the hub has no teai_peers bucket: run teai init/, 'with the reason';
    like $r->{body}, qr{<form method="post" action="/session/rm">.*name="force" value="1".*name="sure" value="1"}s,
        'and the force form beside it';
    like $r->{body}, qr/remove \Q$gone\E without the live check/, 'its checkbox: without the live check';
    unlike $r->{body}, qr/add --force|although it is in use/, 'no CLI advice, no claim that it is in use';
    ok call('consumer_info', $gone), 'kept';
    is post_result($d, '/session/rm', { id => $gone, force => 1, sure => 1, f => $frm }, 'removed with force')->{status}, 200, 'removed with force: result 200';
    ($rc, undef, $err) = teai($env, 'init');
    is $rc, 0, 'init brings the bucket back' or diag $err;
}
{
    my $s = $d->stream;
    $srv->halt;
    my $t0 = Time::HiRes::time();
    $r = $d->get('/', secs => 15);
    is $r->{status}, 502, 'GET / with the hub down: 502';
    like $r->{body}, qr/teai: not connected/, 'not connected';
    cmp_ok Time::HiRes::time() - $t0, '<', 3, 'at once, without waiting for the presence and lead reads';
    $srv->resume;
    $bus = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
    ($rc, $out) = teai($srv->env(TEAI_SESSION => $t), 'send', "session:$op", 'after the restart');
    my ($e) = $out =~ /\A(\d+)\n\z/;
    ok $s->next(15, sub ($ev) { ($ev->{id} // '') eq ($e // 'x') }), 'the follow starts again after the hub is back';
    $s->close;
}
ok until_true(sub { ephemeral() == 1 }), 'the follow has one consumer';
($rc, $out, $err) = $d->stop('TERM');
is_deeply [ $rc, $err ], [ 143, '' ], 'TERM: exit 143, quiet';
ok until_true(sub { ephemeral() == 0 }, 3), 'and its consumer is deleted';
my $d2 = DashClient->start($env);
like $d2->{url} // '', qr{\Ahttp://127\.\d+\.\d+\.\d+:\d+/\?t=[0-9a-f]{32}\z}, 'restarted on the default address' or diag $d2->err;
isnt $d2->{host}, '127.0.0.1', 'a random 127.x.y.z, not 127.0.0.1';
is $d2->get("/?t=$d2->{token}", cookie => 0)->{status}, 303, 'served there';
is $d2->get('/')->{status}, 200, 'with its own address in Host';
isnt $d2->{token}, $d->{token}, 'with a new token';
is slurp($opfile), "$op\n", 'the operator is kept';
($rc, $out, $err) = $d2->stop;
is_deeply [ $rc, $err ], [ 143, '' ], 'stopped';

{
    my $dq = DashClient->start($env, '--project', 'Q');
    like $dq->{url} // '', qr{\Ahttp://}, 'restarted with --project Q' or diag $dq->err;
    is slurp($opfile), "$op\n", 'reuses the same operator session';
    is_deeply call('session_attrs', $op), { agent => 'shell', project => 'Q', role => 'operator' },
        'existing operator metadata updated to project Q, role operator';
    $bus->await(sub ($done) { $bus->remove_session($op, $done) });
    $bus->await(sub ($done) { $bus->ensure_consumer($op, $done) });
    is_deeply call('session_attrs', $op), {}, 're-created consumer has no metadata';
    is $dq->get('/inbox')->{status}, 200, 'GET /inbox refreshes missing attributes';
    is_deeply call('session_attrs', $op), { agent => 'shell', project => 'Q', role => 'operator' },
        'role operator and project Q restored on existing consumer';
    $dq->stop;
}

$bus->await(sub ($done) { $bus->remove_session($op, $done) });
my $d3 = DashClient->start($env);
like $d3->{url} // '', qr{\Ahttp://}, 'restarted with the operator inbox gone' or diag $d3->err;
is slurp($opfile), "$op\n", 'the same operator';
is_deeply call('session_attrs', $op), { agent => 'shell', project => 'P', role => 'operator' }, 'its inbox created again';
$bus->await(sub ($done) { $bus->remove_session($op, $done) });
$r = $d3->get('/inbox');
is $r->{status}, 200, 'GET /inbox with the operator inbox gone meanwhile: 200' or diag $r->{body};
is_deeply call('session_attrs', $op), { agent => 'shell', project => 'P', role => 'operator' }, 'it is created again';
my $fc3 = $d3->form_token('/compose', '/compose');
$bus->await(sub ($done) { $bus->remove_session($op, $done) });
$r = post_result($d3, '/compose', { to => "session:$t", kind => 'ask', body => 'x', f => $fc3 }, 'compose with it gone');
is $r->{status}, 200, 'compose with it gone: result 200' or diag $r->{body};
ok call('consumer_info', $op), 'and created again';

($rc, $out, $err) = teai($env, 'session', 'rm', '--force', $op);
is $rc, 0, 'session rm --force of the operator' or diag $err;
my $removed = "teai: session $op was removed: run teai join for a new one";
$r = $d3->get('/inbox');
is $r->{status}, 400, 'GET /inbox after that: 400';
like $r->{body}, qr/\Q$removed\E/, 'the removed-session error';
my $mark3 = last_seq();
$r = $d3->post('/compose', { to => "session:$t", kind => 'msg', body => 'x', f => $fc3 });
is $r->{status}, 400, 'compose after that: 400';
like $r->{body}, qr/\Q$removed\E/, 'the same error';
is last_seq(), $mark3, 'nothing sent';
ok !call('consumer_info', $op), 'nothing created';
$d3->stop;
my $d4 = DashClient->start($env);
like $d4->{url} // '', qr{\Ahttp://}, 'restarted after the removal' or diag $d4->err;
my $new = slurp($opfile) // '';
like $new, qr/\Ashell-[a-z0-9]{10}\n\z/, 'a new id';
chomp $new;
isnt $new, $op, 'not the removed one';
is_deeply call('session_attrs', $new), { agent => 'shell', project => 'P', role => 'operator' }, 'with the attributes';
($rc, $out, $err) = $d4->stop;
is $err, "teai: the operator session $op was removed; using $new\n", 'and says so';

{
    open my $fh, '>', $opfile or die $!;
    print $fh "not an id\n";
    close $fh;
    my $d5 = DashClient->start($env, '--project', 'Q');
    like $d5->{url} // '', qr{\Ahttp://}, 'an invalid state file' or diag $d5->err;
    my $id = slurp($opfile) // '';
    like $id, qr/\Ashell-[a-z0-9]{10}\n\z/, 'gets a new id';
    chomp $id;
    is call('session_attrs', $id)->{project}, 'Q', 'in the project of --project';
    my $s = $d5->stream;
    is $s->{status}, 200, 'an /events stream open';
    my $t0 = Time::HiRes::time();
    $d5->{proc}->kill('INT');
    ($rc, $out, $err) = $d5->{proc}->wait(10);
    is_deeply [ $rc, $err ], [ 130, '' ], 'INT: exit 130, quiet';
    cmp_ok Time::HiRes::time() - $t0, '<', 3, 'within 3 s';
    $s->close;
}

{
    like App::teai::Dash::_random_hex(), qr/\A[0-9a-f]{32}\z/, 'the token: 32 hex characters';
    my $e = eval { App::teai::Dash::_random_hex('/nonexistent/urandom'); 1 } ? undef : $@;
    is_deeply [ App::teai::Err::code($e), App::teai::Err::msg($e) ],
        [ 3, 'cannot read /nonexistent/urandom: No such file or directory' ], 'no random source: code 3, no fallback';
    my %addr = map { (App::teai::Dash::_any_loopback() => 1) } 1 .. 20;
    is_deeply [ grep { !/\A127\.(\d+)\.(\d+)\.(\d+):0\z/ || $1 > 255 || $2 > 255 || $3 > 255 || $_ eq '127.0.0.1:0' } keys %addr ],
        [], 'the default listen address: 127.x.y.z:0, never 127.0.0.1';
    cmp_ok scalar(keys %addr), '>', 1, 'and random';
    my $store = bless { results => {}, result_order => [] }, 'App::teai::Dash';
    my $rid = $store->_store_result(200, 'T', '<p>ok</p>', 1000);
    ok $store->_get_result($rid, 1599), 'result kept for 10 minutes';
    is $store->_get_result($rid, 1600), undef, 'result expires at 10 minutes';
    my @ids = map { $store->_store_result(200, "T$_", "<p>$_</p>", 2000) } 1 .. 101;
    is $store->_get_result($ids[0], 2000), undef, 'oldest result evicted past 100';
    ok $store->_get_result($ids[1], 2000) && $store->_get_result($ids[100], 2000), 'newest 100 results kept';
    is scalar(keys %{ $store->{results} }), 100, 'at most 100 results stored';
}

{
    my $dd = DashClient->start({ %$env, PERL5OPT => '-It/lib -MDashClient=die', TEAI_TEST_DASH_KEEPALIVE => '0.3' });
    like $dd->{url} // '', qr{\Ahttp://}, 'a dashboard with test pages' or diag $dd->err;
    $dd->get("/?t=$dd->{token}", cookie => 0);
    my $hold = $dd->send('GET', '/test/hold');
    $r = $dd->get('/test/cb');
    is $r->{status}, 502, 'a callback through $c->cb that dies: 502';
    like $r->{body}, qr/teai: boom in a wrapped callback/, 'with its error';
    is $dd->get('/test/raw', secs => 1)->{status}, undef, 'a bare bus callback that dies: no answer';
    is $dd->get('/test/timer')->{status}, 200, 'a timer that dies';
    is $dd->get('/')->{status}, 200, 'the dashboard still serves';
    is $dd->get('/test/late')->{status}, 200, 'a callback that dies after the answer';
    my $s = $dd->stream;
    is $dd->get('/test/poll-die')->{status}, 200, 'a presence read that dies at once';
    Time::HiRes::sleep(0.5);
    entry('h7', $t, 400, agent => 'kimi', kind => 'wait', project => 'P');
    ok $s->next(3, sub ($ev) { ($ev->{event} // '') eq 'presence' && ($ev->{data} // '') =~ /"h7"/ }),
        'the presence poll goes on after it';
    $s->close;
    $dd->get('/test/count');
    my $counts = sub { +{ $dd->get('/test/counts')->{body} =~ /\b(\w+)=(\d+)/g } };
    ok until_true(sub { ($counts->()->{clients} // 1) == 0 }, 10), 'a closed event stream is dropped within its keepalive';
    my $polls = $counts->()->{poll} // 0;
    Time::HiRes::sleep(0.5) for 1, 2;
    is $counts->()->{poll} // 0, $polls, 'no presence read while no stream is open';
    $s = $dd->stream;
    ok until_true(sub { ($counts->()->{poll} // 0) > $polls }, 5), 'reads again once one is';
    $s->close;
    my $x = call('new_session', { agent => 'shell' });
    my $f = $dd->form_token('/', '/session/rm');
    is $dd->get('/test/presence-error')->{status}, 200, 'the live check will fail';
    $r = $dd->post('/session/rm', { id => $x, f => $f });
    is $r->{status}, 502, 'rm when presence cannot be read: 502';
    like $r->{body}, qr/teai: cannot read presence \(boom\)<\/p>/, 'the reason, without the CLI advice';
    like $r->{body}, qr/remove \Q$x\E without the live check/, 'and the force form';
    ok call('consumer_info', $x), 'kept';
    my $hold_die = $dd->send('GET', '/test/hold-die');
    $dd->get('/');
    my $eph0 = ephemeral();
    $dd->get('/test/follow-inbox');
    my $inbox = $dd->send('GET', '/inbox');
    ok until_true(sub { ephemeral() == $eph0 + 1 }, 5), 'an /inbox GET in flight holds a scan';
    my $t0 = Time::HiRes::time();
    $dd->{proc}->kill('TERM');
    $r = $dd->receive($hold, 5);
    is_deeply [ $r->{status}, $r->{body} =~ /closed at shutdown/ ? 1 : 0 ], [ 200, 1 ],
        'TERM runs the on_close callbacks of a request still open, which can answer it';
    ($rc, $out, $err) = $dd->{proc}->wait(10);
    is $rc, 143, 'TERM with requests pending, one whose on_close dies: 143';
    cmp_ok Time::HiRes::time() - $t0, '<', 4, 'within the shutdown bound';
    like $err, qr{^teai: dash callback died: boom in on_close of /test/hold-die$}m, 'the dying on_close: one line';
    like $err, qr/^teai: dash callback died: boom after the answer$/m, 'a die after the answer: one line';
    like $err, qr/^teai: dash callback died: boom in a presence read$/m, 'the dying presence read: one line';
    like $err, qr/^teai: dash callback died: boom in a bus callback$/m, 'a die in a bus callback: one line';
    like $err, qr/^teai: dash callback died: boom in a timer$/m, 'a die in a timer: one line';
    like $err, qr/^teai: test: closed$/m, 'shutdown runs the on_close callbacks of pending requests';
    ok until_true(sub { ephemeral() == 0 }, 3), 'TERM with the /inbox GET in flight leaves no consumer';
}

SKIP: {
    skip 'no IPv6 loopback', 4 unless IO::Socket::IP->new(LocalHost => '::1', LocalPort => 0, Listen => 1);
    my $d6 = DashClient->start($env, '--listen', '[::1]:0');
    like $d6->{url} // '', qr{\Ahttp://\[::1\]:\d+/\?t=[0-9a-f]{32}\z}, '--listen [::1]:0' or diag $d6->err;
    is $d6->get("/?t=$d6->{token}", cookie => 0)->{status}, 303, 'the token over ::1';
    is $d6->get('/')->{status}, 200, 'a page over ::1';
    is(($d6->stop)[0], 143, 'stopped');
}

done_testing;
