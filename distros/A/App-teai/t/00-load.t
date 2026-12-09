use v5.36;
use lib 'lib';
use Test::More 0.96;
use File::Temp qw(tempdir);
use IO::Socket::INET;
use Time::HiRes qw(time);

use_ok('App::teai');
use_ok('App::teai::Err');
use_ok('App::teai::MCP::Tools');
use_ok('App::teai::Hook');
use_ok($_) for qw(App::teai::Session App::teai::Lead App::teai::Address App::teai::Round);
{
    local @INC = (sub ($self, $file) { die "no Feersum\n" if $file eq 'Feersum.pm'; return }, @INC);
    use_ok($_) for qw(App::teai::Dash App::teai::Dash::Sessions App::teai::Dash::Mail
        App::teai::Dash::Threads App::teai::Dash::Rounds);
    ok !$INC{'Feersum.pm'}, 'App::teai::Dash and its pages load without Feersum';
}

sub dies :prototype(&) ($c) { eval { $c->(); 1 } ? undef : $@ }

my $tmp = tempdir(CLEANUP => 1);

sub run_out (@args) {
    my $out = "$tmp/stdout";
    open my $sv, ">&", \*STDOUT or die $!;
    open STDOUT, ">", $out or die $!;
    my ($rc, $err) = run_capture(@args);
    open STDOUT, ">&", $sv or die $!;
    open my $in, "<", $out or die $!;
    my $text = do { local $/; <$in> };
    close $in;
    unlink $out;
    return ($rc, $text, $err);
}

sub run_capture (@args) {
    my $file = "$tmp/stderr";
    open my $save, '>&', \*STDERR or die $!;
    open STDERR, '>', $file or die $!;
    my $rc = App::teai::run(@args);
    open STDERR, '>&', $save or die $!;
    open my $in, '<', $file or die $!;
    my $err = do { local $/; <$in> };
    close $in;
    unlink $file;
    return ($rc, $err);
}

my @cmds = qw(init join session send ask reply inbox pending wait log exec lock mcp hook round who dash);

for my $args ([], ["help"], ["--help"], ["-h"]) {
    my $out = "$tmp/stdout";
    open my $sv, ">&", \*STDOUT or die $!;
    open STDOUT, ">", $out or die $!;
    my ($rc, $err) = run_capture(@$args);
    open STDOUT, ">&", $sv or die $!;
    open my $in, "<", $out or die $!;
    my $text = do { local $/; <$in> };
    close $in;
    unlink $out;
    my $shown = @$args ? $text : $err;
    is $rc, (@$args ? 0 : 2), "usage exit: " . (join(" ", @$args) || "no args");
    like $shown, qr/usage/, "usage line";
    like $shown, qr/\b\Q$_\E\b/, "usage names $_" for @cmds;
    is $err, "", "help prints nothing on stderr" if @$args;
}

{
    my ($rc, $out, $err) = run_out("help");
    like $out, qr/^usage: teai <init\|join\|.*\|dash> \[args\]\n\n  init  +create the stream/, "help starts with the usage line and the table";
    like $out, qr/^  session new  +create a session for someone else$/m, "help lists a subcommand";
    like $out, qr/^  round collect  +print the newest reply of each member$/m, "help lists a round subcommand";
    like $out, qr/\n\nteai help COMMAND shows its synopsis; the manual is perldoc App::teai\n\z/, "help ends with the pointer";
    my $cols = () = $out =~ /^  \S.*?  +\S/mg;
    is $cols, 25, "one line per command";

    for my $case ([ [qw(help send)], "send" ], [ [qw(send --help)], "send" ], [ [qw(send -h)], "send" ],
        [ [qw(session new -h)], "session new" ], [ [qw(round collect --help)], "round collect" ],
        [ [qw(help session new)], "session new" ], [ [qw(round start -h)], "round start" ]) {
        ($rc, $out, $err) = run_out(@{ $case->[0] });
        is_deeply [ $rc, $err ], [ 0, "" ], "@{ $case->[0] }: exit 0, stdout only";
        like $out, qr/\A(?:usage: teai \Q$case->[1]\E\b[^\n]*\n)\S[^\n]*\n\z/, "@{ $case->[0] }: one synopsis and a summary";
    }
    ($rc, $out, $err) = run_out(qw(help send));
    is $out, "usage: teai send session:ID|live:P|role:P/R|project:P [--thread T] [BODY|-]\nsend a message\n", "help send";
    ($rc, $out, $err) = run_out(qw(session -h));
    like $out, qr/\Ausage: teai session new .*\nusage: teai session list \[--json\]\n.*usage: teai session rm \[--self\] \[--force\] ID\.\.\.\n\n  session new  +create/s, "session -h lists every subcommand";
    for my $args ([qw(help nope)], [qw(help session foo)]) {
        ($rc, $out, $err) = run_out(@$args);
        is_deeply [ $rc, $out, $err ], [ 2, "", "teai: unknown command '@$args[1..$#$args]'\n" ], "@$args: unknown command";
    }
}

{
    my $usage = "teai: usage: teai help [COMMAND [SUBCOMMAND]]\n";
    for my $args ([qw(help round start x)], [qw(help session new -h)]) {
        my ($rc, $out, $err) = run_out(@$args);
        is_deeply [ $rc, $out, $err ], [ 2, "", $usage ], "@$args: too many words";
    }
    for my $args ([qw(help help)], [qw(help --help)]) {
        my ($rc, $out, $err) = run_out(@$args);
        is_deeply [ $rc, $out, $err ], [ 2, "", "teai: unknown command '$args->[1]'\n" ], "@$args: unknown command";
    }
    for my $args ([qw(reply --help)], [qw(reply -h)], [qw(exec --session S --help)], [qw(help hook)]) {
        my ($rc, $out, $err) = run_out(@$args);
        is_deeply [ $rc, $err ], [ 0, "" ], "@$args: help";
        like $out, qr/\Ausage: teai (?:reply|exec|hook)\b/, "@$args: prints a synopsis";
    }
}

{
    my @seen;
    no warnings "once";
    local *App::teai::cmd_exec = sub ($args) { @seen = @$args; 0 };
    local *App::teai::cmd_lock = sub ($args) { @seen = @$args; 0 };
    local *App::teai::cmd_reply = sub ($args) { @seen = @$args; 0 };
    local *App::teai::cmd_hook = sub ($args) { @seen = @$args; 0 };
    for my $args ([qw(reply 1 --help)], [qw(hook --help)], [qw(exec --session S echo --help)], [qw(exec --session S -- echo --help)], [qw(lock --wait 1 -- echo -h)], [qw(lock echo --help)]) {
        @seen = ();
        my ($rc, $out, $err) = run_out(@$args);
        is_deeply [ $rc, $out, $err, \@seen ], [ 0, "", "", [ @$args[1..$#$args] ] ], "@$args: not taken as help";
    }
}

{
    my ($rc, $err) = run_capture("session", "new", "--bogus");
    is $rc, 2, "session new usage error exits 2";
    like $err, qr/usage: teai session new \[--agent AGENT\]/, "names session new";
    ($rc, $err) = run_capture("join", "--bogus");
    like $err, qr/usage: teai join \[--agent AGENT\]/, "names join";
    ($rc, $err) = run_capture("init", "junk");
    is $rc, 2, "init with arguments exits 2";
    like $err, qr/^teai: usage: teai init$/m, "init usage";
}

{
    my $hole = IO::Socket::INET->new(Listen => 1, LocalAddr => '127.0.0.1', LocalPort => 0) or die "listen: $!";
    local $ENV{TEAI_URL} = 'nats://127.0.0.1:' . $hole->sockport;
    local @ENV{qw(HOME XDG_CONFIG_HOME)} = ($tmp, $tmp);
    delete local $ENV{TEAI_CONFIG};
    delete local @ENV{qw(TEAI_PROJECT TEAI_ROLE)};
    for my $cmd (['join'], ['session', 'new']) {
        my $t0 = time;
        my ($rc, $err) = run_capture(@$cmd, '--agent', 'bogus');
        is $rc, 2, "@$cmd: an unknown agent exits 2";
        is $err, "teai: unknown agent 'bogus'\n", "@$cmd: names the agent";
        cmp_ok time - $t0, '<', 1, "@$cmd: refused before connecting";
    }
    for my $case ([ [ 'join', '--role', 'a.b' ], "invalid role 'a.b'" ],
        [ [ 'session', 'new', '--project', 'a.b' ], "invalid project id 'a.b'" ],
        [ [ 'join', '--project', 'a.b', '--role', 'r' ], "invalid project id 'a.b'" ],
        [ [ 'session', 'new', '--role', 'x y' ], "invalid role 'x y'" ],
        [ [ 'who', '--agent', 'bogus' ], "unknown agent 'bogus'" ],
        [ [ 'who', '--project', 'a.b' ], "invalid project id 'a.b'" ],
        [ [ 'who', '--role', 'a.b' ], "invalid role 'a.b'" ]) {
        my $t0 = time;
        my ($rc, $err) = run_capture(@{ $case->[0] });
        is_deeply [ $rc, $err ], [ 2, "teai: $case->[1]\n" ], "@{ $case->[0] }: exit 2";
        cmp_ok time - $t0, '<', 1, "@{ $case->[0] }: refused before connecting";
    }
    {
        local $ENV{TEAI_ROLE} = 'a.b';
        my $t0 = time;
        my ($rc, $err) = run_capture('join');
        is_deeply [ $rc, $err ], [ 2, "teai: invalid role 'a.b'\n" ], 'join with an invalid TEAI_ROLE: exit 2';
        cmp_ok time - $t0, '<', 1, 'refused before connecting';
    }
    my ($rc, $err) = run_capture('inbox', '--bogus');
    is $rc, 2, 'unknown option exits 2';
    like $err, qr/^teai: Unknown option: bogus$/m, 'Getopt warning carries the teai: prefix';
    ($rc, $err) = run_capture('lock', '--bogus', '--', 'true');
    is $rc, 2, 'unknown lock option exits 2';
    like $err, qr/^teai: Unknown option: bogus$/m, 'a configured parser warning carries the prefix too';
}

{
    my ($rc, $err) = run_capture('nope');
    is $rc, 2, 'unknown command exit';
    like $err, qr/^teai: unknown command 'nope'$/m, 'unknown command message';
}

{
    local *App::teai::cmd_init = sub { die "boom at lib/x.pm line 3.\n" };
    my ($rc, $err) = run_capture('init');
    is $rc, 3, 'plain die exits 3';
    is $err, "teai: boom\n", 'plain die message stripped';
}

{
    local *App::teai::cmd_init = sub { App::teai::Err::fail(4, 'busy') };
    my ($rc, $err) = run_capture('init');
    is $rc, 4, 'Err code returned';
    is $err, "teai: busy\n", 'Err message printed';
}

{
    local *App::teai::cmd_init = sub ($args) { is_deeply $args, ['a', 'b'], 'args passed'; 0 };
    my ($rc) = run_capture('init', 'a', 'b');
    is $rc, 0, 'handler exit returned';
}

{
    my $e = dies { App::teai::Err::fail(2, 'x') };
    isa_ok $e, 'App::teai::Err';
    is App::teai::Err::code($e), 2, 'code';
    is App::teai::Err::msg($e), 'x', 'msg';
}

{
    no warnings 'once';
    local *App::teai::cmd_send = sub { App::teai::Err::fail(2, 'not implemented') };
    my ($rc, $err) = run_capture('send');
    is $rc, 2, 'stub exits 2';
    like $err, qr/not implemented/, 'stub message';
}

is $App::teai::VERSION, '0.09', 'version';
for my $name (qw(Address Bus Config Dash Dash::Mail Dash::Rounds Dash::Sessions Dash::Threads Err Exec Hook
    Lead Lock MCP MCP::Tools Presence Round Session Wire)) {
    my $module = "App::teai::$name";
    my $file = ($module =~ s{::}{/}gr) . '.pm';
    require $file;
    is $module->VERSION, '0.09', "$module version";
}

done_testing;
