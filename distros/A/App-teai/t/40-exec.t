use v5.36;
use lib 'lib', 't/lib';
use Test::More 0.96;
use IO::Select;
use Cpanel::JSON::XS ();
use JSON::PP ();
use MIME::Base64 ();
use POSIX ();
use Time::HiRes qw(time sleep);
use TempNats;
use App::teai::Config;
use App::teai::Bus;
use App::teai::Exec;
use App::teai::Presence ();
use App::teai::Wire ();

my $MAX = App::teai::Wire::MAX_PAYLOAD;
my $srv = TempNats->start(ping_interval => '1s', ping_max => 2);
my $base = $srv->env;
my ($rc, $out, $err) = teai($base, 'init');
is $rc, 0, 'init' or diag $err;

local @ENV{keys %$base} = values %$base;
delete @ENV{grep { /^TEAI_/ && !exists $base->{$_} } keys %ENV};

sub bus ($reconnect = 0) { App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => $reconnect) }
sub with_bus ($start) {
    my $b = bus();
    my $r = $b->await(sub ($done) { $start->($b, $done) });
    $b->nats->disconnect;
    return $r;
}
sub call ($m, @a) { with_bus(sub ($b, $done) { $b->$m(@a, $done) }) }

my ($l, $m) = map { call('create_session', $_) } qw(claude codex);
my $le = $srv->env(TEAI_SESSION => $l);
my $me = $srv->env(TEAI_SESSION => $m);

sub brief ($body, %f) {
    call('publish', App::teai::Wire::session_subject($m, $l), { kind => 'msg', body => $body, %f });
}
sub exec_m ($env, @a) { teai($env, 'exec', '--session', $m, @a) }
sub replies () {
    my ($rc, $o, $e) = teai($le, 'inbox', '--json');
    return [map { Cpanel::JSON::XS::decode_json($_) } split /\n/, $o];
}
sub one_reply ($seq) {
    my $r = replies();
    is scalar @$r, 1, "one reply to #$seq";
    is $r->[0]{re}, $seq, "reply is re #$seq";
    return $r->[0] // {};
}
sub info () { call('consumer_info', $m) // {} }
sub stored ($seq) {
    my $resp = with_bus(sub ($b, $done) { $b->js->stream_msg_get('TEAI', { seq => 0 + $seq }, $done) });
    return MIME::Base64::decode_base64($resp->{message}{data});
}
sub until_true ($cond, $secs = 20) {
    my $t = time + $secs;
    until ($cond->()) { return 0 if time > $t; sleep 0.05 }
    return 1;
}
sub exec_bg (@a) { teai_bg($base, 'exec', '--session', $m, @a) }
sub pid_from ($file) {
    my $pid;
    until_true(sub { open my $f, '<', $file or return 0; local $/; ($pid) = (<$f> // '') =~ /\A(\d+)\n\z/ });
    return $pid;
}
sub gone ($pid, $secs = 10) {
    until_true(sub {
        return 1 unless kill 0, $pid;
        open my $f, '<', "/proc/$pid/stat" or return 1;
        return (<$f> // '') =~ /.*\)\s+Z\s/s;
    }, $secs);
}
sub vm_hwm ($pid) {
    open my $f, '<', "/proc/$pid/status" or return undef;
    local $/;
    return (<$f> // '') =~ /^VmHWM:\s+(\d+) kB$/m ? $1 : undef;
}
sub lock_held ($s) { !defined App::teai::Config::reader_lock($s, 1) }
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
    ($rc, $out, $err) = teai($le, 'send', "session:$m", '--thread', 'T', 'hello');
    is $rc, 0, 'L sends M a brief' or diag $err;
    my ($seq) = $out =~ /\A(\d+)\n\z/;
    my ($mark, $go) = map { $srv->dir . "/$_" } qw(started go);
    my $bg = teai_bg($base, 'exec', '--session', $m, '--', 'sh', '-c',
        "touch $mark; n=0; until [ -e $go ] || [ \$n -ge 600 ]; do sleep 0.05; n=\$((n+1)); done; tr a-z A-Z");
    ok until_true(sub { -e $mark }), 'CMD started';
    ok until_true(sub { my $i = info(); !$i->{num_ack_pending} && !$i->{num_pending} }, 3),
        'brief taken and acked while CMD runs';
    ok !gone($bg->{pid}, 0.5), 'exec waits for CMD';
    open my $gf, '>', $go or die "$go: $!";
    close $gf;
    ($rc, $out, $err) = $bg->wait;
    is $rc, 0, 'exec exits 0' or diag $err;
    is $out, '', 'nothing on stdout';
    is $err, '', 'nothing on stderr';
    ($rc, $out, $err) = teai($le, 'inbox');
    is $rc, 0, 'L inbox' or diag $err;
    like $out, qr/\A--- #\d+ \S+ \Q$m\E -> \Q$l\E reply re=$seq thread=T status=\{[^\n]*\}\nHELLO\n\z/,
        'L sees the reply from M with re, thread and CMD stdout';
}

{
    my $seq = brief('hello', thread => 'T');
    my $b = bus(1);
    my $t0 = time;
    my $x = App::teai::Exec::run(bus => $b, session => $m, wait => 10, cmd => ['sh', '-c', 'sleep 4; tr a-z A-Z']);
    is $x, 0, 'in-process exec returns 0';
    cmp_ok time - $t0, '>=', 4, 'CMD ran its 4 s, past the server ping limit';
    is $b->{disconnects}, 0, 'pings answered while CMD ran';
    $b->nats->disconnect;
    my $r = one_reply($seq);
    is $r->{body}, 'HELLO', 'body';
    is $r->{from}, $m, 'from M';
    is $r->{thread}, 'T', 'thread';
    is $r->{agent}, 'codex', 'agent of M';
    is_deeply $r->{status}, { exit => 0, signal => undef, stderr_tail => '' }, 'status';
}

{
    my $seq = brief('x');
    ($rc, $out, $err) = exec_m($base, '--', 'sh', '-c', 'echo review; echo oops >&2; exit 1');
    is $rc, 0, 'failing CMD still replies' or diag $err;
    my $r = one_reply($seq);
    is $r->{body}, "review\n", 'failing CMD keeps its stdout';
    is $r->{status}{exit}, 1, 'exit 1';
    is $r->{status}{stderr_tail}, "oops\n", 'stderr tail';
    ok !exists $r->{thread}, 'no thread when the brief had none';
}

{
    my $seq = brief('b' x 900000);
    ($rc, $out, $err) = exec_m($base, '--', 'sh', '-c', 'echo early; exit 0');
    is $rc, 0, 'CMD that never reads stdin: no SIGPIPE death' or diag $err;
    is $err, '', 'quiet';
    my $r = one_reply($seq);
    is $r->{body}, "early\n", 'body';
    is $r->{status}{exit}, 0, 'exit 0';
}

{
    my $seq = brief(join "", ("\x{e9}" . "a" x 99) x 3000);
    ($rc, $out, $err) = exec_m($base, '--', 'sh', '-c', 'wc -c | tr -d " "');
    is $rc, 0, 'large brief read whole' or diag $err;
    is one_reply($seq)->{body}, "303000\n", 'body written as UTF-8 bytes, all of it';
    $seq = brief("caf\x{e9} \x{263a}");
    exec_m($base, '--', 'cat');
    is one_reply($seq)->{body}, "caf\x{e9} \x{263a}", 'UTF-8 round trip';
}

{
    my $seq = brief('s');
    ($rc, $out, $err) = exec_m($base, '--', $^X, '-e', 'print "x" x 1100000');
    is $rc, 0, 'oversized stdout still replies' or diag $err;
    my $r = one_reply($seq);
    is $r->{status}{error}, 'size', 'size error';
    is $r->{status}{bytes}, 1100000, 'stdout bytes';
    like $r->{body}, qr/\Ax+\z/, 'head of stdout';
    my $raw = stored($r->{seq});
    cmp_ok length $raw, '<=', $MAX, 'stored payload within the limit';
    cmp_ok length $raw, '>', $MAX - 64, 'body shrunk no more than needed';

    $seq = brief('s2');
    ($rc, $out, $err) = exec_m($base, '--', $^X, '-e', 'print "x" x 1046000, "\xc3\xa9" x 1000');
    is $rc, 0, 'oversized multibyte stdout replies' or diag $err;
    is $err, '', 'no UTF-8 warning';
    $r = one_reply($seq);
    is $r->{status}{error}, 'size', 'size error';
    is $r->{status}{bytes}, 1048000, 'stdout bytes';
    my $body = $r->{body};
    ok substr($body, 0, 1046000) eq 'x' x 1046000 && substr($body, 1046000) =~ /\A\x{e9}+\z/,
        'cut between whole characters';
    ok !exists $r->{status}{warning}, 'no warning';
    $raw = stored($r->{seq});
    cmp_ok length $raw, '<=', $MAX, 'stored payload within the limit';
    cmp_ok length $raw, '>=', $MAX - 1, 'as much as fits';
}

{
    my $seq = brief('e');
    ($rc, $out, $err) = exec_m({ %$base, TEAI_PASSWORD => 'secret' },
        '--', 'sh', '-c', 'env | grep -c ^TEAI_ || true');
    is $rc, 0, 'exec with TEAI_ settings' or diag $err;
    is one_reply($seq)->{body}, "0\n", 'no TEAI_ variable reaches CMD';
}

{
    my $seq = brief('f');
    ($rc, $out, $err) = exec_m($base, '--', $^X, '-MPOSIX', '-e',
        'print join ",", grep { defined((POSIX::fstat($_))[0]) } 3 .. 255');
    is $rc, 0, 'fd probe' or diag $err;
    is one_reply($seq)->{body}, '', 'no descriptor above 2 reaches CMD';

    $seq = brief('p');
    exec_m($base, '--', $^X, '-e', 'print $SIG{PIPE} // "unset"');
    is one_reply($seq)->{body}, 'unset', 'CMD does not inherit ignored SIGPIPE';
}

{
    my $stray = call('publish', App::teai::Wire::session_subject($m, $l),
        { kind => 'reply', re => 1, body => 'stray' });
    my $seq = brief('after');
    ($rc, $out, $err) = exec_m($base, '--', 'cat');
    is $rc, 0, 'exec past a reply record' or diag $err;
    like $err, qr/\A--- #$stray \S+ \Q$l\E -> \Q$m\E reply re=1\nstray\n\z/, 'reply record printed to stderr';
    is one_reply($seq)->{body}, 'after', 'brief still ran';
    is info()->{num_pending}, 0, 'reply record acked';
}

{
    my $t0 = time;
    ($rc, $out, $err) = exec_m($base, '--wait', 2, '--', 'true');
    my $took = time - $t0;
    is $rc, 1, 'empty session exits 1';
    is $err, "teai: no message for $m\n", 'no message';
    cmp_ok $took, '>=', 1.9, 'waited';
    cmp_ok $took, '<', 10, 'bounded';
}

{
    my $s1 = brief('Q1');
    my $s2 = brief('Q2');
    ($rc, $out, $err) = exec_m($base, '--', 'cat');
    is $rc, 0, 'first exec' or diag $err;
    is one_reply($s1)->{body}, 'Q1', 'first brief only';
    is info()->{num_pending}, 1, 'second brief left';
    ($rc, $out, $err) = exec_m($base, '--', 'cat');
    is $rc, 0, 'second exec' or diag $err;
    is one_reply($s2)->{body}, 'Q2', 'second brief';
}

{
    my $bg = teai_bg($me, 'inbox', '--wait', 20);
    ok until_true(sub { lock_held($m) }), 'inbox holds the reader lock';
    my $t0 = time;
    ($rc, $out, $err) = exec_m($base, '--wait', 3, '--', 'true');
    my $took = time - $t0;
    is $rc, 4, 'exec gives up while inbox reads: exit 4';
    is $err, "teai: session $m is being read by another process\n", 'names the reader lock';
    cmp_ok $took, '>=', 2.9, 'waited for the lock';
    cmp_ok $took, '<', 10, 'lock wait bounded by --wait';
    $bg->kill('INT');
    my ($brc, $bout) = $bg->wait;
    is $brc, 130, 'inbox interrupted';
    is $bout, '', 'inbox saw nothing';
}

{
    my $seq = brief('L1');
    my $holder = hold_lock($m, 10);
    ($rc, $out, $err) = exec_m($base, '--wait', 2, '--', 'true');
    kill 'KILL', $holder;
    waitpid $holder, 0;
    is $rc, 4, 'lock busy until the deadline exits 4';
    is $err, "teai: session $m is being read by another process\n", 'busy, not empty';
    is info()->{num_pending}, 1, 'message not taken';
    ($rc, $out, $err) = exec_m($base, '--', 'cat');
    is $rc, 0, 'next exec takes it' or diag $err;
    is one_reply($seq)->{body}, 'L1', 'L1 ran';
}

{
    my $seq = brief('u');
    ($rc, $out, $err) = exec_m($base, '--', $^X, '-e', 'print "ok\xff"');
    is $rc, 0, 'invalid UTF-8 stdout' or diag $err;
    is $err, "teai: input was not valid UTF-8; invalid bytes replaced\n", 'warning line';
    my $r = one_reply($seq);
    is $r->{body}, "ok\x{FFFD}", 'replacement character';
    ok $r->{status}{warning}, 'status warning';
}

{
    my $seq = brief('m');
    ($rc, $out, $err) = exec_m($base, '--', '/nonexistent/teai-cmd');
    is $rc, 0, 'reply sent when CMD cannot start' or diag $err;
    my $r = one_reply($seq);
    is $r->{status}{exit}, 127, 'exit 127';
    like $r->{status}{stderr_tail}, qr{\Ateai: cannot run /nonexistent/teai-cmd: }, 'reason in stderr tail';

    $seq = brief('k');
    exec_m($base, '--', 'sh', '-c', 'echo partial; kill -TERM $$');
    $r = one_reply($seq);
    is $r->{status}{signal}, 15, 'signal';
    is $r->{status}{exit}, undef, 'no exit status';
    is $r->{body}, "partial\n", 'stdout kept';
}

{
    ($rc, $out, $err) = teai($base, 'exec', '--', 'true');
    is $rc, 2, 'no --session';
    ($rc, $out, $err) = exec_m($base);
    is $rc, 2, 'no CMD';
    ($rc, $out, $err) = teai($base, 'exec', '--session', 'bad.id', '--', 'true');
    is $rc, 2, 'invalid session';
    ($rc, $out, $err) = exec_m($base, '--wait', -1, '--', 'true');
    is $rc, 2, 'negative wait';
}

{
    my $stray = call('publish', App::teai::Wire::session_subject($m, $l),
        { kind => 'reply', re => 1, body => 'unseen' });
    my $b = bus(1);
    pipe my ($r, $w) or die "pipe: $!";
    close $r;
    open my $save, '>&', \*STDERR or die "dup: $!";
    open STDERR, '>&', $w or die "dup: $!";
    my $e = eval { App::teai::Exec::run(bus => $b, session => $m, wait => 5, cmd => ['true']); 1 } ? undef : $@;
    open STDERR, '>&', $save or die "dup: $!";
    $b->nats->disconnect;
    is ref $e && App::teai::Err::code($e), 3, 'unwritable stderr exits 3';
    is ref $e && App::teai::Err::msg($e), 'output failed', 'message';
    ($rc, $out, $err) = teai($me, 'inbox');
    like $out, qr/^--- #$stray \S+ \Q$l\E -> \Q$m\E reply re=1 delivered=2\nunseen$/m,
        'unprinted reply record comes back';
}

{
    my ($n, $s) = map { call('create_session', $_) } qw(kimi kimi);
    my $request = \&EV::Nats::request;
    my $b = bus(1);
    $b->nats->subscribe("void.$$", sub (@) {});
    $b->nats->subscribe("errbody.$$", sub ($subject, $payload, $reply = undef, @) { $b->nats->publish($reply, '-ERR boom') });
    $b->nats->subscribe("errstatus.$$", sub ($subject, $payload, $reply = undef, @) {
        $b->nats->hpublish($reply, "NATS/1.0 409 Consumer Deleted\r\n\r\n", '');
    });
    for my $case (["void.$$", 'request timeout', 'an unanswered intake ack'], ["none.$$", 'no responders', 'a refused intake ack'],
        ["errbody.$$", 'unexpected reply: -ERR boom', 'an intake ack answered with an error'],
        ["errstatus.$$", '409 Consumer Deleted', 'an intake ack answered with an error status']) {
        my ($to, $why, $what) = @$case;
        my $seq = call('publish', App::teai::Wire::session_subject($n, $s), { kind => 'msg', body => $why });
        my $mark = $srv->dir . "/ran-$to";
        my $e = do {
            no warnings 'redefine';
            local *EV::Nats::request = sub ($self, $subj, @r) { $self->$request($subj =~ /\A\$JS\.ACK\./ ? $to : $subj, @r) };
            local $ENV{TEAI_TEST_ACK_TIMEOUT_MS} = 1000;
            eval { App::teai::Exec::run(bus => $b, session => $n, wait => 5, cmd => ['touch', $mark]); 1 } ? undef : $@;
        };
        is ref $e && App::teai::Err::code($e), 3, "$what exits 3";
        is ref $e && App::teai::Err::msg($e), "intake ack for #$seq not confirmed: $why", 'message';
        ok !-e $mark, 'CMD not run';
    }
    $b->nats->disconnect;
    my $i = call('consumer_info', $n);
    is $i->{num_ack_pending}, 4, 'unconfirmed briefs left to come back after AckWait';
}

{
    my ($n, $s) = map { call('create_session', $_) } qw(kimi kimi);
    my $seq = call('publish', App::teai::Wire::session_subject($n, $s), { kind => 'msg', body => 'no death signal' });
    my $mark = $srv->dir . '/ran-pdeath';
    my $b = bus(1);
    my $x = do {
        no warnings 'redefine';
        local *App::teai::Exec::_pdeathsig = sub () { $! = POSIX::EPERM(); -1 };
        eval { App::teai::Exec::run(bus => $b, session => $n, wait => 5, cmd => ['touch', $mark]) };
    };
    $b->nats->disconnect;
    is $x, 0, 'exec replies when the death signal cannot be set';
    ok !-e $mark, 'COMMAND not run without its death signal';
    my ($rc, $o) = teai($srv->env(TEAI_SESSION => $s), 'inbox', '--json');
    my ($r) = map { JSON::PP::decode_json($_) } split /\n/, $o;
    is $r->{re}, $seq, 'the reply';
    is $r->{status}{exit}, 127, 'reported as a COMMAND that could not start';
    like $r->{status}{stderr_tail}, qr/\Ateai: cannot set the parent death signal: /, 'with the reason';
}

{
    my $seq = brief('pf');
    my $b = bus(1);
    my $e = do {
        no warnings 'redefine';
        local *App::teai::Bus::publish = sub ($self, $s, $p, $cb) { $cb->(undef, 'stream gone') };
        eval { App::teai::Exec::run(bus => $b, session => $m, wait => 5, cmd => ['true']); 1 } ? undef : $@;
    };
    $b->nats->disconnect;
    is ref $e && App::teai::Err::code($e), 3, 'unsent reply exits 3';
    is ref $e && App::teai::Err::msg($e),
        "reply for #$seq not sent: stream gone; outcome unknown to the asker", 'message';
    is_deeply replies(), [], 'no reply';
}

{
    my $seq = brief('a');
    my $pf = $srv->dir . '/a.pid';
    my $bg = exec_bg('--timeout', 2, '--', 'sh', '-c',
        qq{(trap "" TERM; exec sleep 30) & echo \$! > $pf; echo early; wait});
    ($rc, $out, $err) = $bg->wait(30);
    is $rc, 0, 'timed-out exec exits 0' or diag $err;
    my $r = one_reply($seq);
    is $r->{body}, "early\n", 'output before the timeout kept';
    is $r->{status}{stopped}, 'timeout', 'stopped by the timeout';
    my $pid = pid_from($pf);
    ok $pid && gone($pid), 'TERM-ignoring child holding stdout is gone';
}

{
    my $seq = brief('b');
    my $pf = $srv->dir . '/b.pid';
    my $bg = exec_bg('--', 'sh', '-c', "sleep 30 & echo \$! > $pf; wait");
    my $pid = pid_from($pf);
    ok $pid, 'CMD started its child';
    $bg->kill('TERM');
    ($rc, $out, $err) = $bg->wait(30);
    is $rc, 143, 'TERM: exec exits 143 after the reply' or diag $err;
    my $r = one_reply($seq);
    is $r->{status}{stopped}, 'terminated', 'stopped by TERM';
    is $r->{status}{signal}, 15, 'CMD ended by TERM';
    ok $pid && gone($pid), 'CMD child gone';
}

{
    my $seq = brief('c');
    my $pf = $srv->dir . '/c.pid';
    my $t0 = time;
    my $bg = teai_bg({ %$base, TEAI_TEST_KILL_GRACE => 1 }, 'exec', '--session', $m, '--timeout', 2, '--', 'sh', '-c',
        qq{trap "" TERM; echo \$\$ > $pf; sleep 30});
    ($rc, $out, $err) = $bg->wait(30);
    is $rc, 0, 'TERM-ignoring CMD: exec exits 0' or diag $err;
    cmp_ok time - $t0, '<', 20, 'reply within 20 s';
    my $r = one_reply($seq);
    is $r->{status}{stopped}, 'timeout', 'stopped by the timeout';
    is $r->{status}{signal}, 9, 'CMD killed';
    my $pid = pid_from($pf);
    ok $pid && gone($pid), 'CMD gone';
}

{
    my $seq = brief('d');
    my $pf = $srv->dir . '/d.pid';
    my $t0 = time;
    my $bg = exec_bg('--', 'sh', '-c', 'setsid sh -c "echo \$\$ > ' . $pf . '; exec sleep 30" & echo done');
    ($rc, $out, $err) = $bg->wait(30);
    my $took = time - $t0;
    my $pid = pid_from($pf);
    is $rc, 0, 'CMD with a setsid child holding stdout: exec exits 0' or diag $err;
    cmp_ok $took, '<', 10, 'reply within 10 s';
    is one_reply($seq)->{body}, "done\n", 'body';
    ok $pid && kill(0, $pid), 'setsid child is out of the group';
    kill 'KILL', $pid if $pid;
    ok $pid && gone($pid), 'setsid child killed by the test';
}

{
    my ($mark, $go) = map { $srv->dir . "/$_" } qw(marker release);
    my $peak = sub (@cmd) {
        unlink $mark, $go;
        my $seq = brief('mem');
        my $bg = exec_bg('--', @cmd);
        my $kb = until_true(sub { -e $mark }) ? vm_hwm($bg->{pid}) : undef;
        open my $f, '>', $go or die "$go: $!";
        close $f;
        my ($x, undef, $e) = $bg->wait(30);
        is $x, 0, 'exec exits 0' or diag $e;
        return ($kb, one_reply($seq));
    };
    my ($base_kb) = $peak->('sh', '-c', 'touch "$1"; until [ -e "$2" ]; do sleep 0.1; done', 'sh', $mark, $go);
    my ($kb, $r) = $peak->($^X, '-e',
        'print "x" x (50 * 2**20); open my $f, ">", $ARGV[0]; close $f; sleep 1 until -e $ARGV[1]', $mark, $go);
    ok defined $base_kb && defined $kb, 'VmHWM sampled';
    cmp_ok $kb // 1e9, '<', ($base_kb // 0) + 16 * 1024, '50 MB of stdout keeps exec memory bounded';
    is $r->{status}{error}, 'size', 'size error';
    is $r->{status}{bytes}, 52428800, 'every stdout byte counted';
}

{
    my $seq = brief('f');
    my $bg = exec_bg('--', $^X, '-e', 'print "x", "\xc3\xa9" x 600000');
    ($rc, $out, $err) = $bg->wait(30);
    is $rc, 0, 'stdout over the cap' or diag $err;
    is $err, '', 'no UTF-8 warning';
    my $r = one_reply($seq);
    is $r->{status}{error}, 'size', 'size error';
    is $r->{status}{bytes}, 1200001, 'full stdout length';
    ok !exists $r->{status}{warning}, 'cut character not reported as invalid';
    like $r->{body}, qr/\Ax\x{e9}*\z/, 'whole characters';
}

{
    my $seq = brief('g');
    my $pf = $srv->dir . '/g.pid';
    my $bg = exec_bg('--', 'sh', '-c', "echo \$\$ > $pf; sleep 30");
    my $pid = pid_from($pf);
    ok $pid, 'CMD started';
    $bg->kill('INT');
    ($rc, $out, $err) = $bg->wait(30);
    is $rc, 130, 'INT: exec exits 130 after the reply' or diag $err;
    is one_reply($seq)->{status}{stopped}, 'interrupted', 'stopped by INT';
    ok $pid && gone($pid), 'CMD gone';
}

{
    ($rc, $out, $err) = exec_m($base, '--timeout', 0, '--', 'true');
    is $rc, 2, 'zero timeout';
    is $err, "teai: invalid timeout '0'\n", 'message';
    ($rc, $out, $err) = exec_m($base, '--timeout', 'x', '--', 'true');
    is $rc, 2, 'non-numeric timeout';
}

{
    my $seq = brief('late');
    my $kid = fork // die "fork: $!";
    if (!$kid) {
        my $publish = \&App::teai::Bus::publish;
        no warnings 'redefine';
        local *App::teai::Bus::publish = sub ($self, @a) { kill 'TERM', $$; $self->$publish(@a) };
        my $x = eval { App::teai::Exec::run(bus => bus(1), session => $m, wait => 5, cmd => ['echo', 'late']) };
        POSIX::_exit(defined $x ? $x : ref $@ ? App::teai::Err::code($@) : 99);
    }
    my $ended = until_true(sub { waitpid($kid, POSIX::WNOHANG()) == $kid }, 30);
    my $st = $?;
    ok $ended, 'in-process exec ended' or do { kill 'KILL', $kid; waitpid $kid, 0 };
    is $st, 143 << 8, 'TERM during the reply publish: reply sent, then 143';
    my $r = one_reply($seq);
    is $r->{body}, "late\n", 'body';
    is_deeply $r->{status}, { exit => 0, signal => undef, stderr_tail => '' }, 'status untouched after CMD ended';
}

{
    my $b1 = brief('one');
    my $b2 = brief('two');
    ($rc, $out, $err) = exec_m($base, '--seq', $b2, '--wait', 20, '--', 'cat');
    is $rc, 0, '--seq runs' or diag $err;
    like $err, qr{skipped stale brief #$b1\b}, 'stale brief reported';
    is one_reply($b2)->{body}, "two", 'ran the pinned brief only';
    ok until_true(sub { my $i = info(); !$i->{num_pending} && !$i->{num_ack_pending} }, 5), 'stale brief acked';

    my $ran = $srv->dir . '/ran';
    my $t0 = time;
    ($rc, $out, $err) = exec_m($base, '--seq', $b2, '--wait', 2, '--', 'sh', '-c', "touch $ran");
    my $el = time - $t0;
    is $rc, 1, 'already-run brief on an empty inbox: exit 1';
    like $err, qr{no message for}, 'message';
    ok $el >= 1.9 && $el < 8, "waited the deadline ($el)";
    ok !-e $ran, 'nothing ran';

    my $b3 = brief('three');
    ($rc, $out, $err) = exec_m($base, '--seq', $b2, '--wait', 5, '--', 'cat');
    is $rc, 1, 'later brief at the head: exit 1';
    like $err, qr{brief #$b2 is not in}, 'not in the inbox';
    like $err, qr{next is #$b3\b}, 'names the next brief';
    ok until_true(sub { my $i = info(); $i->{num_pending} + $i->{num_ack_pending} == 1 }, 5), 'refused brief still in the inbox';
    ($rc, $out, $err) = exec_m($base, '--wait', 5, '--', 'cat');
    is $rc, 0, 'NAK flushed: the refused brief runs well inside AckWait' or diag $err;
    is one_reply($b3)->{body}, 'three', 'the refused brief replied';

    for my $bad (0, 'x') {
        ($rc) = exec_m($base, '--seq', $bad, '--', 'true');
        is $rc, 2, "--seq $bad is a usage error";
    }
}

{
    my $x = call('create_session', 'kimi');
    my $mine = brief('mine');
    my $theirs = call('publish', App::teai::Wire::session_subject($x, $l), { kind => 'msg', body => 'theirs' });
    my $reply = call('publish', App::teai::Wire::session_subject($x, $l), { kind => 'reply', re => $mine, body => 'r' });
    my $before = info()->{num_pending};
    for my $case ([$theirs, 2, "#$theirs is not a brief for $m", "another session's brief"],
        [$reply, 2, "#$reply is not a brief for $m", 'a reply'], [999999, 3, 'no message #999999', 'a missing seq']) {
        my ($n, $code, $msg, $what) = @$case;
        my $t0 = time;
        ($rc, $out, $err) = exec_m($base, '--seq', $n, '--wait', 5, '--', 'true');
        my $took = time - $t0;
        is $rc, $code, "--seq naming $what exits $code";
        is $err, "teai: $msg\n", 'message';
        cmp_ok $took, '<', 2, 'before any wait';
        is info()->{num_pending}, $before, 'inbox untouched';
    }
    ($rc, $out, $err) = exec_m($base, '--seq', $mine, '--wait', 5, '--', 'cat');
    is $rc, 0, 'the brief still runs' or diag $err;
    is one_reply($mine)->{body}, 'mine', 'and replies';
}

{
    my $b1 = brief('stale');
    my $b2 = brief('pinned');
    my $errf = $srv->dir . '/flush.err';
    my $b = bus(1);
    my $run = sub ($seq) {
        open my $save, '>&', \*STDERR or die "dup: $!";
        open STDERR, '>', $errf or die "$errf: $!";
        my $e = do {
            no warnings 'redefine';
            local *App::teai::Bus::flush = sub ($self, $cb) { $cb->(undef, 'flush broke') };
            eval { App::teai::Exec::run(bus => $b, session => $m, wait => 5, seq => $seq, cmd => ['true']); 1 } ? undef : $@;
        };
        open STDERR, '>&', $save or die "dup: $!";
        open my $f, '<', $errf or die "$errf: $!";
        return ($e, do { local $/; <$f> });
    };
    my ($e, $stderr) = $run->($b2);
    is ref $e && App::teai::Err::code($e), 3, 'unconfirmed stale ack exits 3';
    is ref $e && App::teai::Err::msg($e), "ack for #$b1 not confirmed: flush broke", 'message';
    unlike $stderr, qr/skipped stale brief/, 'not reported as skipped';
    $b->await(sub ($d) { $b->flush($d) });
    ($e, $stderr) = $run->($b1);
    is ref $e && App::teai::Err::code($e), 3, 'unconfirmed hand-back of a newer brief exits 3';
    is ref $e && App::teai::Err::msg($e), "nak for #$b2 not confirmed: flush broke", 'message';
    $b->await(sub ($d) { $b->flush($d) });
    $b->nats->disconnect;
    ($rc, $out, $err) = exec_m($base, '--seq', $b2, '--wait', 10, '--', 'cat');
    is $rc, 0, 'the newer brief is back and runs' or diag $err;
    is one_reply($b2)->{body}, 'pinned', 'and replies';
}

{
    my $seq = brief('paused');
    my $pause = $srv->dir . '/spawn';
    my $mark = $srv->dir . '/spawned';
    my $bg = teai_bg({ %$base, TEAI_TEST_PAUSE_SPAWN => $pause }, 'exec', '--session', $m, '--', 'touch', $mark);
    ok until_true(sub { -e "$pause.ready" }), 'exec paused between intake and spawn';
    $bg->kill('TERM');
    ($rc, $out, $err) = $bg->wait(30);
    is $rc, 143, 'TERM before spawn: exec exits 143 after the reply' or diag $err;
    my $r = one_reply($seq);
    is $r->{body}, '', 'empty body';
    is_deeply $r->{status}, { stopped => 'terminated' }, 'status holds stopped only';
    ok !-e $mark, 'CMD never ran';
    my $i = info();
    is $i->{num_pending} + $i->{num_ack_pending}, 0, 'brief taken';
}

{
    my $seq = brief('h');
    my $pf = $srv->dir . '/h.pid';
    my $bg = do {
        local $SIG{HUP} = 'DEFAULT';
        exec_bg('--', 'sh', '-c', "echo \$\$ > $pf; sleep 30");
    };
    my $pid = pid_from($pf);
    ok $pid, 'CMD started';
    $bg->kill('HUP');
    ($rc, $out, $err) = $bg->wait(30);
    is $rc, 129, 'HUP: exec exits 129' or diag $err;
    my $r = one_reply($seq);
    is $r->{status}{stopped}, 'hangup', 'stopped by HUP';
    is $r->{status}{signal}, 15, 'CMD got TERM';
    my $gone = $pid && gone($pid);
    ok $gone, 'CMD gone';
    kill 'KILL', -$pid if $pid && !$gone;
}

{
    my $seq = brief('n');
    my $pf = $srv->dir . '/n.pid';
    my $go = $srv->dir . '/n.go';
    my $bg = do {
        local $SIG{HUP} = 'IGNORE';
        exec_bg('--', 'sh', '-c', "echo \$\$ > $pf; until [ -e $go ]; do sleep 0.1; done; kill -HUP \$\$; echo alive");
    };
    my $pid = pid_from($pf);
    ok $pid, 'CMD started under an ignored HUP';
    $bg->kill('HUP');
    open my $f, '>', $go or die "$go: $!";
    close $f;
    ($rc, $out, $err) = $bg->wait(30);
    is $rc, 0, 'exec started with HUP ignored keeps ignoring it' or diag $err;
    my $r = one_reply($seq);
    is $r->{body}, "alive\n", 'CMD inherits the ignored HUP';
    ok !exists $r->{status}{stopped}, 'not stopped';
}

{
    my $seq = brief('mask');
    ($rc, $out, $err) = exec_m({ %$base, LIBEV_FLAGS => 0x200000 }, '--', $^X, '-e',
        'for my $p (getppid, "self") { open my $f, "<", "/proc/$p/status" or die; print grep /^SigBlk/, <$f> }');
    is $rc, 0, 'exec on signalfd' or diag $err;
    my ($parent, $child) = one_reply($seq)->{body} =~ /\ASigBlk:\s+(\S+)\nSigBlk:\s+(\S+)\n\z/;
    ok defined $parent && hex $parent, 'signalfd blocks signals in exec';
    is $child, '0000000000000000', 'CMD starts with no signal blocked';
}

{
    my $seq = brief('fffd');
    ($rc, $out, $err) = exec_m($base, '--', $^X, '-e', 'print "\xF4\x90\x80\x80" x 300000');
    is $rc, 0, 'invalid UTF-8 over the cap' or diag $err;
    is $err, "teai: input was not valid UTF-8; invalid bytes replaced\n", 'warning line';
    my $r = one_reply($seq);
    is $r->{status}{error}, 'size', 'cut stdout flagged though the replaced text fits';
    is $r->{status}{bytes}, 1200000, 'full stdout length';
    ok $r->{status}{warning}, 'status warning';
}

{
    my $seq = brief('bg');
    my $pf = $srv->dir . '/bg.pid';
    ($rc, $out, $err) = exec_m($base, '--', 'sh', '-c', "sleep 30 >/dev/null 2>&1 & echo \$! > $pf; echo done");
    is $rc, 0, 'CMD leaving a background child' or diag $err;
    is one_reply($seq)->{body}, "done\n", 'body';
    my $pid = pid_from($pf);
    my $gone = $pid && gone($pid, 5);
    ok $gone, 'group member holding no pipe is killed';
    kill 'KILL', $pid if $pid && !$gone;
}

{
    my $seq = brief('grace');
    my $pf = $srv->dir . '/grace.pid';
    my $t0 = time;
    my $bg = exec_bg('--', 'sh', '-c', "sleep 30 & echo \$! > $pf; echo done");
    ($rc, $out, $err) = $bg->wait(30);
    my $took = time - $t0;
    is $rc, 0, 'CMD whose child holds stdout' or diag $err;
    cmp_ok $took, '<', 10, 'reply within 10 s';
    is one_reply($seq)->{body}, "done\n", 'body';
    my $pid = pid_from($pf);
    my $gone = $pid && gone($pid, 5);
    ok $gone, 'child holding stdout killed after the pipe grace';
    kill 'KILL', $pid if $pid && !$gone;
}

sub state_of ($pid) {
    open my $f, '<', "/proc/$pid/stat" or return '';
    return (<$f> // '') =~ /.*\)\s+(\S)\s/s ? $1 : '';
}
sub quiet_run (%a) {
    my $errf = $srv->dir . '/run.err';
    open my $save, '>&', \*STDERR or die "dup: $!";
    open STDERR, '>', $errf or die "$errf: $!";
    my $x = eval { App::teai::Exec::run(%a) };
    my $e = $@;
    open STDERR, '>&', $save or die "dup: $!";
    open my $f, '<', $errf or die "$errf: $!";
    return ($x, $e, do { local $/; <$f> });
}

{
    my $seq = brief('pdeath');
    my $pf = $srv->dir . '/pdeath.pid';
    my $bg = exec_bg('--', 'sh', '-c', "echo \$\$ > $pf; exec sleep 30");
    my $pid = pid_from($pf);
    ok $pid, 'CMD started';
    $bg->kill('KILL');
    ($rc) = $bg->wait(30);
    is $rc, 137, 'exec killed outright';
    my $gone = $pid && gone($pid, 2);
    ok $gone, 'CMD dies with exec, within 2 s';
    kill 'KILL', $pid if $pid && !$gone;
    is_deeply replies(), [], 'no reply';
}

{
    my $seq = brief('stopped');
    my $pf = $srv->dir . '/stopped.pid';
    my $bg = exec_bg('--timeout', 3, '--', $^X, '-e',
        'open my $f, ">", $ARGV[0] or die; print $f "$$\n"; close $f; $SIG{TERM} = sub { print "term\n"; exit 3 }; kill STOP => $$; sleep 30',
        $pf);
    my $pid = pid_from($pf);
    ok $pid && until_true(sub { state_of($pid) eq 'T' }, 10), 'CMD stopped itself';
    ($rc, $out, $err) = $bg->wait(30);
    is $rc, 0, 'stopped CMD past the timeout: exec exits 0' or diag $err;
    my $r = one_reply($seq);
    is $r->{status}{stopped}, 'timeout', 'stopped by the timeout';
    is $r->{status}{exit}, 3, 'CMD continued and handled TERM';
    is $r->{status}{signal}, undef, 'not killed';
    is $r->{body}, "term\n", 'TERM handler output';
}

{
    my $b1 = brief('lost stale');
    my $b2 = brief('lost pinned');
    my $b = bus(1);
    my $flush = \&App::teai::Bus::flush;
    my $calls = 0;
    no warnings 'redefine';
    local *App::teai::Bus::flush = sub ($self, $cb) { $calls++ ? $self->$flush($cb) : $cb->(undef, 'disconnected') };
    my ($x, $e, $stderr) = quiet_run(bus => $b, session => $m, wait => 10, seq => $b2, cmd => ['cat']);
    is $x, 0, 'stale ack whose flush lost the connection is retried' or diag $e;
    is $stderr, "teai: skipped stale brief #$b1\n", 'reported once, when confirmed';
    is one_reply($b2)->{body}, 'lost pinned', 'pinned brief ran';

    my $b3 = brief('lost newer');
    $calls = 0;
    ($x, $e) = quiet_run(bus => $b, session => $m, wait => 10, seq => $b2, cmd => ['cat']);
    is ref $e && App::teai::Err::code($e), 1, 'NAK whose flush lost the connection is retried';
    is ref $e && App::teai::Err::msg($e), "brief #$b2 is not in ${m}'s inbox (next is #$b3)", 'message';
    $b->nats->disconnect;
    ($rc, $out, $err) = exec_m($base, '--wait', 5, '--', 'cat');
    is $rc, 0, 'the newer brief is back at once' or diag $err;
    is one_reply($b3)->{body}, 'lost newer', 'and replies';
}

{
    my $seq = brief('blip');
    my $b = bus(1);
    $srv->halt;
    my $back = EV::timer 1, 0, sub { $srv->resume };
    my $x = eval { App::teai::Exec::run(bus => $b, session => $m, wait => 30, seq => $seq, cmd => ['cat']) };
    my $e = $@;
    undef $back;
    eval { $srv->resume };
    $b->nats->disconnect;
    is $x, 0, '--seq lookup rides out a hub restart' or diag ref $e ? App::teai::Err::msg($e) : $e;
    is one_reply($seq)->{body}, 'blip', 'and replies';
}

{
    my $seq = brief('lame duck lookup');
    my $b = bus(1);
    my $message = \&App::teai::Bus::message;
    my ($calls, $relinked) = (0, 0);
    my $relink;
    my $x = do {
        no warnings 'redefine';
        local *App::teai::Bus::message = sub ($self, $n, $cb) {
            return $self->$message($n, $cb) if $calls++;
            $self->_doom('ldm');
            $relink = EV::timer 1, 0, sub { $relinked = 1; $self->{disconnects}++ };
            $cb->(undef, 'no responders');
        };
        eval { App::teai::Exec::run(bus => $b, session => $m, wait => 10, seq => $seq, cmd => ['cat']) };
    };
    my $e = $@;
    $b->nats->disconnect;
    is $x, 0, '--seq lookup refused by a lame-duck hub waits for the new connection'
        or diag ref $e ? App::teai::Err::msg($e) : $e;
    ok $relinked && $calls == 2, 'looked up again after the reconnect';
    is one_reply($seq)->{body}, 'lame duck lookup', 'and replies';
}

sub clear_peers () {
    my $b = bus();
    my $e = $b->await(sub ($done) { $b->kv_entries("teai_peers", $done) });
    $b->await(sub ($done) { $b->kv_delete("teai_peers", $_, sub (@) { $done->(1) }) }) for keys %$e;
    $b->nats->disconnect;
}

sub live_of ($session) {
    my $b = bus();
    my $list = $b->await(sub ($done) { App::teai::Presence::list($b, $done) });
    $b->nats->disconnect;
    return $list->{$session};
}

{
    my $seq = brief("finished");
    ($rc, $out, $err) = exec_m($base, '--', 'sh', '-c',
        'kill -STOP $PPID; kill -TERM $PPID; (sleep 0.3; kill -CONT $PPID) >/dev/null 2>&1 </dev/null & exit 0');
    is $rc, 143, 'STOP/TERM/CONT pins libev ordering, exec exits 143';
    my $r = one_reply($seq);
    is $r->{status}{exit}, 0, 'COMMAND exit 0 reported';
    ok !exists $r->{status}{stopped}, 'finished COMMAND is not reported stopped';
}

{
    my $seq = brief('read error');
    my $hook = 'BEGIN { my $n; *CORE::GLOBAL::sysread = sub (*\$$;$) { '
        . 'if (-p $_[0] && !$n++) { $! = 5; return undef } '
        . 'return @_ > 3 ? CORE::sysread($_[0], ${$_[1]}, $_[2], $_[3]) : CORE::sysread($_[0], ${$_[1]}, $_[2]) } }';
    my $errf = $srv->dir . '/eio.err';
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        open STDERR, '>', $errf or POSIX::_exit(127);
        exec($^X, '-Ilib', '-e', "$hook; do './bin/teai'; die \$\@ if \$\@", '--', 'exec', '--session', $m, '--', 'echo', 'hi') or POSIX::_exit(127);
    }
    waitpid $pid, 0;
    is $? >> 8, 0, 'read error: exec exits 0';
    my $r = one_reply($seq);
    like $r->{status}{error}, qr/\A(?:stdout|stderr) read failed: Input\/output error\z/, 'read error reported';
}

{
    my $seq = brief('eacces');
    my $f = $srv->dir . '/plain-script';
    open my $fh, '>', $f or die "$f: $!";
    print $fh "#!/bin/sh\nexit 0\n";
    close $fh;
    chmod 0644, $f;
    ($rc, $out, $err) = exec_m($base, '--', $f);
    is $rc, 0, 'non-executable COMMAND: exec exits 0';
    my $r = one_reply($seq);
    is $r->{status}{exit}, 126, 'status exit 126';
    like $r->{status}{stderr_tail}, qr/\Ateai: cannot run \S+: Permission denied/, 'message';
}

{
    my $seq = brief('enoent');
    ($rc, $out, $err) = exec_m($base, '--', '/nonexistent/teai-cmd');
    is one_reply($seq)->{status}{exit}, 127, 'missing COMMAND stays 127';
}

{
    clear_peers();
    my $seq = brief('presence');
    my $mark = $srv->dir . '/presence.mark';
    my $bg = exec_bg('--', 'sh', '-c', "cat >/dev/null; touch $mark; sleep 3");
    ok until_true(sub { -e $mark }), 'COMMAND running';
    my $live = live_of($m);
    is_deeply $live && $live->{live}, ['exec'], 'session is live (exec) while COMMAND runs';
    ($rc, $out, $err) = $bg->wait(30);
    is $rc, 0, 'exec done' or diag $err;
    is live_of($m), undef, 'entry gone after exit';
    replies();
}

{
    ($rc, $out, $err) = exec_m($base, '--wait', 1, '--', 'cat');
    is $rc, 1, 'empty inbox: exit 1';
    is live_of($m), undef, 'no entry after a failed exec';
}

{
    my $seq = brief('guard');
    my $errf = $srv->dir . '/zombie.err';
    my $run = sub ($noguard) {
        my $hook = 'BEGIN { require EV; my $orig = \&EV::signal; no warnings "redefine"; *EV::signal = sub ($$) { '
            . 'my ($name, $cb) = @_; return $orig->($name, $cb) unless $name eq "TERM"; '
            . '$orig->($name, sub (@a) { my $t = Time::HiRes::time() + 1; select undef, undef, undef, 0.05 while Time::HiRes::time() < $t; $cb->(@a) }) }; '
            . ($noguard ? 'require App::teai::Exec; *App::teai::Exec::_zombie = sub { 0 };' : '') . ' }';
        my $pid = fork // die "fork: $!";
        if (!$pid) {
            open STDERR, '>', $errf or POSIX::_exit(127);
            exec($^X, '-Ilib', '-MTime::HiRes', '-e', "$hook; do './bin/teai'; die \$\@ if \$\@", '--', 'exec', '--session', $m, '--',
                'sh', '-c', 'kill -TERM $PPID; sleep 0.2; exit 0') or POSIX::_exit(127);
        }
        waitpid $pid, 0;
        return $? >> 8;
    };
    my $rc = $run->(0);
    is $rc, 143, 'TERM while COMMAND is a zombie: exec exits 143' or diag do { open my $f, '<', $errf; local $/; <$f> };
    my $r = one_reply($seq);
    is $r->{status}{exit}, 0, 'COMMAND exit 0 reported';
    ok !exists $r->{status}{stopped}, 'zombie COMMAND is not reported stopped' or diag explain $r->{status};
}

{
    my $bare = TempNats->start;
    my $e = $bare->env;
    local @ENV{keys %$e} = values %$e;
    delete local @ENV{grep { /^TEAI_/ && !exists $e->{$_} } keys %ENV};
    my $b = bus();
    $b->await(sub ($done) { $b->js->stream_create(App::teai::Bus::stream_config(), $done) });
    $b->nats->disconnect;
    my ($bl, $bm) = map { call('create_session', $_) } qw(claude codex);
    call('publish', App::teai::Wire::session_subject($bm, $bl), { kind => 'msg', body => 'bare' });
    ($rc, $out, $err) = teai($e, 'exec', '--session', $bm, '--', 'cat');
    is $rc, 0, 'bare hub: exec exits 0';
    is $err, '', 'bare hub: stderr clean';
    my ($rr, $ro) = teai($bare->env(TEAI_SESSION => $bl), "inbox", '--json');
    my ($reply) = map { JSON::PP::decode_json($_) } split /\n/, ($ro // '');
    is $reply && $reply->{body}, 'bare', 'bare hub: reply body';
}

done_testing;
