use v5.36;
use lib 'lib', 't/lib';
use Test::More 0.96;
use File::Temp qw(tempdir);
use Time::HiRes qw(sleep time);
use TempNats;

my $dir = tempdir(CLEANUP => 1);
my $lock = "$dir/test.lock";
my $env = { HOME => $dir, XDG_RUNTIME_DIR => $dir, XDG_CONFIG_HOME => $dir, TEAI_TEST_LOCK => $lock };

umask 077;
my ($rc, $out, $err) = teai($env, 'lock', '--', 'sh', '-c', 'exit 7');
is $rc, 7, 'command exit status is returned' or diag $err;
is((stat $lock)[2] & 07777, 0666, 'lock file is world-writable under umask 077');

($rc, $out, $err) = teai($env, 'lock', '--', 'sh', '-c', 'kill -TERM $$');
is $rc, 143, 'killed command gives 128+signal';

($rc, $out, $err) = teai($env, 'lock', '--', 'sh', '-c', 'echo hi; echo oops >&2');
is $out, "hi\n", 'command stdout passes through';

($rc, $out, $err) = teai($env, "lock", "--", $^X, "-e", q{print $SIG{PIPE} // "unset"});
is $out, "unset", "command does not inherit ignored SIGPIPE";

my $noexec = "$dir/noexec-cmd";
open my $nf, ">", $noexec or die; print $nf "#!/bin/sh\nexit 0\n"; close $nf; chmod 0644, $noexec;
($rc, $out, $err) = teai($env, "lock", "--", $noexec);
is $rc, 126, "non-executable command gives 126";
like $err, qr/^teai: cannot run \S+: Permission denied/, "message";

($rc, $out, $err) = teai($env, 'lock', '--', '/nonexistent/teai-cmd');
is $rc, 127, 'missing command gives 127';
like $err, qr/^teai: cannot run \S+/, 'missing command message';

($rc, $out, $err) = teai($env, 'lock');
is $rc, 2, 'no command is a usage error';

($rc, $out, $err) = teai($env, 'lock', '--wait', '-1', '--', 'true');
is $rc, 2, 'negative wait is a usage error';
is $err, "teai: invalid wait '-1'\n", 'message';

my $held = "$dir/held";
my $release = "$dir/release";
sub hold_cmd () { "touch $held; n=0; until [ -e $release ] || [ \$n -ge 200 ]; do sleep 0.1; n=\$((n+1)); done" }
sub wait_held () {
    my $deadline = time + 20;
    sleep 0.05 until -e $held || time > $deadline;
}
my $bg = teai_bg($env, 'lock', '--', 'sh', '-c', hold_cmd());
wait_held();
ok -e $held, 'first holder is running';

($rc, $out, $err) = teai($env, 'lock', '--wait', '1', '--', 'true');
is $rc, 4, 'busy lock times out with 4';
like $err, qr/^teai: test lock busy$/, 'busy message';

($rc) = teai($env, 'lock', '--wait', '0', '--', 'true');
is $rc, 4, 'zero wait fails at once while held';

open my $rf, '>', $release or die "$release: $!";
close $rf;

($rc, $out, $err) = teai($env, 'lock', '--wait', '20', '--', 'true');
is $rc, 0, 'waiter runs after the holder finishes' or diag $err;
my ($hrc) = $bg->wait;
is $hrc, 0, 'holder finished';

unlink $held, $release;
my $bg3 = teai_bg($env, "lock", "--", "sh", "-c", hold_cmd());
wait_held();
$bg3->kill("TERM");
($rc) = teai($env, "lock", "--wait", "0", "--", "true");
is $rc, 4, "lock stays held by the command after teai lock is killed";
open $rf, '>', $release or die "$release: $!";
close $rf;
$bg3->wait;
unlink $held, $release;

SKIP: {
    skip 'eg/test-lock.sh needs flock(1) from util-linux', 2
        unless grep { -x "$_/flock" } split /:/, $ENV{PATH} // '';
    unlink $held, $release;
    my $bg2 = teai_bg($env, 'lock', '--', 'sh', '-c', hold_cmd());
    wait_held();
    my $w = system('sh', '-c', "WAIT=1 TEAI_TEST_LOCK=$lock eg/test-lock.sh true");
    is $w >> 8, 4, 'eg/test-lock.sh exits 4 while held';
    open $rf, '>', $release or die "$release: $!";
    close $rf;
    $bg2->wait;

    $w = system('sh', '-c', "TEAI_TEST_LOCK=$lock eg/test-lock.sh true");
    is $w >> 8, 0, 'eg/test-lock.sh runs when free';
}

ok -x 'eg/test-lock.sh', 'eg/test-lock.sh is executable';

use Cwd ();
use Digest::SHA qw(sha1_hex);
use POSIX ();
use Fcntl qw(:flock);

my $root = Cwd::abs_path('.');
my @made;

sub spawn_in ($d, @cmd) {
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        chdir $d or POSIX::_exit(126);
        open STDIN, '<', '/dev/null';
        open STDOUT, '>', '/dev/null';
        open STDERR, '>', '/dev/null';
        delete @ENV{qw(TEAI_TEST_LOCK GLOBAL WAIT)};
        { no warnings 'exec'; exec @cmd; }
        POSIX::_exit(127);
    }
    $pid;
}

sub reap ($pid) { waitpid $pid, 0; $? & 127 ? 128 + ($? & 127) : $? >> 8 }

sub lock_in ($d, @args) { reap spawn_in($d, $^X, "-I$root/lib", "$root/bin/teai", 'lock', @args) }

sub path_in ($d) {
    my $out = `cd '$d' && env -u TEAI_TEST_LOCK $^X -I$root/lib -MApp::teai::Lock -e 'print App::teai::Lock::path()'`;
    push @made, $out;
    $out;
}

sub git ($d, @a) {
    system('git', '-C', $d, '-c', 'user.name=t', '-c', 'user.email=t@example.com', @a) == 0 or die "git @a failed";
}

sub key ($d) { '/tmp/teai-test-' . substr(sha1_hex(Cwd::abs_path($d)), 0, 12) . '.lock' }

$ENV{GIT_CONFIG_GLOBAL} = '/dev/null';
my ($ra, $rb, $plain) = map { my $d = "$dir/$_"; mkdir $d; $d } qw(a b plain);
for my $r ($ra, $rb) {
    git $r, 'init', '-q';
    git $r, 'commit', '-q', '--allow-empty', '-m', 'x';
}
mkdir "$ra/sub";
git $ra, 'worktree', 'add', '-q', "$dir/wt";

my $pa = path_in($ra);
my $pb = path_in($rb);
like $pa, qr{^/tmp/teai-test-[0-9a-f]{12}\.lock$}, 'project lock path shape';
is $pa, '/tmp/teai-test-' . substr(sha1_hex(Cwd::abs_path("$ra/.git")), 0, 12) . '.lock', 'key is the git common dir hash';
isnt $pa, $pb, 'different repositories get different locks';
is path_in("$ra/sub"), $pa, 'subdirectory shares the repository lock';
is path_in("$dir/wt"), $pa, 'worktree shares the repository lock';
is path_in($plain), key($plain), 'outside git the key is the directory hash';

{
    delete local $ENV{TEAI_TEST_LOCK};
    require App::teai::Lock;
    is App::teai::Lock::path(global => 1), '/tmp/teai-test.lock', 'global lock path';
    local $ENV{TEAI_TEST_LOCK} = '';
    is App::teai::Lock::path(global => 1), '/tmp/teai-test.lock', 'empty TEAI_TEST_LOCK counts as unset';
    local $ENV{TEAI_TEST_LOCK} = '/x/y';
    is App::teai::Lock::path(global => 1), '/x/y', 'TEAI_TEST_LOCK wins';
}

SKIP: {
    skip 'eg/test-lock.sh needs flock(1) from util-linux', 4
        unless grep { -x "$_/flock" } split /:/, $ENV{PATH} // '';
    for my $d ($ra, "$dir/wt", $plain) {
        my $want = path_in($d);
        unlink $want;
        reap spawn_in($d, "$root/eg/test-lock.sh", 'true');
        ok -e $want, "eg/test-lock.sh creates the Lock::path file in $d" or diag "want $want";
        unlink $want;
    }
    my $g = "$dir/g.lock";
    is reap(spawn_in($ra, 'sh', '-c', "GLOBAL=1 TEAI_TEST_LOCK=$g $root/eg/test-lock.sh true")), 0,
        'eg/test-lock.sh honours TEAI_TEST_LOCK with GLOBAL';
    my $cdp = "$dir/cdpath";
    mkdir $_ for $cdp, "$cdp/.git";
    my $want = path_in($ra);
    unlink $want;
    reap spawn_in($ra, 'sh', '-c', "CDPATH=$cdp $root/eg/test-lock.sh true");
    ok -e $want, 'eg/test-lock.sh is not misled by CDPATH';
    unlink $want;
}

{
    my $want = path_in($plain);
    unlink $want;
    is reap(spawn_in($plain, 'env', 'TEAI_TEST_LOCK=', $^X, "-I$root/lib", "$root/bin/teai", 'lock', '--', 'true')), 0,
        'teai lock with an empty TEAI_TEST_LOCK runs';
    ok -e $want, 'and takes the project lock';
}

sub release_after ($held, $rel) { "touch $held; i=0; until [ -e $rel ] || [ \$i -ge 600 ]; do sleep 0.1; i=\$((i+1)); done" }

{
    my ($held, $rel) = ("$dir/held-a", "$dir/rel-a");
    my $bgpid = spawn_in($ra, $^X, "-I$root/lib", "$root/bin/teai", 'lock', '--', 'sh', '-c', release_after($held, $rel));
    my $dl = time + 20;
    sleep 0.05 until -e $held || time > $dl;
    ok -e $held, 'project A holder is running';
    is lock_in($rb, '--wait', '1', '--', 'true'), 0, 'lock held in A does not delay B';
    is lock_in($ra, '--wait', '1', '--', 'true'), 4, 'lock held in A delays A';
    is lock_in("$ra/sub", '--wait', '1', '--', 'true'), 4, 'lock held in A delays A subdirectory';
    is lock_in($rb, '--global'), 2, '--global needs a command';
    open my $f, '>', $rel or die "$rel: $!";
    close $f;
    is reap($bgpid), 0, 'holder released';
}

SKIP: {
    my $g = '/tmp/teai-test.lock';
    skip 'the host-wide test lock is busy', 7 if lock_in($rb, '--global', '--wait', '0', '--', 'true') == 4;
    my ($held, $rel) = ("$dir/held-g", "$dir/rel-g");
    my $bgpid = spawn_in($ra, $^X, "-I$root/lib", "$root/bin/teai", 'lock', '--global', '--wait', '20', '--',
        'sh', '-c', release_after($held, $rel));
    my $dl = time + 30;
    sleep 0.05 until -e $held || time > $dl;
    ok -e $held, 'teai lock --global runs its command';
    open my $fh, '<', $g or die "$g: $!";
    ok !flock($fh, LOCK_EX | LOCK_NB), "while holding $g";
    close $fh;
    is lock_in($rb, '--global', '--wait', '1', '--', 'true'), 4, 'a second --global waits for it';
    is lock_in($rb, '--wait', '1', '--', 'true'), 0, 'the project lock is separate';
    my $flock = grep { -x "$_/flock" } split /:/, $ENV{PATH} // '';
    SKIP: {
        skip 'eg/test-lock.sh needs flock(1) from util-linux', 1 unless $flock;
        is reap(spawn_in($rb, 'sh', '-c', "GLOBAL=1 WAIT=1 $root/eg/test-lock.sh true")), 4,
            'GLOBAL=1 eg/test-lock.sh takes the same lock';
    }
    open my $f, '>', $rel or die "$rel: $!";
    close $f;
    is reap($bgpid), 0, 'global holder released';
    SKIP: {
        skip 'eg/test-lock.sh needs flock(1) from util-linux', 1 unless $flock;
        is reap(spawn_in($rb, 'sh', '-c', "GLOBAL=1 WAIT=20 $root/eg/test-lock.sh true")), 0,
            'GLOBAL=1 eg/test-lock.sh runs once it is free';
    }
}

unlink $_ for @made;
done_testing;
