use v5.36;
use lib 'lib', 't/lib';
use Test::More 0.96;
use Cwd ();
use File::Temp ();
use IO::Select;
use JSON::PP ();
use POSIX ();
use Time::HiRes qw(time sleep);
use TempNats;
use App::teai::Bus;
use App::teai::Config;
no warnings "exec";

my $ROOT = Cwd::getcwd();
my $srv = TempNats->start;
my $base = $srv->env;
my ($rc, $out, $err) = teai($base, 'init');
is $rc, 0, 'init' or diag $err;

my $dir = File::Temp->newdir;
my $log = "$dir/codex.log";
my $exitfile = "$dir/codex.exit";
my $hangfile = "$dir/codex.hang";
mkdir "$dir/bin";
sub script ($name, $body, $bin = "$dir/bin") {
    open my $fh, '>', "$bin/$name" or die "$name: $!";
    print {$fh} "#!/bin/sh\n$body";
    close $fh;
    chmod 0755, "$bin/$name";
}
script teai => qq{exec "$^X" -I"$ROOT/lib" "$ROOT/bin/teai" "\$@"\n};
script codex => <<'SH';
hang= child=
[ -f "$FAKE_CODEX_HANG" ] && hang=$(cat "$FAKE_CODEX_HANG")
[ "$hang" = launcher ] && { "$FAKE_PERL" -e '$SIG{TERM} = "IGNORE"; sleep 300' & child=$!; }
{ for a in "$@"; do printf 'arg=%s\n' "$a"; done
  printf 'stdin=%s\npid=%s\nchild=%s\n--\n' "$(readlink /proc/self/fd/0)" "$$" "$child"; } >> "$FAKE_CODEX_LOG"
case $hang in
launcher) wait; exit 0 ;;
?*) exec "$FAKE_PERL" -e '$SIG{TERM} = "IGNORE" if $ARGV[0] eq "ignore"; sleep 300' "$hang" ;;
esac
[ -f "$FAKE_CODEX_EXIT" ] && exit "$(cat "$FAKE_CODEX_EXIT")"
exit 0
SH

sub env_of (%x) { env_on($srv, %x) }
sub env_on ($on, %x) {
    my $e = $on->env(TEAI_TEST_WAKE_SETTLE => 0.2, TEAI_TEST_WAKE_POLL => 0.2, %x,
        FAKE_CODEX_LOG => $log, FAKE_CODEX_EXIT => $exitfile, FAKE_CODEX_HANG => $hangfile,
        FAKE_PERL => $^X);
    $e->{PATH} = "$dir/bin:" . ($ENV{PATH} // '/usr/bin:/bin');
    $e->{PERL5LIB} = $ENV{PERL5LIB} if defined $ENV{PERL5LIB};
    $e;
}

our $IGNORE_HUP;
sub eg_run ($script, $env, @args) {
    pipe my ($or, $ow) or die; pipe my ($er, $ew) or die;
    my $pid = fork // die;
    if (!$pid) {
        $SIG{HUP} = 'IGNORE' if $IGNORE_HUP;
        open STDIN, '<', '/dev/null';
        open STDOUT, '>&', $ow; open STDERR, '>&', $ew;
        close $_ for $or, $er;
        %ENV = %$env;
        exec $^X, "$ROOT/eg/$script", @args;
        POSIX::_exit(127);
    }
    close $_ for $ow, $ew;
    return { pid => $pid, out => $or, err => $er, got => { out => '', err => '' } };
}
sub wrapper ($env, @args) { eg_run('teai-codex-wake', $env, @args) }
sub pump ($w) {
    my $sel = IO::Select->new(grep { defined } @$w{qw(out err)});
    for my $fh ($sel->can_read(0)) {
        my $n = sysread $fh, my $c, 65536;
        $w->{got}{ $fh == $w->{out} ? 'out' : 'err' } .= $c if $n;
    }
}
sub finish ($w, $secs = 10) {
    my $t = time + $secs;
    while (time < $t) {
        pump($w);
        my $r = waitpid $w->{pid}, POSIX::WNOHANG();
        if ($r == $w->{pid}) {
            pump($w);
            my $st = $?;
            return ($st & 127 ? 128 + ($st & 127) : $st >> 8, @{ $w->{got} }{qw(out err)});
        }
        sleep 0.05;
    }
    kill 'KILL', $w->{pid}; waitpid $w->{pid}, 0;
    return (undef, @{ $w->{got} }{qw(out err)});
}
sub entries () {
    open my $fh, '<', $log or return ();
    local $/ = "--\n";
    return map { [ [ /^arg=(.*)$/mg ], ($_ =~ /^stdin=(.*)$/m)[0], ($_ =~ /^pid=(\d+)$/m)[0], ($_ =~ /^child=(\d+)$/m)[0] ] }
        grep { /--\n\z/ } <$fh>;
}
sub wait_entries ($n, $secs) {
    my $t = time + $secs;
    my @e;
    while (time < $t) { @e = entries(); last if @e >= $n; sleep 0.1 }
    @e;
}
sub children_of ($pid) {
    my @k;
    opendir my $dh, '/proc' or return;
    for my $p (grep { /^\d+$/ } readdir $dh) {
        open my $fh, '<', "/proc/$p/stat" or next;
        my $s = <$fh> // next;
        push @k, $p if $s =~ /\) \S+ (\d+) / && $1 == $pid;
    }
    @k;
}
sub alive ($pid) {
    open my $fh, '<', "/proc/$pid/stat" or return 0;
    return (<$fh> // '') =~ /\) [^ZX] / ? 1 : 0;
}
sub started ($w) {
    my $t = time + 10;
    while (time < $t) {
        for my $k (children_of($w->{pid})) {
            open my $cl, '<', "/proc/$k/cmdline" or next;
            next unless (do { local $/; <$cl> } // '') =~ m{bin/teai\0wait\b};
            opendir my $dh, "/proc/$k/fd" or next;
            return 1 if grep { (readlink("/proc/$k/fd/$_") // '') =~ /\Asocket:/ } readdir $dh;
        }
        sleep 0.05;
    }
    return 0;
}

my $adir = File::Temp->newdir;
my $alog = "$adir/log";
mkdir "$adir/bin";
script teai => <<'SH', "$adir/bin";
printf 'teai %s\n--\n' "$*" >> "$FAKE_AGENT_LOG"
[ "$1 $2" = "join --agent" ] && printf 'export TEAI_SESSION=%s-abcdefghij\n' "$3"
SH
script $_ => <<'SH', "$adir/bin" for qw(codex claude);
{ printf 'cli=%s\n' "${0##*/}"; for a in "$@"; do printf 'arg=%s\n' "$a"; done
  env | grep -E '^(TEAI_|XDG_RUNTIME_DIR=)' | LC_ALL=C sort | sed 's/^/env=/'; printf -- '--\n'; } >> "$FAKE_AGENT_LOG"
SH
sub agent (%x) {
    my @args = @{ delete $x{args} };
    unlink $alog;
    my @r = finish(eg_run('teai-agent', { PATH => "$adir/bin:/usr/bin:/bin", HOME => "$adir", FAKE_AGENT_LOG => $alog,
        XDG_RUNTIME_DIR => "$adir/run", %x }, @args));
    open my $fh, '<', $alog or return (@r, []);
    local $/ = "--\n";
    return (@r, [map { s/--\n\z//r } <$fh>]);
}
script agy => "exit 0\n", "$adir/bin";
chmod 0644, "$adir/bin/agy";
for my $cli (qw(muse agy)) {
    my ($c, $o, $e, $log) = agent(args => [$cli], PATH => "$adir/bin");
    is_deeply [$c, $o, $e], [127, '', "teai-agent: $cli not found on PATH\n"], "teai-agent $cli, not on PATH: exit 127";
    is_deeply $log, [], "teai-agent $cli, not on PATH: no teai join";
}
my $AUSAGE ="usage: teai-agent CLI [ARGS...]   CLI: claude codex agy muse kimi grok\n";
for my $case ([[], 'no CLI'], [['cladue', '--continue'], 'a typo'], [['shell'], 'shell'], [['--help'], 'an option']) {
    my ($args, $what) = @$case;
    my ($c, $o, $e, $log) = agent(args => $args);
    is_deeply [$c, $o, $e], [2, '', $AUSAGE], "teai-agent, $what: usage, exit 2";
    is_deeply $log, [], "teai-agent, $what: no teai join, nothing run";
}
{
    my %env = (TEAI_URL => 'nats://127.0.0.1:1', TEAI_CONFIG => "$adir/c.toml", TEAI_PROJECT => 'p1',
        TEAI_HOST => 'h1', TEAI_SESSION => 'shell-oldoldoldo');
    {
        open my $fh, '<', "$ROOT/eg/agy-member.sh" or die $!;
        my $body = do { local $/; <$fh> };
        like $body, qr/--model gemini-4-neon-high/, 'agy-member: the current default high model';
        unlike $body, qr/argon/, 'agy-member: no retired model pin';
    }
    my ($c, $o, $e, $log) = agent(args => ['codex', '--model', 'm'], %env);
    is $c, 0, 'teai-agent codex: the CLI ran';
    is $e, "teai-agent: replacing inherited TEAI_SESSION=shell-oldoldoldo with a new session\n"
        . "teai session codex-abcdefghij\n", 'teai-agent codex: names the replaced session, then the new one';
    my $vars = 'mcp_servers.teai.env_vars=["TEAI_SESSION","XDG_RUNTIME_DIR","TEAI_CONFIG","TEAI_HOST","TEAI_PROJECT","TEAI_URL"]';
    is_deeply $log, ["teai join --agent codex\n", join '', map { "$_\n" } 'cli=codex', 'arg=-c', "arg=$vars",
        'arg=--model', 'arg=m', "env=TEAI_CONFIG=$adir/c.toml", 'env=TEAI_HOST=h1', 'env=TEAI_PROJECT=p1',
        'env=TEAI_SESSION=codex-abcdefghij', 'env=TEAI_URL=nats://127.0.0.1:1', "env=XDG_RUNTIME_DIR=$adir/run"],
        'teai-agent codex: joins, then forwards every TEAI_ variable set to teai mcp';
    ($c, $o, $e, $log) = agent(args => ['codex']);
    is $log->[1] =~ /^arg=(mcp_servers\..*)$/m ? $1 : '', 'mcp_servers.teai.env_vars=["TEAI_SESSION","XDG_RUNTIME_DIR"]',
        'teai-agent codex: TEAI_SESSION and XDG_RUNTIME_DIR without other TEAI_ variables';
    ($c, $o, $e, $log) = agent(args => ['claude', '--continue'], TEAI_URL => 'nats://127.0.0.1:1');
    is_deeply $log, ["teai join --agent claude\n", join '', map { "$_\n" } 'cli=claude', 'arg=--continue',
        'env=TEAI_SESSION=claude-abcdefghij', 'env=TEAI_URL=nats://127.0.0.1:1', "env=XDG_RUNTIME_DIR=$adir/run"],
        'teai-agent claude: its arguments as given';
    is $e, "teai session claude-abcdefghij\n", 'teai-agent claude: no replacing line without an inherited session';
}

my $session = do {
    my ($c, $o, $e) = teai($base, 'join', '--agent', 'codex');
    $o =~ /TEAI_SESSION=(\S+)/ or die "join: $o$e";
    $1;
};
my $sender = do {
    my ($c, $o, $e) = teai($base, 'join', '--agent', 'shell');
    $o =~ /TEAI_SESSION=(\S+)/ or die "join: $o$e";
    $1;
};
sub mail ($body) {
    my ($c, $o, $e) = teai($srv->env(TEAI_SESSION => $sender), 'send', "session:$session", $body);
    is $c, 0, "sent $body" or diag $e;
}

my $USAGE = "usage: teai-codex-wake --thread ID [--pid PID]\n";
{
    my ($c, $o, $e) = finish(wrapper(env_of(TEAI_SESSION => $session)));
    is_deeply [$c, $o, $e], [2, '', $USAGE], 'no --thread: usage, exit 2';
    ($c, $o, $e) = finish(wrapper(env_of(TEAI_SESSION => $session), '--thread', 'T1', '--bogus'));
    is $c, 2, 'unknown option: exit 2';
    like $e, qr/\Q$USAGE\E\z/, 'unknown option: the usage line';

    my $dead = fork // die;
    POSIX::_exit(0) unless $dead;
    waitpid $dead, 0;
    ($c, $o, $e) = finish(wrapper(env_of(TEAI_SESSION => $session), '--thread', 'T1', '--pid', $dead));
    is_deeply [$c, $o, $e], [2, '', "teai-codex-wake: no process $dead\n"], 'dead --pid: exit 2';
    ok !-e $log, 'nothing queued';
}

{
    my ($c, $o, $e) = finish(wrapper(env_of(), '--thread', 'T1'));
    is $c, 2, 'no TEAI_SESSION: exit 2 (the exit code of teai wait)';
    like $e, qr/^teai: no session: run 'teai join' and export TEAI_SESSION$/m, 'its own line reaches the user';
}

{
    my $sleeper = fork // die;
    if (!$sleeper) { exec 'sleep', '300'; POSIX::_exit(127) }
    my $w = wrapper(env_of(TEAI_SESSION => $session), '--thread', 'T1', '--pid', $sleeper);
    started($w);
    my @kids = children_of($w->{pid});
    ok scalar(@kids), 'teai wait runs under the wrapper';

    mail('one');
    my @e = wait_entries(1, 6);
    is scalar(@e), 1, 'one mail: one codex queue' or diag $w->{got}{err};
    is_deeply $e[0][0], ['queue', '--thread', 'T1', '--message', 'teai: new mail - call teai_inbox', '--resume'], 'the argv';
    is $e[0][1], '/dev/null', 'stdin is /dev/null';

    mail('two');
    @e = wait_entries(2, 6);
    is scalar(@e), 2, 'a second mail: a second codex queue';

    my $t = time;
    kill 'KILL', $sleeper; waitpid $sleeper, 0;
    my ($c, $o, $er) = finish($w, 3);
    is $c, 0, 'the pid is gone: exit 0';
    cmp_ok time - $t, '<', 3, 'within 3 s';
    is $er, '', 'quiet';
    sleep 0.2;
    ok !(grep { alive($_) } @kids), 'its teai wait child is gone';
}

{
    unlink $log;
    open my $fh, '>', $exitfile or die; print {$fh} "1\n"; close $fh;
    my $w = wrapper(env_of(TEAI_SESSION => $session, TEAI_TEST_CODEX_RETRY_AFTER => 1), '--thread', 'T1');
    started($w);
    mail('three');
    my @e = wait_entries(1, 6);
    is scalar(@e), 1, 'failing codex: called';
    sleep 0.2;
    unlink $exitfile;
    @e = wait_entries(2, 8);
    is scalar(@e), 2, 'one failure then success: the retry delivers the wake';
    sleep 1.5;
    pump($w);
    @e = entries();
    is scalar(@e), 2, 'one failure then success: retried once, not again';
    mail('four');
    @e = wait_entries(3, 8);
    is scalar(@e), 3, 'the next mail calls it again';
    my $until = time + 6;
    until (($w->{got}{err} =~ tr/\n//) >= 1 || time > $until) { pump($w); sleep 0.05 }
    is $w->{got}{err}, "teai-codex-wake: codex queue exited 1\n", 'the first failure reported as now';
    kill 'TERM', $w->{pid};
    my ($c) = finish($w, 4);
    is $c, 0, 'TERM: exit 0';
}

{
    my $w = wrapper(env_of(TEAI_SESSION => $session), '--thread', 'T1');
    started($w);
    my @kids = children_of($w->{pid});
    kill 'INT', $w->{pid};
    my ($c) = finish($w, 4);
    is $c, 0, 'INT: exit 0';
    sleep 0.2;
    ok !(grep { alive($_) } @kids), 'INT: its teai wait child is gone';
}

{
    my $w = wrapper(env_of(TEAI_SESSION => $session), "--thread", "T1");
    started($w);
    my @kids = children_of($w->{pid});
    ok scalar(@kids), "HUP: teai wait runs";
    kill "HUP", $w->{pid};
    my ($c) = finish($w, 4);
    is $c, 0, "HUP: exit 0";
    sleep 0.2;
    ok !(grep { alive($_) } @kids), "HUP: its teai wait child is gone";
}

sub put ($file, $text) { open my $fh, '>', $file or die "$file: $!"; print {$fh} $text; close $fh or die $! }
sub put_hang ($how) { put($hangfile, "$how\n") }
my @hung;
END { kill 'KILL', grep { $_ && alive($_) } @hung }
sub session_of ($agent, $on = $srv) {
    my ($c, $o, $e) = teai($on->env, 'join', '--agent', $agent);
    $o =~ /TEAI_SESSION=(\S+)/ or die "join: $o$e";
    $1;
}
sub sleeper () {
    my $p = fork // die;
    if (!$p) { exec 'sleep', '300'; POSIX::_exit(127) }
    return $p;
}

for my $mode (['ignore', 'that ignores TERM'], ['launcher', 'whose child ignores TERM']) {
    my ($hang, $how) = @$mode;
    unlink $log, $exitfile;
    put_hang($hang);
    my $tui = sleeper();
    my $w = wrapper(env_of(TEAI_SESSION => $session, TEAI_TEST_CODEX_QUEUE_BOUND => 2), '--thread', 'T1', '--pid', $tui);
    started($w);
    push @hung, children_of($w->{pid});
    mail('hang one');
    my @e = wait_entries(1, 6);
    push @hung, @{ $e[0] }[2, 3];
    my $first = $e[0][3] // $e[0][2];
    ok $first && alive($first), "a hung codex queue $how: running";
    unlink $hangfile;
    mail('hang two');
    @e = wait_entries(2, 20);
    is scalar(@e), 2, "mail during a hung codex queue $how: a second codex queue once the first is stopped";
    ok $first && !alive($first), "a hung codex queue $how: killed before the next one";
    pump($w);
    is $w->{got}{err}, "teai-codex-wake: codex queue timed out\n", "a hung codex queue $how: says it timed out";
    kill 'KILL', $tui; waitpid $tui, 0;
    my ($c) = finish($w, 4);
    is $c, 0, "a hung codex queue $how: the loop went on until the pid was gone";
}

for my $how (['tui', 'term', 'the pid is gone'], ['sig', 'term', 'TERM'], ['sig', 'launcher', 'TERM to a launcher']) {
    my ($case, $hang, $what) = @$how;
    unlink $log;
    put_hang($hang);
    my $tui = sleeper();
    my $w = wrapper(env_of(TEAI_SESSION => $session), '--thread', 'T1', '--pid', $tui);
    started($w);
    push @hung, my @kids = children_of($w->{pid});
    mail("hang $case");
    my @e = wait_entries(1, 6);
    push @hung, my ($q, $child) = @{ $e[0] }[2, 3];
    ok $q && alive($q), "$what during a hung codex queue: the queue runs";
    my $t = time;
    if ($case eq 'tui') { kill 'KILL', $tui; waitpid $tui, 0 } else { kill 'TERM', $w->{pid} }
    my ($c, $o, $er) = finish($w, 6);
    is $c, 0, "$what during a hung codex queue: exit 0";
    cmp_ok time - $t, '<', 4, "$what during a hung codex queue: within 4 s";
    is $er, '', "$what during a hung codex queue: quiet";
    sleep 0.2;
    ok !(grep { $_ && alive($_) } $q, $child, @kids), "$what during a hung codex queue: the queue and teai wait are gone";
    kill 'KILL', $tui if $case ne 'tui';
    waitpid $tui, 0 if $case ne 'tui';
}
unlink $hangfile;

{
    unlink $log;
    my $tui = sleeper();
    my $w = do { local $IGNORE_HUP = 1; wrapper(env_of(TEAI_SESSION => $session), '--thread', 'T1', '--pid', $tui) };
    started($w);
    push @hung, my @kids = children_of($w->{pid});
    kill 'HUP', $w->{pid}, @kids;
    sleep 0.5;
    is waitpid($w->{pid}, POSIX::WNOHANG()), 0, 'HUP ignored at start: still running';
    ok @kids && !(grep { !alive($_) } @kids), 'HUP ignored at start: so is teai wait';
    mail('after HUP');
    is scalar(wait_entries(1, 6)), 1, 'HUP ignored at start: mail still queues';
    kill 'TERM', $w->{pid};
    my ($c) = finish($w, 4);
    is $c, 0, 'HUP ignored at start: TERM still ends it';
    kill 'KILL', $tui; waitpid $tui, 0;
}

sub live ($s, $on = $srv) {
    my ($c, $o) = teai($on->env, 'session', 'list', '--json');
    my ($l) = grep { $_->{session} eq $s } map { JSON::PP->new->decode($_) } split /\n/, $o;
    return $l ? $l->{live} : 'unlisted';
}

{
    unlink $log;
    my $cs = session_of('codex');
    my $w = wrapper(env_of(TEAI_SESSION => $cs, TEAI_TEST_CODEX_POLL => 0.2), '--thread', 'T2');
    sleep 1.2;
    push @hung, my @kids = children_of($w->{pid});
    is waitpid($w->{pid}, POSIX::WNOHANG()), 0, 'no --pid, no mcp seen yet: keeps running';
    my $mcp = teai_bg($srv->env(TEAI_SESSION => $cs), 'mcp');
    my $t = time + 15;
    sleep 0.2 until grep({ $_ eq 'mcp' } @{ ref live($cs) ? live($cs) : [] }) || time > $t;
    ok grep({ $_ eq 'mcp' } @{ ref live($cs) ? live($cs) : [] }), 'no --pid: the session\'s teai mcp is live';
    sleep 1.2;
    is waitpid($w->{pid}, POSIX::WNOHANG()), 0, 'no --pid, mcp live: keeps running';
    $t = time;
    is +($mcp->wait(10))[0], 0, 'no --pid: the teai mcp ends';
    my ($c, $o, $e) = finish($w, 10);
    is $c, 0, 'no --pid, its mcp presence gone: exit 0';
    cmp_ok time - $t, '<', 6, 'no --pid, its mcp presence gone: within a few polls';
    is $e, '', 'no --pid, its mcp presence gone: quiet';
    sleep 0.2;
    ok !(grep { alive($_) } @kids), 'no --pid, its mcp presence gone: teai wait is gone';
}

{
    my $bare = TempNats->start;
    my $be = $bare->env;
    my $bb = do {
        local %ENV = (%ENV, %$be);
        delete @ENV{grep { /^TEAI_/ && !exists $be->{$_} } keys %ENV};
        App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
    };
    $bb->await(sub ($done) { $bb->js->stream_create(App::teai::Bus::stream_config(), $done) });
    my $bs = $bb->await(sub ($done) { $bb->create_session('codex', $done) });
    is live($bs, $bare), undef, 'a hub without the presence bucket: live is null';
    my $w = wrapper(env_on($bare, TEAI_SESSION => $bs, TEAI_TEST_CODEX_POLL => 0.2), '--thread', 'T3');
    sleep 1.2;
    is waitpid($w->{pid}, POSIX::WNOHANG()), 0, 'presence unreadable: keeps running';
    kill 'TERM', $w->{pid};
    my ($c, $o, $e) = finish($w, 4);
    is $c, 0, 'presence unreadable: TERM ends it';
    is $e, "teai-codex-wake: cannot read presence (teai session list); keeps running\n", 'presence unreadable: said once';
}

done_testing;
