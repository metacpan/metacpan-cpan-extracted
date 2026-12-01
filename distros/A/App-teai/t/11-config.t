use v5.36;
use lib 'lib';
use Test::More 0.96;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use POSIX ();
use Time::HiRes qw(sleep);
use App::teai::Config;

sub dies :prototype(&) ($c) { eval { $c->(); 1 } ? undef : $@ }

my $tmp = tempdir(CLEANUP => 1);
delete @ENV{grep /^TEAI_/, keys %ENV};
delete $ENV{XDG_CONFIG_HOME};
$ENV{HOME} = $tmp;
$ENV{XDG_RUNTIME_DIR} = "$tmp/run";
$ENV{TEAI_CONFIG} = "$tmp/config";

sub wr ($f, $c) { open my $fh, '>', $f or die "$f: $!"; print $fh $c; close $fh }

wr "$tmp/config", "# c\nurl = tls://hub.example:4443\npassword = s3\ntls_ca = /x/ca.pem\n";
chmod 0600, "$tmp/config";
my $c = App::teai::Config::load();
is $c->{host}, 'hub.example'; is $c->{port}, 4443; ok $c->{tls};
is $c->{pass}, 's3'; is $c->{tls_ca}, '/x/ca.pem'; is $c->{url}, 'tls://hub.example:4443';

{
    local $ENV{TEAI_URL} = 'nats://10.0.0.1:4222';
    my $o = App::teai::Config::load();
    is $o->{host}, '10.0.0.1'; ok !$o->{tls}; is $o->{port}, 4222;
}

wr "$tmp/config", "";
is App::teai::Config::load()->{url}, 'nats://127.0.0.1:4222';
wr "$tmp/config", "url = http://x\n";
is App::teai::Err::code(dies { App::teai::Config::load() }), 2;
wr "$tmp/config", "colour = red\n";
is App::teai::Err::code(dies { App::teai::Config::load() }), 2;

make_path "$tmp/a/.teai", "$tmp/a/b/c";
wr "$tmp/a/.teai/id", "Proj-1\n";
is App::teai::Config::project("$tmp/a/b/c"), 'Proj-1';
is App::teai::Config::project("$tmp/a/b/c"), 'Proj-1';
make_path "$tmp/z";
{
    local $ENV{TEAI_PROJECT} = 'P2';
    is App::teai::Config::project("$tmp/z"), 'P2';
    local $ENV{TEAI_PROJECT} = 'bad.id';
    my $e = dies { App::teai::Config::project("$tmp/z") };
    is App::teai::Err::code($e), 2;
    is App::teai::Err::msg($e), "invalid project id 'bad.id'";
}
is App::teai::Config::project("$tmp/z"), undef;

is App::teai::Config::role(), undef;
{ local $ENV{TEAI_ROLE} = 'rev'; is App::teai::Config::role(), 'rev'; }
{ local $ENV{TEAI_ROLE} = 'a b'; is App::teai::Err::code(dies { App::teai::Config::role() }), 2; }

my $e = dies { App::teai::Config::session() };
is App::teai::Err::code($e), 2;
is App::teai::Err::msg($e), "no session: run 'teai join' and export TEAI_SESSION";
{ local $ENV{TEAI_SESSION} = 'codex-abc'; is App::teai::Config::session(), 'codex-abc'; }

like App::teai::Config::new_session_id('codex'), qr/\Acodex-[a-z0-9]{10}\z/;
is App::teai::Config::agent_of('codex-ab'), 'codex';
is App::teai::Err::code(dies { App::teai::Config::new_session_id('gpt') }), 2;

sub warns ($c) { my @w; local $SIG{__WARN__} = sub { push @w, @_ }; $c->(); @w }

{
    local $ENV{TEAI_CONFIG} = "$tmp/nope";
    my $e = dies { App::teai::Config::load() };
    is App::teai::Err::code($e), 2, 'TEAI_CONFIG missing fails';
    like App::teai::Err::msg($e), qr/\Acannot read TEAI_CONFIG \Q$tmp\E\/nope: /;
    local $ENV{TEAI_CONFIG} = '';
    local $ENV{HOME} = "$tmp/nohome";
    ok !dies { App::teai::Config::load() }, 'empty TEAI_CONFIG is unset';
}

SKIP: {
    skip 'root reads anything', 2 if $< == 0;
    wr "$tmp/unread", "url = nats://h:1\n"; chmod 0000, "$tmp/unread";
    local $ENV{TEAI_CONFIG} = "$tmp/unread";
    my $e = dies { App::teai::Config::load() };
    is App::teai::Err::code($e), 2;
    like App::teai::Err::msg($e), qr/unread/;
    make_path "$tmp/h2/.config/teai"; wr "$tmp/h2/.config/teai/config", "";
    chmod 0000, "$tmp/h2/.config/teai/config";
    local $ENV{TEAI_CONFIG} = ''; local $ENV{HOME} = "$tmp/h2";
    $e = dies { App::teai::Config::load() };
    is App::teai::Err::code($e), 2, 'unreadable default fails';
    chmod 0600, "$tmp/h2/.config/teai/config";
}

{
    local $ENV{TEAI_CONFIG} = ''; local $ENV{HOME} = "$tmp/h3";
    make_path "$tmp/h3", "$tmp/xdg/teai";
    is App::teai::Config::load()->{port}, 4222, 'missing default is fine';
    wr "$tmp/xdg/teai/config", "url = nats://xdg.example:4333\n"; chmod 0600, "$tmp/xdg/teai/config";
    local $ENV{XDG_CONFIG_HOME} = "$tmp/xdg";
    is App::teai::Config::load()->{host}, 'xdg.example', 'XDG_CONFIG_HOME';
    local $ENV{XDG_CONFIG_HOME} = 'rel';
    is App::teai::Config::load()->{host}, '127.0.0.1', 'relative XDG_CONFIG_HOME ignored';
}

{
    wr "$tmp/wide", "url = nats://h:1\n"; chmod 0644, "$tmp/wide";
    local $ENV{TEAI_CONFIG} = "$tmp/wide";
    my @w = warns sub { App::teai::Config::load() };
    is_deeply \@w, ["teai: $tmp/wide is readable by others\n"], 'group/other readable warns';
    chmod 0600, "$tmp/wide"; local $ENV{TEAI_CONFIG} = "$tmp/wide";
    wr "$tmp/own", "url = nats://h:1\n"; chmod 0600, "$tmp/own";
    $ENV{TEAI_CONFIG} = "$tmp/own";
    is_deeply [warns sub { App::teai::Config::load() }], [], '0600 is silent';
}

{
    local $ENV{TEAI_URL} = '';
    local $ENV{TEAI_CONFIG} = "$tmp/own";
    is App::teai::Config::load()->{host}, 'h', 'empty TEAI_URL is unset';
    wr "$tmp/bad", "url = nats://h:1\n\nwhat\n"; chmod 0600, "$tmp/bad";
    local $ENV{TEAI_CONFIG} = "$tmp/bad";
    like App::teai::Err::msg(dies { App::teai::Config::load() }), qr/\A\Q$tmp\E\/bad:3: /, 'parse error names file:line';
    local $ENV{TEAI_CONFIG} = "$tmp/own";
    for my $u (qw(nats://h:0 nats://h:65536 nats://h:99999)) {
        local $ENV{TEAI_URL} = $u;
        is App::teai::Err::code(dies { App::teai::Config::load() }), 2, "bad port $u";
    }
    local $ENV{TEAI_URL} = 'nats://h:65535'; is App::teai::Config::load()->{port}, 65535;
    local $ENV{TEAI_URL} = 'nats://[::1]:4222';
    my $c6 = App::teai::Config::load();
    is $c6->{host}, '::1'; is $c6->{port}, 4222;
    local $ENV{TEAI_URL} = 'tls://[fe80::1]'; is App::teai::Config::load()->{host}, 'fe80::1';
}

make_path "$tmp/pi/.teai";
wr "$tmp/pi/.teai/id", "X\n";
SKIP: {
    skip 'root reads anything', 2 if $< == 0;
    chmod 0000, "$tmp/pi/.teai/id";
    local $ENV{TEAI_PROJECT} = 'Fallback';
    my $e = dies { App::teai::Config::project("$tmp/pi") };
    is App::teai::Err::code($e), 2, 'unreadable .teai/id fails';
    like App::teai::Err::msg($e), qr/\Q$tmp\E\/pi\/\.teai\/id/;
    chmod 0600, "$tmp/pi/.teai/id";
}

{
    make_path "$tmp/cdir";
    for my $set (qw(TEAI_CONFIG)) {
        local $ENV{TEAI_CONFIG} = "$tmp/cdir";
        my $e = dies { App::teai::Config::load() };
        is App::teai::Err::code($e), 2, "directory config fails";
        like App::teai::Err::msg($e), qr/\Q$tmp\E\/cdir/;
    }
    make_path "$tmp/h4/.config/teai/config";
    local $ENV{TEAI_CONFIG} = ""; local $ENV{HOME} = "$tmp/h4";
    is App::teai::Err::code(dies { App::teai::Config::load() }), 2, "directory default config fails";
}

{
    local $ENV{TEAI_PROJECT} = '';
    my $p = 'x';
    ok !dies { $p = App::teai::Config::project("$tmp/z") }, 'empty TEAI_PROJECT is accepted';
    is $p, undef, 'empty TEAI_PROJECT is unset';
    local $ENV{TEAI_ROLE} = '';
    my $r = 'x';
    ok !dies { $r = App::teai::Config::role() }, 'empty TEAI_ROLE is accepted';
    is $r, undef, 'empty TEAI_ROLE is unset';
}

{
    local $ENV{TEAI_CONFIG} = '/dev/null';
    is_deeply [warns sub { App::teai::Config::load() }], [], 'no warning for a device';
    wr "$tmp/gw", "url = nats://h:1\n"; chmod 0620, "$tmp/gw";
    local $ENV{TEAI_CONFIG} = "$tmp/gw";
    is_deeply [warns sub { App::teai::Config::load() }], [], 'no warning for group-write only';
    chmod 0640, "$tmp/gw";
    local $ENV{TEAI_CONFIG} = "$tmp/gw";
    is_deeply [warns sub { App::teai::Config::load() }], ["teai: $tmp/gw is readable by others\n"], 'group-read warns';
}

{
    make_path "$tmp/pd/.teai", "$tmp/pd/sub/.teai/id";
    wr "$tmp/pd/.teai/id", "Outer\n";
    my $e = dies { App::teai::Config::project("$tmp/pd/sub") };
    is App::teai::Err::code($e), 2, '.teai/id that is a directory fails';
    like App::teai::Err::msg($e), qr/\Acannot read \Q$tmp\E\/pd\/sub\/\.teai\/id: /, 'names it';
}
SKIP: {
    skip 'root searches anything', 2 if $< == 0;
    make_path "$tmp/ps/.teai", "$tmp/ps/sub/.teai";
    wr "$tmp/ps/.teai/id", "Outer\n";
    chmod 0600, "$tmp/ps/sub/.teai";
    my $e = dies { App::teai::Config::project("$tmp/ps/sub") };
    chmod 0700, "$tmp/ps/sub/.teai";
    is App::teai::Err::code($e), 2, 'unsearchable .teai fails';
    like App::teai::Err::msg($e), qr/\Acannot read \Q$tmp\E\/ps\/sub\/\.teai\/id: /, 'names it';
}
{
    make_path "$tmp/pf/sub";
    wr "$tmp/pf/sub/.teai", "not a dir\n";
    local $ENV{TEAI_PROJECT} = 'P3';
    is App::teai::Config::project("$tmp/pf/sub"), 'P3', 'a .teai file is not a project marker';
}

my $rd = App::teai::Config::runtime_dir();
is $rd, "$tmp/run/teai"; is((stat $rd)[2] & 07777, 0700);
chmod 0755, $rd;
is App::teai::Config::runtime_dir(), $rd; is((stat $rd)[2] & 07777, 0700, 'mode fixed');
{
    local $ENV{XDG_RUNTIME_DIR} = "$tmp/runsym";
    make_path "$tmp/real", "$tmp/runsym"; symlink "$tmp/real", "$tmp/runsym/teai" or die;
    my $e = dies { App::teai::Config::runtime_dir() };
    is App::teai::Err::code($e), 3, 'symlinked runtime dir';
    is App::teai::Err::msg($e), "unsafe runtime dir $tmp/runsym/teai";
    local $ENV{XDG_RUNTIME_DIR} = "$tmp/runfile"; make_path "$tmp/runfile"; wr "$tmp/runfile/teai", "x";
    is App::teai::Err::code(dies { App::teai::Config::runtime_dir() }), 3, 'not a directory';
}
SKIP: {
    skip 'root owns everything', 1 if $< == 0;
    is App::teai::Err::code(dies { App::teai::Config::_safe_dir("/usr") }), 3, 'foreign owner';
}

my $ready = "$tmp/ready";
pipe my $rel_r, my $rel_w or die;
my $pid = fork // die;
if (!$pid) {
    close $rel_w;
    my $rc = 9;
    eval {
        my $fh = App::teai::Config::reader_lock("s1") or die "no lock";
        wr $ready, "x";
        my $buf; read $rel_r, $buf, 1;
        $rc = 0;
    };
    POSIX::_exit($rc);
}
close $rel_r;
my $deadline = time + 20;
sleep 0.05 until -e $ready || time > $deadline;
ok -e $ready, "child holds lock" or do { kill "KILL", $pid; waitpid $pid, 0; done_testing; exit 1 };
ok !defined App::teai::Config::reader_lock("s1", 1), "locked by child";
close $rel_w;
waitpid $pid, 0;
my $fh = App::teai::Config::reader_lock('s1', 1);
ok $fh, 'free after child exit';

{
    pipe my $hr, my $hw or die;
    my $holder = fork // die;
    if (!$holder) {
        close $hr;
        my $l = App::teai::Config::reader_lock("eintr") or POSIX::_exit(9);
        syswrite $hw, "x";
        sleep 1.5;
        POSIX::_exit(0);
    }
    close $hw;
    my $b;
    sysread($hr, $b, 1) or die "holder did not lock";
    my $hit = 0;
    local $SIG{ALRM} = sub { $hit++ };
    Time::HiRes::alarm(0.3);
    my $got = App::teai::Config::reader_lock("eintr");
    Time::HiRes::alarm(0);
    waitpid $holder, 0;
    ok $hit, "signal arrived during flock";
    ok $got, "blocking reader_lock survives EINTR";
}

done_testing;
