use v5.36;
use lib 'lib', 't/lib';
use Test::More 0.96;
use Cwd ();
use File::Temp ();
use IO::Select;
use IO::Socket::INET;
use Time::HiRes qw(time sleep);
use TempNats;
use App::teai::Config;
use App::teai::Bus;
use App::teai::Presence;
use App::teai::Wire ();

my $srv = TempNats->start;
my $base = $srv->env;
my ($rc, $out, $err) = teai($base, 'init');
is $rc, 0, 'init' or diag $err;

local @ENV{keys %$base} = values %$base;
delete @ENV{grep { /^TEAI_/ && !exists $base->{$_} } keys %ENV};
my $bus;
sub connect_bus () { $bus = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0) }
connect_bus();
sub call ($m, @a) { $bus->await(sub ($done) { $bus->$m(@a, $done) }) }

my $from = call('create_session', 'shell');
my @unread;
sub new_session () { my $s = call('create_session', 'codex'); push @unread, $s; $s }
sub send_to ($to, $body) { call('publish', App::teai::Wire::session_subject($to, $from), { kind => 'msg', body => $body }) }
my ($SETTLE, $FAST, $POLL) = (2, 0.5, 0.2);
my %FAST = (TEAI_TEST_WAKE_SETTLE => $FAST, TEAI_TEST_WAKE_POLL => $POLL);
sub env_of ($s, %x) { $srv->env(TEAI_SESSION => $s, %FAST, %x) }
sub waiter ($s, @a) { my %x = ref $a[0] ? %{ shift @a } : (); teai_bg(env_of($s, %x), 'wait', @a) }
sub up ($w) {
    my ($p, $t) = ($w->{pid}, time + 10);
    while (time < $t) {
        open my $cl, '<', "/proc/$p/cmdline" or return 0;
        opendir my $dh, "/proc/$p/fd" or return 0;
        return 1 if (do { local $/; <$cl> } // '') =~ m{bin/teai\0wait\b}
            && grep { (readlink("/proc/$p/fd/$_") // '') =~ /\Asocket:/ } readdir $dh;
        sleep 0.05;
    }
    return 0;
}
sub info ($s) { call('consumer_info', $s) // {} }

my %PROBE = (PERL5OPT => '-I' . Cwd::abs_path('t/lib') . ' -MStopProbe');
sub exited_in ($pid) { open my $fh, '<', "$base->{XDG_RUNTIME_DIR}/exit.$pid" or return ''; scalar(<$fh>) // '' }

my $ONE = "teai: 1 new message - call teai_inbox or run teai inbox\n";
sub many ($n) { "teai: $n new messages - call teai_inbox or run teai inbox\n" }

my $run = "$base->{XDG_RUNTIME_DIR}/teai";
sub cursor_of ($s) {
    open my $fh, '<', "$run/$s.wake" or return undef;
    return (do { local $/; <$fh> } // '') =~ /\A(\d+) ([\d.]+)\n?\z/ ? [$1, $2] : undef;
}
sub temp_files () { opendir my $dh, $run or return (); grep { /\.wake\.\d+\z/ } readdir $dh }
sub running ($p) {
    open my $fh, '<', "/proc/$p->{pid}/stat" or return 0;
    return (<$fh> // '') =~ /\A\d+ \(.*\) [ZX] /s ? 0 : 1;
}
sub quiet ($label, $rc, $out, $err, $want = 0) {
    is $rc, $want, "$label: exit $want";
    is $out, '', "$label: no stdout";
    is $err, '', "$label: no stderr";
}
sub ups ($s) {
    my $e = env_of($s, CLAUDE_CODE_ENTRYPOINT => 'sdk-cli', CLAUDE_PID => $$);
    teai_bg({ %$e, STDIN => '{"hook_event_name":"UserPromptSubmit","prompt":"hi"}' }, 'hook')->wait(30);
}
sub until_true ($cond, $secs) {
    my $t = time + $secs;
    until ($cond->()) { return 0 if time > $t; sleep 0.05 }
    return 1;
}
sub peer_pids ($s) {
    my $e = call('kv_entries', 'teai_peers');
    return sort { $a <=> $b } map { /\A[A-Za-z0-9_-]+\.\Q$s\E\.(\d+)-\d+\z/ ? $1 : () } keys %$e;
}
sub live_of ($s) {
    my $l = $bus->await(sub ($done) { App::teai::Presence::list($bus, $done) });
    return $l->{$s} ? join(',', @{ $l->{$s}{live} }) : undef;
}

{
    ($rc, $out, $err) = teai($srv->env, 'wait');
    is $rc, 2, 'no TEAI_SESSION: exit 2';
    like $err, qr/^teai: no session: run 'teai join' and export TEAI_SESSION$/m, 'the usual message';
    ($rc, $out, $err) = teai(env_of('../x'), 'wait');
    is $rc, 2, 'an invalid TEAI_SESSION: exit 2';
    like $err, qr/^teai: invalid session id '\.\.\/x'$/m, 'says so';
    my $s = new_session();
    for my $a (['extra'], ['--bogus'], ['--timeout']) {
        ($rc, $out, $err) = teai(env_of($s), 'wait', @$a);
        is $rc, 2, "wait @$a: exit 2";
        like $err, qr/^teai: usage: teai wait \[--timeout S\] \[--follow\]$/m, "wait @$a: the usage line";
    }
    for my $t (0, -1, 1000000001, 1e300) {
        ($rc, $out, $err) = teai_bg(env_of($s), 'wait', '--timeout', $t)->wait(10);
        is $rc, 2, "--timeout $t: exit 2";
        like $err, qr/^teai: invalid timeout '\Q$t\E'$/m, "--timeout $t: says so";
    }
    send_to($s, 'B1');
    ($rc, $out, $err) = teai(env_of($s), 'wait', '--timeout', 1000000000);
    is_deeply [$rc, $out, $err], [0, $ONE, ''], '--timeout 1000000000: accepted';
}

{
    my $s = new_session();
    my $w = waiter($s, { TEAI_TEST_WAKE_SETTLE => '' });
    up($w);
    my $t = time;
    my $seq = send_to($s, 'N1');
    ($rc, $out, $err) = $w->wait(20);
    my $took = time - $t;
    is $rc, 0, 'new mail: exit 0' or diag $err;
    is $out, $ONE, 'new mail: one notice line on stdout';
    is $err, '', 'new mail: no stderr';
    cmp_ok $took, '>=', $SETTLE - 0.1, 'new mail: not before the settle';
    cmp_ok $took, '<=', $SETTLE + 3, 'new mail: within settle + 3 s';
    is_deeply cursor_of($s), [$seq, 0], 'new mail: the cursor at its seq, the time of the last wake kept';
    my $i = info($s);
    is_deeply [$i->{delivered}{consumer_seq}, $i->{num_ack_pending}, $i->{num_pending}], [0, 0, 1],
        'new mail: nothing delivered, nothing awaiting ack, still pending';
}

my $old = new_session();
{
    my $seq = send_to($old, 'O1');
    my $t = time;
    ($rc, $out, $err) = teai(env_of($old, TEAI_TEST_WAKE_SETTLE => ''), 'wait');
    my $took = time - $t;
    is $rc, 0, 'unannounced mail at start: exit 0' or diag $err;
    is $out, $ONE, 'unannounced mail at start: reported';
    cmp_ok $took, '>=', $SETTLE, 'unannounced mail at start: after the settle';
    is_deeply cursor_of($old), [$seq, 0], 'unannounced mail at start: cursor moved';

    $t = time;
    quiet('announced, unread mail', teai(env_of($old), 'wait', '--timeout', 2), 1);
    $took = time - $t;
    cmp_ok $took, '>=', 1.9, 'announced, unread mail: waits out the timeout';
    cmp_ok $took, '<', 5, 'announced, unread mail: and no longer';
    my $w = waiter($old);
    up($w);
    my $seq2 = send_to($old, 'O2');
    ($rc, $out, $err) = $w->wait(20);
    is $rc, 0, 'announced, unread mail, then newer: exit 0';
    is $out, many(2), 'announced, unread mail, then newer: the count of all unread';
    is_deeply cursor_of($old), [$seq2, 0], 'announced, unread mail, then newer: the cursor at the newer seq';
}

{
    my $s = new_session();
    my $t = time;
    quiet('--timeout 2, nothing', teai(env_of($s), 'wait', '--timeout', 2), 1);
    my $took = time - $t;
    cmp_ok $took, '>=', 2, '--timeout 2, nothing: not before 2 s';
    cmp_ok $took, '<', 4, '--timeout 2, nothing: about 2 s';
    my $ghost = 'codex-zzzzzzzzzz';
    quiet('a session without an inbox', teai(env_of($ghost), 'wait', '--timeout', 1), 1);
    ok !call('consumer_info', $ghost), 'a session without an inbox: wait does not create one';
}

{
    my $s = new_session();
    my $w = waiter($s, '--follow');
    up($w);
    send_to($s, 'F1');
    ok $w->expect(qr/\A\Q$ONE\E\z/, 10), '--follow: a line for the first batch';
    my $seq = send_to($s, 'F2');
    ok $w->expect(qr/\A\Q$ONE\E\Q${\ many(2)}\E\z/, 10), '--follow: a second line for the second batch';
    sleep $FAST + $POLL + 1.5;
    ok running($w), '--follow: keeps waiting';
    is_deeply cursor_of($s), [$seq, 0], '--follow: the cursor at the newest seq';
    $w->kill('TERM');
    ($rc, $out, $err) = $w->wait(10);
    is $rc, 0, '--follow, TERM: exit 0';
    is $out, $ONE . many(2), '--follow: nothing more without new mail';
    is $err, '', '--follow: no stderr';

    my $f = new_session();
    send_to($f, 'T1');
    my $t = time;
    ($rc, $out, $err) = teai(env_of($f), 'wait', '--follow', '--timeout', 2);
    my $took = time - $t;
    is_deeply [$rc, $out, $err], [0, $ONE, ''], '--follow --timeout after a line: exit 0';
    cmp_ok $took, '>=', 1.9, '--follow --timeout: at the timeout';
    quiet('--follow --timeout, nothing new', teai(env_of($f), 'wait', '--follow', '--timeout', 1.5), 1);
}

for my $sig (qw(TERM INT HUP)) {
    my $s = new_session();
    my $w = waiter($s, \%PROBE);
    up($w);
    ok running($w), "$sig: waiting";
    my $t = time;
    $w->kill($sig);
    quiet("$sig", $w->wait(10));
    cmp_ok time - $t, '<', 2, "$sig: at once";
    is exited_in($w->{pid}), "between ops\n", "$sig: handled between two Perl ops, not inside the signal";
}

{
    my $w = waiter(new_session(), { TEAI_TEST_WAKE_POLL => 5 });
    up($w);
    sleep 0.2;
    my $t = time;
    $w->kill('TERM');
    quiet('TERM, nothing else to run', $w->wait(10));
    cmp_ok time - $t, '<', 0.5, 'TERM, nothing else to run: well before the next 5 s tick';
}

{
    my $s = new_session();
    my $w = do { local $SIG{HUP} = 'IGNORE'; waiter($s) };
    up($w);
    $w->kill('HUP');
    sleep 0.5;
    ok running($w), 'HUP ignored at the start: HUP leaves it waiting';
    $w->kill('TERM');
    quiet('HUP ignored at the start, then TERM', $w->wait(10));
}

{
    my $hole = IO::Socket::INET->new(Listen => 16, LocalAddr => '127.0.0.1', LocalPort => 0, Proto => 'tcp')
        or die "listen: $!";
    my %hole = (TEAI_URL => 'nats://127.0.0.1:' . $hole->sockport);
    my $s = new_session();
    for my $sig (qw(TERM INT HUP)) {
        my $w = waiter($s, { %hole, %PROBE });
        ok up($w), "$sig inside a connect to a hub that never answers: connecting";
        sleep 0.5;
        my $t = time;
        $w->kill($sig);
        quiet("$sig inside a connect to a hub that never answers", $w->wait(10));
        cmp_ok time - $t, '<', 2, "$sig inside a connect to a hub that never answers: at once";
        is exited_in($w->{pid}), "between ops\n", "$sig inside a connect to a hub that never answers: between two ops";
    }
    my $w = teai_bg(env_of($s, %hole, %PROBE), 'wait', '--timeout', 1.5);
    my $t = time;
    quiet('--timeout inside a connect to a hub that never answers', $w->wait(10), 1);
    my $took = time - $t;
    cmp_ok $took, '>=', 1.4, '--timeout inside a connect to a hub that never answers: not before it';
    cmp_ok $took, '<', 3.5, '--timeout inside a connect to a hub that never answers: at it';
    is exited_in($w->{pid}), "between ops\n", '--timeout: handled between two Perl ops, not inside the signal';
}

{
    my $s = new_session();
    send_to($s, 'S1');
    my $w = waiter($s, { TEAI_TEST_WAKE_SETTLE => '' });
    sleep 1.2;
    $w->kill('TERM');
    quiet('TERM before the notice', $w->wait(10));
    is cursor_of($s), undef, 'TERM before the notice: cursor unchanged';
}

{
    my $s = new_session();
    send_to($s, 'C1');
    ($rc, $err) = teai_closed_stdout(env_of($s), 'wait');
    is $rc, 3, 'stdout closed: exit 3';
    like $err, qr/^teai: write failed: /m, 'stdout closed: says so';
    is cursor_of($s), undef, 'stdout closed: cursor unchanged';
    is_deeply [temp_files()], [], 'stdout closed: no temp file left';
}

{
    my $s = new_session();
    send_to($s, 'J1');
    ($rc, $out) = teai(env_of($s), 'wait');
    is $out, $ONE, 'shared cursor: wait announces';
    quiet('shared cursor: the prompt hook after wait', ups($s));
    send_to($s, 'J2');
    ($rc, $out) = ups($s);
    is $out, many(2), 'shared cursor: the hook announces newer mail';
    quiet('shared cursor: wait after the hook', teai(env_of($s), 'wait', '--timeout', 1.5), 1);
}

{
    my $s = new_session();
    @unread = grep { $_ ne $s } @unread;
    my $w = waiter($s, { TEAI_TEST_WAKE_SETTLE => '' }, '--timeout', 5);
    up($w);
    my $ib = teai_bg(env_of($s), 'inbox', '--no-wait-lock', '--wait', 5);
    sleep 0.5;
    send_to($s, 'R1');
    my ($irc, $iout, $ierr) = $ib->wait(20);
    is $irc, 0, 'a reader while wait runs: it gets the reader lock' or diag $ierr;
    like $iout, qr/R1/, 'a reader while wait runs: and the mail';
    quiet('mail read at once', $w->wait(20), 1);
}

{
    my $fake = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 8, ReuseAddr => 1)
        or die "listen: $!";
    my $s = new_session();
    my $w = teai_bg(env_of($s, TEAI_URL => 'nats://127.0.0.1:' . $fake->sockport), 'wait', '--timeout', 5);
    my $sel = IO::Select->new($fake);
    my $c = $sel->can_read(10) ? $fake->accept : undef;
    syswrite $c, "-ERR 'Authorization Violation'\r\n" if $c;
    close $c if $c;
    my $t1 = time;
    sleep 0.05 while running($w) && time < $t1 + 6;
    my $took = time - $t1;
    my $again = $sel->can_read(0);
    ($rc, $out, $err) = $w->wait(20);
    ok $c, 'a refused authorization: the waiter connected';
    ok !$again, 'a refused authorization is not retried';
    is $rc, 3, 'a refused authorization: exit 3';
    like $err, qr/^teai: cannot connect to nats:.*Authorization Violation/m, 'a refused authorization: says so';
    cmp_ok $took, '<', 1.5, 'a refused authorization: at once';

    $w = teai_bg(env_of($s, TEAI_URL => 'nats://127.0.0.1:' . $fake->sockport), 'wait', '--timeout', 8);
    my @took;
    for my $text ('Authentication Timeout', 'Authentication Timeout', 'Authorization Violation') {
        my $t0 = time;
        my $a = $sel->can_read(4) ? $fake->accept : undef;
        last unless $a;
        push @took, time - $t0;
        syswrite $a, "-ERR '$text'\r\n";
        close $a;
    }
    ($rc, $out, $err) = $w->wait(20);
    is scalar @took, 3, 'an authentication timeout is retried, twice';
    cmp_ok $_, '<', 3, 'each retry within 3 s' for @took[1 .. $#took];
    is $rc, 3, 'and the refusal after them ends it: exit 3';
    like $err, qr/^teai: cannot connect to nats:.*Authorization Violation/m, 'names the refusal';

    my $t = time;
    quiet('a host named like a refusal that does not resolve',
        teai(env_of($s, TEAI_URL => 'nats://authentication.invalid:4222'), 'wait', '--timeout', 1.5), 1);
    cmp_ok time - $t, '>=', 1.4, 'a host named like a refusal: retried until the timeout';
}

{
    my $stub = File::Temp::tempdir(DIR => $srv->dir);
    open my $fh, '>', "$stub/NoRename.pm" or die $!;
    print $fh "package NoRename;\nBEGIN { *CORE::GLOBAL::rename = sub (\$\$) { \$! = 13; return 0 } }\n1;\n";
    close $fh or die $!;
    my $s = new_session();
    send_to($s, 'K1');
    my $t = time;
    ($rc, $out, $err) = teai(env_of($s, PERL5OPT => "-I$stub -MNoRename"), 'wait', '--follow', '--timeout', 12);
    is_deeply [$rc, $out, $err], [0, $ONE, ''], '--follow, a cursor that cannot be saved: one line, exit 0';
    cmp_ok time - $t, '<', 8, '--follow, a cursor that cannot be saved: ends after the line';
    is cursor_of($s), undef, '--follow, a cursor that cannot be saved: cursor unchanged';
    is_deeply [temp_files()], [], '--follow, a cursor that cannot be saved: no temp file left';
}

{
    my $s = new_session();
    my $w = waiter($s);
    up($w);
    quiet('a prompt hook while wait runs', ups($s));
    ok running($w), 'a prompt hook while wait runs: wait keeps running';
    ok !-e "$run/$s.waiter", 'wait writes no waiter file';
    $w->kill('TERM');
    quiet('a prompt hook while wait runs, then TERM', $w->wait(10));
}

{
    my $s = new_session();
    @unread = grep { $_ ne $s } @unread;
    my $w = waiter($s);
    ok until_true(sub { (live_of($s) // '') eq 'wait' }, 4), 'presence: a running wait is listed live=wait within 4 s';
    is_deeply [peer_pids($s)], [$w->{pid}], 'presence: one entry, under its pid';
    send_to($s, 'P1');
    ($rc, $out, $err) = $w->wait(20);
    is_deeply [$rc, $out, $err], [0, $ONE, ''], 'presence: the notice, exit 0';
    is live_of($s), undef, 'presence: the entry is gone after the notice';

    my $d = new_session();
    @unread = grep { $_ ne $d } @unread;
    my @w = (waiter($d), waiter($d));
    my @pids = sort { $a <=> $b } map { $_->{pid} } @w;
    ok until_true(sub { my @p = peer_pids($d); @p == 2 }, 4), 'two waits of one session: two entries';
    is_deeply [peer_pids($d)], \@pids, 'two waits of one session: one per process';
    is live_of($d), 'wait', 'two waits of one session: listed live=wait';
    send_to($d, 'P2');
    ok until_true(sub { grep { !running($_) } @w }, 15), 'two waits of one session: one ends';
    my ($done) = grep { !running($_) } @w;
    my ($left) = grep { running($_) } @w;
    ok $done && $left, 'two waits of one session: the other goes on';
    is_deeply [($done->wait(10))[0, 1]], [0, $ONE], 'two waits of one session: the one that ended announced';
    is_deeply [peer_pids($d)], [$left->{pid}], 'two waits of one session: it deleted only its own entry';
    $left->kill('TERM');
    quiet('two waits of one session: the other, TERM', $left->wait(10));
    is_deeply [peer_pids($d)], [$left->{pid}], 'two waits of one session: TERM leaves the entry to lapse';
}

{
    my $s = new_session();
    @unread = grep { $_ ne $s } @unread;
    my $w = waiter($s, { TEAI_TEST_WAKE_SETTLE => '' }, '--timeout', 3);
    up($w);
    ok until_true(sub { (live_of($s) // '') eq 'wait' }, 4), 'timeout: a running wait is listed live=wait';
    is_deeply [peer_pids($s)], [$w->{pid}], 'timeout: one entry, under its pid';
    my $t = time;
    ($rc, $out, $err) = $w->wait(15);
    is_deeply [$rc, $out, $err], [1, '', ''], 'timeout: exit 1, silent';
    cmp_ok time - $t, '<', 6, 'timeout: the presence stop is bounded';
    is live_of($s), undef, 'timeout: the entry is gone after the timeout';
    is_deeply [peer_pids($s)], [], 'timeout: no entry left';
}

{
    my $s = new_session();
    @unread = grep { $_ ne $s } @unread;
    call('mark_removed', $s, $from);
    call('remove_session', $s);
    my $t = time;
    ($rc, $out, $err) = teai(env_of($s), 'wait', '--timeout', 5);
    my $took = time - $t;
    is $rc, 2, 'removed: exit 2';
    is $out, '', 'removed: no stdout';
    is $err, "teai: session $s was removed: run teai join for a new one\n", 'removed: says so';
    cmp_ok $took, '<', 3, 'removed: within 3 s';
    ok !call('consumer_info', $s), 'removed: the inbox is not created again';

    my $u = new_session();
    @unread = grep { $_ ne $u } @unread;
    call('remove_session', $u);
    quiet('inbox deleted without a removal mark', teai(env_of($u), 'wait', '--timeout', 1), 1);
}

{
    my $bare = TempNats->start;
    my $bb = do { local $ENV{TEAI_URL} = $bare->url; App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0) };
    $bb->await(sub ($done) { $bb->js->stream_create(App::teai::Bus::stream_config(), $done) });
    my $s = $bb->await(sub ($done) { $bb->create_session('codex', $done) });
    my $w = teai_bg($bare->env(TEAI_SESSION => $s, %FAST), 'wait');
    up($w);
    $bb->await(sub ($done) {
        $bb->publish(App::teai::Wire::session_subject($s, $from), { kind => 'msg', body => 'BH' }, $done);
    });
    ($rc, $out, $err) = $w->wait(20);
    is_deeply [$rc, $out, $err], [0, $ONE, ''], 'a hub without the KV buckets: wait wakes as before, stderr clean';
}

{
    my $s = new_session();
    my $w = waiter($s);
    up($w);
    $srv->halt;
    sleep 1.5;
    ok running($w), 'hub halted: still waiting';
    $srv->resume;
    connect_bus();
    my $t = time;
    send_to($s, 'H1');
    ($rc, $out, $err) = $w->wait(30);
    is $rc, 0, 'hub halted, then back: exit 0' or diag $err;
    is $out, $ONE, 'hub halted, then back: reported';
    cmp_ok time - $t, '<=', 20, 'hub halted, then back: within 20 s';

    my $d = new_session();
    $srv->halt;
    $t = time;
    quiet('hub down, --timeout 2', teai(env_of($d), 'wait', '--timeout', 2), 1);
    cmp_ok time - $t, '<', 5, 'hub down, --timeout 2: about 2 s';
    $w = waiter($d);
    sleep 1.5;
    ok running($w), 'hub down at start: still waiting';
    $srv->resume;
    connect_bus();
    send_to($d, 'D1');
    ($rc, $out, $err) = $w->wait(30);
    is $rc, 0, 'hub down at start, then back: exit 0' or diag $err;
    is $out, $ONE, 'hub down at start, then back: reported';
}

{
    my $admin = '{user: admin, password: a}';
    my $asrv = TempNats->start(conf => "authorization { users = [ $admin, {user: w, password: w} ] }");
    my $ae = $asrv->env(TEAI_USER => 'admin', TEAI_PASSWORD => 'a');
    ($rc, $out, $err) = teai($ae, 'init');
    is $rc, 0, 'refused reconnect: init' or diag $err;
    my $s = (teai($ae, 'session', 'new', '--agent', 'codex'))[1] =~ s/\n\z//r;
    my $ab = do {
        local @ENV{qw(TEAI_URL TEAI_USER TEAI_PASSWORD)} = ($asrv->url, 'admin', 'a');
        App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
    };
    my $w = teai_bg($asrv->env(TEAI_SESSION => $s, TEAI_USER => 'w', TEAI_PASSWORD => 'w'), 'wait', '--timeout', 15);
    ok until_true(sub {
        my $l = $ab->await(sub ($done) { App::teai::Presence::list($ab, $done) });
        $l->{$s} && "@{ $l->{$s}{live} }" eq 'wait';
    }, 8), 'refused reconnect: wait is connected';
    my $t = time;
    $asrv->reload(conf => "authorization { users = [ $admin ] }");
    ($rc, $out, $err) = $w->wait(30);
    my $took = time - $t;
    is $rc, 3, 'refused reconnect: exit 3';
    is $out, '', 'refused reconnect: no stdout';
    is $err, "teai: not connected (server: Authorization Violation)\n", 'refused reconnect: names the refusal';
    cmp_ok $took, '<', 5, 'refused reconnect: at once';
}

{
    for my $s (@unread) {
        my $i = info($s);
        is_deeply [$i->{delivered}{consumer_seq} // 0, $i->{num_ack_pending} // 0], [0, 0], "never consumes: $s";
    }
}

done_testing;
