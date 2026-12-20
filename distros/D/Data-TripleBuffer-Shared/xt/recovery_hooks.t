use strict;
use warnings;
use Cwd qw(getcwd);
use File::Basename qw(dirname);
use File::Copy qw(copy);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use IO::Select;
use POSIX qw(WUNTRACED WIFSTOPPED WSTOPSIG SIGSTOP _exit);
use Test::More;
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);

plan skip_all => 'author test (set AUTHOR_TESTING=1)' unless $ENV{AUTHOR_TESTING};

my $build = tempdir('triplebuffer-hooks.XXXXXXXX', DIR => '/tmp', CLEANUP => 1);
open my $manifest, '<', 'MANIFEST' or die "MANIFEST: $!";
while (my $line = <$manifest>) {
    my ($file) = split ' ', $line;
    next unless defined $file && -e $file;
    make_path(dirname("$build/$file"));
    copy($file, "$build/$file") or die "copy $file: $!";
}
close $manifest;

my $root = getcwd();
chdir $build or die "chdir $build: $!";
system($^X, 'Makefile.PL', 'TB_TEST_HOOKS=1') == 0 or BAIL_OUT('configure test hooks');
system('make') == 0 or BAIL_OUT('build test hooks');
chdir $root or die "chdir $root: $!";
unshift @INC, "$build/blib/lib", "$build/blib/arch";
require Data::TripleBuffer::Shared;

my $class = 'Data::TripleBuffer::Shared';
my $tb = $class->new(undef, 'u8', [8]);
my $victim = fork // die "fork: $!";
if (!$victim) {
    $ENV{TB_TEST_STOP_BEFORE_COMMIT} = 1;
    my $slot = $tb->writer_slot;
    $tb->write($slot, 'aborted!');
    $tb->publish($slot, 13.25);
    _exit(2);
}
my $waited = waitpid($victim, WUNTRACED);
my $status = ${^CHILD_ERROR_NATIVE};
unless ($waited == $victim && WIFSTOPPED($status) && WSTOPSIG($status) == SIGSTOP) {
    if ($waited != $victim || WIFSTOPPED($status)) {
        kill 9, $victim;
        waitpid($victim, 0);
    }
    BAIL_OUT("writer did not stop in publish (waitpid=$waited, status=$status)");
}
pass 'writer stopped between the two sequence stores';
is $tb->seq, 0, 'staged frame is not committed';
kill 9, $victim or die "kill: $!";
waitpid($victim, 0) == $victim or die "waitpid: $!";
is $? & 127, 9, 'writer was killed inside publish';

my $slot = $tb->writer_slot;
ok defined $slot, 'replacement writer claimed a frame';
$tb->write($slot, 'replaced');
is $tb->publish($slot, 42.5), 1, 'replacement commits the same sequence';
my ($pinned, $seq, $stamp) = $tb->acquire_latest;
is_deeply [$pinned, $seq, $stamp, $tb->read($pinned)], [$slot, 1, 42.5, 'replaced'],
    'old staged frame cannot shadow the replacement publication';
$tb->release($pinned);

sub check_wait_signal {
    my ($wait, $name) = @_;
    local $ENV{TB_TEST_SIGNAL_BEFORE_WAIT} = 1;
    local $SIG{USR1} = sub { die "pending wait signal\n" };
    my $started = clock_gettime(CLOCK_MONOTONIC);
    eval { $wait->() };
    like $@, qr/pending wait signal/, "$name dispatches a signal delivered before futex entry";
    cmp_ok clock_gettime(CLOCK_MONOTONIC) - $started, '<', 1, "$name dispatches before its timeout";
}

check_wait_signal(sub { $tb->wait_for_publish(1, 2) }, 'publish wait');

my $mem = $class->new_memfd('wait-signal', 'u8', [8]);
my $waiting = $class->new_from_fd($mem->memfd);
my $claim = $mem->writer_slot;
check_wait_signal(sub { $waiting->writer_slot(2) }, 'writer wait');
is $waiting->stats->{claims_failed}, 0, 'interrupted wait did not return a failed claim';
$mem->abort($claim);
my $next = $mem->writer_slot;
ok defined $next, 'signal handler unwound without leaving a writer claim';
$mem->abort($next);

SKIP: {
    skip 'requires procfs in the test PID namespace', 4
        unless (readlink('/proc/self') // '') eq "$$";
    my $gate = $class->new(undef, 'u8', [1]);
    my @pins;
    for my $n (1 .. 3) {
        my $claim = $gate->writer_slot;
        $gate->write($claim, chr $n);
        $gate->publish($claim, $n);
        push @pins, ($gate->acquire_latest)[0] if $n < 3;
    }
    is $gate->writer_slot, undef, 'no reusable slot while two frames are pinned';
    my $scanner = fork // die "fork: $!";
    if (!$scanner) {
        $ENV{TB_TEST_STOP_AFTER_SCAN} = 1;
        _exit(defined $gate->writer_slot ? 3 : 0);
    }
    waitpid($scanner, WUNTRACED) == $scanner && WIFSTOPPED(${^CHILD_ERROR_NATIVE})
        or BAIL_OUT('scanner did not stop after its failed scan');
    $gate->release($pins[0]);
    pipe(my $done_r, my $done_w) or die "pipe: $!";
    my $waiter = fork // die "fork: $!";
    if (!$waiter) {
        close $done_r;
        my $slot = $gate->writer_slot(2);
        syswrite $done_w, pack('d', defined $slot ? clock_gettime(CLOCK_MONOTONIC) : -1);
        _exit(0);
    }
    close $done_w;
    my $parked;
    for (1 .. 4000) {
        open my $wchan, '<', "/proc/$waiter/wchan" or last;
        last if $parked = (<$wchan> // '') =~ /futex/;
        select undef, undef, undef, 0.00025;
    }
    ok $parked, 'second writer parked while the gate was held';
    my $resumed = clock_gettime(CLOCK_MONOTONIC);
    kill 'CONT', $scanner;
    my $got = IO::Select->new($done_r)->can_read(3) && sysread($done_r, my $stamp, 8) == 8;
    ok $got && unpack('d', $stamp) > 0, 'parked writer claimed the released slot';
    cmp_ok $got ? unpack('d', $stamp) - $resumed : 9, '<', 0.025,
        'failed scan releasing the gate wakes a parked writer';
    waitpid($_, 0) for $scanner, $waiter;
}

done_testing;
