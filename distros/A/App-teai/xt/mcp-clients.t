use v5.36;
use lib 'lib', 't/lib';
use Test::More 0.96;

plan skip_all => 'set TEAI_MCP_CLIENTS=1 (or a list such as claude,kimi) to run agent CLIs against teai mcp; spends model quota'
    unless $ENV{TEAI_MCP_CLIENTS};

use Cwd ();
use Fcntl qw(O_WRONLY O_CREAT O_TRUNC O_NOFOLLOW);
use File::Path qw(make_path remove_tree);
use File::Temp qw(tempdir);
use JSON::PP ();
use POSIX qw(setsid WNOHANG);
use Time::HiRes qw(time sleep);
use TempNats;

my $RT = $ENV{XDG_RUNTIME_DIR};
plan skip_all => 'needs XDG_RUNTIME_DIR' unless defined $RT && -d $RT && -w _;

my $REAL = (getpwuid $<)[7];
my $ROOT = Cwd::getcwd();
my $WALL = 420;
my @TOOLS = qw(teai_whoami teai_send teai_ask teai_reply teai_inbox teai_message);
my @FORWARD = qw(TEAI_SESSION TEAI_URL TEAI_CONFIG XDG_RUNTIME_DIR);
my $JSON = JSON::PP->new->canonical;
our $TODO;
my %only = $ENV{TEAI_MCP_CLIENTS} eq '1' ? () : map { $_ => 1 } split /,/, $ENV{TEAI_MCP_CLIENTS};

die "unexpected quote in a path\n" if grep { /'/ } $^X, $ROOT, $RT, $ENV{PERL5LIB} // '';

my %CLIENT = (
    claude => {
        creds => ['.claude/.credentials.json'],
        argv => sub ($c) {
            my $cfg = $JSON->encode({ mcpServers => { teai => { type => 'stdio', command => $c->{server}, args => [] } } });
            ['claude', '-p', $c->{prompt}, '--restricted', '--strict-mcp-config', '--mcp-config', $cfg,
                '--tools', '', '--model', 'haiku', '--effort', 'low',
                '--allowedTools', join ',', map { "mcp__teai__$_" } @TOOLS];
        },
    },
    codex => {
        creds => ['.codex/auth.json'],
        stdin => 'prompt',
        argv => sub ($c) {
            ['codex', 'exec', '-s', 'read-only', '--skip-git-repo-check',
                '--disable', 'apps', '--disable', 'browser_use', '--disable', 'computer_use',
                '--disable', 'shell_tool', '--disable', 'unified_exec',
                '-c', 'web_search="disabled"', '-c', 'model_reasoning_effort="low"',
                '-c', qq{mcp_servers.teai.command="$c->{server}"}, '-c', 'mcp_servers.teai.args=[]',
                '-c', 'mcp_servers.teai.default_tools_approval_mode="approve"',
                '-c', 'mcp_servers.teai.env_vars=[' . join(',', map { qq{"$_"} } @FORWARD) . ']', '-'];
        },
    },
    kimi => {
        creds => ['.config/kimi/api_key'],
        env => { KIMI_LAST_SESSION => 0 },
        argv => sub ($c) {
            ['kimi', '-e', 'low', '--final', '--no-journal', '--tools', 'read_file',
                '--mcp', "teai=$c->{server}", '--mcp-tools', 'teai:' . join(',', @TOOLS), $c->{prompt}];
        },
    },
    agy => {
        creds => [],
        env => {
            AGY_CLI_DISABLE_AUTO_UPDATE => 'true',
            (defined $ENV{DBUS_SESSION_BUS_ADDRESS} ? (DBUS_SESSION_BUS_ADDRESS => $ENV{DBUS_SESSION_BUS_ADDRESS}) : ()),
        },
        stdin => 'prompt',
        setup => sub ($c) { setup_cmd($c, 'agy', 'mcp', 'add', 'teai', '--', $c->{server}) },
        argv => sub ($c) {
            ['agy', '--model', 'gemini-3.8-flash-low', '--print-timeout', '6m', '--disable-slash-commands',
                '--output-format', 'stream-json', '--settings', '{"permissions":{"allow":["mcp(*)"]}}'];
        },
    },
    muse => {
        creds => ['.config/muse/auth.json'],
        env => { MUSE_NO_AUTO_UPDATE => 1 },
        setup => sub ($c) {
            setup_cmd($c, 'muse', 'mcp', 'add', 'teai', '--user', '--', $c->{server}) or return 0;
            my $f = "$c->{T}/.config/muse/settings.json";
            my $s = $JSON->decode(slurp($f));
            $s->{mcpServers}{teai}{env} = { map { $_ => "\${$_:-}" } @FORWARD };
            spew($f, $JSON->encode($s));
            return 1;
        },
        argv => sub ($c) {
            ['muse', 'exec', '--model', 'muse-spark-1.3', '--reasoning-effort', 'low', '--no-foreign-personal-context',
                '--disable-shell', '--disable-write', '--disable-web-tools', '--approval-mode', 'never',
                '--trust-workspace', '--prompt-file', $c->{prompt_file}];
        },
    },
    grok => {
        creds => ['.grok/auth.json'],
        env => { map { ("GROK_CLAUDE_${_}_ENABLED" => 'false') } qw(AGENTS RULES SKILLS MCPS HOOKS) },
        setup => sub ($c) {
            spew("$c->{T}/.grok/config.toml", qq{[mcp_servers.teai]\ncommand = "$c->{server}"\nargs = []\n});
            spew("$c->{T}/.grok/sandbox.toml",
                qq{[profiles.teai]\nextends = "read-only"\nrestrict_network = false\nread_write = ["$c->{T}/run/teai", "$c->{T}/log"]\n});
            return 1;
        },
        argv => sub ($c) {
            ['grok', '-m', 'grok-4.7', '--reasoning-effort', 'low', '--sandbox', 'teai', '--disable-web-search',
                '--tools', 'read_file', '--no-subagents', '--no-memory',
                (map { ('--allow', "MCPTool(teai__$_)") } @TOOLS), '--prompt-file', $c->{prompt_file}];
        },
    },
);

die "unknown client $_\n" for grep { !$CLIENT{$_} } sort keys %only;

sub slurp ($f) { open my $fh, '<', $f or die "$f: $!\n"; local $/; <$fh> }
sub spew ($f, $s) {
    sysopen my $fh, $f, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0600 or die "$f: $!\n";
    print $fh $s;
    close $fh or die "$f: $!\n";
}
sub tail ($f, $n = 3000) { return '' unless -e $f; my $s = slurp($f); length $s > $n ? substr($s, -$n) : $s }

sub on_path ($cmd) { (grep { -x "$_/$cmd" && !-d _ } split /:/, $ENV{PATH} // '')[0] }

my %live;
my $srv;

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

sub cleanup ($T) {
    my $pg = delete $live{$T};
    kill 'KILL', -$pg if $pg;
    my $t = time + 5;
    while (my @p = strays($T)) {
        kill 'KILL', @p;
        last if time > $t;
        sleep 0.1;
    }
    remove_tree($T) if $T =~ m{\A\Q$RT\E/teai-xt-\w+\.\w{6}\z} && -d $T && !-l $T;
}

my %EXIT = (HUP => 129, INT => 130, PIPE => 141, TERM => 143);
for my $sig (keys %EXIT) {
    $SIG{$sig} = sub { cleanup($_) for keys %live; $srv->stop if $srv; POSIX::_exit($EXIT{$sig}) };
}
END { cleanup($_) for keys %live }

sub child ($c, $argv, $stdin, $out) {
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        setsid();
        chdir "$c->{T}/work" or POSIX::_exit(126);
        %ENV = %{ $c->{env} };
        open STDIN, '<', $stdin or POSIX::_exit(125);
        open STDOUT, '>>', $out or POSIX::_exit(125);
        open STDERR, '>&', \*STDOUT or POSIX::_exit(125);
        { no warnings 'exec'; exec { $argv->[0] } @$argv; }
        POSIX::_exit(127);
    }
    $live{ $c->{T} } = $pid;
    return $pid;
}

sub reap ($pid, $secs) {
    my $t = time + $secs;
    while (time < $t) {
        return $? if waitpid($pid, WNOHANG) == $pid;
        sleep 0.2;
    }
    kill 'TERM', -$pid;
    sleep 3;
    kill 'KILL', -$pid;
    waitpid $pid, 0;
    return undef;
}

sub setup_cmd ($c, @argv) {
    my $st = reap(child($c, \@argv, '/dev/null', "$c->{T}/setup.out"), 60);
    return defined $st && $st == 0;
}

$srv = TempNats->start;
my $base = $srv->env;
my ($rc, $out, $err) = teai($base, 'init');
is $rc, 0, 'init' or BAIL_OUT("init: $err");
($rc, $out, $err) = teai($base, 'join', '--agent', 'shell');
my ($lead) = $out =~ /\Aexport TEAI_SESSION=(\S+)\n\z/ or BAIL_OUT("join: $out$err");
my $le = $srv->env(TEAI_SESSION => $lead);

my $PROMPT = 'You have teai mail tools from the MCP server named teai. Do exactly this: '
    . '1. Call teai_inbox once, with no arguments. '
    . '2. Its result holds one message of kind ask whose body contains a token starting with teai-xt-. '
    . "Call teai_reply once, with seq set to that message's seq and body set to that token, exactly. "
    . 'Call no other tool. 3. Then answer with the single word done.';

sub nonce () { 'teai-xt-' . join '', map { ('a' .. 'z', 0 .. 9)[rand 36] } 1 .. 12 }

for my $name (qw(claude codex kimi agy muse grok)) {
    next if %only && !$only{$name};
    my $cl = $CLIENT{$name};
    subtest $name => sub {
        plan skip_all => "$name is not on PATH" unless on_path($name);
        for my $cred (@{ $cl->{creds} }) {
            plan skip_all => "no ~/$cred" unless -e "$REAL/$cred";
        }
        local $TODO = $cl->{todo};

        ($rc, $out, $err) = teai($le, 'session', 'new', '--agent', $name);
        my ($sid) = $out =~ /\A(\S+)\n\z/ or return fail("session new: $out$err");
        my ($thread, $token) = ("xt-$name", nonce());
        ($rc, $out, $err) = teai($le, 'ask', "session:$sid", '--thread', $thread, '--async', "Token for the acceptance test: $token");
        my ($seq) = $out =~ /\A(\d+)\n\z/ or return fail("ask: $out$err");

        my $T = tempdir("teai-xt-$name.XXXXXX", DIR => $RT);
        chmod 0700, $T;
        $live{$T} = 0;
        make_path((map { "$T/$_" } qw(.config/teai .local/share .local/state .cache work run/teai log tmp)), { mode => 0700 });
        my %links;
        for my $cred (@{ $cl->{creds} }) {
            (my $dir = "$T/$cred") =~ s{/[^/]+\z}{};
            make_path($dir, { mode => 0700 });
            symlink "$REAL/$cred", "$T/$cred" or die "symlink $T/$cred: $!\n";
            $links{"$T/$cred"} = "$REAL/$cred";
        }
        spew($_, "url = " . $srv->url . "\n") for "$T/teai-config", "$T/.config/teai/config";
        spew("$T/prompt.txt", "$PROMPT\n");
        my $server = "$T/teai-mcp";
        spew($server, "#!/bin/sh\n"
            . (defined $ENV{PERL5LIB} ? "PERL5LIB='$ENV{PERL5LIB}'\nexport PERL5LIB\n" : '')
            . "exec '$^X' '-I$ROOT/lib' '$ROOT/bin/teai' mcp 2>>'$T/log/mcp.log'\n");
        chmod 0700, $server;

        my $c = {
            T => $T, server => $server, prompt => $PROMPT, prompt_file => "$T/prompt.txt",
            env => {
                PATH => $ENV{PATH}, LANG => $ENV{LANG} // 'C.UTF-8', TERM => 'dumb',
                USER => scalar getpwuid($<), LOGNAME => scalar getpwuid($<), SHELL => $ENV{SHELL} // '/bin/sh',
                HOME => $T, XDG_CONFIG_HOME => "$T/.config", XDG_DATA_HOME => "$T/.local/share",
                XDG_STATE_HOME => "$T/.local/state", XDG_CACHE_HOME => "$T/.cache", XDG_RUNTIME_DIR => "$T/run",
                TMPDIR => "$T/tmp", TEAI_SESSION => $sid, TEAI_URL => $srv->url, TEAI_CONFIG => "$T/teai-config",
                %{ $cl->{env} // {} },
            },
        };
        if ($cl->{setup} && !$cl->{setup}->($c)) {
            fail("$name setup") or diag tail("$T/setup.out");
            return cleanup($T);
        }

        my $t0 = time;
        my $pid = child($c, $cl->{argv}->($c), ($cl->{stdin} // '') eq 'prompt' ? $c->{prompt_file} : '/dev/null', "$T/client.out");
        my $st = reap($pid, $WALL);
        my $took = time - $t0;
        kill 'KILL', -$pid;
        $live{$T} = 0;
        note sprintf '%s: %s after %.0f s', $name,
            defined $st ? 'exit ' . ($st & 127 ? 'signal ' . ($st & 127) : $st >> 8) : "killed at the $WALL s limit", $took;

        ($rc, $out, $err) = teai($le, 'log', '--thread', $thread, '--json');
        my @replies = grep {
            $_->{kind} eq 'reply' && ($_->{re} // 0) == $seq && $_->{from} eq $sid && index($_->{body}, $token) >= 0
        } map { $JSON->decode($_) } grep { length } split /\n/, $out;
        ok @replies, "$name replied to #$seq with the token through MCP"
            or diag "log: $out$err\nclient output:\n" . tail("$T/client.out");

        my $log = tail("$T/log/mcp.log", 1e6);
        my @logged = (
            like($log, qr{^teai mcp: tools/call teai_inbox id=\S+ ok$}m, "$name: server logged teai_inbox"),
            like($log, qr{^teai mcp: tools/call teai_reply id=\S+ ok$}m, "$name: server logged teai_reply"),
        );
        diag "server log:\n$log" if grep { !$_ } @logged;

        ($rc, $out, $err) = teai($srv->env(TEAI_SESSION => $sid), 'pending');
        is $out, "0\n", "$name: the ask was acknowledged" or diag $err;

        for my $l (sort keys %links) {
            ok -l $l && readlink($l) eq $links{$l}, "$name: $l still links to the real file";
        }
        my $t = time + 10;
        sleep 0.2 while strays($T) && time < $t;
        my @left = strays($T);
        is "@left", '', "$name: no process left with the throwaway HOME";
        cleanup($T);
    };
}

done_testing;
