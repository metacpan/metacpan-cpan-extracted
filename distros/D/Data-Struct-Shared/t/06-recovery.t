use strict;
use warnings;
use Config;
use POSIX qw(SIGSEGV sysconf _SC_PAGESIZE);
use Test::More;
use Data::Struct::Shared;

my $mprotect =
      $Config{archname} =~ /^x86_64/  ? 10
    : $Config{archname} =~ /^aarch64/ ? 226
    : $Config{archname} =~ /^riscv64/ ? 226
    : $Config{archname} =~ /^(?:powerpc64|s390x)/ ? 125
    : undef;
plan skip_all => 'mprotect syscall number unavailable' unless defined $mprotect;

my $pid;
local $SIG{ALRM} = sub {
    kill 'KILL', $pid if $pid;
    die "crash recovery timed out\n";
};
alarm 10;
my $page = sysconf(_SC_PAGESIZE);
my $s = Data::Struct::Shared->new(undef, [
    first => 'i64', count => 'u64', page => "u8[$page]",
    padding => 'u8[' . ($page - 16) . ']', message => 'str[4096]', last => 'i64',
]);
$s->set_many(first => 1, message => 'before', last => 1);
my $gen = $s->generation;

pipe my $fault, my $fault_write or die $!;
pipe my $park, my $park_write or die $!;
$pid = fork();
die "fork: $!" unless defined $pid;
if (!$pid) {
    close $fault;
    close $park_write;
    # The inactive string bank crosses the protected page.
    my $action = POSIX::SigAction->new(sub {
        syswrite($fault_write, 'f') == 1 or POSIX::_exit(76);
        sysread($park, my $unused, 1);
        POSIX::_exit(77);
    }, POSIX::SigSet->new, 0);
    $action->safe(0);
    POSIX::sigaction(SIGSEGV, $action) or POSIX::_exit(78);
    my $protected = $s->ptr('page') + 2 * $page;
    syscall($mprotect, $protected, $page, 1) == 0 or POSIX::_exit(79);
    $s->set_many(first => 2, message => 'X' x 4096, last => 2);
    POSIX::_exit(80);
}
close $fault_write;
close $park;
is sysread($fault, my $token, 1), 1, 'writer parked in the fault handler'
    or die 'writer did not reach the protected store';
is $token, 'f', 'fault notification received';
is $s->stats->{sequence} & 1, 1, 'writer stopped with an odd sequence';
is $s->generation, $gen, 'interrupted transaction has not published';
is $s->add(count => 9), 9, 'add is lock-free while scalar writer is paused';
ok $s->cas(count => 9, 10), 'CAS is lock-free while scalar writer is paused';

is kill('KILL', $pid), 1, 'kill writer while it owns the transaction';
is sysread($fault, my $unused, 1), 0, 'writer exited without being reaped';
my $seq = $s->stats->{sequence};
my $base = $s->ptr('page') - $page;
my $bytes = $s->stats->{mmap_size};
is syscall($mprotect, $base, $bytes, 1), 0, 'protect entire reader mapping';
is $s->get('first'), 2, 'get can read after writer death without writable pages';
is_deeply [$s->snapshot(qw(first message last count))], [2, 'before', 1, 10],
    'snapshot returns surviving fields and an intact string after partial update';
is $s->stats->{sequence}, $seq, 'reader leaves abandoned sequence unchanged';
is syscall($mprotect, $base, $bytes, 3), 0, 'restore writable mapping';
is $s->generation, $gen + 2, 'reader and crashed transaction did not publish';
$s->set_many(first => 3, message => 'recovered', last => 3);
is $s->stats->{sequence} & 1, 0, 'next writer repaired the sequence';
is_deeply [$s->snapshot(qw(first message last count))], [3, 'recovered', 3, 10],
    'new update succeeds after dead writer recovery';
my $observed = waitpid($pid, 0);
my $status = $?;
is $observed, $pid, 'reap recovered writer';
is $status & 127, 9, 'writer died by SIGKILL';

alarm 0;
done_testing;
