use v5.36;
use lib 'lib', 't/lib';
use Test::More 0.96;

plan skip_all => 'set TEAI_CLAUDE_WAKE=1 to run claude with the teai hook; spends model quota'
    unless $ENV{TEAI_CLAUDE_WAKE};

use Cwd ();
use Fcntl qw(:flock O_RDONLY O_WRONLY O_CREAT O_TRUNC O_NOFOLLOW);
use File::Path qw(make_path remove_tree);
use File::Temp qw(tempdir);
use JSON::PP ();
use POSIX qw(setsid WNOHANG);
use Time::HiRes qw(time sleep);
use TempNats;
use App::teai::Bus;
use App::teai::Config;

sub on_path ($cmd) { (grep { -x "$_/$cmd" && !-d _ } split /:/, $ENV{PATH} // '')[0] }

my $RT = $ENV{XDG_RUNTIME_DIR};
my $REAL = (getpwuid $<)[7];
plan skip_all => 'claude is not on PATH' unless on_path('claude');
plan skip_all => 'needs IO::Pty' unless eval { require IO::Pty; 1 };
plan skip_all => 'needs XDG_RUNTIME_DIR' unless defined $RT && -d $RT && -w _;
plan skip_all => 'no ~/.claude/.credentials.json' unless -e "$REAL/.claude/.credentials.json";

my $ROOT = Cwd::getcwd();
my $ONE = 'teai: 1 new message - call teai_inbox or run teai inbox';
my $PROMPT = 'Reply with the single word READY.';
my $JSON = JSON::PP->new->canonical;
my @FLAGS = ('--model', 'haiku', '--effort', 'low', '--tools', '', '--strict-mcp-config', '--restricted');

die "unexpected quote in a path\n" if grep { /'/ } $^X, $ROOT, $RT;

sub slurp ($f) { open my $fh, '<', $f or return undef; local $/; scalar <$fh> }
sub spew ($f, $s) {
    sysopen my $fh, $f, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0600 or die "$f: $!\n";
    print $fh $s;
    close $fh or die "$f: $!\n";
}

my $PID = $$;
my ($T, $srv, %pg);

sub strays () {
    my @p;
    opendir my $d, '/proc' or return;
    for my $pid (grep { /\A\d+\z/ && $_ != $$ } readdir $d) {
        open my $fh, '<', "/proc/$pid/environ" or next;
        my $e = do { local $/; <$fh> } // next;
        push @p, $pid if $e =~ /(?:\A|\0)HOME=\Q$T\E\0/;
    }
    return @p;
}

sub cleanup () {
    return unless defined $T && $$ == $PID;
    kill 'KILL', -$_ for keys %pg;
    %pg = ();
    my $t = time + 5;
    while (my @p = strays()) {
        kill 'KILL', @p;
        last if time > $t;
        sleep 0.1;
    }
    remove_tree($T) if $T =~ m{/teai-xt-wake\.\w{6}\z} && -d $T && !-l $T;
    undef $T;
}

my %EXIT = (HUP => 129, INT => 130, PIPE => 141, TERM => 143);
for my $sig (keys %EXIT) {
    $SIG{$sig} = sub { cleanup(); $srv->stop if $srv; POSIX::_exit($EXIT{$sig}) };
}
END { cleanup() }

$srv = TempNats->start;
my $base = $srv->env;
my ($rc, $out, $err) = teai($base, 'init');
is $rc, 0, 'init' or BAIL_OUT("init: $err");
($rc, $out, $err) = teai($base, 'join');
my ($from) = $out =~ /\Aexport TEAI_SESSION=(\S+)\n\z/ or BAIL_OUT("join: $out$err");
my $se = $srv->env(TEAI_SESSION => $from);

local @ENV{keys %$base} = values %$base;
delete @ENV{grep { /^TEAI_/ && !exists $base->{$_} } keys %ENV};
my $bus = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
sub call ($m, @a) { $bus->await(sub ($done) { $bus->$m(@a, $done) }) }

sub new_session () {
    my ($rc, $out, $err) = teai($base, 'session', 'new', '--agent', 'claude');
    $out =~ /\A(claude-[a-z0-9]{10})\n\z/ or BAIL_OUT("session new: $rc $out$err");
    return $1;
}
sub send_to ($to, $body) {
    my ($rc, $out, $err) = teai($se, 'send', "session:$to", $body);
    is $rc, 0, 'mail sent' or diag $err;
    return $out =~ /\A(\d+)\n\z/ ? $1 : undef;
}
sub nonce () { 'teai-xt-body-' . join '', map { ('a' .. 'z', 0 .. 9)[rand 36] } 1 .. 12 }

sub untouched ($s, $label) {
    my $i = call('consumer_info', $s) // {};
    is $i->{num_pending}, 1, "$label: num_pending 1";
    is $i->{num_ack_pending}, 0, "$label: num_ack_pending 0";
    is +($i->{delivered} // {})->{consumer_seq} // 0, 0, "$label: nothing delivered";
}

$T = tempdir('teai-xt-wake.XXXXXX', DIR => $RT);
chmod 0700, $T;
make_path((map { "$T/$_" } qw(.claude .config/teai .local/share .local/state .cache work run tmp)), { mode => 0700 });
my $WORK = Cwd::realpath("$T/work");
my $RUN = "$T/run/teai";
my $CRED = "$T/.claude/.credentials.json";
symlink "$REAL/.claude/.credentials.json", $CRED or die "symlink $CRED: $!\n";
spew("$T/.claude.json", $JSON->encode({
    hasCompletedOnboarding => JSON::PP::true,
    projects => { $WORK => { hasTrustDialogAccepted => JSON::PP::true } },
}));
spew($_, 'url = ' . $srv->url . "\n") for "$T/teai-config", "$T/.config/teai/config";

my $settings = $JSON->decode(slurp("$ROOT/eg/claude-settings.json") // die "eg/claude-settings.json: $!\n");
my %shape = map {
    my $ev = $_;
    $ev => [map { map { join ' ', $_->{command}, $_->{asyncRewake} ? 'async' : 'sync' } @{ $_->{hooks} } }
        @{ $settings->{hooks}{$ev} }];
} keys %{ $settings->{hooks} };
is_deeply \%shape, { SessionStart => ['teai hook reset sync', 'teai hook async'], Stop => ['teai hook async'],
    UserPromptSubmit => ['teai hook sync'] }, 'eg/claude-settings.json: four teai hook entries, reset first and sync';
for my $h (map { @{ $_->{hooks} } } map { @$_ } values %{ $settings->{hooks} }) {
    $h->{command} =~ s{\Ateai hook(?= reset\z|\z)}{'$^X' '-I$ROOT/lib' '$ROOT/bin/teai' hook};
}
spew("$T/settings.json", $JSON->encode($settings));

sub claude_env ($session, $term) {
    return {
        PATH => $ENV{PATH}, LANG => $ENV{LANG} // 'C.UTF-8', TERM => $term,
        USER => scalar getpwuid($<), LOGNAME => scalar getpwuid($<), SHELL => $ENV{SHELL} // '/bin/sh',
        HOME => $T, XDG_CONFIG_HOME => "$T/.config", XDG_DATA_HOME => "$T/.local/share",
        XDG_STATE_HOME => "$T/.local/state", XDG_CACHE_HOME => "$T/.cache", XDG_RUNTIME_DIR => "$T/run",
        TMPDIR => "$T/tmp", DISABLE_AUTOUPDATER => 1,
        TEAI_SESSION => $session, TEAI_URL => $srv->url, TEAI_CONFIG => "$T/teai-config",
        (defined $ENV{PERL5LIB} ? (PERL5LIB => $ENV{PERL5LIB}) : ()),
    };
}

sub proc ($pid) {
    open my $fh, '<', "/proc/$pid/stat" or return;
    my $s = do { local $/; <$fh> } // return;
    my @f = split ' ', substr $s, rindex($s, ')') + 1;
    return @f[0, 19];
}
sub live ($w) { my ($state, $start) = proc($w->[0]); defined $start && $start eq $w->[1] && $state !~ /\A[ZX]/ }
sub waiter ($s) {
    my ($pid, $start) = (slurp("$RUN/$s.waiter") // '') =~ /\A([1-9]\d*) (\d+)\n\z/ or return undef;
    my $w = [$pid, $start];
    return live($w) ? $w : undef;
}
sub free ($s) {
    sysopen my $fh, "$RUN/$s.waiter", O_RDONLY or return 1;
    return flock $fh, LOCK_EX | LOCK_NB;
}
sub transcripts () { join '', map { slurp($_) // '' } glob "$T/.claude/projects/*/*.jsonl" }
sub plain ($s) {
    $s =~ s/\e\[[0-9;?<>=]*[ -\/]*[@-~]//g;
    $s =~ s/\e\][^\a\e]*(?:\a|\e\\)//g;
    $s =~ s/\e.//g;
    return $s;
}

subtest 'interactive claude: the waiter wakes the idle session' => sub {
    my $sid = new_session();
    my $pty = IO::Pty->new;
    my $t0 = time;
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        $pty->make_slave_controlling_terminal;
        my $tty = $pty->slave;
        close $pty;
        open STDIN, '<&', $tty or POSIX::_exit(125);
        open STDOUT, '>&', $tty or POSIX::_exit(125);
        open STDERR, '>&', $tty or POSIX::_exit(125);
        chdir $WORK or POSIX::_exit(126);
        %ENV = %{ claude_env($sid, 'xterm-256color') };
        { no warnings 'exec'; exec 'claude', @FLAGS, '--settings', "$T/settings.json"; }
        POSIX::_exit(127);
    }
    $pg{$pid} = 1;
    $pty->close_slave;
    $pty->set_raw;
    my ($screen, $status, $last) = ('', undef, time);
    my $exited = sub { $status //= waitpid($pid, WNOHANG) == $pid ? $? : undef; defined $status };
    my $pump = sub ($secs, $cond) {
        my $t = time + $secs;
        while (1) {
            my $v = $cond->();
            return $v if $v;
            return undef if time >= $t;
            my $r = '';
            vec($r, fileno $pty, 1) = 1;
            next unless select($r, undef, undef, 0.2) > 0;
            my $n = sysread $pty, my $buf, 65536;
            $n ? ($screen .= $buf, $last = time) : sleep 0.2;
        }
    };
    my $type = sub ($text) {
        my ($mark, $want, $pause) = (length $screen, $text =~ s/\s+//gr, time + 1);
        syswrite $pty, $text;
        my $echo = $pump->(10, sub { time >= $pause && index(plain(substr $screen, $mark) =~ s/\s+//gr, $want) >= 0 });
        syswrite $pty, "\r";
        return $echo;
    };
    my $fail = sub ($what) {
        fail($what);
        diag 'screen: ' . substr(plain($screen), -3000);
        kill 'KILL', -$pid;
        waitpid $pid, 0;
        delete $pg{$pid};
    };

    my $w0 = $pump->(60, sub { waiter($sid) || $exited->() && 'exited' });
    ref $w0 or return $fail->('SessionStart armed a waiter');
    pass 'SessionStart armed a waiter';
    note sprintf 'SessionStart waiter %d after %.1f s', $w0->[0], time - $t0;
    $pump->(30, sub { time - $last >= 1 });

    $type->($PROMPT) or return $fail->('the prompt reached the input box');
    pass 'the prompt reached the input box';
    my $tp = time;
    my $w1 = $pump->(120, sub { my $w = waiter($sid); $w && $w->[0] != $w0->[0] ? $w : $exited->() && 'exited' });
    ref $w1 or return $fail->("the prompt's Stop armed a waiter");
    pass "the prompt's Stop armed a waiter";
    note sprintf 'Stop waiter %d %.1f s after the prompt', $w1->[0], time - $tp;
    ok !live($w0), 'the prompt stopped the SessionStart waiter';

    my $body = nonce();
    my $ts = time;
    my $seq = send_to($sid, $body);
    my $w2 = $pump->(90, sub { my $w = waiter($sid); $w && $w->[0] != $w1->[0] ? $w : $exited->() && 'exited' });
    ref $w2 or return $fail->('within 90 s the wake turn re-armed the waiter');
    pass 'within 90 s the wake turn re-armed the waiter';
    note sprintf 'woke and re-armed (waiter %d) %.1f s after the mail', $w2->[0], time - $ts;
    ok !live($w1), 'the waiter that woke the session is gone';
    my ($cseq, $epoch) = (slurp("$RUN/$sid.wake") // '') =~ /\A(\d+) ([\d.]+)\n\z/;
    is $cseq, $seq, 'cursor at the mail';
    ok $epoch >= $ts && $epoch <= time, 'cursor holds the time of the wake';

    my $shown = $pump->(30, sub { index(transcripts(), $ONE) >= 0 });
    ok $shown, 'the transcript shows the notice' or diag 'transcript: ' . substr(transcripts(), -3000);
    unlike transcripts(), qr/\Q$body\E/, 'the transcript does not show the body';
    unlike $screen, qr/\Q$body\E/, 'the screen does not show the body';
    untouched($sid, 'interactive');

    ok $type->('/exit'), '/exit reached the input box';
    my $tx = time;
    my $gone = $pump->(10, $exited);
    ok $gone, 'claude exits within 10 s of /exit' or diag 'screen: ' . substr(plain($screen), -3000);
    note sprintf 'claude exited %.1f s after /exit', time - $tx;
    my $quiet = $pump->(5, sub { !live($w2) });
    ok $quiet, 'the waiter is gone';
    ok free($sid), 'the waiter lock is free';
    delete $pg{$pid} if $gone;
};

subtest 'claude -p: the reset before the prompt, no waiter' => sub {
    my $sid = new_session();
    my $body = nonce();
    my $seq = send_to($sid, $body);
    make_path($RUN, { mode => 0700 });
    spew("$RUN/$sid.wake", "$seq 0\n");
    pipe my ($r, $w) or die "pipe: $!";
    my $t0 = time;
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        setsid();
        close $r;
        chdir $WORK or POSIX::_exit(126);
        %ENV = %{ claude_env($sid, 'dumb') };
        open STDIN, '<', '/dev/null' or POSIX::_exit(125);
        open STDOUT, '>&', $w or POSIX::_exit(125);
        open STDERR, '>>', "$T/print.err" or POSIX::_exit(125);
        { no warnings 'exec';
            exec 'claude', '-p', $PROMPT, @FLAGS, '--settings', "$T/settings.json",
                '--output-format', 'stream-json', '--verbose'; }
        POSIX::_exit(127);
    }
    $pg{$pid} = 1;
    close $w;
    my ($buf, $eof, $answered, $done, $status) = ('');
    my $read = sub ($secs) {
        my $v = '';
        vec($v, fileno $r, 1) = 1;
        return sleep $secs if $eof || select($v, undef, undef, $secs) <= 0;
        $eof = 1 unless sysread $r, $buf, 65536, length $buf;
    };
    my $t = time + 180;
    until ($done || time > $t) {
        $read->(0.2);
        $answered //= time if $buf =~ /^\{[^\n]*"type":"result"/m;
        ($done, $status) = (time, $?) if waitpid($pid, WNOHANG) == $pid;
    }
    $read->(0.5) until $eof || !$done || time > $done + 2;
    $answered //= $done if $buf =~ /^\{[^\n]*"type":"result"/m;
    ok $answered, 'claude -p answered' or diag "stdout: $buf\nstderr: " . (slurp("$T/print.err") // '');
    ok $done, 'claude -p exited';
    is $status, 0, 'claude -p exit 0';
    ok $answered && $done && $done - $answered <= 10, 'claude -p exits within 10 s of its answer';
    note sprintf 'claude -p answered after %.1f s and exited %.1f s later', ($answered // $t) - $t0,
        ($done // time) - ($answered // $t);
    ok !-e "$RUN/$sid.waiter", 'no waiter was armed';
    like slurp("$RUN/$sid.wake") // '', qr/\A\Q$seq\E 0\n?\z/,
        'the reset, then UserPromptSubmit, moved the cursor back to the mail';
    my ($result) = grep { ($_->{type} // '') eq 'result' } map { eval { $JSON->decode($_) } // () } split /\n/, $buf;
    my $csid = (($result // {})->{session_id} // '') =~ /\A([0-9a-f-]+)\z/ ? $1 : undef;
    my ($tr) = defined $csid ? glob "$T/.claude/projects/*/$csid.jsonl" : ();
    my $text = defined $tr ? slurp($tr) // '' : '';
    ok index($text, $ONE) >= 0, 'the -p transcript shows the notice of mail announced before it started'
        or diag 'transcript ' . ($csid // 'none') . ': ' . substr($text, -3000);
    unlike $text, qr/\Q$body\E/, 'the -p transcript does not show the body';
    untouched($sid, 'claude -p');
    delete $pg{$pid} if $done;
};

ok -l $CRED && readlink($CRED) eq "$REAL/.claude/.credentials.json", 'the credentials link is still a link';
my $t = time + 10;
sleep 0.2 while strays() && time < $t;
is join(' ', strays()), '', 'no process left with the throwaway HOME';
my ($tag) = $T =~ /teai-xt-wake\.(\w{6})\z/;
my $seen = qr/teai-xt-wake.\Q$tag\E/;
is join(' ', grep { $_ =~ $seen } glob "$REAL/.claude/projects/*"), '', 'no transcript in the real ~/.claude/projects';
unlike slurp("$REAL/.claude.json") // '', $seen, 'the real ~/.claude.json does not name the throwaway HOME';
cleanup();

done_testing;
