use v5.36;
use lib 'lib', 't/lib';
use Test::More 0.96;
BEGIN { plan skip_all => 'no Feersum 1.509' unless eval { require Feersum; Feersum->VERSION('1.509'); 1 } }
use File::Path qw(make_path);
use JSON::PP ();
use Time::HiRes ();
use TempNats;
use DashClient;
use App::teai::Config;
use App::teai::Bus;
use App::teai::Wire ();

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
sub info ($s) { call('consumer_info', $s) // {} }
sub slurp ($f) { open my $fh, '<', $f or return undef; local $/; <$fh> }
sub row ($html, $id) { $html =~ m{<tr id="\Q$id\E">(.*?)</tr>}s ? $1 : '' }
sub article ($html, $seq) { $html =~ m{(<article id="m$seq">.*?</article>)}s ? $1 : '' }
sub record_of ($p, $t) { my $v = call('kv_get', 'teai_rounds', "$p.$t"); defined $v ? $json->decode($v) : undef }
sub send_as ($from, $to, %p) { call('publish', "teai.s.$to.$from", { kind => 'msg', %p }) }
sub consumers () {
    my $list = $bus->await(sub ($done) { $bus->js->consumer_list('TEAI', sub ($r, $e = undef, @) { $done->($r, $e) }) });
    return @{ $list->{consumers} // [] };
}
sub ephemeral () { scalar grep { ($_->{name} // '') !~ /\A[sp]_/ } consumers() }
sub durables () {
    return { map { ($_->{name} => [ $_->{ack_floor}{stream_seq}, $_->{delivered}{stream_seq}, $_->{num_ack_pending} ]) }
        grep { ($_->{name} // '') =~ /\A[sp]_/ } consumers() };
}
sub until_true ($cond, $secs = 10) {
    my $t = Time::HiRes::time() + $secs;
    until ($cond->()) { return 0 if Time::HiRes::time() > $t; Time::HiRes::sleep(0.05) }
    return 1;
}
sub post_result ($client, $path, $form, $name, %o) {
    my $p = $client->post($path, $form, %o);
    is $p->{status}, 303, "$name: 303" or diag $p->{body};
    my $loc = $p->{headers}{location} // '';
    like $loc, qr{\A/result/[0-9a-f]{32}\z}, "$name: redirects to /result/<id>";
    my $g = $client->get($loc);
    return wantarray ? ($g, $loc) : $g;
}

my $d = DashClient->start({ %$env, PERL5OPT => '-It/lib -MDashClient=die' });
ok $d->{url}, 'the dashboard runs' or BAIL_OUT('no dashboard: ' . ($d->err // ''));
my ($op) = (slurp("$state/teai/operator") // '') =~ /\A(\S+)\n\z/ or BAIL_OUT('no operator id');
my $nav = $d->get('/')->{body};
like $nav, qr{<nav>.*href="/threads">Threads<.*href="/rounds">Rounds<.*href="/round/new">New round<}s,
    'the header links the threads, the rounds and a new round';

my ($s1, $s2) = map { call('new_session', { agent => 'codex', project => 'P' }) } 1, 2;
my $ask = send_as($s1, $s2, kind => 'ask', thread => 'T', body => 'q?');
my $rep = send_as($s2, $s1, kind => 'reply', re => $ask, thread => 'T', body => '<script>alert(1)</script>');
my $u = send_as($s1, $s2, thread => 'U', body => 'Hello To T');
send_as($s1, $s2, body => 'no thread');
my $r = $d->get('/threads');
is $r->{status}, 200, 'GET /threads: 200' or diag $r->{body};
like row($r->{body}, 'thread-T'), qr/\b2 messages, 0 open\b/, 'T: an ask and its reply, none open';
like row($r->{body}, 'thread-T'), qr{<a href="/thread/T">T</a>}, 'linked to its page';
like row($r->{body}, 'thread-U'), qr/\b1 message, 0 open\b/, 'U: one message';
ok index($r->{body}, 'id="thread-U"') < index($r->{body}, 'id="thread-T"'), 'the thread with the latest mail first';
is scalar(() = $r->{body} =~ /<tr id="thread-/g), 2, 'mail without a thread is no thread';
like $r->{body}, qr/<body data-watch="any">/, 'it reloads on new mail';
my $open = send_as($s1, $s2, kind => 'ask', thread => 'U', body => 'open?');
like row($d->get('/threads')->{body}, 'thread-U'), qr/\b2 messages, 1 open\b/, 'an unanswered ask is open';

{
    my $dir = $srv->dir . '/clock';
    make_path($dir);
    open my $fh, '>', "$dir/T71Clock.pm" or die "$dir/T71Clock.pm: $!";
    print $fh 'package T71Clock; BEGIN { *CORE::GLOBAL::time = sub () { CORE::time() + $ENV{T71_SHIFT} } } 1;';
    close $fh;
    for my $case ([ 86400 - 120, 2, 'a day later the threads are still listed' ], [ 86400 + 120, 0, 'past a day they are not' ]) {
        my ($shift, $want, $name) = @$case;
        my $dc = DashClient->start({ %$env, PERL5OPT => "-I$dir -MT71Clock", T71_SHIFT => $shift });
        my $page = $dc->get('/threads')->{body} // '';
        is scalar(() = $page =~ /<tr id="thread-/g), $want, $name;
        $dc->stop('TERM');
    }
}

$r = $d->get('/thread/T');
is $r->{status}, 200, 'GET /thread/T: 200' or diag $r->{body};
my ($ask_html, $rep_html) = (article($r->{body}, $ask), article($r->{body}, $rep));
ok $ask_html, 'the ask under its id';
ok $rep_html, 'the reply under its id';
ok index($r->{body}, qq{id="m$ask"}) < index($r->{body}, qq{id="m$rep"}), 'in seq order';
like $rep_html, qr{href="#m$ask"}, 'the reply links the ask';
like $ask_html, qr{href="#m$rep"}, 'the ask links its reply';
like $rep_html, qr{&lt;script&gt;alert\(1\)&lt;/script&gt;}, 'the body is escaped';
unlike $r->{body}, qr/<script>alert/, 'never raw';
unlike $r->{body}, qr/id="m$u"/, 'mail of another thread is not shown';
like $r->{body}, qr/<body data-watch="thread:T">/, 'it reloads on mail on T';
like article($d->get('/thread/U')->{body}, $open), qr/no reply yet/, 'an open ask says so';
$r = $d->get('/thread/a.b');
is $r->{status}, 400, 'an invalid thread: 400';
like $r->{body}, qr/teai: invalid thread &#39;a\.b&#39;/, 'says so';
$r = $d->get('/thread/%3Cx%3E');
is $r->{status}, 400, 'a thread with HTML: 400';
unlike $r->{body}, qr/<x>/, 'echoed escaped';
{
    my $subj = "teai.s.$s2.$s1";
    send_as($s1, $s2, thread => 'Esc9', body => 'plain');
    my $esc = join "", map { sprintf "\\u%04x", ord } split //, "Esc9";
    $bus->nats->publish($subj, qq({"kind":"msg","thread":"$esc","body":"escaped"}));
    $bus->nats->publish($subj, qq({"kind":"msg","thread":"${esc}x","body":"other thread"}));
    $bus->await(sub ($done) { $bus->flush($done) });
    for my $thread (qw(T Esc9)) {
        ($rc, $out, $err) = teai($env, 'log', '--thread', $thread, '--json');
        my @log = map { $json->decode($_)->{seq} } split /\n/, $out;
        my @page = $d->get("/thread/$thread")->{body} =~ /<article id="m(\d+)"/g;
        is_deeply \@page, \@log, "/thread/$thread shows what teai log --thread $thread shows";
    }
    is scalar(() = $d->get('/thread/Esc9')->{body} =~ /<article /g), 2, 'a thread name written with JSON escapes is found';
    my $eph0 = ephemeral();
    my $called = 0;
    my $h = $bus->thread_log('T', sub (@) { $called++ });
    ok ref $h && $h->can('cancel'), 'thread_log returns its scan handle';
    $h->cancel if ref $h;
    my $w;
    $bus->await(sub ($done) { $w = EV::timer 0.3, 0, sub { $done->(1) } });
    is $called, 0, 'cancelled, it calls back nothing';
    ok until_true(sub { ephemeral() == $eph0 }, 5), 'and leaves no consumer';
}

my ($ma, $mb) = sort map { call('new_session', { agent => 'codex', project => 'P' }) } 1, 2;
my $mk = call('new_session', { agent => 'kimi', project => 'Q' });
my $idle = call('new_session', { agent => 'grok', project => 'P' });
entry('h1', $ma, 300, agent => 'codex', kind => 'mcp', project => 'P');
entry('h1', $mb, 301, agent => 'codex', kind => 'mcp', project => 'P');
entry('h2', $mk, 302, agent => 'kimi', kind => 'wait', project => 'Q');
entry('h1', $op, 303, agent => 'shell', kind => 'wait', project => 'P', role => 'operator');
$r = $d->get('/round/new');
is $r->{status}, 200, 'GET /round/new: 200' or diag $r->{body};
like $r->{body}, qr/name="pick" value="codex1=\Q$ma\E"/, 'live sessions as checkboxes, named by the agent';
like $r->{body}, qr/name="pick" value="codex2=\Q$mb\E"/, 'numbered on a clash';
like $r->{body}, qr/name="pick" value="kimi=\Q$mk\E"/, 'a session of another project';
unlike $r->{body}, qr/value="[^"]*=\Q$op\E"/, 'not the operator';
unlike $r->{body}, qr/\Q$idle\E/, 'not a session that is not live';
like $r->{body}, qr/<textarea name="members">/, 'and a members textarea';
call('kv_delete', 'teai_peers', "h1.$op.303-1");

my $before = last_seq();
is $d->post('/round/new', { thread => 'R1', brief => 'b', members => "a=$ma" })->{status}, 403, 'start without f: 403';
is last_seq(), $before, 'nothing sent';
my $fn = $d->form_token('/round/new', '/round/new');
like $fn // '', qr/\A[0-9a-f]{40}\z/, 'the new-round form carries its token';
my $loc;
($r, $loc) = post_result($d, '/round/new', { thread => 'R1', brief => "<i>brief</i>\r\nline 2", members => "a=$ma\r\n\r\n  b=$mb \n", f => $fn }, 'POST /round/new');
is $r->{status}, 200, 'POST /round/new: result 200' or diag $r->{body};
my ($sa) = $r->{body} =~ /\ba \Q$ma\E (\d+)\b/;
my ($sb) = $r->{body} =~ /\bb \Q$mb\E (\d+)\b/;
ok $sa && $sb, 'lists a and b with their seqs' or diag $r->{body};
like $r->{body}, qr{href="/round/P/R1"}, 'and links the round';
my $after_start = last_seq();
my $r_again = $d->get($loc);
is $r_again->{status}, 200, 'reloading the round start result: 200';
like $r_again->{body}, qr/\ba \Q$ma\E $sa\b/, 'shows the same result';
is last_seq(), $after_start, 'reloading the round start result does not send again';
my $rec = record_of('P', 'R1');
is $rec->{lead}, $op, 'the lead is the operator';
is_deeply $rec->{members}, { a => { session => $ma, seqs => [$sa] }, b => { session => $mb, seqs => [$sb] } }, 'the members';
for my $case ([ $ma, $sa ], [ $mb, $sb ]) {
    my ($s, $seq) = @$case;
    is info($s)->{num_pending}, 1, "the inbox of $s holds the brief";
    my $m = call('message', $seq);
    is_deeply [ @$m{qw(kind from to thread body project agent role)} ],
        [ 'msg', $op, $s, 'R1', "<i>brief</i>\nline 2", 'P', 'shell', 'operator' ], "brief #$seq from the operator, CRLF made LF";
}
$r = $d->post('/round/new', { thread => 'R1', brief => 'x', members => "c=$mk", f => $fn });
is $r->{status}, 400, 'an existing round: 400';
like $r->{body}, qr/teai: round R1 exists in project P/, 'says so';
$r = $d->post('/round/new', { thread => 'R5', brief => 'x', members => "<b>", f => $fn });
is $r->{status}, 400, 'an invalid member: 400';
like $r->{body}, qr/teai: invalid member &#39;&lt;b&gt;&#39;: give NAME=SESSION/, 'says so, escaped';
$r = $d->post('/round/new', { thread => 'R5', brief => 'x', f => $fn });
is $r->{status}, 400, 'no member: 400';
like $r->{body}, qr/teai: no members/, 'says so';
is $d->post('/round/new', { thread => 'a.b', brief => 'x', members => "a=$ma", f => $fn })->{status}, 400, 'an invalid thread: 400';
is record_of('P', 'R5'), undef, 'no round written';
my $gone = call('new_session', { agent => 'codex', project => 'P' });
($rc, $out, $err) = teai({ %$env, TEAI_SESSION => $s1 }, 'session', 'rm', '--force', $gone);
is $rc, 0, 'a session removed' or diag $err;
$before = last_seq();
$r = $d->post('/round/new', { thread => 'R6', brief => 'x', members => "a=$ma\ng=$gone", f => $fn });
is $r->{status}, 400, 'a removed member: 400';
like $r->{body}, qr/teai: member g: session \Q$gone\E was removed/, "with Round's text";
is last_seq(), $before, 'nothing sent';
is record_of('P', 'R6'), undef, 'no round written';
$r = post_result($d, '/round/new', [ thread => 'R4', brief => 'k', pick => "kimi=$mk", f => $fn ], 'a round from a picked session');
is $r->{status}, 200, 'a round from a picked session: result 200' or diag $r->{body};
is_deeply [ keys %{ record_of('P', 'R4')->{members} } ], ['kimi'], 'the picked name';

$r = $d->get('/round/P/R1');
is $r->{status}, 200, 'GET /round/P/R1: 200' or diag $r->{body};
like row($r->{body}, 'member-a'), qr{<td>sent</td>}, 'a: sent';
like row($r->{body}, 'member-a'), qr/\Q$ma\E/, 'with its session';
like row($r->{body}, 'member-a'), qr{href="/thread/R1#m$sa"}, 'and its brief';
like row($r->{body}, 'member-b'), qr{<td>sent</td>}, 'b: sent';
like $r->{body}, qr/<body data-watch="thread:R1">/, 'it reloads on mail on R1';
like $r->{body}, qr{<form method="post" action="/round/P/R1/collect">}, 'the lead gets a collect form';
like row($r->{body}, "member-$_"), qr{<form method="post" action="/round/P/R1/resend">.*name="name" value="$_"}s,
    "and a re-send form for $_" for qw(a b);
unlike $r->{body}, qr/shown only/, 'no shown-only note';

($rc, $out, $err) = teai($env, 'exec', '--session', $ma, '--seq', $sa, '--wait', 20, '--', 'sh', '-c', 'echo "<b>a-answer</b>"');
is $rc, 0, 'a answers its brief' or diag $err;
my $ra = call('latest_seq', $op);
$r = $d->get('/round/P/R1');
like row($r->{body}, 'member-a'), qr{<td>replied</td>}, 'a: replied';
like row($r->{body}, 'member-a'), qr{href="#m$ra"}, 'linking its reply';
like article($r->{body}, $ra), qr{&lt;b&gt;a-answer&lt;/b&gt;}, 'the reply inline, escaped';
unlike $r->{body}, qr/<b>a-answer/, 'never raw';
$d->get('/test/count');
is $d->get('/round/P/R1')->{status}, 200, 'the round page again';
my %scans = $d->get('/test/counts')->{body} =~ /\b(round_\w+)=(\d+)/g;
is_deeply \%scans, { round_status => 1 }, "it scans the lead's inbox once";

my $fr = $d->form_token('/round/P/R1', '/round/P/R1/resend');
is $d->post('/round/P/R1/resend', { name => 'b' })->{status}, 403, 'resend without f: 403';
($r, $loc) = post_result($d, '/round/P/R1/resend', { name => 'b', f => $fr }, 'resend b');
is $r->{status}, 200, 'resend b: result 200' or diag $r->{body};
my ($sb2) = $r->{body} =~ /\bb \Q$mb\E (\d+)\b/;
ok $sb2, 'lists the new seq';
my $after_resend = last_seq();
is $d->get($loc)->{status}, 200, 'reloading the resend result: 200';
is last_seq(), $after_resend, 'reloading the resend result does not send again';
is_deeply record_of('P', 'R1')->{members}{b}{seqs}, [ $sb, $sb2 ], 'b has two briefs';
is info($mb)->{num_pending}, 2, 'both in its inbox';
$r = $d->post('/round/P/R1/resend', { name => 'zz', f => $fr });
is $r->{status}, 400, 'resend to a non-member: 400';
like $r->{body}, qr/teai: no member zz in round R1/, 'says so';

my $long = '<b>' . ("\x{263a}" x 30000) . 'END';
my $rb = call('publish', "teai.s.$op.$mb", { kind => 'reply', re => $sb + 0, thread => 'R1', body => $long });
$r = $d->get('/round/P/R1');
like row($r->{body}, 'member-b'), qr{<td>replied</td>}, 'b: replied';
my $cut = article($r->{body}, $rb);
like $cut, qr{<pre>&lt;b&gt;\x{263a}{21844}</pre>}, 'a long reply is cut at 64 KiB, escaped';
like $cut, qr/cut at 64 KiB of 90006 bytes/, 'with a note';
unlike $cut, qr/END/, 'the rest is not shown';

my $fc = $d->form_token('/round/P/R1', '/round/P/R1/collect');
my $pend = info($op)->{num_pending};
is $d->post('/round/P/R1/collect', {})->{status}, 403, 'collect without f: 403';
is info($op)->{num_pending}, $pend, 'nothing acked';
$r = post_result($d, '/round/P/R1/collect', { f => $fc }, 'collect');
is $r->{status}, 200, 'collect: result 200' or diag $r->{body};
like $r->{body}, qr/2 replies/, 'says how many';
ok article($r->{body}, $ra) && article($r->{body}, $rb), 'and shows them';
is info($op)->{num_pending}, $pend - 2, "the replies left the operator's inbox";
is info($op)->{num_ack_pending}, 0, 'nothing held';

my $l = call('new_session', { agent => 'claude', project => 'P' });
($rc, $out, $err) = teai({ %$env, TEAI_SESSION => $l, STDIN => 'cli brief' }, 'round', 'start', '--thread', 'R2', "a=$ma");
is $rc, 0, 'a round started on the command line' or diag $err;
$r = $d->get('/round/P/R2');
is $r->{status}, 200, 'GET /round/P/R2: 200' or diag $r->{body};
like $r->{body}, qr/led by \Q$l\E: shown only/, 'led by another session: shown only';
unlike $r->{body}, qr{action="/round/P/R2/(?:collect|resend)"}, 'no collect or re-send form';
like row($r->{body}, 'member-a'), qr{<td>sent</td>}, 'its state';
my $raw = call('kv_get', 'teai_rounds', 'P.R2');
call('kv_put', 'teai_rounds', 'P.R2', $json->encode({ %{ $json->decode($raw) }, lead => $op }));
my ($fc2, $fr2) = map { $d->form_token('/round/P/R2', "/round/P/R2/$_") } qw(collect resend);
call('kv_put', 'teai_rounds', 'P.R2', $raw);
ok $fc2 && $fr2, 'forms taken while the record named the operator';
$r = $d->post('/round/P/R2/collect', { f => $fc2 });
is $r->{status}, 400, 'collect of a round another session leads: 400';
like $r->{body}, qr/teai: round R2 is led by \Q$l\E; run this as that session/, 'names the lead';
$before = last_seq();
$r = $d->post('/round/P/R2/resend', { name => 'a', f => $fr2 });
is $r->{status}, 400, 'resend of a round another session leads: 400';
like $r->{body}, qr/teai: round R2 is led by \Q$l\E; run this as that session/, 'names the lead';
is last_seq(), $before, 'nothing sent';
$r = $d->get('/round/P/R9');
is $r->{status}, 400, 'a missing round: 400';
like $r->{body}, qr/teai: no round R9 in project P/, 'says so';

($rc, $out, $err) = teai({ %$env, TEAI_SESSION => $l, STDIN => 'q' }, 'round', 'start', '--thread', 'R3', '--project', 'Q', "a=$ma");
is $rc, 0, 'a round in project Q' or diag $err;
$r = $d->get('/rounds');
is $r->{status}, 200, 'GET /rounds: 200' or diag $r->{body};
like row($r->{body}, 'round-P.R1'), qr{<a href="/round/P/R1">R1</a>}, 'P/R1 linked';
like row($r->{body}, 'round-P.R1'), qr/\Q$op\E.*\ba, b\b/s, 'with its lead and members';
like row($r->{body}, 'round-P.R2'), qr/\Q$l\E/, 'P/R2 with its lead';
like row($r->{body}, 'round-Q.R3'), qr{<a href="/round/Q/R3">R3</a>}, 'and Q/R3';
$r = $d->get('/rounds?project=Q');
is $r->{status}, 200, 'GET /rounds?project=Q: 200';
ok row($r->{body}, 'round-Q.R3'), 'lists Q/R3';
is scalar(() = $r->{body} =~ /<tr id="round-/g), 1, 'and nothing else';
$r = $d->get('/rounds?project=%3Cx%3E');
is $r->{status}, 400, 'an invalid project: 400';
unlike $r->{body}, qr/<x>/, 'echoed escaped';
call('kv_put', 'teai_rounds', 'P.R7', $json->encode({
    thread => 'R7', project => 'P', lead => $l, created => '<script>c</script>',
    brief => { bytes => 1, sha1 => 'a' x 40 }, members => { a => { session => $ma, seqs => [ $sa + 0 ] } },
}));
for my $path ('/rounds', '/round/P/R7') {
    $r = $d->get($path);
    is $r->{status}, 200, "$path with a hostile created: 200" or diag $r->{body};
    like $r->{body}, qr{&lt;script&gt;c&lt;/script&gt;}, 'shows it escaped';
    unlike $r->{body}, qr{<script>c}, 'never raw';
}

my $snap = durables();
my $eph = ephemeral();
for my $path ('/threads', '/thread/T', '/thread/U', '/rounds', '/rounds?project=Q', '/round/new', '/round/P/R1', '/round/P/R2') {
    is $d->get($path)->{status}, 200, "GET $path";
}
is_deeply durables(), $snap, 'the pages leave every consumer as it was';
ok until_true(sub { ephemeral() == $eph }, 5), 'and no consumer of theirs behind';

$bus->await(sub ($done) { $bus->js->stream_delete('KV_teai_peers', sub (@r) { $done->(1) }) });
$r = $d->get('/round/new');
is $r->{status}, 200, 'the new-round form on a hub without teai_peers: 200' or diag $r->{body};
like $r->{body}, qr/the hub has no teai_peers bucket: run teai init/, 'says so';
like $r->{body}, qr/<textarea name="members">/, 'members can still be typed';
is $d->get('/round/P/R1')->{status}, 200, 'a round page too';
is((teai($env, 'init'))[0], 0, 'init brings the bucket back');

($rc, $out, $err) = $d->stop('TERM');
is $rc, 143, 'TERM: 143' or diag $err;

done_testing;
