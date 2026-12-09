use v5.36;
use lib 'lib', 't/lib';
use Test::More 0.96;
use IO::Socket::INET;
use JSON::PP ();
use MIME::Base64 ();
use Time::HiRes ();
use TempNats;
use App::teai::Config;
use App::teai::Bus;
use App::teai::Wire ();

my $srv = TempNats->start;
my $env = $srv->env;
my ($rc, $out, $err) = teai($env, 'init');
is $rc, 0, 'init' or diag $err;

local @ENV{keys %$env} = values %$env;
delete @ENV{grep { /^TEAI_/ && !exists $env->{$_} } keys %ENV};
my $bus = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
sub call ($m, @a) { $bus->await(sub ($done) { $bus->$m(@a, $done) }) }
my $json = JSON::PP->new->canonical;
sub entry ($host, $s, $pid, %v) { call('kv_put', 'teai_peers', "$host.$s.$pid-1", $json->encode({ pid => $pid, %v })) }

is_deeply [ teai($env, 'who') ], [ 0, '', '' ], 'nobody live';

my $s1 = call('new_session', { agent => 'codex', project => 'P', role => 'rev' });
my $s2 = call('new_session', { agent => 'grok', project => 'P', role => 'dev' });
my $s3 = call('new_session', { agent => 'claude', project => 'Q' });
my $s4 = call('new_session', { agent => 'kimi', project => 'P', role => 'rev' });
my ($t1, $t2, $t3, $t4) = map { "2026-11-27T10:00:0$_.000Z" } 1 .. 4;
entry('h1', $s1, 100, agent => 'codex', kind => 'wait', project => 'P', role => 'rev', ts => $t1);
entry('h2', $s1, 101, agent => 'codex', kind => 'mcp', cwd => '/p/one', project => 'P', role => 'rev', ts => $t2);
entry('h1', $s2, 102, agent => 'grok', kind => 'exec', project => 'P', role => 'dev', ts => $t3);
entry('h1', $s3, 103, agent => 'claude', kind => 'mcp', project => 'Q', role => undef, ts => $t4);

my %line = (
    $s1 => "$s1 agent=codex project=P role=rev live=mcp,wait host=h1,h2 seen=$t2\n",
    $s2 => "$s2 agent=grok project=P role=dev live=exec host=h1 seen=$t3\n",
    $s3 => "$s3 agent=claude project=Q role=- live=mcp host=h1 seen=$t4\n",
);
sub lines (@ids) { join '', @line{ sort @ids } }

($rc, $out, $err) = teai($env, 'who');
is_deeply [ $rc, $err ], [ 0, '' ], 'who exits 0 quietly';
is $out, lines($s1, $s2, $s3), 'one line per live session, sorted by id; a session with no entry is left out';
for my $case ([ [ '--project', 'P' ], [ $s1, $s2 ] ], [ [ '--role', 'rev' ], [$s1] ], [ [ '--agent', 'grok' ], [$s2] ],
    [ [ '--project', 'P', '--role', 'dev' ], [$s2] ], [ [ '--project', 'Z' ], [] ], [ [ '--agent', 'claude', '--project', 'P' ], [] ],
    [ [ '--role', '' ], [$s3] ], [ [ '--project', '' ], [] ]) {
    is_deeply [ teai($env, 'who', @{ $case->[0] }) ], [ 0, lines(@{ $case->[1] }), '' ], "who @{ $case->[0] }";
}

($rc, $out, $err) = teai($env, 'who', '--json');
is $rc, 0, 'who --json exits 0' or diag $err;
my @recs = map { JSON::PP::decode_json($_) } split /\n/, $out;
is_deeply [ map { $_->{session} } @recs ], [ sort $s1, $s2, $s3 ], 'one object per live session, sorted';
my %rec = map { $_->{session} => $_ } @recs;
my $s1_entries = [
    { kind => 'wait', host => 'h1', pid => 100, cwd => undef, seen => $t1 },
    { kind => 'mcp', host => 'h2', pid => 101, cwd => '/p/one', seen => $t2 },
];
is_deeply [ sort keys %{ $rec{$s1} // {} } ], [qw(agent entries hosts live project role seen session)], '--json keys';
is_deeply $rec{$s1}, { session => $s1, agent => 'codex', project => 'P', role => 'rev', live => [qw(mcp wait)],
    hosts => [qw(h1 h2)], seen => $t2, entries => $s1_entries }, '--json values';
ok exists $rec{$s3}{role} && !defined $rec{$s3}{role}, '--json role null';
is_deeply [ map { $_->{session} } map { JSON::PP::decode_json($_) } split /\n/, (teai($env, 'who', '--json', '--role', 'dev'))[1] ],
    [$s2], '--json with a filter';

{
    entry('h2', $s1, 104, agent => 'codex', kind => 'mcp', cwd => '/p/two', project => 'P', role => 'rev', ts => $t2);
    entry('h1', $s2, 105, agent => 'grok', kind => 'exec', project => 'P', role => 'dev', ts => $t3);
    my $warning = "teai: session $s1 is served by 2 teai mcp processes (101\@h2:/p/one, 104\@h2:/p/two)\n";
    ($rc, $out, $err) = teai($env, 'who');
    is $rc, 0, 'who exits 0 with shared MCP';
    like $out, qr/^\Q$s1\E .* live=mcp\(2\),wait /m, 'who shows two MCP entries';
    like $out, qr/^\Q$s2\E .* live=exec\(2\) /m, 'who shows counts for other kinds too';
    is $err, $warning, 'who warns once for the shared MCP session';
    is_deeply [ teai($env, 'who', '--role', 'dev') ], [ 0, $line{$s2} =~ s/live=exec/live=exec(2)/r, '' ],
        'who warns only for listed sessions';
    ($rc, $out, $err) = teai($env, 'who', '--json', '--role', 'rev');
    is_deeply [ $rc, $err ], [ 0, $warning ], 'who --json warns once on stderr';
    is_deeply JSON::PP::decode_json($out)->{entries}, [ @$s1_entries,
        { kind => 'mcp', host => 'h2', pid => 104, cwd => '/p/two', seen => $t2 },
    ], 'who --json shows both MCP entries and the wait entry';
}

for my $case ([ [ '--agent', 'bogus' ], "unknown agent 'bogus'" ], [ [ '--project', 'a.b' ], "invalid project id 'a.b'" ],
    [ [ '--role', 'a.b' ], "invalid role 'a.b'" ], [ ['extra'], 'usage: teai who [--project P] [--role R] [--agent AGENT] [--json]' ]) {
    is_deeply [ teai($env, 'who', @{ $case->[0] }) ], [ 2, '', "teai: $case->[1]\n" ], "who @{ $case->[0] }: exit 2";
}
($rc, $out, $err) = teai($env, 'who', '--bogus');
is $rc, 2, 'who --bogus exits 2';
like $err, qr/^teai: usage: teai who \[--project P\] \[--role R\] \[--agent AGENT\] \[--json\]$/m, 'with the usage';

{
    my $hole = IO::Socket::INET->new(Listen => 1, LocalAddr => '127.0.0.1', LocalPort => 0) or die "listen: $!";
    my $t0 = time;
    ($rc, $out, $err) = teai($srv->env(TEAI_URL => 'nats://127.0.0.1:' . $hole->sockport), 'who', '--project', 'a.b');
    is_deeply [ $rc, $out, $err ], [ 2, '', "teai: invalid project id 'a.b'\n" ], 'options are checked before connecting';
    cmp_ok time - $t0, '<', 3, 'at once';
}

{
    my $bare = TempNats->start;
    is_deeply [ teai($bare->env, 'who') ], [ 3, '', "teai: the hub has no teai_peers bucket: run teai init\n" ],
        'a hub without teai_peers: exit 3 with the init hint';
    my $be = $bare->env(TEAI_SESSION => 'claude-aaaaaaaaaa');
    is_deeply [ teai($be, 'send', 'live:P', 'x') ], [ 3, '', "teai: the hub has no teai_peers bucket: run teai init\n" ],
        'send live:P on that hub: the same';
}

sub until_true ($cond, $secs = 20) {
    my $t = Time::HiRes::time() + $secs;
    until ($cond->()) { return 0 if Time::HiRes::time() > $t; Time::HiRes::sleep(0.05) }
    return 1;
}
sub left_in ($s) { my $i = call('consumer_info', $s) // {}; ($i->{num_pending} // 0) + ($i->{num_ack_pending} // 0) }
sub last_seq ($b = $bus) {
    $b->await(sub ($done) { $b->js->stream_info('TEAI', sub ($i, $e = undef, @) { $done->($i && $i->{state}{last_seq}, $e) }) });
}
sub since ($seq) {
    my @r;
    $bus->await(sub ($done) {
        $bus->scan(from => $seq + 1, record => sub ($r) { push @r, $r; 0 }, done => sub ($n, $e = undef) { $done->(1, $e) });
    });
    return @r;
}
sub copies ($out) { [ map { [ split / / ] } split /\n/, $out ] }
sub inbox_json ($s) { map { $json->decode($_) } split /\n/, (teai($srv->env(TEAI_SESSION => $s), 'inbox', '--json'))[1] }

{
    call('kv_delete', 'teai_peers', $_) for keys %{ call('kv_entries', 'teai_peers') };
    my $now = App::teai::Wire::utc_now();
    my %s = (
        me => [ { agent => 'claude', project => 'P' }, 'wait' ],
        f1 => [ { agent => 'codex', project => 'P' }, 'wait' ],
        f2 => [ { agent => 'kimi', project => 'P', role => 'rev' }, 'mcp' ],
        f3 => [ { agent => 'grok', project => 'P' }, 'exec' ],
        f4 => [ { agent => 'agy', project => 'Q' }, 'wait' ],
        op => [ { agent => 'shell', project => 'P', role => 'operator' }, 'wait' ],
    );
    my %id;
    my $pid = 200;
    for my $n (sort keys %s) {
        my ($attrs, $kind) = @{ $s{$n} };
        $id{$n} = call('new_session', $attrs);
        entry('h1', $id{$n}, $pid++, %$attrs, kind => $kind, ts => $now);
    }
    my ($me, $f1, $f2) = @id{qw(me f1 f2)};
    my $me_env = $srv->env(TEAI_SESSION => $me);

    my $mark = last_seq();
    ($rc, $out, $err) = teai($me_env, 'send', 'live:P', 'hi');
    is_deeply [ $rc, $err ], [ 0, '' ], 'send live:P exits 0 quietly';
    like $out, qr/\A(\d+ \S+\n){2}\z/, 'one line SEQ ID per copy';
    my $c = copies($out);
    is_deeply [ map { $_->[1] } @$c ], [ sort $f1, $f2 ],
        'the live interactive sessions of P, sorted; not exec-only, another project, role operator or the sender';
    is_deeply [ map { [ @$_{qw(seq to from kind body via)} ] } since($mark) ], [ map { [ @$_, $me, 'msg', 'hi', 'live:P' ] } @$c ],
        'one copy each, in that order, with via live:P';
    is_deeply [ map { left_in($id{$_}) } qw(f1 f2 f3 f4 op me) ], [ 1, 1, 0, 0, 0, 0 ], 'nobody else holds one';
    my ($r) = inbox_json($f1);
    is_deeply [ $r->{via}, $r->{from}, $r->{body} ], [ 'live:P', $me, 'hi' ], 'inbox --json shows via';
    ($rc, $out) = teai($srv->env(TEAI_SESSION => $f2), 'inbox');
    my ($f2_seq) = map { $_->[0] } grep { $_->[1] eq $f2 } @$c;
    like $out, qr/\A--- #$f2_seq \S+ $me -> $f2 msg via=live:P\nhi\n\z/, 'inbox shows via=ADDR';

    $mark = last_seq();
    ($rc, $out, $err) = teai($me_env, 'send', 'role:P/rev', '--thread', 'T', 'r');
    is_deeply [ $rc, $err ], [ 0, '' ], 'send role:P/rev exits 0';
    $c = copies($out);
    is_deeply [ map { $_->[1] } @$c ], [$f2], 'one line, for the session with that role';
    is_deeply [ map { [ @$_{qw(seq to thread via)} ] } since($mark) ], [ [ $c->[0][0], $f2, 'T', 'role:P/rev' ] ],
        'its copy carries via role:P/rev and the thread';
    inbox_json($f2);

    entry('h2', $f1, 300, agent => 'codex', kind => 'mcp', project => 'P', ts => $now);
    my $old = 'codex-0ldsess10n';
    call('ensure_consumer', $old);
    is_deeply call('session_attrs', $old), {}, 'a session from before 0.08 has no metadata';
    entry('h1', $old, 301, agent => 'codex', kind => 'waiter', project => 'P', ts => $now);
    $mark = last_seq();
    ($rc, $out, $err) = teai($me_env, 'send', 'live:P', 'again');
    is $rc, 0, 'send live:P again' or diag $err;
    $c = copies($out);
    is_deeply [ map { $_->[1] } @$c ], [ sort $f1, $f2, $old ],
        'a session live on two hosts gets one copy; one without metadata is found by its presence project';
    is scalar(() = since($mark)), 3, 'three copies stored';
    inbox_json($_) for $f1, $f2, $old;

    for my $a ('live:Z', 'role:P/nobody', 'role:P/operator', 'role:Q/rev') {
        $mark = last_seq();
        is_deeply [ teai($me_env, 'send', $a, 'x') ], [ 1, '', "teai: no live session for $a\n" ], "send $a: exit 1";
        is last_seq(), $mark, "send $a: nothing sent";
    }
    is_deeply [ teai($me_env, 'ask', 'live:Z', '--timeout', 5, 'x') ], [ 1, '', "teai: no live session for live:Z\n" ],
        'ask live:Z: exit 1';
    for my $bad ('live:a.b', 'role:P', 'role:P/R/x', 'nope') {
        is_deeply [ teai($me_env, 'send', $bad, 'x') ], [ 2, '', "teai: invalid target '$bad'\n" ], "send $bad: exit 2";
        is_deeply [ teai($me_env, 'ask', $bad, 'x') ], [ 2, '', "teai: invalid target '$bad'\n" ], "ask $bad: exit 2";
    }
    is_deeply [ teai($me_env, 'send', 'session:a.b', 'x') ], [ 2, '', "teai: invalid id 'a.b'\n" ], 'session:a.b: invalid id';
    like +(teai($me_env, 'send'))[2], qr{^teai: usage: teai send session:ID\|live:P\|role:P/R\|project:P \[--thread T\] \[BODY\|-\]$}m,
        'send usage';
    like +(teai($me_env, 'ask'))[2],
        qr{^teai: usage: teai ask session:ID\|live:P\|role:P/R\|project:P \[--thread T\] \[--timeout S\] \[--async\] \[--json\] \[BODY\|-\]$}m,
        'ask usage';

    my @live = sort $f1, $f2, $old;
    my $bg = teai_bg($me_env, 'ask', 'live:P', '--timeout', 10, 'q?');
    ok until_true(sub { left_in($f2) == 1 }), 'the ask reaches s2';
    my ($q) = inbox_json($f2);
    is_deeply [ @$q{qw(kind via)} ], [ 'ask', 'live:P' ], 'an ask copy with via';
    call('publish', App::teai::Wire::session_subject($me, $f1), { kind => 'reply', re => $q->{seq}, body => 'forged' });
    ($rc, $out, $err) = teai($srv->env(TEAI_SESSION => $f2), 'reply', $q->{seq}, 'a!');
    is $rc, 0, 's2 replies to its copy' or diag $err;
    ($rc, $out, $err) = $bg->wait(20);
    is $rc, 0, 'ask live:P: exit 0 on the reply' or diag $err;
    like $out, qr/\A--- #\d+ \S+ $f1 -> $me reply re=$q->{seq}\nforged\n--- #\d+ \S+ $f2 -> $me reply re=$q->{seq}\na!\n\z/,
        'a reply to one copy from another session is not the one; the reply of the copy\'s session is';
    my @sent = $err =~ /^teai: ask #(\d+) sent to (\S+)$/mg;
    is_deeply [ @sent[ grep { $_ % 2 } 0 .. $#sent ] ], \@live, 'stderr names each copy';
    is $err, join('', map { "teai: ask #$sent[2 * $_] sent to $sent[2 * $_ + 1]\n" } 0 .. $#live), 'and nothing else';
    ok grep({ $sent[$_] == $q->{seq} } 0, 2, 4), 'the seq of s2\'s copy is among them';
    inbox_json($_) for $f1, $old;

    $bg = teai_bg($me_env, 'ask', 'live:P', '--timeout', 2, 'q2?');
    ok until_true(sub { left_in($f2) == 1 }), 'another ask';
    ($q) = inbox_json($f2);
    call('publish', App::teai::Wire::session_subject($me, $f1), { kind => 'reply', re => $q->{seq}, body => 'not it' });
    ($rc, $out, $err) = $bg->wait(20);
    is $rc, 1, 'no reply in time: exit 1';
    @sent = $err =~ /^teai: ask #(\d+) sent to \S+$/mg;
    is scalar(@sent), 3, 'three copies';
    like $err, qr/^teai: no reply to #$sent[0], #$sent[1], #$sent[2] yet; collect it later with teai inbox --re $sent[0],$sent[1],$sent[2]\n\z/m,
        'the timeout names every copy';
    inbox_json($_) for $f1, $old;

    ($rc, $out, $err) = teai($me_env, 'ask', '--async', 'role:P/rev', 'q3?');
    is_deeply [ $rc, $err ], [ 0, '' ], 'ask --async role:P/rev exits 0 quietly';
    like $out, qr/\A\d+ \Q$f2\E\n\z/, 'and prints SEQ ID';
    ($q) = inbox_json($f2);
    is_deeply [ $q->{seq}, $q->{kind}, $q->{via} ], [ (split / /, $out)[0], 'ask', 'role:P/rev' ], 'the ask it sent';
}

{
    require App::teai::Address;
    my $from = 'shell-aaaaaaaaaa';
    my $tgt = call('new_session', { agent => 'codex' });
    my $deliver = sub ($addr, $payload) {
        $bus->await(sub ($done) { App::teai::Address::deliver($bus, $addr, $payload, $from, $done) });
    };
    my $read = 0;
    no warnings 'redefine';
    my $list = \&App::teai::Presence::list;
    local *App::teai::Presence::list = sub (@a) { $read++; $list->(@a) };
    my $mark = last_seq();
    my $c = $deliver->({ type => 'session', id => $tgt }, { kind => 'msg', body => 'b', via => 'live:P' });
    is_deeply [ map { [ sort keys %$_ ] } @$c ], [ [qw(seq to)] ], 'deliver session:ID: one copy';
    is_deeply [ map { [ @$_{qw(seq to via)} ] } since($mark) ], [ [ $c->[0]{seq}, $tgt, undef ] ], 'without via';
    my $raw = $bus->await(sub ($done) { $bus->js->stream_msg_get('TEAI', { seq => $c->[0]{seq} }, $done) });
    unlike MIME::Base64::decode_base64($raw->{message}{data}), qr/"via"/, 'not even in the stored payload';
    is $read, 0, 'and no presence read';
    my $e = eval { $deliver->({ type => 'role', project => 'Z', role => 'r' }, { kind => 'msg', body => 'b' }); 1 } ? undef : $@;
    is_deeply [ map { App::teai::Err->can($_)->($e) } qw(code msg) ], [ 1, 'no live session for role:Z/r' ],
        'deliver to nobody: exit code 1';
    is $read, 1, 'one presence read';
    is last_seq(), $c->[0]{seq}, 'nothing sent';
    inbox_json($tgt);
}

{
    my $me = call('new_session', { agent => 'claude', project => 'RMP' });
    my $keep = call('new_session', { agent => 'codex', project => 'RMP' });
    my $gone = call('new_session', { agent => 'kimi', project => 'RMP', role => 'rev' });
    my $now = App::teai::Wire::utc_now();
    my $live = sub ($s, $pid) { entry('h1', $s, $pid, agent => 'kimi', kind => 'mcp', project => 'RMP', role => 'rev', ts => $now) };
    $live->($gone, 500);
    entry('h1', $keep, 501, agent => 'codex', kind => 'wait', project => 'RMP', ts => $now);
    ($rc, $out, $err) = teai($env, 'session', 'rm', '--force', $gone);
    is $rc, 0, 'rm --force of a live session' or diag $err;
    $live->($gone, 500);
    my $me_env = $srv->env(TEAI_SESSION => $me);
    my $mark = last_seq();
    ($rc, $out, $err) = teai($me_env, 'send', 'live:RMP', 'x');
    is_deeply [ $rc, $err ], [ 0, '' ], 'send live:P after its entry is written again';
    is_deeply [ map { $_->[1] } @{ copies($out) } ], [$keep], 'no copy to the removed session';
    is_deeply [ map { $_->{to} } since($mark) ], [$keep], 'none stored for it';
    $mark = last_seq();
    is_deeply [ teai($me_env, 'send', 'role:RMP/rev', 'x') ], [ 1, '', "teai: no live session for role:RMP/rev\n" ],
        'when it was the only target: no live session';
    is last_seq(), $mark, 'nothing sent';
    ($rc, $out) = teai($env, 'who', '--project', 'RMP');
    unlike $out, qr/^\Q$gone\E /m, 'who does not list it';
    like $out, qr/^\Q$keep\E /m, 'but the others';
    inbox_json($keep);
}

{
    my ($deny, $ok, $me) = qw(agy-aaaaaaaaaa codex-bbbbbbbbbb claude-cccccccccc);
    my $admin = '{user: admin, password: a}';
    my $lim = qq({user: lim, password: l, permissions: {publish: {deny: ["teai.s.$deny.>"]}}});
    my $asrv = TempNats->start(conf => "authorization { users = [ $admin, $lim ] }");
    my $ae = $asrv->env(TEAI_USER => 'admin', TEAI_PASSWORD => 'a');
    is +(teai($ae, 'init'))[0], 0, 'init on a hub with users';
    my $ab = do {
        local @ENV{qw(TEAI_URL TEAI_USER TEAI_PASSWORD)} = ($asrv->url, 'admin', 'a');
        App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
    };
    my $acall = sub ($m, @a) { $ab->await(sub ($done) { $ab->$m(@a, $done) }) };
    my $now = App::teai::Wire::utc_now();
    for my $s ($deny, $ok, $me) {
        $acall->('ensure_consumer', $s);
        $acall->('kv_put', 'teai_peers', "h1.$s.1-1", $json->encode({ kind => 'wait', project => 'P', ts => $now }));
    }
    my $le = $asrv->env(TEAI_USER => 'lim', TEAI_PASSWORD => 'l', TEAI_SESSION => $me);
    my $denied = qq{teai: not sent to $deny: Permissions Violation for Publish to "teai.s.$deny.$me"\n};
    my $mark = last_seq($ab);
    ($rc, $out, $err) = teai($le, 'send', 'live:P', 'x');
    is $rc, 3, 'a copy the server denies: exit 3';
    like $out, qr/\A(\d+) \Q$ok\E\n\z/, 'after sending the others';
    is $err, $denied, 'naming the session and the error';
    is last_seq($ab), $mark + 1, 'one copy stored';

    ($rc, $out, $err) = teai($le, 'ask', '--async', 'live:P', 'x?');
    is_deeply [ $rc, $err ], [ 3, $denied ], 'ask --async: the same';
    like $out, qr/\A\d+ \Q$ok\E\n\z/, 'ask --async: the line of the copy sent';

    ($rc, $out, $err) = teai($le, 'ask', '--timeout', 1, 'live:P', 'y?');
    is $rc, 3, 'a waiting ask with a denied copy: exit 3 after the wait';
    like $err, qr/\A\Q$denied\Eteai: ask #(\d+) sent to \Q$ok\E\nteai: no reply to #\1 yet; collect it later with teai inbox --re \1\n\z/,
        'one copy sent: the 0.07 timeout text';

    $acall->('kv_delete', 'teai_peers', "h1.$ok.1-1");
    $mark = last_seq($ab);
    is_deeply [ teai($le, 'send', 'live:P', 'x') ], [ 3, '', $denied ], 'every copy denied: exit 3, nothing printed';
    is last_seq($ab), $mark, 'nothing stored';
}

done_testing;
