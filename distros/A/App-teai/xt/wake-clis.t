use v5.36;
use lib 'lib', 't/lib';
use Test::More 0.96;

plan skip_all => 'set TEAI_WAKE_CLIS=1 (or a list such as agy,codex) to run agy, grok and codex in tmux and check their wakes; spends model quota'
    unless $ENV{TEAI_WAKE_CLIS};

use Cwd ();
use Encode ();
use EV;
use Fcntl qw(O_WRONLY O_CREAT O_TRUNC O_NOFOLLOW);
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
plan skip_all => 'needs XDG_RUNTIME_DIR' unless defined $RT && -d $RT && -w _;
plan skip_all => 'tmux is not on PATH' unless on_path('tmux');

my $REAL = (getpwuid $<)[7];
my $ROOT = Cwd::getcwd();
my $PID = $$;
my $TMUX = "teai-xt-$$";
my $WAKE = 180;
my $ARM = 180;
my $JSON = JSON::PP->new->canonical;
my @ALL = qw(agy grok codex);
my %only = $ENV{TEAI_WAKE_CLIS} eq '1' ? () : map { $_ => 1 } split /,/, $ENV{TEAI_WAKE_CLIS};
die "unknown CLI $_\n" for grep { my $n = $_; !grep { $_ eq $n } @ALL } sort keys %only;
die "unexpected quote in a path\n" if grep { /'/ } $^X, $ROOT, $RT, $ENV{PERL5LIB} // '';

my $UUID = qr/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/;
my $PROBE = 'Answer with the word made of the capital letters O and K, and nothing else.';

my %CLI = (
    agy => {
        env => {
            AGY_CLI_DISABLE_AUTO_UPDATE => 'true',
            (defined $ENV{DBUS_SESSION_BUS_ADDRESS} ? (DBUS_SESSION_BUS_ADDRESS => $ENV{DBUS_SESSION_BUS_ADDRESS}) : ()),
        },
        probe => sub ($c) { (['agy', '--model', 'gemini-4-neon-high', '--print-timeout', '50s', '--disable-slash-commands'], 1) },
        setup => sub ($c) {
            my $d = "$c->{T}/.gemini/antigravity-cli";
            make_path("$d/cache", { mode => 0700 });
            spew("$d/cache/onboarding.json", $JSON->encode({ consumerOnboardingComplete => JSON::PP::true,
                enterpriseOnboardingComplete => JSON::PP::false, onboardingComplete => JSON::PP::true }));
            spew("$d/settings.json", $JSON->encode({ trustedWorkspaces => [$c->{work}] }));
            return setup_cmd($c, 'agy', 'mcp', 'add', 'teai', '--', "$c->{bin}/teai", 'mcp');
        },
        start => ['teai-agent', 'agy', '--model', 'gemini-4-neon-high',
            '--settings', '{"permissions":{"allow":["mcp(teai/*)","command(teai *)"]}}'],
        prompt => 'Run the shell command `teai wait --timeout 300` in the background, outside the sandbox (BypassSandbox), '
            . 'and end your turn without waiting for it. When it finishes, call the teai_inbox tool, print the body of each '
            . 'message, then start `teai wait --timeout 300` again in the background the same way and end your turn. '
            . 'Do not reply to the mail.',
        rearm => 1,
    },
    grok => {
        creds => ['.grok/auth.json'],
        env => { GROK_DISABLE_AUTOUPDATER => 1 },
        probe => sub ($c) {
            (['grok', '-m', 'grok-4.7-build-fast', '--reasoning-effort', 'low', '--no-memory', '--no-subagents',
                '--disable-web-search', '--prompt-file', "$c->{T}/probe.txt"], 0);
        },
        setup => sub ($c) {
            spew("$c->{T}/.grok/config.toml",
                qq{[cli]\nauto_update = false\n\n[mcp_servers.teai]\ncommand = "$c->{bin}/teai"\nargs = ["mcp"]\n});
            return 1;
        },
        start => ['teai-agent', 'grok', '-m', 'grok-4.7-build-fast', '--reasoning-effort', 'low', '--allow', 'Bash(teai *)'],
        prompt => 'Start a persistent monitor that runs the command `teai wait --follow`, then end your turn. '
            . 'Each line it prints means new teai mail: call the teai__teai_inbox tool and print the body of each message. '
            . 'Do not reply to the mail.',
    },
    codex => {
        creds => ['.codex/auth.json'],
        probe => sub ($c) {
            (['codex', 'exec', '--ephemeral', '-s', 'read-only', '--skip-git-repo-check', '-m', 'gpt-6-luna',
                '-c', 'model_reasoning_effort="low"', '-'], 1);
        },
        setup => sub ($c) {
            spew("$c->{T}/.codex/config.toml", qq{[mcp_servers.teai]\ncommand = "$c->{bin}/teai"\nargs = ["mcp"]\n}
                . qq{env_vars = ["TEAI_SESSION", "XDG_RUNTIME_DIR"]\ndefault_tools_approval_mode = "approve"\n});
            return 1;
        },
        start => ['teai-agent', 'codex', '-m', 'gpt-6-luna', '-c', 'model_reasoning_effort="low"'],
        prompt => 'Run the shell command `echo THREAD=$CODEX_THREAD_ID` and print its output line, then end your turn. '
            . 'When a message says "teai: new mail - call teai_inbox", call the teai_inbox tool and print the body of '
            . 'each message. Do not reply to the mail.',
    },
);

sub slurp ($f) { open my $fh, '<', $f or return undef; local $/; scalar <$fh> }
sub spew ($f, $s, $mode = 0600) {
    sysopen my $fh, $f, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, $mode or die "$f: $!\n";
    print $fh $s;
    close $fh or die "$f: $!\n";
}
sub tail ($f, $n = 3000) { my $s = slurp($f) // return ''; length $s > $n ? substr($s, -$n) : $s }
sub nonce () { join '', map { ('a' .. 'z', 0 .. 9)[rand 36] } 1 .. 12 }

sub until_ok ($secs, $cond, $every = 0.5) {
    my $t = time + $secs;
    while (1) {
        my $v = $cond->();
        return $v if $v;
        return undef if time >= $t;
        sleep $every;
    }
}

my (%status, %kids, %home, %links, $srv);

sub fork_child ($env, $argv, %o) {
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        setsid();
        chdir $o{dir} // '/' or POSIX::_exit(126);
        %ENV = %$env;
        open STDIN, '<', $o{stdin} // '/dev/null' or POSIX::_exit(125);
        open STDOUT, '>>', $o{out} // '/dev/null' or POSIX::_exit(125);
        open STDERR, '>&', \*STDOUT or POSIX::_exit(125);
        { no warnings 'exec'; exec { $argv->[0] } @$argv; }
        POSIX::_exit(127);
    }
    $kids{$pid} = EV::child($pid, 0, sub ($w, @) { $status{$pid} = $w->rstatus });
    return $pid;
}

sub reaped ($pid) {
    EV::run(EV::RUN_NOWAIT);
    return $status{$pid} if exists $status{$pid};
    my $r = waitpid $pid, WNOHANG;
    return $status{$pid} = $? if $r == $pid;
    return undef;
}

sub finish ($pid, $secs) {
    my $st = until_ok($secs, sub { defined reaped($pid) ? 1 : undef }, 0.2) ? $status{$pid} : undef;
    unless (defined $st) {
        kill 'KILL', -$pid;
        until_ok(5, sub { defined reaped($pid) ? 1 : undef }, 0.1);
    }
    delete $kids{$pid};
    return $st;
}

sub exit_code ($st) { $st & 127 ? 128 + ($st & 127) : $st >> 8 }

sub tmux (@args) {
    my $pid = open(my $fh, '-|') // return undef;
    if (!$pid) {
        delete @ENV{qw(TMUX TMUX_PANE TMUX_TMPDIR)};
        open STDERR, '>', '/dev/null';
        { no warnings 'exec'; exec 'tmux', '-L', $TMUX, @args; }
        POSIX::_exit(127);
    }
    my $out = do { local $/; <$fh> } // '';
    close $fh;
    return $? == 0 ? Encode::decode('UTF-8', $out) : undef;
}

sub screen ($c) { tmux('capture-pane', '-p', '-J', '-t', $c->{name}) // '' }
sub running ($c) { defined tmux('has-session', '-t', $c->{name}) }
sub squash ($s) { $s =~ s/[\s\x{2500}-\x{257F}]+//gr }

sub stable ($c, $secs, $bound) {
    my ($last, $since) = ('', time);
    return until_ok($bound, sub {
        my $s = screen($c);
        ($last, $since) = ($s, time) if $s ne $last;
        return time - $since >= $secs;
    }, 0.5);
}

sub type ($c, $text) {
    my $want = substr squash($text), -24;
    tmux('send-keys', '-t', $c->{name}, '-l', $text) // return 0;
    my $echo = until_ok(10, sub { index(squash(screen($c)), $want) >= 0 });
    sleep 1;
    tmux('send-keys', '-t', $c->{name}, 'Enter');
    return $echo;
}

sub strays ($T) {
    my @p;
    opendir my $d, '/proc' or return;
    for my $pid (grep { /\A\d+\z/ && $_ != $$ } readdir $d) {
        open my $fh, '<', "/proc/$pid/environ" or next;
        my $e = do { local $/; <$fh> } // next;
        push @p, $pid if $e =~ /(?:\A|\0)HOME=\Q$T\E\0/;
    }
    return @p;
}

sub cmdline ($pid) { my $s = slurp("/proc/$pid/cmdline") // ''; $s }
sub waits ($T) { grep { index(cmdline($_), "$ROOT/bin/teai\0wait\0") >= 0 } strays($T) }

sub broken_links ($T) { grep { !(-l $_ && readlink($_) eq $links{$T}{$_}) } sort keys %{ $links{$T} // {} } }

sub cleanup ($T) {
    return unless $$ == $PID && delete $home{$T};
    tmux('kill-server');
    my $sock = "/tmp/tmux-$</$TMUX";
    unlink $sock if -S $sock;
    kill 'KILL', -$_ for keys %kids;
    my $t = time + 5;
    while (my @p = strays($T)) {
        kill 'KILL', @p;
        last if time > $t;
        sleep 0.1;
    }
    diag "$_ no longer links to $links{$T}{$_}; a login refreshed there may have retired the real one"
        for broken_links($T);
    delete $links{$T};
    remove_tree($T) if $T =~ m{\A\Q$RT\E/teai-xt-wake-\w+\.\w{6}\z} && -d $T && !-l $T;
}

my %EXIT = (HUP => 129, INT => 130, PIPE => 141, TERM => 143);
for my $sig (keys %EXIT) {
    $SIG{$sig} = sub {
        if ($$ == $PID) { cleanup($_) for keys %home; $srv->stop if $srv }
        POSIX::_exit($EXIT{$sig});
    };
}
END { if (defined $PID && $$ == $PID) { cleanup($_) for keys %home } }

sub setup_cmd ($c, @argv) {
    my $st = finish(fork_child($c->{env}, \@argv, dir => $c->{work}, out => "$c->{T}/setup.out"), 60);
    return defined $st && $st == 0;
}

$srv = TempNats->start;
my $base = $srv->env;
my ($rc, $out, $err) = teai($base, 'init');
is $rc, 0, 'init' or BAIL_OUT("init: $err");
($rc, $out, $err) = teai($base, 'join', '--agent', 'shell');
my ($from) = $out =~ /\Aexport TEAI_SESSION=(\S+)\n\z/ or BAIL_OUT("join: $out$err");
my $se = $srv->env(TEAI_SESSION => $from);

my $bus = do {
    local %ENV = %ENV;
    delete @ENV{ grep { /^TEAI_/ } keys %ENV };
    @ENV{ keys %$base } = values %$base;
    App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
};
sub call ($m, @a) { $bus->await(sub ($done) { $bus->$m(@a, $done) }) }

sub session_of ($name) {
    my ($s) = grep { /\A\Q$name\E-/ } map { $_->{session} } @{ call('sessions') };
    return $s;
}
sub live ($sid) {
    my ($rc, $out) = teai($base, 'session', 'list', '--json');
    my ($s) = grep { ($_->{session} // '') eq $sid } map { eval { $JSON->decode($_) } // () } split /\n/, $out // '';
    return @{ ($s // {})->{live} // [] };
}
sub settled ($sid) {
    my $i = call('consumer_info', $sid) // return 0;
    return ($i->{num_pending} // 0) + ($i->{num_ack_pending} // 0) == 0;
}

sub home ($name, $cl) {
    my $T = tempdir("teai-xt-wake-$name.XXXXXX", DIR => $RT);
    chmod 0700, $T;
    $home{$T} = 1;
    make_path((map { "$T/$_" } qw(.config/teai .local/bin .local/share .local/state .cache work run/teai tmp .grok .codex)),
        { mode => 0700 });
    my $c = { name => $name, T => $T, work => Cwd::realpath("$T/work"), bin => "$T/.local/bin", log => "$T/mcp.log" };
    for my $cred (@{ $cl->{creds} // [] }) {
        symlink "$REAL/$cred", "$T/$cred" or die "symlink $T/$cred: $!\n";
        $links{$T}{"$T/$cred"} = "$REAL/$cred";
    }
    spew($_, 'url = ' . $srv->url . "\n") for "$T/teai-config", "$T/.config/teai/config";
    my $perl = (defined $ENV{PERL5LIB} ? "PERL5LIB='$ENV{PERL5LIB}'\nexport PERL5LIB\n" : '');
    my $teai = "'$^X' '-I$ROOT/lib' '$ROOT/bin/teai'";
    spew("$c->{bin}/teai", "#!/bin/sh\n$perl"
        . qq{if [ "\$1" = mcp ]; then exec $teai "\$@" 2>>'$c->{log}'; fi\nexec $teai "\$@"\n}, 0700);
    spew("$c->{bin}/teai-agent", "#!/bin/sh\nexec '$^X' '$ROOT/eg/teai-agent' \"\$@\"\n", 0700);
    spew($_, qq{PATH="\$HOME/.local/bin:\$PATH"\nexport PATH\n}) for "$T/.profile", "$T/.bashrc";
    spew("$T/probe.txt", "$PROBE\n");
    $c->{env} = {
        PATH => "$c->{bin}:$ENV{PATH}", LANG => $ENV{LANG} // 'C.UTF-8', TERM => 'xterm-256color',
        USER => scalar getpwuid($<), LOGNAME => scalar getpwuid($<), SHELL => $ENV{SHELL} // '/bin/sh',
        HOME => $T, XDG_CONFIG_HOME => "$T/.config", XDG_DATA_HOME => "$T/.local/share",
        XDG_STATE_HOME => "$T/.local/state", XDG_CACHE_HOME => "$T/.cache", XDG_RUNTIME_DIR => "$T/run",
        TMPDIR => "$T/tmp", TEAI_URL => $srv->url, TEAI_CONFIG => "$T/teai-config",
        %{ $cl->{env} // {} },
    };
    return $c;
}

sub start ($c, $argv) {
    spew("$c->{T}/start.sh", "exec " . join(' ', map { "'$_'" } @$argv) . "\n");
    my $pid = fork_child($c->{env}, ['tmux', '-L', $TMUX, '-f', '/dev/null', 'new-session', '-d', '-s', $c->{name},
        '-x', 200, '-y', 50, '-c', $c->{work}, "sh $c->{T}/start.sh"], dir => $c->{work}, out => "$c->{T}/tmux.out");
    my $st = finish($pid, 20);
    return defined $st && $st == 0;
}

sub armed ($c, $before) {
    my @new = grep { !$before->{$_} } waits($c->{T});
    return @new && grep({ $_ eq 'wait' } live($c->{sid})) ? { map { $_ => 1 } @new } : undef;
}

sub wake ($c, $n) {
    my $mark = -s $c->{log} // 0;
    my $word = "WAKE-$n-" . uc nonce();
    my ($rc, $out, $err) = teai($se, 'send', "session:$c->{sid}",
        "Wake test mail $n: print the word $word, then end your turn. Do not reply to this mail.");
    my ($seq) = $out =~ /\A(\d+)\n\z/ or return diag "send: $rc $out$err";
    my $t0 = time;
    my $read = until_ok($WAKE, sub {
        my $log = slurp($c->{log}) // '';
        length $log > $mark && substr($log, $mark) =~ m{^teai mcp: tools/call teai_inbox id=\S+ ok$}m && settled($c->{sid});
    }, 1);
    note sprintf '%s: mail %d (#%d) %s %.1f s after it was sent; the screen %s the word', $c->{name}, $n, $seq,
        $read ? 'read' : 'not read', time - $t0, index(screen($c), $word) >= 0 ? 'shows' : 'does not show';
    return $read;
}

sub show ($c) {
    diag "$c->{name} screen:\n" . screen($c);
    diag "$c->{name} mcp.log:\n" . tail($c->{log}, 2000);
    diag "$c->{name} teai-codex-wake:\n" . tail("$c->{T}/wake.out", 2000) if -e "$c->{T}/wake.out";
}

sub run_cli ($name, $cl) {
    my $c = home($name, $cl);
    my ($probe, $stdin) = $cl->{probe}->($c);
    $cl->{setup}->($c) or return [fail => $c];
    my $pst = finish(fork_child($c->{env}, $probe, dir => $c->{work}, stdin => $stdin ? "$c->{T}/probe.txt" : '/dev/null',
        out => "$c->{T}/probe.out"), 60);
    my $said = slurp("$c->{T}/probe.out") // '';
    return [skip => "$name did not answer a headless probe (not logged in?): " . (substr($said, -300) =~ s/\s+/ /gr)]
        unless defined $pst && $said =~ /\bOK\b/;
    return [run => $c];
}

sub quit ($c) {
    stable($c, 3, 60);
    tmux('send-keys', '-t', $c->{name}, '-l', '/quit');
    sleep 1;
    tmux('send-keys', '-t', $c->{name}, 'Enter');
    my $t0 = time;
    my $ended = until_ok(30, sub { !running($c) });
    ok $ended, "$c->{name}: the tmux session ends within 30 s of /quit" or show($c);
    note sprintf '%s: the tmux session ended %.1f s after /quit', $c->{name}, time - $t0 if $ended;
    if ($c->{wake}) {
        my $st = finish($c->{wake}, 30);
        is defined $st ? exit_code($st) : 'still running after 30 s', 0, 'codex: teai-codex-wake exited 0'
            or diag tail("$c->{T}/wake.out");
    }
    my $gone = until_ok(10, sub { !strays($c->{T}) });
    ok $gone, "$c->{name}: no process with the throwaway HOME within 10 s"
        or diag join "\n", map { "$_: " . (cmdline($_) =~ tr/\0/ /r) } strays($c->{T});
}

for my $name (@ALL) {
    next if %only && !$only{$name};
    my $cl = $CLI{$name};
    subtest $name => sub {
        plan skip_all => "$name is not on PATH" unless on_path($name);
        for my $cred (@{ $cl->{creds} // [] }) {
            plan skip_all => "no ~/$cred" unless -e "$REAL/$cred";
        }
        my ($what, $c) = @{ run_cli($name, $cl) };
        if ($what eq 'skip') {
            cleanup($_) for keys %home;
            plan skip_all => $c;
        }
        my $T = $c->{T};
        my $bail = sub { show($c); cleanup($T); return };
        if ($what eq 'fail') {
            fail("$name setup");
            diag tail("$T/setup.out");
            return $bail->();
        }
        my $t0 = time;
        ok start($c, $cl->{start}), "$name started in tmux" or return $bail->();
        $c->{sid} = until_ok(60, sub { session_of($name) });
        ok $c->{sid}, "$name joined a session" or return $bail->();
        my $mcp = until_ok(90, sub { grep { $_ eq 'mcp' } live($c->{sid}) });
        ok $mcp, "$name started teai mcp" or return $bail->();
        stable($c, 2, 30);
        note sprintf '%s: ready %.1f s after the start', $name, time - $t0;
        ok type($c, $cl->{prompt}), "$name: the first prompt reached the input box" or return $bail->();
        my $tp = time;
        if ($name eq 'codex') {
            my $uuid = until_ok(120, sub { screen($c) =~ /THREAD=($UUID)/ ? $1 : undef });
            ok $uuid, 'codex printed CODEX_THREAD_ID' or return $bail->();
            $c->{wake} = fork_child({ %{ $c->{env} }, TEAI_SESSION => $c->{sid}, TEAI_TEST_CODEX_POLL => 1 },
                [$^X, "$ROOT/eg/teai-codex-wake", '--thread', $uuid], dir => $c->{work}, out => "$T/wake.out");
        }
        my $armed = until_ok($ARM, sub { armed($c, {}) }, 1);
        ok $armed, "$name armed its wake" or return $bail->();
        note sprintf '%s: armed %.1f s after the prompt', $name, time - $tp;
        ok wake($c, 1), "$name wakes on the first mail" or return $bail->();
        my $tr = time;
        my $again = until_ok($ARM, sub { armed($c, $cl->{rearm} ? $armed : {}) }, 1);
        ok $again, "$name is armed again after the first wake" or return $bail->();
        note sprintf '%s: armed again %.1f s after the read', $name, time - $tr;
        ok wake($c, 2), "$name wakes on the second mail" or show($c);
        quit($c);
        ok !broken_links($T), "$name: the credential links still point at the real files";
        cleanup($T);
    };
}

done_testing;
