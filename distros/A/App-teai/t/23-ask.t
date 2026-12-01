use v5.36;
use lib 'lib', 't/lib';
use Test::More 0.96;
use POSIX ();
use Time::HiRes qw(time sleep);
use TempNats;
use App::teai ();
use App::teai::Config;
use App::teai::Bus;
use App::teai::Wire ();

my $srv = TempNats->start;
my $init = $srv->env(TEAI_SESSION => 'shell-aaaaaaaaaa');
my ($rc, $out, $err) = teai($init, 'init');
is $rc, 0, 'init' or diag $err;

local @ENV{keys %$init} = values %$init;
delete @ENV{grep { /^TEAI_/ && !exists $init->{$_} } keys %ENV};
my $bus = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
sub call ($m, @a) { $bus->await(sub ($done) { $bus->$m(@a, $done) }) }

my ($l, $m, $n) = map { call('create_session', $_) } qw(claude codex kimi);
my ($le, $me, $ne) = map { $srv->env(TEAI_SESSION => $_) } $l, $m, $n;

sub until_true ($cond, $secs = 20) {
    my $t = time + $secs;
    until ($cond->()) { return 0 if time > $t; sleep 0.05 }
    return 1;
}
sub hold_lock ($session) {
    pipe my ($r, $w) or die "pipe: $!";
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        close $r;
        my $fh = App::teai::Config::reader_lock($session, 1) or POSIX::_exit(1);
        syswrite $w, "held\n";
        sleep 20;
        POSIX::_exit(0);
    }
    close $w;
    my $line = <$r>;
    die "lock holder did not start\n" unless ($line // "") eq "held\n";
    return $pid;
}
sub last_seq () { $bus->await(sub ($done) { $bus->js->stream_info('TEAI', $done) })->{state}{last_seq} }
sub pending ($s) { (call('consumer_info', $s) // {})->{num_pending} // 0 }
sub inbox_seq ($env) {
    my ($rc, $o) = teai($env, 'inbox');
    return $o =~ /^--- #(\d+) /m ? $1 : undef;
}

{
    my $bg = teai_bg($le, 'ask', "session:$m", '--thread', 'T', '--timeout', 60, 'question');
    ok until_true(sub { pending($m) >= 1 }), 'ask reached M';
    ($rc, $out, $err) = teai($ne, 'send', "session:$l", 'unrelated');
    is $rc, 0, 'N sends L a message' or diag $err;
    my $seq = inbox_seq($me);
    ok $seq, 'M read the ask';
    ($rc, $out, $err) = teai($me, 'reply', $seq, 'answer');
    is $rc, 0, 'reply exits 0' or diag $err;
    like $out, qr/\A\d+\n\z/, 'reply prints the new seq';
    ($rc, $out, $err) = $bg->wait;
    is $rc, 0, 'ask exits 0' or diag $err;
    like $out, qr/^--- #\d+ \S+ \Q$n\E -> \Q$l\E msg\nunrelated$/m, 'unrelated message printed';
    like $out, qr/^--- #\d+ \S+ \Q$m\E -> \Q$l\E reply re=$seq thread=T\nanswer$/m, 'reply printed with re and thread';
    is $err, '', 'no stderr';
}

{
    ($rc, $out, $err) = teai($le, 'ask', "session:$m", '--async', 'later');
    is $rc, 0, 'async exits 0' or diag $err;
    like $out, qr/\A\d+\n\z/, 'async prints only a seq';
    teai($me, 'inbox');
}

{
    my $t0 = time;
    ($rc, $out, $err) = teai($le, 'ask', "session:$m", '--timeout', 2, 'slow');
    is $rc, 1, 'timeout exits 1';
    is $out, '', 'nothing printed';
    like $err, qr/\Ateai: no reply to #(\d+) yet; collect it later with teai inbox --re \1\n\z/, 'hint';
    cmp_ok time - $t0, '<', 10, 'bounded by the timeout';
    my ($seq) = $err =~ /#(\d+)/;
    is inbox_seq($me), $seq, 'M sees the ask';
    ($rc, $out, $err) = teai($me, 'reply', $seq, 'late');
    is $rc, 0, 'late reply' or diag $err;
    ($rc, $out, $err) = teai($le, 'inbox');
    like $out, qr/ reply re=$seq\nlate$/m, 'late reply reaches inbox';
}

{
    ($rc, $out, $err) = teai($me, 'reply', 999999, 'x');
    is $rc, 3, 'unknown seq exits 3';
    like $err, qr/^teai: no message #999999$/m, 'message';
    ($rc, $out, $err) = teai($me, 'reply', 'abc', 'x');
    is $rc, 2, 'bad seq exits 2';
    ($rc, $out, $err) = teai($le, 'ask', "session:$m", '--timeout', 0, 'x');
    is $rc, 2, 'bad timeout exits 2';
}


{
    my $bg = teai_bg($le, 'ask', "session:$m", '--timeout', 60, 'strict');
    ok until_true(sub { pending($m) >= 1 }), 'ask reached M';
    my $seq = inbox_seq($me);
    ok $seq, 'M read the ask';
    ($rc, $out, $err) = teai($ne, 'send', "session:$l", 'unrelated');
    my $other = call('publish', App::teai::Wire::session_subject($l, $n), { kind => 'reply', re => $seq, body => 'imposter' });
    ($rc, $out, $err) = teai($me, 'reply', $seq, 'genuine');
    ($rc, $out, $err) = $bg->wait;
    is $rc, 0, 'ask exits 0' or diag $err;
    like $out, qr/^imposter$/m, 'imposter reply printed but did not end ask';
    like $out, qr/^genuine$/m, 'reply from the asked session ends ask';
}

{
    my ($l, $x, $z) = map { call("create_session", $_) } qw(claude codex kimi);
    my $msg = call("publish", App::teai::Wire::session_subject($x, $l), { kind => "msg", body => "m" });
    my $other = call("publish", App::teai::Wire::session_subject($z, $l), { kind => "msg", body => "o" });
    my $rep = call("publish", App::teai::Wire::session_subject($x, $l), { kind => "reply", re => $msg, body => "r" });
    my ($xe, $le) = map { $srv->env(TEAI_SESSION => $_) } $x, $l;
    ($rc, $out, $err) = teai($xe, "reply", $other, "y");
    is $rc, 2, "reply to a message for someone else exits 2";
    is $err, "teai: message #$other is not addressed to this session\n", "message";
    ($rc, $out, $err) = teai($le, "reply", $msg, "y");
    is $rc, 2, "reply to one own send exits 2";
    is $err, "teai: message #$msg is not addressed to this session\n", "message";
    ($rc, $out, $err) = teai($xe, "reply", $rep, "y");
    is $rc, 2, "reply to a reply exits 2";
    is $err, "teai: message #$rep is a reply\n", "message";
    ($rc, $out, $err) = teai($xe, "reply", $msg, "y");
    is $rc, 0, "reply to an addressed msg works" or diag $err;
}

{
    ($rc, $out, $err) = teai($le, "ask", "session:codex-zzzzzzzzzz", "--async", "hi");
    is $rc, 0, "ask to a session without an inbox exits 0" or diag $err;
    like $err, qr/^teai: session codex-zzzzzzzzzz has no inbox yet; the message waits until it is created$/m, "ask warns";
    ($rc, $out, $err) = teai($le, "ask", "session:$m", "--async", "hi");
    unlike $err, qr/no inbox/, "no warning when the inbox exists";
}

{
    my $holder = hold_lock($l);
    ($rc, $out, $err) = teai($le, "ask", "session:$m", "--timeout", 2, "held");
    kill "KILL", $holder;
    waitpid $holder, 0;
    is $rc, 4, "lock held through the timeout exits 4";
    like $err, qr/\Ateai: ask #(\d+) sent; session \Q$l\E is being read by another process; collect the reply with teai inbox --re \1\n\z/, "keeps the seq";
    ($rc, $err) = teai_closed_stdout($le, "ask", "session:$m", "--async", "x");
    is $rc, 3, "write failure after publish exits 3";
    like $err, qr/\Ateai: ask #(\d+) sent; write failed: .*; collect the reply with teai inbox --re \1\n\z/, "keeps the seq";
}

{
    my $orig = \&App::teai::Bus::receive;
    my $grabbed;
    no warnings "redefine";
    local *App::teai::Bus::receive = sub ($self, @args) {
        my $cb = pop @args;
        $orig->($self, @args, sub (@r) { $grabbed = App::teai::Config::reader_lock($l, 1); $cb->(@r) });
    };
    local $ENV{TEAI_SESSION} = $l;
    my $errf = $srv->dir . "/ask.err";
    open my $save, ">&", \*STDERR or die $!;
    open STDERR, ">", $errf or die $!;
    my $r = eval { App::teai::cmd_ask(["session:$m", "--timeout", 1, "plain"]) };
    my $e = $@;
    open STDERR, ">&", $save or die $!;
    open my $fh, "<", $errf or die $!;
    my $said = do { local $/; <$fh> };
    ok $grabbed, "another reader takes the lock as soon as the timeout ends";
    undef $grabbed;
    is $e, "", "no exception";
    is $r, 1, "a plain timeout exits 1, not 4";
    like $said, qr/\Ateai: no reply to #(\d+) yet; collect it later with teai inbox --re \1\n\z/, "and says so";
}

sub in_process ($cmd, @args) {
    my ($of, $ef) = map { $srv->dir . "/in_process.$_" } qw(out err);
    open my $so, ">&", \*STDOUT or die $!;
    open my $se, ">&", \*STDERR or die $!;
    open STDOUT, ">", $of or die $!;
    open STDERR, ">", $ef or die $!;
    my $t0 = time;
    my $r = eval { App::teai->can("cmd_$cmd")->([@args]) };
    my $e = $@;
    my $took = time - $t0;
    open STDOUT, ">&", $so or die $!;
    open STDERR, ">&", $se or die $!;
    my ($o, $w) = map { open my $f, "<", $_ or die $!; local $/; <$f> // "" } $of, $ef;
    return ($r, ref $e ? App::teai::Err::msg($e) : $e, $o, $w, $took, ref $e ? App::teai::Err::code($e) : undef);
}

for my $c (["ask", "--async"], ["send"]) {
    my ($cmd, @opt) = @$c;
    my $before = pending($m);
    my ($r, $e, $o, $w);
    {
        no warnings "redefine";
        local *App::teai::Bus::consumer_info = sub ($self, $s, $cb) { $cb->(undef, "Permissions Violation") };
        local $ENV{TEAI_SESSION} = $l;
        ($r, $e, $o, $w) = in_process($cmd, "session:$m", @opt, "unchecked");
    }
    is $e, "", "$cmd: a failed inbox check does not stop it" or diag $e;
    is $r, 0, "$cmd: exits 0";
    like $o, qr/\A\d+\n\z/, "$cmd: prints the seq";
    unlike $w, qr/no inbox/, "$cmd: no warning without an answer";
    is pending($m), $before + 1, "$cmd: sent";
    teai($me, "inbox");
}

{
    my $before = pending($m);
    my ($r, $e, $o, $w, $took);
    {
        my $t;
        no warnings "redefine";
        local *App::teai::Bus::consumer_info = sub ($self, $s, $cb) { $t = EV::timer 1.5, 0, sub { $cb->({}) } };
        local $ENV{TEAI_SESSION} = $l;
        ($r, $e, $o, $w, $took) = in_process("ask", "session:$m", "--timeout", 1, "too late");
    }
    is $e, "timed out before sending", "an ask whose timeout ends before it is sent fails";
    is $o, "", "nothing printed";
    is pending($m), $before, "nothing sent";
    cmp_ok $took, "<", 2 * 1.5, "bounded by the check";
}

{
    my $gone = call('create_session', 'shell');
    ($rc, $out, $err) = teai($srv->env, 'session', 'rm', $gone);
    is $rc, 0, 'caller session removed' or diag $err;
    my $before = last_seq();
    ($rc, $out, $err) = teai($srv->env(TEAI_SESSION => $gone), 'ask', "session:$m", '--timeout', 10, 'from the removed');
    is $rc, 2, 'ask from a removed session exits 2';
    is $err, "teai: session $gone was removed: run teai join for a new one\n", 'and says it was removed';
    is $out, '', 'nothing printed';
    is last_seq(), $before, 'nothing sent';
    is call('consumer_info', $gone), undef, 'its inbox is not created again';
}

{
    my $lost = call('create_session', 'shell');
    call('remove_session', $lost);
    my $before = last_seq();
    my ($r, $e, $o, $w, $took, $code);
    {
        no warnings 'redefine';
        local *App::teai::Bus::removed = sub ($self, $s, $cb) { $cb->(undef, 'kv down') };
        local $ENV{TEAI_SESSION} = $lost;
        ($r, $e, $o, $w, $took, $code) = in_process('ask', "session:$m", '--timeout', 5, 'unchecked caller');
    }
    is $e, 'kv down', 'a failed removal lookup of the caller fails the ask';
    is $code, 3, 'with exit 3';
    is $o, '', 'nothing printed';
    is last_seq(), $before, 'nothing sent';
    is call('consumer_info', $lost), undef, 'its inbox is not created';

    {
        no warnings 'redefine';
        local *App::teai::Bus::ensure_consumer = sub ($self, $s, $cb) { $cb->(undef, 'disconnected') };
        local $ENV{TEAI_SESSION} = $l;
        ($r, $e, $o, $w) = in_process('ask', "session:$m", '--timeout', 1, 'after a blip');
    }
    is $e, '', 'a dropped connection during the check does not stop the ask' or diag $e;
    is $r, 1, 'it is sent and waits for the reply';
    is last_seq(), $before + 1, 'sent once';
    teai($me, 'inbox');
}

for my $cmd (['send', "session:$m"], ['ask', "session:$m", '--timeout', 2], ['reply', 1]) {
    my $before = last_seq();
    my $why = do { local $! = POSIX::EISDIR(); "$!" };
    my ($r, $e, $o, $w, $took, $code);
    {
        open my $save, '<&', \*STDIN or die $!;
        open STDIN, '<', $srv->dir or die $!;
        local $ENV{TEAI_SESSION} = $l;
        ($r, $e, $o, $w, $took, $code) = in_process(@$cmd);
        open STDIN, '<&', $save or die $!;
    }
    is $e, "cannot read stdin: $why", "$cmd->[0]: a stdin that fails to read is an error";
    is $code, 3, "$cmd->[0]: exit 3";
    is $o, '', "$cmd->[0]: nothing printed";
    is last_seq(), $before, "$cmd->[0]: nothing sent";
}

{
    my $peer = call('create_session', 'muse');
    my $p = $srv->dir . '/p';
    my $bg = teai_bg($srv->env(TEAI_SESSION => $l, TEAI_TEST_PAUSE_SEND => $p),
        'ask', "session:$peer", '--timeout', 10, 'q');
    ok until_true(sub { -e "$p.ready" }), 'ask paused before sending';
    $srv->halt;
    { open my $fh, '>', "$p.go" or die "$p.go: $!" }
    sleep 1;
    $srv->resume;
    my ($brc, $bout, $berr) = $bg->wait(30);
    is $brc, 1, 'a hub blip at send time ends as no reply yet, not 3' or diag $berr;
    like $berr, qr/\Ateai: no reply to #(\d+) yet; collect it later with teai inbox --re \1\n\z/, 'it was sent';
    ($rc, $out, $err) = teai($srv->env(TEAI_SESSION => $peer), 'inbox');
    is $rc, 0, 'peer reads its inbox' or diag $err;
    is scalar(() = $out =~ /^q$/mg), 1, 'the ask is stored once';
}

done_testing;
