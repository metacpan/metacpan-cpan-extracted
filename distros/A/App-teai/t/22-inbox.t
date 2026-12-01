use v5.36;
use lib 'lib', 't/lib';
use Test::More 0.96;
use IO::Select;
use JSON::PP ();
use POSIX ();
use Time::HiRes qw(time sleep);
use TempNats;
use App::teai ();
use App::teai::Config;
use App::teai::Bus;
use App::teai::Wire ();

my $long = $ENV{TEAI_LONG_TESTS};
my $srv = TempNats->start;
my $from = 'claude-aaaaaaaaaa';
my $senv = $srv->env(TEAI_SESSION => $from);

my ($rc, $out, $err) = teai($senv, 'init');
is $rc, 0, 'init' or diag $err;

local @ENV{keys %$senv} = values %$senv;
delete @ENV{grep { /^TEAI_/ && !exists $senv->{$_} } keys %ENV};
my $bus = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
sub call ($m, @a) { $bus->await(sub ($done) { $bus->$m(@a, $done) }) }
sub call_js ($m, @a) { $bus->await(sub ($done) { $bus->js->$m(@a, $done) }) }

my $sid = call('create_session', 'codex');
my $env = $srv->env(TEAI_SESSION => $sid);

sub queue ($body, $thread = undef) {
    call('publish', App::teai::Wire::session_subject($sid, $from),
        { kind => 'msg', body => $body, thread => $thread });
}
sub inbox (@a) { teai($env, 'inbox', @a) }
sub records ($o) { map { [split /\n/, $_, 2] } split /^(?=--- #)/m, $o }
sub bodies ($o) { [map { $_->[1] =~ s/\n\z//r } records($o)] }
sub info () { call('consumer_info', $sid) }
sub until_true ($cond, $secs = 20) {
    my $t = time + $secs;
    until ($cond->()) { return 0 if time > $t; sleep 0.05 }
    return 1;
}
sub lock_held () { my $fh = App::teai::Config::reader_lock($sid, 1); !defined $fh }

sub hold_lock ($session, $secs) {
    pipe my ($r, $w) or die "pipe: $!";
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        close $r;
        my $fh = App::teai::Config::reader_lock($session, 1) or POSIX::_exit(1);
        syswrite $w, "held\n";
        sleep $secs;
        POSIX::_exit(0);
    }
    close $w;
    my $line = IO::Select->new($r)->can_read(20) ? <$r> : undef;
    die "lock holder did not start\n" unless ($line // '') eq "held\n";
    return $pid;
}

{
    queue('A1');
    queue('A2', 'T');
    queue('A3');
    ($rc, $out, $err) = inbox();
    is $rc, 0, 'inbox exits 0' or diag $err;
    is_deeply bodies($out), [qw(A1 A2 A3)], 'first record plus drain';
    my @r = records($out);
    like $r[0][0], qr/\A--- #\d+ \d{4}-\d\d-\d\dT\S+Z \Q$from\E -> \Q$sid\E msg\z/, 'header';
    like $r[1][0], qr/ thread=T\z/, 'thread in header';
    is $err, '', 'no stderr';
}

{
    queue('B1', 'T');
    queue('B2');
    ($rc, $out, $err) = inbox('--thread', 'T', '--count', 1, '--wait', 5);
    is $rc, 0, 'count satisfied exits 0' or diag $err;
    is_deeply bodies($out), ['B1'], 'count stops without drain';
    ($rc, $out) = inbox();
    is_deeply bodies($out), ['B2'], 'rest left for the next inbox';
    my $t0 = time;
    ($rc, $out, $err) = inbox('--wait', 1);
    is $rc, 1, 'empty wait exits 1';
    is $out, '', 'nothing printed';
    cmp_ok time - $t0, '>=', 0.9, 'waited';
}

{
    queue('G1');
    queue('G2', 'T');
    queue('G3');
    ($rc, $out, $err) = inbox('--thread', 'T', '--count', 1, '--wait', 5);
    is $rc, 0, 'count exits 0' or diag $err;
    is_deeply bodies($out), [qw(G1 G2)], 'other records met on the way are printed';
    ($rc, $out, $err) = inbox('--json');
    is $rc, 0, 'json exits 0' or diag $err;
    like $out, qr/\A\{[^\n]*\}\n\z/, 'one json line';
    my $j = JSON::PP::decode_json($out);
    is $j->{body}, 'G3', 'json body';
    is $j->{to}, $sid, 'json to';
    is $j->{from}, $from, 'json from';
    ($rc, $out, $err) = inbox('--thread', 'T');
    is $rc, 2, '--thread without --count exits 2';
}

{
    queue('K1', 'T');
    queue('K2', 'T');
    queue('K3');
    queue('K4', 'T');
    ($rc, $out, $err) = inbox('--thread', 'T', '--count', 2);
    is $rc, 0, 'queued records count without --wait' or diag $err;
    is_deeply bodies($out), [qw(K1 K2)], 'stops once satisfied';
    ($rc, $out, $err) = inbox('--thread', 'T', '--count', 5);
    is $rc, 1, 'unsatisfied count exits 1';
    is_deeply bodies($out), [qw(K3 K4)], 'reads what is queued after the deadline';
}

{
    queue('C1');
    ($rc, $err) = teai_closed_stdout($env, 'inbox');
    is $rc, 3, 'closed stdout exits 3';
    like $err, qr/^teai: output failed$/m, 'output failed';
    ($rc, $out, $err) = inbox('--wait', 10);
    is $rc, 0, 'next inbox exits 0' or diag $err;
    is_deeply bodies($out), ['C1'], 'unwritten record comes back';
    like $out, qr/^--- #.* delivered=2$/m, 'delivered=2';
}

{
    my $d = queue('D1');
    my $bg = teai_bg({ %$env, TEAI_TEST_PAUSE_EMIT => 5 }, 'inbox');
    ok until_true(sub { (info()->{num_ack_pending} // 0) == 1 }), 'record in hand';
    $bg->kill('TERM');
    ($rc, $out, $err) = $bg->wait;
    is $rc, 143, 'TERM exits 143';
    is $out, '', 'nothing written';
    my $t0 = time;
    ($rc, $out, $err) = inbox('--wait', 10);
    is $rc, 0, 'record back' or diag $err;
    is_deeply bodies($out), ['D1'], 'D1 redelivered';
    like $out, qr/^--- #\Q$d\E .* delivered=2$/m, 'redelivered, not new';
    cmp_ok time - $t0, '<', 10, 'returned before ack_wait';
}

{
    my $bg = teai_bg($env, 'inbox', '--wait', 20);
    ok until_true(\&lock_held), 'background reader holds the lock';
    ($rc, $out, $err) = inbox('--no-wait-lock');
    is $rc, 4, 'second reader exits 4';
    like $err, qr/^teai: session \Q$sid\E is being read by another process$/m, 'busy message';
    my $t0 = time;
    $bg->kill('INT');
    ($rc, $out) = $bg->wait;
    is $rc, 130, 'INT exits 130';
    is $out, '', 'nothing written';
    cmp_ok time - $t0, '<', 10, 'exits at once';
    ok !lock_held(), 'lock released';
}

{
    call_js('consumer_delete', 'TEAI', "s_$sid");
    ok !info(), 'consumer deleted';
    queue('E1');
    ($rc, $out, $err) = inbox('--wait', 10);
    is $rc, 0, 'inbox after delete exits 0' or diag $err;
    ok((grep { $_ eq 'E1' } @{ bodies($out) }), 'E1 printed');
    ok info(), 'consumer recreated';
}

{
    $bus->nats->publish("teai.s.$sid.x", 'not json');
    call('flush');
    queue('F1');
    ($rc, $out, $err) = inbox();
    is $rc, 0, 'malformed skipped' or diag $err;
    like $err, qr/^teai: dropped malformed message #\d+$/m, 'malformed reported';
    is_deeply bodies($out), ['F1'], 'F1 printed';
    $bus->nats->publish("teai.s.$sid.x", JSON::PP->new->encode({ kind => 'msg', re => '7x', body => 'bad' }));
    call('flush');
    queue('F2');
    ($rc, $out, $err) = inbox();
    is $rc, 0, 'bad re skipped' or diag $err;
    like $err, qr/^teai: dropped malformed message #\d+$/m, 'bad re reported';
    is_deeply bodies($out), ['F2'], 'F2 printed';
    is call('consumer_info', $sid)->{num_ack_pending}, 0, 'bad re acked';
}

{
    queue('L1');
    my $holder = hold_lock($sid, 10);
    my $t0 = time;
    ($rc, $out, $err) = inbox('--wait', 2);
    my $took = time - $t0;
    kill 'KILL', $holder;
    waitpid $holder, 0;
    is $rc, 4, "lock still busy at the deadline exits 4" or diag $err;
    is $err, "teai: session $sid is being read by another process\n", "names the lock";
    is $out, '', 'nothing printed';
    cmp_ok $took, '>=', 1.9, 'waited for the lock';
    cmp_ok $took, '<', 6, 'lock wait bounded by --wait';
    is info()->{num_pending}, 1, 'message not taken';
    ($rc, $out, $err) = inbox();
    is_deeply bodies($out), ['L1'], 'next reader gets it';
}

{
    my $holder = hold_lock($sid, 10);
    my $missed = 0;
    local $SIG{TERM} = sub { $missed++ };
    my $t = EV::timer 0.3, 0, sub { kill 'TERM', $$ };
    my $t0 = time;
    my $e = eval { $bus->await(sub ($done) {
        $bus->receive(session => $sid, want => sub ($r) { 1 }, emit => sub ($r) { 1 }, drain => 1, $done);
    }); 1 } ? undef : $@;
    my $took = time - $t0;
    kill 'KILL', $holder;
    waitpid $holder, 0;
    is $missed, 0, 'receive owns TERM while waiting for the lock';
    is ref $e && App::teai::Err::code($e), 143, 'TERM during lock wait ends with 143';
    cmp_ok $took, '<', 5, 'at once';
}

{
    my $ps = TempNats->start(ping_interval => '1s', ping_max => 2);
    my $pbus = do {
        local $ENV{TEAI_URL} = $ps->url;
        App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
    };
    $pbus->await(sub ($d) { $pbus->init($d) });
    my $psid = $pbus->await(sub ($d) { $pbus->create_session('codex', $d) });
    $pbus->await(sub ($d) {
        $pbus->publish(App::teai::Wire::session_subject($psid, $from), { kind => 'msg', body => 'P1' }, $d);
    });
    my $holder = hold_lock($psid, 5);
    my @got;
    my $t0 = time;
    my $n = eval { $pbus->await(sub ($d) {
        $pbus->receive(session => $psid, want => sub ($r) { 1 },
            emit => sub ($r) { push @got, $r->{body}; 1 }, drain => 1, $d);
    }) };
    my $e = $@;
    my $took = time - $t0;
    waitpid $holder, 0;
    is $e, '', 'reader survives a long lock wait' or diag ref $e ? App::teai::Err::msg($e) : $e;
    is $n, 1, 'satisfied';
    is_deeply \@got, ['P1'], 'P1 read after the lock was released';
    cmp_ok $took, '>=', 4, 'waited for the lock';
    is $pbus->{disconnects}, 0, 'pings answered while waiting for the lock';
}

SKIP: {
    skip 'TEAI_LONG_TESTS not set', 4 unless $long;
    my $h = queue('H1');
    pipe my ($r, $w) or die "pipe: $!";
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        close $r;
        open STDOUT, '>&', $w or POSIX::_exit(127);
        { no warnings 'exec'; exec $^X, '-Ilib', '-MApp::teai::Config', '-MApp::teai::Bus', '-e', <<'EOS', $sid; }
use v5.36;
my $bus = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
my $r = $bus->await(sub ($d) { $bus->fetch($ARGV[0], { expires => 10 }, $d) });
$| = 1;
print 'ready ', ($r ? $r->{seq} : 'none'), "\n";
sleep 300;
EOS
        POSIX::_exit(127);
    }
    close $w;
    my $line = IO::Select->new($r)->can_read(20) ? <$r> : undef;
    is $line, "ready $h\n", 'child holds the record unacked';
    kill 'KILL', $pid;
    waitpid $pid, 0;
    ($rc, $out, $err) = inbox('--wait', 45);
    is $rc, 0, 'record returns after ack_wait' or diag $err;
    is_deeply bodies($out), ['H1'], 'H1 printed';
    like $out, qr/^--- #\Q$h\E .* delivered=2$/m, 'delivered=2';
}

sub receive (%a) {
    $bus->await(sub ($done) {
        $bus->receive(session => $sid, want => sub ($r) { 0 }, emit => sub ($r) { 1 }, %a, $done);
    });
}

{
    my $s = queue('R1');
    my @emitted;
    my $acks = 0;
    my $real_ack = \&App::teai::Bus::ack;
    no warnings 'redefine';
    local *App::teai::Bus::ack = sub ($self, $rec) { $acks++ ? $real_ack->($self, $rec) : $self->nak($rec) };
    my $n = receive(wait => 2, emit => sub ($r) { push @emitted, $r->{seq}; 1 });
    is $n, 0, 'want never satisfied';
    is_deeply \@emitted, [$s], 'repeated seq not emitted again';
    is $acks, 2, 'repeat acked';
    is info()->{num_ack_pending}, 0, 'nothing pending';
}

{
    my $errf = $srv->dir . '/inproc.err';
    open my $save, '>&', \*STDERR or die $!;
    open STDERR, '>', $errf or die $!;
    my $t = EV::timer 2.5, 0, sub { $bus->nats->publish("teai.s.$sid.x", 'not json') };
    my $t0 = time;
    my $n = receive(wait => 3);
    my $took = time - $t0;
    open STDERR, '>&', $save or die $!;
    is $n, 0, 'nothing wanted';
    cmp_ok $took, '<', 4.5, 'malformed message does not extend the wait';
    open my $fh, '<', $errf or die $!;
    like do { local $/; <$fh> }, qr/dropped malformed message/, 'malformed dropped during wait';
}

{
    my $missed = 0;
    local $SIG{TERM} = sub { $missed++ };
    my $t = EV::timer 0.3, 0, sub { kill 'TERM', $$ };
    my $t0 = time;
    my $e = eval { receive(wait => 10); 1 } ? undef : $@;
    is $missed, 0, 'receive owns TERM';
    is ref $e && App::teai::Err::code($e), 143, 'TERM ends receive with 143';
    is ref $e && App::teai::Err::msg($e), 'terminated', 'message';
    cmp_ok time - $t0, '<', 5, 'at once';
    ok !lock_held(), 'lock released after abort';
}

{
    my $holder = hold_lock($sid, 10);
    my $t0 = time;
    my $e = eval { receive(wait => 1); 1 } ? undef : $@;
    my $took = time - $t0;
    kill 'KILL', $holder;
    waitpid $holder, 0;
    is ref $e && App::teai::Err::code($e), 4, 'receive whose lock wait ends without the lock fails with 4';
    is ref $e && App::teai::Err::msg($e), "session $sid is being read by another process", 'names the lock';
    cmp_ok $took, '>=', 0.9, 'after waiting for the lock';
}


{
    my ($x, $y) = map { call('create_session', 'codex') } 1 .. 2;
    my $setup = sub (@steps) {
        my $l = call('create_session', 'claude');
        my $b1 = call('publish', App::teai::Wire::session_subject($x, $l), { kind => 'ask', body => 'p1' });
        my $b2 = call('publish', App::teai::Wire::session_subject($y, $l), { kind => 'msg', body => 'p2' });
        my $b0 = call('publish', App::teai::Wire::session_subject($x, $l), { kind => 'msg', body => 'p0' });
        for my $s (@steps) {
            my ($kind, $from, $re) = @$s;
            my $reseq = { p1 => $b1, p2 => $b2, p0 => $b0 }->{$re // ''};
            call('publish', App::teai::Wire::session_subject($l, $from),
                { kind => $kind, body => "$kind-" . ($re // 'none'), (defined $reseq ? (re => $reseq) : ()) });
        }
        return ($l, $b1, $b2, $b0);
    };
    my @all = (['reply', $y, 'p1'], ['reply', $x, 'p1'], ['reply', $x, 'p1'], ['msg', $x], ['reply', $x, 'p0'], ['reply', $y, 'p2']);
    my ($l, $b1, $b2) = $setup->(@all);
    my $le = $srv->env(TEAI_SESSION => $l);
    my $t0 = time;
    ($rc, $out, $err) = teai($le, 'inbox', '--re', "$b1,$b2", '--wait', 10, '--json');
    is $rc, 0, '--re collects one reply per brief' or diag $err;
    is_deeply [map { JSON::PP::decode_json($_)->{body} } split /\n/, $out],
        [qw(reply-p1 reply-p1 reply-p1 msg-none reply-p0 reply-p2)], 'every record printed in order';
    cmp_ok time - $t0, '<', 8, 'ends at once';

    ($l, $b1, $b2) = $setup->(@all[0 .. 4]);
    $le = $srv->env(TEAI_SESSION => $l);
    $t0 = time;
    ($rc, $out, $err) = teai($le, 'inbox', '--re', "$b1,$b2", '--wait', 3);
    is $rc, 1, 'missing reply exits 1';
    is $err, "teai: no reply yet to #$b2\n", 'names the missing brief';
    cmp_ok time - $t0, '>=', 2.5, 'waited';

    ($l, $b1, $b2) = $setup->($all[0]);
    $le = $srv->env(TEAI_SESSION => $l);
    ($rc, $out, $err) = teai($le, 'inbox', '--re', "$b2,$b1", '--wait', 2);
    is $rc, 1, 'wrong sender does not count';
    is $err, "teai: no reply yet to #$b1, #$b2\n", 'both missing, ascending';

    ($l, $b1, $b2) = $setup->($all[1]);
    $le = $srv->env(TEAI_SESSION => $l);
    ($rc, $out, $err) = teai($le, 'inbox', '--re', "$b1,$b1", '--wait', 5);
    is $rc, 0, 'duplicate list element merged' or diag $err;

    $t0 = time;
    ($rc, $out, $err) = teai($le, 'inbox', '--re', 999999, '--wait', 30);
    is $rc, 3, 'unknown seq exits 3';
    like $err, qr/^teai: no message #999999$/m, 'message';
    cmp_ok time - $t0, '<', 2, 'before any wait';

    my $reply = call('publish', App::teai::Wire::session_subject($l, $x), { kind => 'reply', re => $b1, body => 'z' });
    $t0 = time;
    ($rc, $out, $err) = teai($le, 'inbox', '--re', $reply, '--wait', 30);
    is $rc, 2, 'non-brief exits 2';
    like $err, qr/^teai: #$reply is not a brief$/m, 'message';
    cmp_ok time - $t0, '<', 2, 'before any wait';

    my $other = call('create_session', 'claude');
    $t0 = time;
    ($rc, $out, $err) = teai($srv->env(TEAI_SESSION => $other), 'inbox', '--re', $b1, '--wait', 5);
    is $rc, 2, "a brief the caller did not send exits 2";
    is $err, "teai: #$b1 was not sent by $other\n", 'message';
    cmp_ok time - $t0, '<', 2, 'before any wait';

    $t0 = time;
    ($rc, $out, $err) = teai($le, 'inbox', '--thread', 'T', '--re', $b1, '--wait', 5);
    is $rc, 2, 'a brief on another thread exits 2';
    is $err, "teai: #$b1 is not on thread T\n", 'message';
    cmp_ok time - $t0, '<', 2, 'before any wait';

    for my $bad ('5,,6', '5x', '', '0', '5,') {
        ($rc, $out, $err) = teai($le, 'inbox', '--re', $bad);
        is $rc, 2, "--re '$bad' exits 2";
    }
    ($rc) = teai($le, 'inbox', '--re', 1, '--count', 1);
    is $rc, 2, '--re with --count exits 2';
    ($rc) = teai($le, 'inbox', '--re', 1, '--thread', 'T', '--count', 1);
    is $rc, 2, '--re with --count and --thread exits 2';
    ($rc) = teai($le, 'inbox', '--thread', 'T');
    is $rc, 2, '--thread alone exits 2';
}

for my $sig (qw(INT KILL)) {
    my $s = call('create_session', 'codex');
    my $e = $srv->env(TEAI_SESSION => $s);
    my $bg = teai_bg($e, 'inbox', '--wait', 20);
    ok until_true(sub { (call('consumer_info', $s)->{num_waiting} // 0) >= 1 }), "reader waiting ($sig)";
    $bg->kill($sig);
    $bg->wait;
    ok until_true(sub { !(call('consumer_info', $s)->{num_waiting} // 0) }, 5), "$sig: pull gone with the reader";
    call('publish', App::teai::Wire::session_subject($s, $from), { kind => 'msg', body => 'M2' });
    my $t0 = time;
    ($rc, $out, $err) = teai($e, 'inbox', '--wait', 12);
    is $rc, 0, "$sig: next reader gets the message" or diag $err;
    is_deeply bodies($out), ['M2'], "$sig: M2 printed";
    cmp_ok time - $t0, '<', 6, "$sig: not stranded behind the dead reader";
}

{
    my $l = call("create_session", "claude");
    my $x = call("create_session", "codex");
    my $b = call("publish", App::teai::Wire::session_subject($x, $l), { kind => "ask", body => "q" });
    my $le = $srv->env(TEAI_SESSION => $l);
    my $holder = hold_lock($l, 10);
    ($rc, $out, $err) = teai($le, "inbox", "--re", $b, "--wait", 2);
    kill "KILL", $holder;
    waitpid $holder, 0;
    is $rc, 4, "--re with the lock held through the wait exits 4";
    is $err, "teai: session $l is being read by another process\n", "names the lock";
}

{
    my $s = call("create_session", "codex");
    my $orig = \&App::teai::Bus::receive;
    my $grabbed;
    no warnings "redefine";
    local *App::teai::Bus::receive = sub ($self, @args) {
        my $cb = pop @args;
        $orig->($self, @args, sub (@r) { $grabbed = App::teai::Config::reader_lock($s, 1); $cb->(@r) });
    };
    local $ENV{TEAI_SESSION} = $s;
    my $r = eval { App::teai::cmd_inbox(["--wait", 1]) };
    my $e = $@;
    ok $grabbed, "another reader takes the lock as soon as the wait ends";
    undef $grabbed;
    is $e, "", "a plain timeout is not reported as a busy session" or diag ref $e ? App::teai::Err::msg($e) : $e;
    is $r, 1, "and exits 1";
}

{
    my $l = call("create_session", "claude");
    my $x = call("create_session", "codex");
    my $b = call("publish", App::teai::Wire::session_subject($x, $l), { kind => "ask", body => "q" });
    call("publish", App::teai::Wire::session_subject($l, $x), { kind => "reply", re => $b, body => "a" });
    my $rbus = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 1);
    $rbus->nats->reconnect(1);
    no warnings "redefine";
    local *App::teai::_bus = sub { $rbus };
    local $ENV{TEAI_SESSION} = $l;
    my $file = $srv->dir . "/blip.out";
    open my $save, ">&", \*STDOUT or die $!;
    open STDOUT, ">", $file or die $!;
    $srv->halt;
    { my $seen; my $w = EV::timer 0.5, 0, sub { $seen = 1 }; EV::run(EV::RUN_ONCE) until $seen || !$rbus->nats->is_connected; }
    my $t = EV::timer 1.5, 0, sub { $srv->resume };
    my $r = eval { App::teai::cmd_inbox(["--re", $b, "--wait", 30]) };
    my $e = $@;
    undef $t;
    open STDOUT, ">&", $save or die $!;
    $srv->resume unless $srv->{pid};
    unlink $file;
    is $e, "", "--re lookup rides out a hub blip" or diag $e;
    is $r, 0, "reply collected after the blip";
    $rbus->nats->disconnect;
}

$bus = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);

sub inbox_in_process (@args) {
    my $file = $srv->dir . "/inbox.out";
    open my $save, ">&", \*STDOUT or die $!;
    open STDOUT, ">", $file or die $!;
    my $t0 = time;
    my $r = eval { App::teai::cmd_inbox([@args]) };
    my $e = $@;
    my $took = time - $t0;
    open STDOUT, ">&", $save or die $!;
    unlink $file;
    return ($r, ref $e ? App::teai::Err::msg($e) : $e, $took);
}

{
    my $l = call("create_session", "claude");
    my $x = call("create_session", "codex");
    my $b = call("publish", App::teai::Wire::session_subject($x, $l), { kind => "ask", body => "q" });
    call("publish", App::teai::Wire::session_subject($l, $x), { kind => "reply", re => $b, body => "a" });
    my $orig = \&EV::Nats::JetStream::stream_msg_get;
    my ($gets, $t) = (0);
    no warnings "redefine";
    local *EV::Nats::JetStream::stream_msg_get = sub ($js, @a) {
        if (!$gets++) {
            $srv->halt;
            $t = EV::timer 1, 0, sub { $srv->resume };
        }
        $orig->($js, @a);
    };
    local $ENV{TEAI_SESSION} = $l;
    my ($r, $e) = inbox_in_process("--re", $b, "--wait", 30);
    undef $t;
    $srv->resume unless $srv->{pid};
    is $e, "", "--re lookup rides out a hub blip during the lookup" or diag $e;
    is $r, 0, "reply collected after the blip";
    cmp_ok $gets, ">=", 2, "the lookup was made again";
}

$bus = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);

{
    my $l = call("create_session", "claude");
    my $x = call("create_session", "codex");
    my $b = call("publish", App::teai::Wire::session_subject($x, $l), { kind => "ask", body => "q" });
    call("publish", App::teai::Wire::session_subject($l, $x), { kind => "reply", re => $b, body => "a" });
    my $orig = \&App::teai::Bus::message;
    my ($gets, $t) = (0);
    no warnings "redefine";
    local *App::teai::Bus::message = sub ($self, $seq, $cb) {
        return $orig->($self, $seq, $cb) if $gets++;
        $t = EV::timer 1.5, 0, sub { $cb->(undef, "disconnected") };
    };
    local $ENV{TEAI_SESSION} = $l;
    my ($r, $e) = inbox_in_process("--re", $b, "--wait", 1);
    undef $t;
    is $e, "disconnected", "a lookup lost after the wait ended is not made again";
    is $gets, 1, "one lookup";
}

done_testing;
