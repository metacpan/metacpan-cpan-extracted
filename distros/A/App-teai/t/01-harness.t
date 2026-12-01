use v5.36;
use lib 'lib', 't/lib';
use Test::More 0.96;
use POSIX ();
use File::Temp ();
use Time::HiRes ();
my $polls;
BEGIN { *CORE::GLOBAL::waitpid = sub :prototype($$) { $polls++ if $_[1]; CORE::waitpid($_[0], $_[1]) } }
use TempNats;

sub idle_child () {
    pipe my ($in_r, $in_w) or die "pipe: $!";
    pipe my ($out_r, $out_w) or die "pipe: $!";
    pipe my ($err_r, $err_w) or die "pipe: $!";
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        close $_ for $in_r, $in_w, $out_r, $out_w, $err_r, $err_w;
        sleep 30;
        POSIX::_exit(0);
    }
    close $_ for $in_r, $out_w, $err_w;
    bless { pid => $pid, in => $in_w, out => $out_r, err => $err_r, got => { out => '', err => '' } },
        'TempNats::Proc';
}

my $p = idle_child();
my $t0 = Time::HiRes::time();
my $c0 = do { my @t = times; $t[0] + $t[1] };
my ($exit, $out, $err) = $p->wait(2);
my $took = Time::HiRes::time() - $t0;
my $cpu = do { my @t = times; $t[0] + $t[1] } - $c0;
is $exit, undef, 'wait with a deadline returns undef on expiry';
cmp_ok $took, '>=', 1.9, 'waits for the deadline';
cmp_ok $took, '<', 6, 'returns about at the deadline';
cmp_ok $cpu, '<', 0.5, 'does not spin while waiting' or diag "cpu $cpu";
cmp_ok $polls, '<', 500, 'polls at a bounded rate' or diag "polls $polls";
is waitpid($p->{pid}, POSIX::WNOHANG()), -1, 'child reaped';

{
    require EV;
    my $c = TempNats::Proc->spawn({}, 'nope');
    my $gone;
    my $w = EV::child($c->{pid}, 0, sub { $gone = 1 });
    my $t = EV::timer(20, 0, sub { $gone //= 0 });
    EV::run(EV::RUN_ONCE()) until defined $gone;
    ok $gone, 'the EV loop reaped the child first';
    my ($rc) = $c->wait;
    is $rc, 2, 'its exit status survives';
}

{
    local $^F = 1000;
    my $dir = File::Temp::tempdir(CLEANUP => 1);
    open my $lock, '>', "$dir/held.lock" or die "lock: $!";
    my $srv2 = TempNats->start;
    opendir my $dh, "/proc/$srv2->{pid}/fd" or die "fd: $!";
    my @held = grep { (readlink("/proc/$srv2->{pid}/fd/$_") // '') =~ m{/held\.lock\z} } grep { !/^\./ } readdir $dh;
    is_deeply \@held, [], 'a test nats-server inherits no open descriptor above stderr';
}

{
    pipe my ($in_r, $in_w) or die "pipe: $!";
    pipe my ($out_r, $out_w) or die "pipe: $!";
    pipe my ($err_r, $err_w) or die "pipe: $!";
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        close $_ for $in_w, $out_r, $err_r;
        open STDIN, '<&', $in_r or POSIX::_exit(127);
        open STDOUT, '>&', $out_w or POSIX::_exit(127);
        open STDERR, '>&', $err_w or POSIX::_exit(127);
        { no warnings "exec"; exec $^X, '-e', 'print "x" x 1048576; local $/; my $n = length <STDIN>; print STDERR "got $n"' }
        POSIX::_exit(127);
    }
    close $_ for $in_r, $out_w, $err_w;
    my $p = bless { pid => $pid, in => $in_w, out => $out_r, err => $err_r, got => { out => '', err => '' } },
        'TempNats::Proc';
    local $SIG{ALRM} = sub { kill 'KILL', $pid; die "feed deadlocked\n" };
    alarm 30;
    my $ok = eval { $p->_feed('y' x 1048576); 1 };
    alarm 0;
    ok $ok, 'a child that writes 1 MiB before reading stdin does not deadlock the feed' or diag $@;
    my ($exit, $out, $err) = $p->wait(20);
    is $exit, 0, 'that child exits';
    is length $out, 1048576, 'its whole output is collected';
    is $err, 'got 1048576', 'it received the whole input';
}

{
    local $^F = 1000;
    my $dir = File::Temp::tempdir(CLEANUP => 1);
    open my $held, ">", "$dir/held" or die "held: $!";
    my $seen = sub ($pid, $prog) {
        my $end = Time::HiRes::time() + 5;
        while (Time::HiRes::time() < $end) {
            open my $cl, "<", "/proc/$pid/cmdline" or return 0;
            last if (do { local $/; <$cl> } // "") =~ $prog;
            Time::HiRes::sleep(0.02);
        }
        opendir my $dh, "/proc/$pid/fd" or return 0;
        return scalar grep { (readlink("/proc/$pid/fd/$_") // "") eq "$dir/held" } grep { !/^\./ } readdir $dh;
    };
    my $env = { TEAI_TEST_LOCK => "$dir/other.lock" };
    my $p = TempNats::teai_bg($env, "lock", "--", "sleep", "3");
    ok !$seen->($p->{pid}, qr{bin/teai\0lock\0}), "teai children do not inherit the lock fd";
    $p->kill("KILL");
    $p->wait;

    my $q = TempNats::teai_bg($env, "lock", "--", $^X, "-e", q{print STDERR "x" x 200000; print "ready\n"; sleep 1});
    ok $q->expect(qr/ready/, 10), "expect is not stalled by a child writing to stderr";
    like $q->{got}{err}, qr/x{1000}/, "and keeps what it drained";
    $q->kill("KILL");
    $q->wait;

    require MCPClient;
    my $m = MCPClient->spawn({}, "sleep", "3");
    ok !$seen->($m->{pid}, qr{\Asleep\0}), "MCPClient children do not inherit the lock fd";
    CORE::kill "KILL", $m->{pid};
    waitpid $m->{pid}, 0;
}

{
    my $s = TempNats->start(jetstream => 'sync_interval: always');
    open my $fh, '<', $s->dir . '/n.conf' or die "n.conf: $!";
    my $conf = do { local $/; <$fh> };
    like $conf, qr/^jetstream \{[^}]*^sync_interval: always\n[^}]*\}/m, 'jetstream text goes inside the jetstream block';
    my ($rc) = teai($s->env, 'init');
    is $rc, 0, 'and the server runs with it';
    $s->stop;
    ok !eval { TempNats->start(jetstream => 'sync_interval: bogus'); 1 }, 'the server reads that text';
}

done_testing;
