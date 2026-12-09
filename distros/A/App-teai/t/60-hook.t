use v5.36;
use lib 'lib', 't/lib';
use Test::More 0.96;
use Fcntl qw(:flock O_RDWR O_CREAT);
use Cwd ();
use File::Temp ();
use IO::Select;
use IO::Socket::INET;
use POSIX ();
use Time::HiRes qw(time sleep);
use TempNats;
use App::teai::Config;
use App::teai::Bus;
use App::teai::Presence;

my $srv = TempNats->start;
my $base = $srv->env;
my ($rc, $out, $err) = teai($base, 'init');
is $rc, 0, 'init' or diag $err;

local @ENV{keys %$base} = values %$base;
delete @ENV{grep { /^TEAI_/ && !exists $base->{$_} } keys %ENV};
my $bus = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
sub call ($m, @a) { $bus->await(sub ($done) { $bus->$m(@a, $done) }) }

sub new_session ($agent = 'claude') {
    my ($rc, $out, $err) = teai($base, 'session', 'new', '--agent', $agent);
    $out =~ /\A(\Q$agent\E-[a-z0-9]{10})\n\z/ or BAIL_OUT("session new: $rc $out$err");
    return $1;
}

($rc, $out, $err) = teai($base, 'join');
my ($from) = $out =~ /\Aexport TEAI_SESSION=(shell-[a-z0-9]{10})\n\z/ or BAIL_OUT("join: $rc $out$err");
my $se = $srv->env(TEAI_SESSION => $from);

sub send_to ($to, $body) {
    my ($rc, $out, $err) = teai($se, 'send', "session:$to", $body);
    is $rc, 0, "send $body" or diag $err;
    return $out =~ /\A(\d+)\n\z/ ? $1 : undef;
}

sub event ($name) { qq({"session_id":"x","transcript_path":"/nonexistent","hook_event_name":"$name","prompt":"hi"}) }
sub hook ($env, $stdin, @args) { teai_bg({ %$env, STDIN => $stdin }, 'hook', @args)->wait(30) }

my $ONE = "teai: 1 new message - call teai_inbox or run teai inbox\n";
sub many ($n) { "teai: $n new messages - call teai_inbox or run teai inbox\n" }

my $run = "$base->{XDG_RUNTIME_DIR}/teai";
sub wake_file ($s) { "$run/$s.wake" }
sub raw ($s) { open my $fh, '<', wake_file($s) or return undef; local $/; scalar <$fh> }
sub cursor_of ($s) { (raw($s) // '') =~ /\A(\d+) ([\d.]+)\n?\z/ ? [$1, $2] : undef }
sub put_cursor ($s, $text) { open my $fh, '>', wake_file($s) or die $!; print $fh $text; close $fh or die $! }
sub hold_wake_lock ($s) {
    sysopen my $fh, "$run/$s.wake.lock", O_RDWR | O_CREAT, 0600 or die $!;
    flock $fh, LOCK_EX or die $!;
    return $fh;
}
sub hold_waiter_lock ($s, $line) {
    sysopen my $fh, "$run/$s.waiter", O_RDWR | O_CREAT, 0600 or die $!;
    flock $fh, LOCK_EX or die $!;
    truncate $fh, 0 or die $!;
    defined syswrite($fh, $line) or die $!;
    return $fh;
}
sub temp_files () { opendir my $dh, $run or return (); grep { /\.wake\.\d+\z/ } readdir $dh }

sub quiet ($label, $rc, $out, $err) {
    is $rc, 0, "$label: exit 0";
    is $out, '', "$label: no stdout";
    is $err, '', "$label: no stderr";
}
sub hup_ignored ($pid) {
    open my $fh, '<', "/proc/$pid/status" or return 0;
    while (<$fh>) { return hex(substr $1, -8) >> (POSIX::SIGHUP() - 1) & 1 if /\ASigIgn:\s*([0-9a-f]+)/ }
    return 0;
}

{
    my ($a, $b, $c) = (new_session(), new_session('codex'), new_session('kimi'));
    is call('latest_seq', $a), 0, 'latest_seq: 0 for a session without mail';
    my @seq = map { send_to($a, "L$_") } 1 .. 3;
    send_to($b, 'L4');
    is call('latest_seq', $a), $seq[2], 'latest_seq: the newest seq on the session subjects';
    is call('latest_seq', $c), 0, 'latest_seq: 0 while other sessions have mail';
}

{
    my $l = IO::Socket::INET->new(Listen => 1, LocalAddr => '127.0.0.1', LocalPort => 0, Proto => 'tcp')
        or die "listen: $!";
    my $port = $l->sockport;
    close $l;
    my $freed = 0;
    no warnings 'once';
    local *App::teai::Bus::DESTROY = sub ($) { $freed++ };
    my $n = 200;
    my $failed = grep {
        !eval { App::teai::Bus->new(url => "nats://127.0.0.1:$port", host => '127.0.0.1', port => $port); 1 }
    } 1 .. $n;
    is $failed, $n, 'refused connects fail';
    is $freed, $n, 'a failed connect leaves no Bus behind';
    $freed = 0;
    { my $b = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 1); ok $b->nats->is_connected, 'a connected Bus' }
    is $freed, 1, 'a dropped connected Bus is freed';
}

{
    require App::teai::Hook;
    my $s = new_session();
    my %memo;
    my $probe = sub { $bus->await(sub ($done) { App::teai::Hook::probe($bus, $s, $done, \%memo) }) };
    my $first = send_to($s, 'X1');
    is $probe->()->{latest}, $first, 'memo: the newest seq';
    my $reply = $bus->await(sub ($done) {
        $bus->nats->request('$JS.API.STREAM.MSG.DELETE.TEAI', qq({"seq":$first}),
            sub ($r, $e = undef, @) { $done->($r, $e) }, 5000);
    });
    like $reply, qr/"success"\s*:\s*true/, 'memo: the message removed without delivery';
    is $probe->()->{pending}, 0, 'memo: nothing pending';
    my $second = send_to($s, 'X2');
    is $probe->()->{latest}, $second, 'memo: an arrival after a removal emptied the inbox';
}

my $spy = IO::Socket::INET->new(Listen => 5, LocalAddr => '127.0.0.1', LocalPort => 0, Proto => 'tcp')
    or die "listen: $!";
my $spy_url = 'nats://127.0.0.1:' . $spy->sockport;

sub no_session ($label, $url) {
    for my $s (undef, '', '../x') {
        my $name = defined $s ? "TEAI_SESSION='$s'" : 'no TEAI_SESSION';
        my $rt = File::Temp::tempdir(DIR => $srv->dir);
        my %e = (%$base, TEAI_URL => $url, XDG_RUNTIME_DIR => $rt,
            CLAUDE_CODE_ENTRYPOINT => 'cli', CLAUDE_PID => $$);
        $e{TEAI_SESSION} = $s if defined $s;
        for my $ev (qw(UserPromptSubmit Stop SessionStart)) {
            my $t0 = time;
            quiet("$label, $name, $ev", hook(\%e, event($ev)));
            cmp_ok time - $t0, '<', 10, "$label, $name, $ev: at once";
        }
        my $t0 = time;
        quiet("$label, $name, reset", hook(\%e, source_json('startup'), 'reset'));
        cmp_ok time - $t0, '<', 10, "$label, $name, reset: at once";
        opendir my $dh, $rt or die $!;
        is_deeply [grep { !/\A\.\.?\z/ } readdir $dh], [], "$label, $name: no file in the runtime dir";
    }
}

no_session('broker up', $spy_url);
ok !IO::Select->new($spy)->can_read(0), 'no session: no broker connection';

sub bin_run ($inc, $env, @args) {
    pipe my ($out_r, $out_w) or die "pipe: $!";
    pipe my ($err_r, $err_w) or die "pipe: $!";
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        close $_ for $out_r, $err_r;
        open STDIN, '<', '/dev/null' or POSIX::_exit(127);
        open STDOUT, '>&', $out_w or POSIX::_exit(127);
        open STDERR, '>&', $err_w or POSIX::_exit(127);
        %ENV = (%$env, PATH => $ENV{PATH} // '/usr/bin:/bin',
            (defined $ENV{PERL5LIB} ? (PERL5LIB => $ENV{PERL5LIB}) : ()));
        { no warnings 'exec'; exec $^X, "-I$inc", '-Ilib', 'bin/teai', @args }
        POSIX::_exit(127);
    }
    close $_ for $out_w, $err_w;
    local $/;
    my $out = <$out_r> // '';
    my $err = <$err_r> // '';
    waitpid $pid, 0;
    return ($? & 127 ? 128 + ($? & 127) : $? >> 8, $out, $err);
}

{
    my $dir = File::Temp::tempdir(DIR => $srv->dir);
    my %pm = (broken => "die qq(broken install\\n);\n",
        old => "package App::teai;\nsub run { print STDERR qq(teai: unknown command '\$_[0]'\\n); 2 }\n1;\n");
    for my $k (keys %pm) {
        mkdir $_ or die "$_: $!" for "$dir/$k", "$dir/$k/App";
        open my $fh, '>', "$dir/$k/App/teai.pm" or die $!;
        print $fh $pm{$k};
        close $fh or die $!;
    }
    my $e = $srv->env(TEAI_SESSION => new_session());
    quiet('hook, App::teai fails to load', bin_run("$dir/broken", $e, 'hook'));
    quiet('hook, App::teai without a hook command', bin_run("$dir/old", $e, 'hook'));
    my ($rc, $out, $err) = bin_run("$dir/broken", $e, 'pending');
    isnt $rc, 0, 'another command, App::teai fails to load: fails';
    like $err, qr/broken install/, 'another command, App::teai fails to load: says why';
}

my $S = new_session();
sub claude_env ($s, %x) { $srv->env(TEAI_SESSION => $s, CLAUDE_CODE_ENTRYPOINT => 'sdk-cli', CLAUDE_PID => $$, %x) }
my $re = claude_env($S);
my $HOOK_BOUND = 1.5;
my $UPS = event('UserPromptSubmit');
my @sent;

{
    quiet('no mail', hook($re, $UPS));
    ok !-e wake_file($S), 'no mail: no cursor written';

    push @sent, send_to($S, 'M1');
    ($rc, $out, $err) = hook($re, $UPS);
    is $rc, 0, 'one new message: exit 0';
    is $out, $ONE, 'one new message: the notice';
    is $err, '', 'one new message: no stderr';
    is_deeply cursor_of($S), [$sent[-1], 0], 'cursor at that seq, epoch unchanged';
    is((stat wake_file($S))[2] & 07777, 0600, 'cursor mode 0600');
    quiet('nothing newer', hook($re, $UPS));

    push @sent, send_to($S, 'M2');
    my $reader = App::teai::Config::reader_lock($S, 1) or die 'reader lock';
    ($rc, $out, $err) = hook($re, $UPS);
    undef $reader;
    is $rc, 0, 'second message: exit 0';
    is $out, many(2), 'second message: the count of all pending, while the reader lock is held';
    is $err, '', 'second message: no stderr';
    is_deeply cursor_of($S), [$sent[-1], 0], 'cursor moved';
}

{
    push @sent, send_to($S, 'M3');
    ($rc, $out, $err) = hook($re, $UPS, 'extra', 'args');
    is $rc, 0, 'arguments ignored: exit 0';
    is $out, many(3), 'arguments ignored: the notice';
    is $err, '', 'arguments ignored: no stderr';
    quiet('arguments ignored, nothing newer', hook($re, $UPS, '--bogus'));
}

{
    push @sent, send_to($S, 'M4');
    my $before = raw($S);
    for my $x ([{}, 'no CLAUDE_PID'], [{ CLAUDE_PID => $$, CLAUDE_CODE_ENTRYPOINT => 'sdk-cli' }, 'sdk-cli'],
        [{ CLAUDE_PID => $$ }, 'no entrypoint']) {
        for my $ev (qw(Stop SessionStart)) {
            my $t0 = time;
            quiet("$ev, $x->[1]", hook($srv->env(TEAI_SESSION => $S, %{ $x->[0] }), event($ev)));
            cmp_ok time - $t0, '<', 10, "$ev, $x->[1]: at once";
            is raw($S), $before, "$ev, $x->[1]: cursor unchanged";
        }
    }
    ($rc, $out) = hook($re, $UPS);
    is $out, many(4), 'the prompt then announces the mail Stop and SessionStart left';
}

{
    my $i = call('consumer_info', $S);
    is $i->{delivered}{consumer_seq}, 0, 'never consumes: nothing delivered';
    is $i->{num_ack_pending}, 0, 'never consumes: nothing awaiting ack';
    is $i->{num_pending}, scalar @sent, 'never consumes: all pending';
    ($rc, $out, $err) = teai($re, 'inbox', '--no-wait-lock');
    is $rc, 0, 'inbox reads after the hooks' or diag $err;
    is scalar(() = $out =~ /^--- #\d+ /mg), scalar @sent, 'inbox gets every message';
}

{
    my $seq = send_to($S, 'F1');
    unlink wake_file($S);
    for my $case (['absent', undef], ['empty', ''], ['garbage', 'garbage']) {
        put_cursor($S, $case->[1]) if defined $case->[1];
        ($rc, $out, $err) = hook($re, $UPS);
        is $rc, 0, "cursor $case->[0]: exit 0";
        is $out, $ONE, "cursor $case->[0]: announces";
        is $err, '', "cursor $case->[0]: no stderr";
        is_deeply cursor_of($S), [$seq, 0], "cursor $case->[0]: then parses";
    }
    put_cursor($S, "999999 0\n");
    quiet('cursor ahead of the mail', hook($re, $UPS));
    unlink wake_file($S);
    mkdir wake_file($S) or die $!;
    quiet('cursor a directory', hook($re, $UPS));
    is_deeply [temp_files()], [], 'cursor a directory: no temp file left';
    rmdir wake_file($S) or die $!;

    my $bg = teai_bg({ %$re, STDIN => $UPS }, 'hook');
    ok $bg->expect(qr/\A\Q$ONE\E\z/, 10), 'a background hook gets its stdin at spawn';
    is(($bg->wait(10))[0], 0, 'background hook: exit 0');
    unlink wake_file($S);
}

{
    my $json = '{"hook_event_name":"UserPromptSubmit"}';
    my $cap = 4 * 1048576;
    for my $case (['empty', ''], ['not json', 'not json'], ['not an object', '[1]'],
        ['5 MB', 'x' x 5_000_000], ['unknown event', '{"hook_event_name":"Bogus"}'],
        ['over 4 MiB', $json . ' ' x ($cap + 1 - length $json)]) {
        quiet("stdin $case->[0]", hook($re, $case->[1]));
        ok !-e wake_file($S), "stdin $case->[0]: no cursor written";
    }
    ($rc, $out) = hook($re, $json . ' ' x ($cap - length $json));
    is $out, $ONE, 'stdin of exactly 4 MiB is read';
}

{
    require App::teai::Hook;
    my $u = 'unit-cursor';
    my $file = $srv->dir . '/unit.out';
    open my $fh, '>', $file or die $!;
    my $said = sub { open my $r, '<', $file or return ''; local $/; scalar(<$r>) // '' };
    my $r = sub ($latest, %x) { { pending => 1, latest => $latest, delivered => 0, floor => 0, %x } };
    my $announce = sub (@a) { App::teai::Hook::announce($u, @a) };
    is_deeply [App::teai::Hook::cursor($u)], [0, 0], 'cursor: (0, 0) when absent';
    is $announce->($r->(5), $fh), 1, 'announce';
    is $said->(), $ONE, 'announce: the notice written';
    is_deeply [App::teai::Hook::cursor($u)], [5, 0], 'announce: seq, epoch 0';
    is $announce->($r->(3), $fh), 0, 'announce lower: 0';
    is $announce->($r->(5), $fh), 0, 'announce equal: 0';
    is $said->(), $ONE, 'announce lower or equal: nothing written';
    is_deeply [App::teai::Hook::cursor($u)], [5, 0], 'announce never lowers the seq';
    is $announce->($r->(7, pending => 2), $fh, 1795000000.25), 1, 'announce with an epoch';
    is_deeply [App::teai::Hook::cursor($u)], [7, 1795000000.25], 'epoch written';
    is $said->(), $ONE . many(2), 'announce with an epoch: the count of all pending';
    is $announce->($r->(8), $fh), 1, 'announce without an epoch';
    is_deeply [App::teai::Hook::cursor($u)], [8, 1795000000.25], 'epoch kept';
    is $announce->($r->(9, pending => 0), $fh), 0, 'nothing pending: 0';
    is $announce->($r->(9, delivered => 9), $fh), 0, 'the newest already delivered: 0';
    is $announce->($r->(9, delivered => 9, floor => 8), $fh), 1,
        'the newest delivered, every unacked message above the cursor: 1';
    close $fh;
    open my $ro, '<', $file or die $!;
    my $before = raw($u);
    {
        local $SIG{__WARN__} = sub ($w) { warn $w unless $w =~ /opened only for input/ };
        is $announce->($r->(10), $ro), -1, 'a failed write: -1';
    }
    is raw($u), $before, 'a failed write: cursor unchanged';
    is_deeply [temp_files()], [], 'a failed write: no temp file left';
    is App::teai::Hook::notice(1), 'teai: 1 new message - call teai_inbox or run teai inbox', 'notice for one';
    is App::teai::Hook::notice(7), 'teai: 7 new messages - call teai_inbox or run teai inbox', 'notice for seven';
}

{
    my $before = raw($S);
    send_to($S, 'K1');
    my $lock = hold_wake_lock($S);
    my $t0 = time;
    quiet('cursor lock held', hook({ %$re, TEAI_TEST_HOOK_BOUND => $HOOK_BOUND }, $UPS));
    my $took = time - $t0;
    cmp_ok $took, '>', $HOOK_BOUND - 0.6, 'cursor lock held: waits for it within the budget';
    cmp_ok $took, '<', $HOOK_BOUND + 3, 'cursor lock held: gives up soon after the budget';
    is raw($S), $before, 'cursor lock held: cursor unchanged';
    my $bg = teai_bg({ %$re, STDIN => $UPS }, 'hook');
    sleep 1.5;
    undef $lock;
    ($rc, $out, $err) = $bg->wait(30);
    is $rc, 0, 'cursor lock released within the budget: exit 0';
    is $out, many(2), 'cursor lock released within the budget: announces';
    is $err, '', 'cursor lock released within the budget: no stderr';
}

{
    my $big = new_session();
    my $be = claude_env($big);
    ($rc, $out, $err) = teai({ %$se, STDIN => 'x' x 1_000_000 }, 'send', "session:$big", '-');
    is $rc, 0, 'a 1 MB message' or diag $err;
    my $t0 = time;
    my @got = map { [hook($be, $UPS)] } 1 .. 3;
    my $took = time - $t0;
    is_deeply [map { $_->[0] } @got], [0, 0, 0], 'newest message 1 MB: exit 0';
    is_deeply [map { $_->[1] } @got], [$ONE, '', ''], 'newest message 1 MB: announced once';
    is_deeply [map { $_->[2] } @got], ['', '', ''], 'newest message 1 MB: no stderr';
    cmp_ok $took, '<', 3, 'newest message 1 MB: three prompts within 3 s';
}

{
    my $t0 = time;
    quiet('broker that never answers', hook({ %$re, TEAI_URL => $spy_url }, $UPS));
    cmp_ok time - $t0, '<', 10, 'broker that never answers: within 10 s';
}

{
    my $i = call('consumer_info', $S);
    is $i->{delivered}{consumer_seq}, scalar @sent, 'hooks after the read deliver nothing';
    is $i->{num_ack_pending}, 0, 'hooks after the read leave nothing awaiting ack';
}

my @owners;
sub ppid_of ($pid) {
    open my $fh, '<', "/proc/$pid/stat" or return 0;
    my $t = do { local $/; <$fh> } // '';
    return (split ' ', substr $t, rindex($t, ')') + 1)[1] // 0;
}
sub owner () {
    my $pid = fork // die "fork: $!";
    if (!$pid) { { no warnings 'exec'; exec 'sleep', '600' } POSIX::_exit(127) }
    push @owners, $pid;
    return $pid;
}
sub reap ($pid) { waitpid $pid, 0; @owners = grep { $_ != $pid } @owners }
END { local $?; for (@owners) { kill 'KILL', $_ if ppid_of($_) == $$; waitpid $_, 0 } }
sub dead_pid () {
    my $pid = fork // die "fork: $!";
    POSIX::_exit(0) unless $pid;
    waitpid $pid, 0;
    return $pid;
}

my $OWNER_PL = <<'PL';
use POSIX ();
my ($mode, $rc, $grok) = splice @ARGV, 0, 3;
my $pid = fork // POSIX::_exit(127);
if (!$pid) {
    exec 'sh', '-c', '"$@"; echo $? > "$0"', $rc, @ARGV if $mode eq 'sh';
    exec { $grok } 'grok', '-e', 'my $rc = shift; system { $ARGV[0] } @ARGV; open my $fh, ">", $rc or exit 1; '
        . 'printf $fh "%d\n", $? & 127 ? 128 + ($? & 127) : $? >> 8', $rc, @ARGV if $mode eq 'cli';
    $ENV{CLAUDE_PID} = $$ if ($ENV{CLAUDE_PID} // '') eq 'self';
    exec @ARGV;
    POSIX::_exit(127);
}
open STDIN, '<', '/dev/null';
open STDOUT, '>', '/dev/null';
open STDERR, '>', '/dev/null';
waitpid $pid, 0;
if ($mode eq 'direct' && open my $fh, '>', $rc) { printf $fh "%d\n", $? & 127 ? 128 + ($? & 127) : $? >> 8; close $fh }
sleep 600;
PL

my $OWNER = owner();
my $GROK = $srv->dir . '/bin/grok';
mkdir $srv->dir . '/bin' or die $!;
symlink $^X, $GROK or die "symlink: $!";
my ($SETTLE, $POLL, $DEFAULT_SETTLE) = (0.5, 0.2, 2);
my %DEFAULT_SETTLE = (TEAI_TEST_WAKE_SETTLE => '');
my (@unread, @waiters);
my $runs = 0;
sub stop_json ($ev = 'Stop', $extra = '') { qq({"session_id":"x","hook_event_name":"$ev"$extra}) }
sub source_json ($src) { stop_json('SessionStart', qq(,"source":"$src")) }
sub waiter ($s, %x) {
    my $json = delete $x{json} // stop_json();
    my $mode = delete $x{mode} // 'sh';
    my @args = @{ delete $x{args} // [] };
    my $hup = delete $x{hup};
    my $rcf = $srv->dir . '/hook.rc.' . ++$runs;
    pipe my ($in_r, $in_w) or die "pipe: $!";
    pipe my ($out_r, $out_w) or die "pipe: $!";
    pipe my ($err_r, $err_w) or die "pipe: $!";
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        close $_ for $in_w, $out_r, $err_r;
        open STDIN, '<&', $in_r or POSIX::_exit(127);
        open STDOUT, '>&', $out_w or POSIX::_exit(127);
        open STDERR, '>&', $err_w or POSIX::_exit(127);
        $SIG{HUP} = $hup if $hup;
        %ENV = (%$base, TEAI_SESSION => $s, CLAUDE_CODE_ENTRYPOINT => 'cli', CLAUDE_PID => $$,
            TEAI_TEST_WAKE_INTERVAL => 1, TEAI_TEST_WAKE_SETTLE => $SETTLE, TEAI_TEST_WAKE_POLL => $POLL, %x,
            PATH => $ENV{PATH} // '/usr/bin:/bin',
            (defined $ENV{PERL5LIB} ? (PERL5LIB => $ENV{PERL5LIB}) : ()));
        { no warnings 'exec'; exec $^X, '-e', $OWNER_PL, $mode, $rcf, $GROK, $^X, '-Ilib', 'bin/teai', 'hook', @args }
        POSIX::_exit(127);
    }
    close $_ for $in_r, $out_w, $err_w;
    push @owners, $pid;
    { local $SIG{PIPE} = 'IGNORE'; syswrite $in_w, $json }
    close $in_w;
    my $p = { owner => $pid, mode => $mode, rc => $rcf, out => $out_r, err => $err_r,
        got => { out => '', err => '' }, t0 => time };
    push @waiters, $p;
    return $p;
}
sub kids ($pid) {
    open my $fh, '<', "/proc/$pid/task/$pid/children" or return ();
    return split ' ', scalar(<$fh>) // '';
}
sub exited ($p) {
    return $p->{status} if defined $p->{status};
    open my $fh, '<', $p->{rc} or return undef;
    return (<$fh> // '') =~ /\A(\d+)\n\z/ ? ($p->{status} = $1) : undef;
}
sub running ($p) { !defined exited($p) }
sub hook_pid ($p) {
    my $t = time + 5;
    until ($p->{pid}) {
        my ($c) = kids($p->{owner});
        ($c) = kids($c) if $c && $p->{mode} ne 'direct';
        $p->{pid} = $c;
        return undef if !$c && (defined exited($p) || time > $t);
        sleep 0.01 unless $c;
    }
    return $p->{pid};
}
sub sig_hook ($p, $sig) { my $h = hook_pid($p) or return 0; return kill $sig, $h }
sub finish ($p, $secs = 30) {
    my $deadline = time + $secs;
    my $sel = IO::Select->new(grep { defined } $p->{out}, $p->{err});
    while ($sel->count && time < $deadline) {
        for my $fh ($sel->can_read(0.1)) {
            my $n = sysread $fh, my $buf, 65536;
            if ($n) { $p->{got}{ $fh == $p->{out} ? 'out' : 'err' } .= $buf }
            else { $sel->remove($fh); close $fh }
        }
    }
    $p->{t1} = time;
    sleep 0.01 until defined exited($p) || time > $deadline;
    $p->{killed} = sig_hook($p, 'KILL') unless defined exited($p);
    return (exited($p), @{ $p->{got} }{qw(out err)});
}
sub waiter_line ($s) { open my $fh, '<', "$run/$s.waiter" or return ''; local $/; scalar(<$fh>) // '' }
sub armed ($s, $p) {
    my $h = hook_pid($p) or return 0;
    my $t = time + 10;
    until (waiter_line($s) =~ /\A$h \d+\n\z/) {
        return 0 if time > $t || !running($p);
        sleep 0.02;
    }
    return 1;
}
sub opened ($pid, $re) {
    my $fd = "/proc/$pid/fd";
    opendir my $dh, $fd or return 0;
    return scalar grep { (readlink("$fd/$_") // '') =~ $re } readdir $dh;
}
sub cmdline ($pid) { open my $fh, "<", "/proc/$pid/cmdline" or return ""; local $/; scalar(<$fh>) // "" }
sub connected ($p) {
    my $h = hook_pid($p) or return 0;
    my $t = time + 10;
    while (time < $t && running($p)) {
        return 1 if opened($h, qr/\Asocket:/);
        sleep 0.02;
    }
    return 0;
}
sub sleep_until ($t) { my $d = $t - time; sleep $d if $d > 0 }
sub ups ($s, %x) { hook(claude_env($s, %x), $UPS) }

my @DOWN = (new_session(), new_session());

{
    my $s = new_session();
    push @unread, $s;
    my $seq = send_to($s, 'W1');
    my $w = waiter($s, json => stop_json('SessionStart'), %DEFAULT_SETTLE);
    ($rc, $out, $err) = finish($w);
    my $took = $w->{t1} - $w->{t0};
    is $rc, 2, 'waiter, mail at start: exit 2';
    is $err, $ONE, 'waiter, mail at start: the notice on stderr';
    is $out, '', 'waiter, mail at start: no stdout';
    cmp_ok $took, '>=', $DEFAULT_SETTLE, 'waiter, mail at start: not before the settle';
    cmp_ok $took, '<=', $DEFAULT_SETTLE + 3, 'waiter, mail at start: within settle + 3 s';
    my $c = cursor_of($s) // [];
    is $c->[0], $seq, 'waiter, mail at start: cursor at the latest seq';
    cmp_ok abs(($c->[1] // 0) - $w->{t1}), '<', 1, 'waiter, mail at start: epoch the time of the wake';

    my $n = new_session();
    push @unread, $n;
    my $w1 = waiter($n);
    my $w2 = waiter($s);
    ok armed($n, $w1) && armed($s, $w2), 'waiters armed';
    sleep $SETTLE + $POLL + 1.5;
    ok running($w1), 'no mail: still waiting after settle + poll + 1.5 s';
    ok running($w2), 'announced but unread: still waiting after settle + poll + 1.5 s';
    my $t = time;
    send_to($n, 'W2');
    ($rc, $out, $err) = finish($w1);
    is $rc, 2, 'no mail, then a message: exit 2';
    is $err, $ONE, 'no mail, then a message: the notice';
    is $out, '', 'no mail, then a message: no stdout';
    cmp_ok $w1->{t1} - $t, '<=', $SETTLE + 3, 'no mail, then a message: within settle + 3 s';
    send_to($s, 'W3');
    ($rc, $out, $err) = finish($w2);
    is $rc, 2, 'announced but unread, then a newer message: exit 2';
    is $err, many(2), 'announced but unread, then a newer message: the count of all pending';
}

{
    my $s = new_session();
    push @unread, $s;
    my $w = waiter($s, %DEFAULT_SETTLE);
    ok armed($s, $w) && connected($w), 'burst: waiter connected';
    my @bg;
    for my $i (1 .. 3) {
        push @bg, teai_bg($se, 'send', "session:$s", "B$i");
        sleep 0.5 if $i < 3;
    }
    is_deeply [map { ($_->wait(20))[0] } @bg], [0, 0, 0], 'burst: three messages 0.5 s apart';
    ($rc, $out, $err) = finish($w);
    is $rc, 2, 'burst: exit 2';
    is $err, many(3), 'burst: one notice for all three';
}

{
    my $s = new_session();
    push @unread, $s;
    send_to($s, 'I1');
    my $w = waiter($s, TEAI_TEST_WAKE_INTERVAL => 2);
    is((finish($w))[0], 2, 'interval: first wake');
    my $e = (cursor_of($s) // [0, 0])->[1];
    send_to($s, 'I2');
    $w = waiter($s, TEAI_TEST_WAKE_INTERVAL => 2);
    ($rc, $out, $err) = finish($w);
    is $rc, 2, 'interval: second wake';
    is $err, many(2), 'interval: the notice';
    cmp_ok $w->{t1}, '>=', $e + 2, 'interval: not before the last wake + interval';
    cmp_ok $w->{t1}, '<=', $e + 2 + $SETTLE + 2, 'interval: within interval + settle + 2 s';
}

{
    my $s = new_session();
    my $w = waiter($s, TEAI_TEST_WAKE_SETTLE => 4);
    ok armed($s, $w) && connected($w), 'settle re-check: waiter connected';
    send_to($s, 'R1');
    my $t = time;
    sleep 1.5;
    ($rc, $out, $err) = teai($srv->env(TEAI_SESSION => $s), 'inbox', '--no-wait-lock');
    is $rc, 0, 'settle re-check: inbox reads during the settle' or diag $err;
    like $out, qr/R1/, 'settle re-check: inbox got the message';
    sleep_until($t + 4 + 3);
    ok running($w), 'settle re-check: mail read during the settle causes no wake';
    sig_hook($w, 'TERM');
    quiet('settle re-check, then TERM', finish($w, 10));
}

{
    my $s = new_session();
    my $w = waiter($s, TEAI_TEST_WAKE_SETTLE => 4);
    ok armed($s, $w) && connected($w), 'prompt during the settle: waiter connected';
    send_to($s, 'P1');
    sleep 1.5;
    my ($urc, $uout, $uerr) = ups($s);
    my ($wrc, $wout, $werr) = finish($w, 10);
    is $urc, 0, 'prompt during the settle: prompt exit 0';
    is $uerr, '', 'prompt during the settle: prompt no stderr';
    is $wout, '', 'prompt during the settle: waiter no stdout';
    is $wrc, 0, 'prompt during the settle: waiter exit 0';
    is $werr, '', 'prompt during the settle: waiter no stderr';
    is $uout, $ONE, 'prompt during the settle: the prompt announces';
}

{
    my ($s, $o) = (new_session(), new_session('codex'));
    my $w = waiter($s);
    ok armed($s, $w), 'single waiter: first armed';
    my $line = waiter_line($s);
    my $w2 = waiter($s);
    my ($rc2, $out2, $err2) = finish($w2, 10);
    is $rc2, 0, 'single waiter: a second one exits 0';
    is $out2, '', 'single waiter: a second one, no stdout';
    is $err2, "teai: session $s already has a waiter (pid " . hook_pid($w) . ")\n",
        'single waiter: a second one names the first waiter pid';
    cmp_ok $w2->{t1} - $w2->{t0}, '<', 1, 'single waiter: the second exits within 1 s';
    ok running($w), 'single waiter: the first keeps running';
    is waiter_line($s), $line, 'single waiter: the lock file still names the first';
    my $wo = waiter($o);
    ok armed($o, $wo), 'single waiter: another session has its own';
    ok running($w), 'single waiter: the first still running';
    sig_hook($_, 'TERM') for $w, $wo;
    quiet('single waiter: first, TERM', finish($w, 10));
    quiet('single waiter: other session, TERM', finish($wo, 10));
}

{
    my $s = new_session();
    push @unread, $s;
    send_to($s, 'G1');
    is((ups($s))[1], $ONE, 'stopped waiters: the mail announced at the prompt');
    my $before = raw($s);
    for my $sig (qw(TERM INT HUP)) {
        my $w = waiter($s, PERL5OPT => '-I' . Cwd::abs_path('t/lib') . ' -MStopProbe');
        ok armed($s, $w) && connected($w), "$sig: armed";
        my $h = hook_pid($w);
        sig_hook($w, $sig);
        my $t = time;
        quiet("waiter, $sig", finish($w, 10));
        cmp_ok $w->{t1} - $t, '<', 2, "waiter, $sig: within 2 s";
        is raw($s), $before, "waiter, $sig: cursor unchanged";
        open my $r, '<', "$base->{XDG_RUNTIME_DIR}/exit.$h";
        is $r ? scalar(<$r>) : '', "between ops\n", "waiter, $sig: handled between two Perl ops, not inside the signal";
    }
    my $w = waiter($s, TEAI_TEST_WAKE_POLL => 5);
    ok armed($s, $w) && connected($w), 'TERM, nothing else to run: armed';
    sleep 0.2;
    sig_hook($w, 'TERM');
    my $t = time;
    quiet('TERM, nothing else to run', finish($w, 10));
    cmp_ok $w->{t1} - $t, '<', 0.5, 'TERM, nothing else to run: well before the next 5 s tick';
    $w = waiter($s, hup => 'IGNORE');
    ok armed($s, $w) && connected($w), 'HUP ignored at the start: armed';
    ok hup_ignored(hook_pid($w)), 'HUP ignored at the start: still ignored';
    sig_hook($w, 'HUP');
    sleep 0.5;
    ok running($w), 'HUP ignored at the start: HUP leaves it waiting';
    sig_hook($w, 'TERM');
    quiet('HUP ignored at the start, then TERM', finish($w, 10));
}

{
    my $s = new_session();
    my $w = waiter($s);
    ok armed($s, $w), 'owner killed: armed';
    kill 'KILL', $w->{owner};
    my $t = time;
    quiet('owner killed', finish($w, 10));
    cmp_ok $w->{t1} - $t, '<', 2, 'owner killed: exit within 2 s';
    reap($w->{owner});

    my $d = new_session();
    for my $x ([dead_pid(), 'dead'], ['self', 'self', mode => 'direct'], ['0', '0'], ['', 'empty'],
        [$OWNER, 'live, not an ancestor'], [$$, 'a great-grandparent'],
        [undef, 'the grandparent through a program that is not a shell', mode => 'cli']) {
        my ($pid, $label, %o) = @$x;
        my $w = waiter($d, (defined $pid ? (CLAUDE_PID => $pid) : ()), %o);
        quiet("CLAUDE_PID $label", finish($w, 10));
        cmp_ok $w->{t1} - $w->{t0}, '<', 2, "CLAUDE_PID $label: at once";
    }
    ok !-e "$run/$d.waiter", 'no owner among the ancestors: no waiter lock file';
    is waitpid($OWNER, POSIX::WNOHANG()), 0, 'a live CLAUDE_PID that is not an ancestor is left alone';

    $w = waiter($d, mode => 'direct');
    ok armed($d, $w), 'CLAUDE_PID the parent, no shell between: armed';
    sig_hook($w, 'TERM');
    quiet('CLAUDE_PID the parent, then TERM', finish($w, 10));

    my $hole = IO::Socket::INET->new(Listen => 5, LocalAddr => '127.0.0.1', LocalPort => 0, Proto => 'tcp')
        or die "listen: $!";
    my $hurl = 'nats://127.0.0.1:' . $hole->sockport;
    $w = waiter($s, TEAI_URL => $hurl);
    ok armed($s, $w) && connected($w), 'broker that never answers: the waiter is connecting';
    kill 'KILL', $w->{owner};
    $t = time;
    quiet('owner killed while connecting', finish($w, 10));
    cmp_ok $w->{t1} - $t, '<', 2, 'owner killed while connecting: exit within 2 s';
    reap($w->{owner});
    $w = waiter($s, TEAI_URL => $hurl);
    ok armed($s, $w) && connected($w), 'broker that never answers: connecting again';
    sig_hook($w, 'TERM');
    $t = time;
    quiet('TERM while connecting', finish($w, 10));
    cmp_ok $w->{t1} - $t, '<', 2, 'TERM while connecting: exit within 2 s';
}

{
    require App::teai::Hook;
    my $dir = File::Temp::tempdir(DIR => $srv->dir);
    mkdir "$dir/4242" or die $!;
    open my $fh, '>', "$dir/4242/stat" or die $!;
    print $fh "4242 ((a b) c)) S 1 4242 4242 0 -1 4194560 100 0 0 0 1 2 0 0 20 0 1 0 987654 12345678 300\n";
    close $fh;
    is App::teai::Hook::starttime(4242, $dir), 987654, 'starttime: comm with spaces and parentheses';
    is App::teai::Hook::starttime(dead_pid()), undef, 'starttime: undef for a dead pid';
    like App::teai::Hook::starttime($$), qr/\A\d+\z/, 'starttime: of this process';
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
    my $s = new_session();
    my $w = waiter($s);
    ok armed($s, $w), 'presence: armed';
    ok until_true(sub { (live_of($s) // '') eq 'waiter' }, 6), 'presence: an armed waiter is listed live=waiter';
    is_deeply [peer_pids($s)], [hook_pid($w)], 'presence: under the waiter pid';
    kill 'KILL', $w->{owner};
    quiet('presence, owner gone', finish($w, 10));
    reap($w->{owner});
    is live_of($s), undef, 'presence, owner gone: the entry is gone';
}

{
    my $s = new_session();
    my $w = waiter($s);
    ok armed($s, $w) && connected($w), 'removed while armed: armed';
    sleep 1;
    call('mark_removed', $s, $from);
    call('remove_session', $s);
    my $t = time;
    quiet('removed while armed', finish($w, 10));
    cmp_ok $w->{t1} - $t, '<', 6, 'removed while armed: the waiter ends within 6 s';
    is raw($s), undef, 'removed while armed: cursor unchanged';
    ok !call('consumer_info', $s), 'removed while armed: the inbox is not created again';
    send_to($s, 'RM1');
    quiet('removed: a prompt with mail in the stream', ups($s));
    is raw($s), undef, 'removed: the prompt leaves the cursor';
}

{
    my $admin = '{user: admin, password: a}';
    my $asrv = TempNats->start(conf => "authorization { users = [ $admin, {user: w, password: w} ] }");
    my $ae = $asrv->env(TEAI_USER => 'admin', TEAI_PASSWORD => 'a');
    ($rc, $out, $err) = teai($ae, 'init');
    is $rc, 0, 'refused reconnect: init' or diag $err;
    my $s = (teai($ae, 'session', 'new', '--agent', 'claude'))[1] =~ s/\n\z//r;
    my $ab = do {
        local @ENV{qw(TEAI_URL TEAI_USER TEAI_PASSWORD)} = ($asrv->url, 'admin', 'a');
        App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
    };
    my $w = waiter($s, TEAI_URL => $asrv->url, TEAI_USER => 'w', TEAI_PASSWORD => 'w');
    ok armed($s, $w), 'refused reconnect: armed';
    ok until_true(sub {
        my $l = $ab->await(sub ($done) { App::teai::Presence::list($ab, $done) });
        $l->{$s} && "@{ $l->{$s}{live} }" eq 'waiter';
    }, 8), 'refused reconnect: the waiter is connected';
    my $t = time;
    $asrv->reload(conf => "authorization { users = [ $admin ] }");
    quiet('refused reconnect', finish($w, 15));
    cmp_ok $w->{t1} - $t, '<', 5, 'refused reconnect: the waiter ends at once';
    is raw($s), undef, 'refused reconnect: cursor unchanged';
}

{
    my $fake = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 8, ReuseAddr => 1)
        or die "listen: $!";
    my $sel = IO::Select->new($fake);
    my $answer = sub ($text) {
        my $c = $sel->can_read(10) ? $fake->accept : return 0;
        syswrite $c, "-ERR '$text'\r\n";
        close $c;
        return 1;
    };
    my $s = new_session();
    my $w = waiter($s, TEAI_URL => 'nats://127.0.0.1:' . $fake->sockport);
    ok armed($s, $w), 'refused first connect: armed';
    ok $answer->('maximum connections exceeded'), 'a failed first connect: the waiter connected';
    my $t = time;
    ok $answer->('Authentication Timeout'), 'a failed first connect is retried';
    cmp_ok time - $t, '<', 3, 'a failed first connect: retried after a second';
    $t = time;
    ok $answer->('Authorization Violation'), 'an authentication timeout is retried';
    cmp_ok time - $t, '<', 3, 'an authentication timeout: retried after a second';
    $t = time;
    quiet('refused first connect', finish($w, 10));
    cmp_ok $w->{t1} - $t, '<', 3, 'refused first connect: the waiter ends at once';
    ok !$sel->can_read(0), 'refused first connect: not retried';
    is raw($s), undef, 'refused first connect: cursor unchanged';
}

{
    my $s = new_session();
    POSIX::mkfifo("$run/$s.waiter", 0600) or die "mkfifo: $!";
    my $t = time;
    ($rc, $out, $err) = teai_bg({ %{ claude_env($s) }, STDIN => $UPS }, 'hook')->wait(10);
    my $took = time - $t;
    is $rc, 0, 'a waiter lock whose open blocks: the prompt exits 0';
    is $out, '', 'a waiter lock whose open blocks: no stdout';
    cmp_ok $took, '>=', 4.5, 'a waiter lock whose open blocks: held until the alarm';
    cmp_ok $took, '<=', 7, 'a waiter lock whose open blocks: the alarm ends it inside the open';
    unlink "$run/$s.waiter";
}

{
    my $s = new_session();
    push @unread, $s;
    my $w = waiter($s, json => stop_json('Stop', ',"stop_hook_active":true'));
    ok armed($s, $w) && connected($w), 'stop_hook_active: armed';
    sleep 0.6;
    ok running($w), 'stop_hook_active: waits';
    send_to($s, 'H1');
    ($rc, $out, $err) = finish($w);
    is $rc, 2, 'stop_hook_active: exit 2';
    is $err, $ONE, 'stop_hook_active: the notice';
}

{
    my $s = new_session();
    my $victim = owner();
    my $hold = hold_waiter_lock($s, '');
    my $u = teai_bg({ %{ claude_env($s) }, STDIN => $UPS }, 'hook');
    my $t = time + 10;
    my $late = sub { cmdline($u->{pid}) =~ m{bin/teai\0hook} && opened($u->{pid}, qr/\Q$s\E\.waiter\z/) };
    sleep 0.01 until $late->() || time > $t;
    ok $late->(), 'late waiter line: the prompt opened the lock file';
    sleep 0.1;
    sysseek $hold, 0, 0;
    syswrite $hold, "$victim " . App::teai::Hook::starttime($victim) . "\n";
    my $got;
    $t = time + 5;
    sleep 0.02 until ($got = waitpid $victim, POSIX::WNOHANG()) || time > $t;
    my $st = $?;
    @owners = grep { $_ != $victim } @owners if $got == $victim;
    is $got, $victim, 'late waiter line: the process it names is stopped';
    is $st & 127, 15, 'late waiter line: by TERM';
    undef $hold;
    quiet('late waiter line: the prompt', $u->wait(30));
}

{
    my $s = new_session();
    push @unread, $s;
    send_to($s, 'U1');
    my $hold = hold_waiter_lock($s, "$OWNER 1\n");
    my $t = time;
    ($rc, $out, $err) = ups($s);
    cmp_ok time - $t, '>=', 2, 'lock file naming a pid with another starttime: waits for the lock';
    is waitpid($OWNER, POSIX::WNOHANG()), 0, 'lock file naming a pid with another starttime: no signal sent';
    is $out, $ONE, 'lock file naming a pid with another starttime: then announces';
    undef $hold;

    send_to($s, 'U2');
    my $termed = 0;
    {
        local $SIG{TERM} = sub { $termed++ };
        my $own = hold_waiter_lock($s, "$$ " . App::teai::Hook::starttime($$) . "\n");
        ($rc, $out, $err) = ups($s, TEAI_TEST_STOP_WAIT => 0.5);
    }
    is $termed, 0, 'lock file naming CLAUDE_PID: no signal sent';
    is $out, many(2), 'lock file naming CLAUDE_PID: then announces';

    put_cursor($s, (cursor_of($s) // [0])->[0] . ' ' . time . "\n");
    send_to($s, 'U3');
    my $w = waiter($s, TEAI_TEST_WAKE_INTERVAL => 60);
    ok armed($s, $w) && connected($w), 'prompt stops the waiter: armed';
    sleep 1.5;
    ok running($w), 'prompt stops the waiter: held back by the interval';
    $t = time;
    ($rc, $out, $err) = ups($s);
    my ($wrc, $wout, $werr) = finish($w, 10);
    cmp_ok $w->{t1} - $t, '<', 2, 'prompt stops the waiter: gone within 2 s';
    is $wrc, 0, 'prompt stops the waiter: waiter exit 0';
    is $wout . $werr, '', 'prompt stops the waiter: waiter silent';
    is $rc, 0, 'prompt stops the waiter: prompt exit 0';
    is $out, many(3), 'prompt stops the waiter: prompt announces';
    is $err, '', 'prompt stops the waiter: prompt no stderr';
}

{
    my $s = new_session();
    my $w = waiter($s);
    ok armed($s, $w) && connected($w), 'reader while waiting: armed';
    my $ib = teai_bg($srv->env(TEAI_SESSION => $s), 'inbox', '--no-wait-lock', '--wait', 5);
    sleep 0.5;
    my $t = time;
    send_to($s, 'F5');
    ($rc, $out, $err) = $ib->wait(20);
    my $took = time - $t;
    is $rc, 0, 'reader while waiting: inbox exit 0' or diag $err;
    like $out, qr/F5/, 'reader while waiting: inbox reads the message';
    cmp_ok $took, '<', 2, 'reader while waiting: within 2 s';
    sleep_until($t + $SETTLE + 1.5);
    ok running($w), 'reader while waiting: mail read causes no wake';
    sig_hook($w, 'TERM');
    quiet('reader while waiting, then TERM', finish($w, 10));
}

{
    my $s = new_session();
    push @unread, $s;
    mkdir wake_file($s) or die $!;
    send_to($s, 'C1');
    my $w = waiter($s);
    ok armed($s, $w), 'cursor a directory: armed';
    sleep $SETTLE + $POLL + 1.5;
    ok running($w), 'cursor a directory: no wake';
    rmdir wake_file($s) or die $!;
    ($rc, $out, $err) = finish($w);
    is $rc, 2, 'cursor a directory, then writable: exit 2';
    is $err, $ONE, 'cursor a directory, then writable: the notice';
    is $out, '', 'cursor a directory, then writable: no stdout';
    is_deeply [temp_files()], [], 'cursor a directory: no temp file left';
}

{
    my $s = new_session();
    push @unread, $s;
    send_to($s, 'G1');
    is((ups($s))[1], $ONE, 'message get: mail announced');
    my $gets = 0;
    my $sid = $bus->nats->subscribe('$JS.API.STREAM.MSG.GET.TEAI', sub (@) { $gets++ });
    call('flush');
    call('latest_seq', $s);
    is $gets, 1, 'message get: a lookup of its own is counted';
    $gets = 0;
    my $w = waiter($s);
    ok armed($s, $w) && connected($w), 'message get: waiter connected';
    my $tk = EV::timer 0.05, 0.05, sub { };
    my $until = time + 2;
    EV::run(EV::RUN_ONCE) while time < $until;
    $bus->nats->unsubscribe($sid);
    ok running($w), 'message get: announced but unread, still waiting';
    is $gets, 1, 'message get: the newest seq is looked up once, not every second';
    sig_hook($w, 'TERM');
    quiet('message get, then TERM', finish($w, 10));
}

sub send_thread ($to, $thread, $body) {
    my ($rc, $out, $err) = teai($se, 'send', "session:$to", '--thread', $thread, $body);
    is $rc, 0, "send $body on $thread" or diag $err;
    return $out =~ /\A(\d+)\n\z/ ? $1 : undef;
}
sub read_thread ($s, $thread) {
    my $res = $bus->await(sub ($done) {
        $bus->collect(session => $s, keep => sub ($r) { ($r->{thread} // '') eq $thread },
            deadline => App::teai::Bus::now() + 5, sub ($res) { $done->($res) });
    });
    my @kept = @{ $res->{records} // [] };
    $bus->await(sub ($done) { $res->{settle}->(\@kept, sub ($e = undef) { $done->(1) }) }) if $res->{settle};
    return scalar @kept;
}
sub delete_seq ($seq) {
    my $reply = $bus->await(sub ($done) {
        $bus->nats->request('$JS.API.STREAM.MSG.DELETE.TEAI', qq({"seq":$seq}),
            sub ($r, $e = undef, @) { $done->($r, $e) }, 5000);
    });
    return $reply =~ /"success"\s*:\s*true/ ? 1 : 0;
}

{
    my $s = new_session();
    send_to($s, 'A1');
    is((ups($s))[1], $ONE, 'newer mail read by thread: the older announced, left unread');
    send_thread($s, 'T1', 'A2');
    is read_thread($s, 'T1'), 1, 'newer mail read by thread: a filtered read takes it, hands the older back';
    my $w = waiter($s);
    ok armed($s, $w) && connected($w), 'newer mail read by thread: waiter connected';
    sleep $SETTLE + $POLL + 1.5;
    ok running($w), 'newer mail read by thread: no wake';
    quiet('newer mail read by thread: prompt', ups($s));
    quiet('newer mail read by thread: the prompt stops the waiter', finish($w, 10));
    $w = waiter($s);
    ok armed($s, $w) && connected($w), 'newer mail read by thread: waiter connected again';
    send_to($s, 'A3');
    ($rc, $out, $err) = finish($w);
    is $rc, 2, 'newer mail read by thread, then new mail: exit 2';
    is $err, many(2), 'newer mail read by thread, then new mail: the count of all unread';

    my $n = new_session();
    send_to($n, 'N1');
    send_thread($n, 'T2', 'N2');
    is read_thread($n, 'T2'), 1, 'unannounced mail handed back by a filtered read: the thread read';
    is((ups($n))[1], $ONE, 'unannounced mail handed back by a filtered read: announced');
}

{
    my $s = new_session();
    push @unread, $s;
    my $m1 = send_to($s, 'T1');
    send_to($s, 'T2');
    is((ups($s))[1], many(2), 'memo expiry: two announced, left unread');
    my $w = waiter($s, mode => 'direct', TEAI_TEST_WAKE_MEMO => 3);
    ok armed($s, $w) && connected($w), 'memo expiry: waiter connected';
    sleep 0.8;
    ok kill('STOP', hook_pid($w)), 'memo expiry: waiter paused';
    ok delete_seq($m1), 'memo expiry: the older removed';
    my $t = time;
    send_to($s, 'T3');
    kill 'CONT', hook_pid($w);
    ($rc, $out, $err) = finish($w, 40);
    is $rc, 2, 'memo expiry: a removal and an arrival in one poll gap, then a wake';
    is $err, many(2), 'memo expiry: the notice';
    cmp_ok $w->{t1} - $t, '<=', 3 + $SETTLE + 3, 'memo expiry: within the memo ttl + settle + 3 s';
}

{
    my $s = new_session();
    push @unread, $s;
    my $m1 = send_to($s, 'S1');
    send_to($s, 'S2');
    is((ups($s))[1], many(2), 'settle re-check: two announced, left unread');
    my $w = waiter($s, TEAI_TEST_WAKE_SETTLE => 4);
    ok armed($s, $w) && connected($w), 'settle re-check, fresh: waiter connected';
    sleep 1.5;
    send_to($s, 'S3');
    sleep 1.5;
    ok running($w), 'settle re-check, fresh: settling';
    ok delete_seq($m1), 'settle re-check, fresh: the oldest removed during the settle';
    my $m4 = send_to($s, 'S4');
    ($rc, $out, $err) = finish($w);
    is $rc, 2, 'settle re-check, fresh: exit 2';
    is $err, many(3), 'settle re-check, fresh: the notice';
    is((cursor_of($s) // [])->[0], $m4, 'settle re-check, fresh: the cursor at the newest seq');
}

{
    my $s = new_session();
    push @unread, $s;
    send_to($s, 'O1');
    my $w = waiter($s, mode => 'direct');
    close delete $w->{err};
    ($rc, $out) = finish($w);
    is $rc, 0, 'stderr gone: the waiter exits 0';
    is $out, '', 'stderr gone: no stdout';
    is raw($s), undef, 'stderr gone: cursor unchanged';
    is_deeply [temp_files()], [], 'stderr gone: no temp file left';

    my $u = teai_bg({ %{ claude_env($s) }, STDIN => $UPS }, 'hook');
    close delete $u->{out};
    ($rc, undef, $err) = $u->wait(30);
    is $rc, 0, 'stdout gone: the prompt exits 0';
    is $err, '', 'stdout gone: no stderr';
    is raw($s), undef, 'stdout gone: cursor unchanged';
    is_deeply [temp_files()], [], 'stdout gone: no temp file left';
}

my $STALL = File::Temp::tempdir(DIR => $srv->dir);
{
    open my $fh, '>', "$STALL/StallConnect.pm" or die $!;
    print $fh <<'PM';
package StallConnect;
use EV::Nats;
use Time::HiRes ();
my $connect = \&EV::Nats::connect;
no warnings 'redefine';
*EV::Nats::connect = sub {
    if (open my $fh, '>', "$ENV{XDG_RUNTIME_DIR}/stalled.$$") { close $fh }
    my $t = Time::HiRes::time() + 30;
    Time::HiRes::sleep(0.2) while Time::HiRes::time() < $t;
    goto &$connect;
};
1;
PM
    close $fh or die $!;
}
my %STALLED = (PERL5OPT => "-I$STALL -MStallConnect");

{
    my $s = new_session();
    push @unread, $s;
    send_to($s, 'Z1');
    my $t = time;
    quiet('connect that stalls in Perl: prompt', hook(claude_env($s, TEAI_TEST_HOOK_BOUND => $HOOK_BOUND, %STALLED), $UPS));
    cmp_ok time - $t, '<', $HOOK_BOUND + 2, 'connect that stalls in Perl: the prompt exits at the bound';
    is raw($s), undef, 'connect that stalls in Perl: cursor unchanged';

    my $w = waiter($s, %STALLED);
    my $h = hook_pid($w);
    $t = time + 10;
    sleep 0.02 until -e "$base->{XDG_RUNTIME_DIR}/stalled.$h" || time > $t;
    ok -e "$base->{XDG_RUNTIME_DIR}/stalled.$h", 'connect that stalls in Perl: the waiter is inside it';
    sig_hook($w, 'TERM');
    $t = time;
    quiet('TERM while the connect stalls in Perl', finish($w, 10));
    cmp_ok $w->{t1} - $t, '<', 2, 'TERM while the connect stalls in Perl: gone within 2 s';
}

{
    open my $fh, '>', "$STALL/HungLookup.pm" or die $!;
    print $fh <<'PM';
package HungLookup;
use EV::Nats;
use POSIX ();
use Time::HiRes ();
my $connect = \&EV::Nats::connect;
my $stops = POSIX::SigSet->new(POSIX::SIGINT(), POSIX::SIGTERM(), POSIX::SIGHUP());
no warnings 'redefine';
*EV::Nats::connect = sub {
    POSIX::sigprocmask(POSIX::SIG_BLOCK(), $stops);
    if (open my $fh, '>', "$ENV{XDG_RUNTIME_DIR}/hung.$$") { close $fh }
    my $t = Time::HiRes::time() + 30;
    Time::HiRes::sleep(0.2) while Time::HiRes::time() < $t;
    POSIX::sigprocmask(POSIX::SIG_UNBLOCK(), $stops);
    goto &$connect;
};
1;
PM
    close $fh or die $!;
    my $s = new_session();
    push @unread, $s;
    send_to($s, 'L1');
    my $w = waiter($s, PERL5OPT => "-I$STALL -MHungLookup");
    my $h = hook_pid($w);
    my $t = time + 10;
    sleep 0.02 until -e "$base->{XDG_RUNTIME_DIR}/hung.$h" || time > $t;
    ok armed($s, $w) && -e "$base->{XDG_RUNTIME_DIR}/hung.$h", 'a lookup that ignores TERM: the waiter is inside it';
    $t = time;
    ($rc, $out, $err) = ups($s, TEAI_TEST_STOP_WAIT => 0.5);
    is $rc, 0, 'a lookup that ignores TERM: the prompt exits 0';
    is $out, $ONE, 'a lookup that ignores TERM: the prompt announces';
    cmp_ok time - $t, '<', 3, 'a lookup that ignores TERM: the prompt is not held up';
    ok until_true(sub { !running($w) }, 2), 'a lookup that ignores TERM: the prompt kills the waiter';
    my $n = waiter($s);
    ok armed($s, $n), 'a lookup that ignores TERM: the next waiter takes the lock';
    sig_hook($n, 'TERM');
    quiet('a lookup that ignores TERM: the next waiter, TERM', finish($n, 10));
    is +(finish($w, 10))[0], 137, 'a lookup that ignores TERM: the stuck waiter ended by KILL';
}

{
    open my $fh, '>', "$STALL/SlowRename.pm" or die $!;
    print $fh <<'PM';
package SlowRename;
use Time::HiRes ();
BEGIN {
    *CORE::GLOBAL::rename = sub ($$) {
        my $mark = "$ENV{XDG_RUNTIME_DIR}/renaming.$$";
        if ($_[1] =~ /\.wake\z/ && open my $fh, '>', $mark) {
            close $fh;
            my $t = Time::HiRes::time() + 10;
            Time::HiRes::sleep(0.02) while -e $mark && Time::HiRes::time() < $t;
        }
        return CORE::rename($_[0], $_[1]);
    };
}
1;
PM
    close $fh or die $!;
    my $s = new_session();
    push @unread, $s;
    my $w = waiter($s, PERL5OPT => "-I$STALL -MSlowRename");
    ok armed($s, $w) && connected($w), 'stop inside the announce: armed';
    my $seq = send_to($s, 'X1');
    my $mark = "$base->{XDG_RUNTIME_DIR}/renaming." . hook_pid($w);
    my $t = time + 10;
    sleep 0.02 until -e $mark || time > $t;
    ok -e $mark, 'stop inside the announce: the notice written, the cursor not yet replaced';
    sig_hook($w, 'TERM');
    sleep 0.3;
    ok running($w), 'stop inside the announce: TERM waits';
    unlink $mark;
    ($rc, $out, $err) = finish($w, 10);
    is $rc, 2, 'stop inside the announce: exit 2';
    is $err, $ONE, 'stop inside the announce: the notice';
    is $out, '', 'stop inside the announce: no stdout';
    is((cursor_of($s) // [])->[0], $seq, 'stop inside the announce: the cursor moved');
    is_deeply [temp_files()], [], 'stop inside the announce: no temp file left';

    open $fh, '>', "$STALL/AfterRun.pm" or die $!;
    print $fh <<'PM';
package AfterRun;
use Time::HiRes ();
require App::teai::Hook;
my $run = \&App::teai::Hook::run;
no warnings 'redefine';
*App::teai::Hook::run = sub {
    my $rc = $run->(@_);
    if (open my $fh, '>', "$ENV{XDG_RUNTIME_DIR}/returned.$$") { close $fh }
    Time::HiRes::sleep(0.05) for 1 .. 20;
    return $rc;
};
1;
PM
    close $fh or die $!;
    $w = waiter($s, PERL5OPT => "-I$STALL -MAfterRun");
    ok armed($s, $w) && connected($w), 'stop after the wake: armed';
    $seq = send_to($s, 'X2');
    my $back = "$base->{XDG_RUNTIME_DIR}/returned." . hook_pid($w);
    $t = time + 10;
    sleep 0.02 until !running($w) || -e $back || time > $t;
    sig_hook($w, 'TERM') if -e $back;
    ($rc, $out, $err) = finish($w, 10);
    ok !-e $back, 'stop after the wake: the waiter exits without going back through run';
    is $rc, 2, 'stop after the wake: exit 2';
    is $err, many(2), 'stop after the wake: the notice';
    is((cursor_of($s) // [])->[0], $seq, 'stop after the wake: the cursor moved');
}

{
    open my $fh, '>', "$STALL/Churn.pm" or die $!;
    print $fh "package Churn;\nuse EV;\n",
        'our $IDLE = EV::idle sub { my %h; $h{$_} = [$_, "$_ x", { $_ => "y$_" }] for 1 .. 300 };', "\n1;\n";
    close $fh or die $!;
    my @s = map { new_session() } 1 .. 4;
    my %got;
    for (1 .. 4) {
        my @w = map { waiter($_, PERL5OPT => "-I$STALL -MChurn") } @s;
        armed($s[$_], $w[$_]) && connected($w[$_]) for 0 .. $#w;
        for my $w (@w) { sleep rand 0.3; sig_hook($w, 'TERM') }
        for my $w (@w) {
            my ($rc, $out, $err) = finish($w, 10);
            $got{ ($rc // 'none') . (length "$out$err" ? ' with output' : '') }++;
        }
    }
    is_deeply \%got, { 0 => 16 }, 'TERM at random points under load: every waiter exits 0, silent';
}

{
    my $s = new_session();
    push @unread, $s;
    send_to($s, 'E1');
    for my $x ([{ CLAUDE_PID => $$ }, 'no entrypoint'], [{ CLAUDE_CODE_ENTRYPOINT => 'cli' }, 'no CLAUDE_PID'],
        [{ CLAUDE_CODE_ENTRYPOINT => 'sdk-ts', CLAUDE_PID => $$ }, 'another entrypoint'],
        [{ CLAUDE_CODE_ENTRYPOINT => 'cli', CLAUDE_PID => $OWNER }, 'CLAUDE_PID not an ancestor']) {
        quiet("prompt, $x->[1]", hook($srv->env(TEAI_SESSION => $s, %{ $x->[0] }), $UPS));
        is raw($s), undef, "prompt, $x->[1]: cursor untouched";
    }
    my $p = waiter($s, json => $UPS, mode => 'cli');
    quiet('prompt, claude the grandparent through a program that is not a shell', finish($p, 10));
    is raw($s), undef, 'prompt, claude the grandparent through a program that is not a shell: cursor untouched';
    $p = waiter($s, json => $UPS);
    ($rc, $out, $err) = finish($p, 10);
    is $rc, 0, 'prompt, claude the grandparent through sh: exit 0';
    is $out, $ONE, 'prompt, claude the grandparent through sh: announces';
    is $err, '', 'prompt, claude the grandparent through sh: no stderr';
}

{
    my $s = new_session();
    my $w = waiter($s);
    ok armed($s, $w), 'cursor lock held elsewhere: waiter armed';
    my $lock = hold_wake_lock($s);
    my $t = time;
    quiet('cursor lock held elsewhere: prompt', ups($s, TEAI_TEST_HOOK_BOUND => $HOOK_BOUND));
    cmp_ok time - $t, '>', $HOOK_BOUND - 0.6, 'cursor lock held elsewhere: the prompt waits for it';
    ok running($w), 'cursor lock held elsewhere: the prompt stops no waiter without it';
    undef $lock;
    sig_hook($w, 'TERM');
    quiet('cursor lock held elsewhere, then TERM', finish($w, 10));
}

{
    my $s = new_session();
    push @unread, $s;
    my $seq = send_to($s, 'C1');
    is((ups($s))[1], $ONE, 'new context: mail announced, left unread');
    my $hole = IO::Socket::INET->new(Listen => 5, LocalAddr => '127.0.0.1', LocalPort => 0, Proto => 'tcp')
        or die "listen: $!";
    my %hole = (TEAI_URL => 'nats://127.0.0.1:' . $hole->sockport);
    my ($kept, $zero) = ("$seq 1700000000.25\n", "0 1700000000.25\n");
    my $reset = sub ($label, $json, %x) {
        put_cursor($s, $kept);
        my $r = waiter($s, args => ['reset'], json => $json, %hole, %x);
        quiet("reset, $label", finish($r, 10));
        cmp_ok $r->{t1} - $r->{t0}, '<', 2, "reset, $label: at once";
    };
    for my $src (qw(startup resume clear)) {
        $reset->("SessionStart $src", source_json($src));
        is raw($s), $zero, "reset, SessionStart $src: seq 0, the time of the last wake kept";
    }
    for my $x (['SessionStart compact', source_json('compact')], ['SessionStart without a source', stop_json('SessionStart')],
        ['Stop', stop_json('Stop', ',"source":"startup"')], ['UserPromptSubmit', $UPS],
        ['claude the grandparent through a program that is not a shell', source_json('startup'), mode => 'cli']) {
        $reset->(@$x);
        is raw($s), $kept, "reset, $x->[0]: cursor unchanged";
    }
    for my $x ([{}, 'no CLAUDE_PID'], [{ CLAUDE_PID => $$ }, 'no entrypoint'],
        [{ CLAUDE_CODE_ENTRYPOINT => 'sdk-ts', CLAUDE_PID => $$ }, 'another entrypoint'],
        [{ CLAUDE_CODE_ENTRYPOINT => 'cli', CLAUDE_PID => $OWNER }, 'CLAUDE_PID not an ancestor']) {
        put_cursor($s, $kept);
        quiet("reset, $x->[1]", hook($srv->env(TEAI_SESSION => $s, %hole, %{ $x->[0] }), source_json('startup'), 'reset'));
        is raw($s), $kept, "reset, $x->[1]: cursor unchanged";
    }
    put_cursor($s, $kept);
    quiet('reset, sdk-cli', hook(claude_env($s, %hole), source_json('resume'), 'reset'));
    is raw($s), $zero, 'reset, sdk-cli: seq 0';

    put_cursor($s, $kept);
    my $lock = hold_wake_lock($s);
    my $r = waiter($s, args => ['reset'], json => source_json('clear'), %hole);
    my $h = hook_pid($r);
    my $t = time + 10;
    sleep 0.01 until ($h && opened($h, qr/\Q$s\E\.wake\.lock\z/)) || time > $t;
    ok $h && opened($h, qr/\Q$s\E\.wake\.lock\z/), 'reset, cursor lock held: it waits for the lock';
    put_cursor($s, "$seq 1700000001.5\n");
    undef $lock;
    quiet('reset, cursor lock held, then free', finish($r, 10));
    is raw($s), "0 1700000001.5\n", 'reset, cursor lock held, then free: the cursor read under the lock';
    ok !-e "$run/$s.waiter", 'reset: no waiter armed';
    ok !IO::Select->new($hole)->can_read(0), 'reset: no broker connection';

    put_cursor($s, $kept);
    my $w = waiter($s, json => source_json('startup'));
    ok armed($s, $w) && connected($w), 'SessionStart startup without reset: armed';
    sleep $SETTLE + $POLL + 1.5;
    ok running($w), 'SessionStart startup without reset: no wake';
    is raw($s), $kept, 'SessionStart startup without reset: cursor unchanged';
    quiet('reset while the waiter runs', finish(waiter($s, args => ['reset'], json => source_json('startup')), 10));
    ($rc, $out, $err) = finish($w);
    is $rc, 2, 'reset while the waiter runs: the waiter wakes the new context';
    is $err, $ONE, 'reset while the waiter runs: the notice';

    quiet('reset before the waiter', finish(waiter($s, args => ['reset'], json => source_json('clear')), 10));
    $w = waiter($s, json => source_json('clear'), %DEFAULT_SETTLE);
    ($rc, $out, $err) = finish($w);
    is $rc, 2, 'reset before the waiter: the waiting mail wakes the new context';
    is $err, $ONE, 'reset before the waiter: the notice';
    cmp_ok $w->{t1} - $w->{t0}, '>=', $DEFAULT_SETTLE, 'reset before the waiter: not before the settle';
    $w = waiter($s);
    ok armed($s, $w) && connected($w), 'after a new context woke: armed';
    sleep $SETTLE + $POLL + 1.5;
    ok running($w), 'after a new context woke: no second wake';
    sig_hook($w, 'TERM');
    quiet('after a new context woke, then TERM', finish($w, 10));

    my $n = new_session();
    push @unread, $n;
    send_to($n, 'C2');
    is((ups($n))[1], $ONE, 'first prompt of a new context: mail announced to the old one, left unread');
    quiet('first prompt of a new context: reset', finish(waiter($n, args => ['reset'], json => source_json('clear')), 10));
    ($rc, $out, $err) = ups($n);
    is $rc, 0, 'first prompt of a new context: exit 0';
    is $out, $ONE, 'first prompt of a new context: announces the mail again';
    is $err, '', 'first prompt of a new context: no stderr';
}

$srv->halt;
{
    unlink wake_file($S);
    my $t0 = time;
    quiet('broker stopped', hook($re, $UPS));
    cmp_ok time - $t0, '<', 10, 'broker stopped: within 10 s';
    ok !-e wake_file($S), 'broker stopped: no cursor written';
    no_session('broker stopped', $srv->url);

    my $t = time + 10;
    while ($bus->nats->is_connected && time < $t) { EV::run(EV::RUN_NOWAIT); sleep 0.05 }
    for my $m (qw(consumer_info latest_seq)) {
        my @r;
        ok eval { $bus->$m($S, sub (@a) { @r = ('called', @a) }); 1 }, "$m on a lost connection does not croak"
            or diag $@;
        $t = time + 5;
        until (@r || time > $t) { EV::run(EV::RUN_NOWAIT); sleep 0.01 }
        ok @r && !defined $r[1] && defined $r[2], "$m reports the error through its callback";
    }
}

{
    my ($a, $b) = @DOWN;
    push @unread, @DOWN;
    my $w = waiter($a);
    ok armed($a, $w), 'broker down at start: armed';
    sleep 2;
    ok running($w), 'broker down at start: still waiting after 2 s';
    $srv->resume;
    my $t = time;
    send_to($a, 'D1');
    ($rc, $out, $err) = finish($w, 30);
    is $rc, 2, 'broker down at start, then back: exit 2';
    is $err, $ONE, 'broker down at start, then back: the notice';
    cmp_ok $w->{t1} - $t, '<=', 20, 'broker down at start, then back: within 20 s';

    $w = waiter($b);
    ok armed($b, $w) && connected($w), 'broker halted while waiting: connected';
    sleep 1;
    $srv->halt;
    sleep 2;
    ok running($w), 'broker halted while waiting: still waiting after 2 s';
    $srv->resume;
    $t = time;
    send_to($b, 'D2');
    ($rc, $out, $err) = finish($w, 30);
    is $rc, 2, 'broker halted while waiting, then back: exit 2';
    is $err, $ONE, 'broker halted while waiting, then back: the notice';
    cmp_ok $w->{t1} - $t, '<=', 20, 'broker halted while waiting, then back: within 20 s';
}

{
    $bus = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
    for my $s (@unread) {
        my $i = call('consumer_info', $s);
        is $i->{delivered}{consumer_seq}, 0, "waiters never consume: $s, nothing delivered";
        is $i->{num_ack_pending}, 0, "waiters never consume: $s, nothing awaiting ack";
    }
    ok !(grep { $_->{killed} } @waiters), 'no waiter had to be killed';
    ok !(grep { running($_) || ($_->{pid} && kill 0, $_->{pid}) } @waiters), 'no waiter left running';
}

done_testing;
